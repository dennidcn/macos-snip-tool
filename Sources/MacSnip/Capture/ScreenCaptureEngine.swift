import Foundation
import AppKit
import ScreenCaptureKit
import CoreGraphics

public struct FrozenDisplay {
    public let screen: NSScreen
    public let displayID: CGDirectDisplayID
    public let scDisplay: SCDisplay
    public let frozenImage: CGImage
    public let windows: [WindowCandidate]
    public let scWindowsByID: [CGWindowID: SCWindow]
}

public enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplaysFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required to take snips. Grant permission in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen MacSnip."
        case .noDisplaysFound:
            return "No active displays were found."
        case .captureFailed(let reason):
            return "Screen capture failed: \(reason)"
        }
    }
}

public final class ScreenCaptureEngine {
    public static let shared = ScreenCaptureEngine()

    private init() {}

    public func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func openScreenRecordingPreferences() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Captures every connected display into a frozen high-DPI snapshot along with its visible windows.
    /// Excludes MacSnip's own windows so the app never obscures the target screen.
    @MainActor
    public func captureFrozenDisplays() async throws -> [FrozenDisplay] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !hasScreenRecordingPermission() {
                requestScreenRecordingPermission()
                throw CaptureError.permissionDenied
            }
            throw CaptureError.captureFailed(error.localizedDescription)
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == currentPID }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw CaptureError.noDisplaysFound }

        let scDisplaysByID = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) })

        // Build ordered visible windows (SCShareableContent returns front-to-back order)
        let eligibleWindows = content.windows.filter { win in
            guard win.isOnScreen else { return false }
            guard win.windowLayer == 0 else { return false }
            guard win.owningApplication?.processID != currentPID else { return false }
            guard win.frame.width >= 32, win.frame.height >= 32 else { return false }
            let owner = win.owningApplication?.applicationName ?? ""
            if owner == "Window Server" || owner == "Dock" || owner == "Wallpaper" {
                return false
            }
            return true
        }

        let scWindowsByID = Dictionary(uniqueKeysWithValues: eligibleWindows.map { ($0.windowID, $0) })

        var results: [FrozenDisplay] = []

        for screen in screens {
            guard let displayID = screen.displayID,
                  let scDisplay = scDisplaysByID[displayID] else {
                continue
            }

            let scale = screen.backingScaleFactor
            let filter = SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: [])

            let config = SCStreamConfiguration()
            config.width = max(1, Int((CGFloat(scDisplay.width) * scale).rounded()))
            config.height = max(1, Int((CGFloat(scDisplay.height) * scale).rounded()))
            config.showsCursor = false
            config.capturesAudio = false
            config.scalesToFit = false

            let image: CGImage
            do {
                image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            } catch {
                throw CaptureError.captureFailed(error.localizedDescription)
            }

            let displayFrame = scDisplay.frame
            let displayWindows: [WindowCandidate] = eligibleWindows.compactMap { win in
                let intersection = win.frame.intersection(displayFrame)
                guard !intersection.isNull, intersection.width >= 30, intersection.height >= 30 else {
                    return nil
                }
                let localFrame = CGRect(
                    x: intersection.minX - displayFrame.minX,
                    y: intersection.minY - displayFrame.minY,
                    width: intersection.width,
                    height: intersection.height
                )
                return WindowCandidate(
                    id: win.windowID,
                    title: win.title ?? "",
                    ownerName: win.owningApplication?.applicationName ?? "Window",
                    frame: win.frame,
                    localFrame: localFrame
                )
            }

            results.append(FrozenDisplay(
                screen: screen,
                displayID: displayID,
                scDisplay: scDisplay,
                frozenImage: image,
                windows: displayWindows,
                scWindowsByID: scWindowsByID
            ))
        }

        guard !results.isEmpty else { throw CaptureError.noDisplaysFound }
        return results
    }

    /// Captures a single window cleanly (including rounded macOS corners and optional drop shadow).
    public func captureIsolatedWindow(
        scWindow: SCWindow,
        scale: CGFloat,
        includeShadow: Bool
    ) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((scWindow.frame.width * scale).rounded()))
        config.height = max(1, Int((scWindow.frame.height * scale).rounded()))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = !includeShadow
        config.scalesToFit = false

        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID? {
        guard let num = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }
}
