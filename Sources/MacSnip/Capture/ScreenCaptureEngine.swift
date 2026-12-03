import Foundation
import AppKit
import ScreenCaptureKit
import CoreGraphics

public struct FrozenDisplay: @unchecked Sendable {
    public let screen: NSScreen
    public let displayID: CGDirectDisplayID
    public let scDisplay: SCDisplay
    public let frozenImage: CGImage
    public var windows: [WindowCandidate]
    public var scWindowsByID: [CGWindowID: SCWindow]
    public var hasLoadedWindows: Bool

    public init(
        screen: NSScreen,
        displayID: CGDirectDisplayID,
        scDisplay: SCDisplay,
        frozenImage: CGImage,
        windows: [WindowCandidate],
        scWindowsByID: [CGWindowID: SCWindow],
        hasLoadedWindows: Bool = true
    ) {
        self.screen = screen
        self.displayID = displayID
        self.scDisplay = scDisplay
        self.frozenImage = frozenImage
        self.windows = windows
        self.scWindowsByID = scWindowsByID
        self.hasLoadedWindows = hasLoadedWindows
    }
}

public struct DisplayWindowMetadata: @unchecked Sendable {
    public let windows: [WindowCandidate]
    public let scWindowsByID: [CGWindowID: SCWindow]
}

public enum CaptureError: LocalizedError, Equatable {
    case permissionDenied
    case noDisplaysFound
    case timedOut
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required to take snips. Grant permission in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen MacSnip."
        case .noDisplaysFound:
            return "No active displays were found."
        case .timedOut:
            return "Screen capture timed out. Please try triggering the snip again."
        case .captureFailed(let reason):
            return "Screen capture failed: \(reason)"
        }
    }
}

private struct ScreenDescriptor: @unchecked Sendable {
    let index: Int
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let backingScaleFactor: CGFloat
    let frame: CGRect
}

private struct CachedShareableMetadata: @unchecked Sendable {
    let displaysByID: [CGDirectDisplayID: SCDisplay]
    let ownApps: [SCRunningApplication]
}

private final class SingleShotContinuationState: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func tryComplete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if completed { return false }
        completed = true
        return true
    }
}

/// Runs an async operation with a hard wall-clock timeout even if an underlying XPC/Obj-C
/// completion handler stalls and does not cooperate with Swift task cancellation.
public func withCaptureTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let state = SingleShotContinuationState()
    return try await withCheckedThrowingContinuation { continuation in
        let workTask = Task(priority: .high) {
            do {
                let value = try await operation()
                if state.tryComplete() {
                    continuation.resume(returning: value)
                }
            } catch {
                if state.tryComplete() {
                    continuation.resume(throwing: error)
                }
            }
        }

        let timeoutNanos = UInt64(max(0.01, seconds) * 1_000_000_000)
        Task(priority: .high) {
            try? await Task.sleep(nanoseconds: timeoutNanos)
            if state.tryComplete() {
                workTask.cancel()
                continuation.resume(throwing: CaptureError.timedOut)
            }
        }
    }
}

public final class ScreenCaptureEngine: @unchecked Sendable {
    public static let shared = ScreenCaptureEngine()

    private let cacheLock = NSLock()
    private var cachedMetadata: CachedShareableMetadata?
    private var persistedOwnApps: [SCRunningApplication] = []
    private var isWarmingUp = false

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

    /// Returns true when ScreenCaptureKit already has our app handle cached so own windows
    /// can be excluded immediately at the compositor level without waiting for orderOut animations.
    public var hasCachedOwnAppExclusion: Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return !persistedOwnApps.isEmpty
    }

    /// Clears cached display handles (e.g. after system wake or display reconfiguration).
    public func invalidateCache() {
        cacheLock.lock()
        cachedMetadata = nil
        cacheLock.unlock()
    }

    /// Pre-warms ScreenCaptureKit XPC connection and caches display/app handles so hotkey
    /// triggers can capture screenshots immediately without blocking on SCShareableContent.
    public func warmUp() {
        guard hasScreenRecordingPermission() else { return }

        cacheLock.lock()
        if isWarmingUp {
            cacheLock.unlock()
            return
        }
        isWarmingUp = true
        cacheLock.unlock()

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                self.finishWarmUp()
            }
            if let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) {
                self.storeMetadata(from: content)
            }
        }
    }

    private func finishWarmUp() {
        cacheLock.withLock {
            isWarmingUp = false
        }
    }

    /// Captures every connected display concurrently into frozen high-DPI snapshots.
    /// - Parameters:
    ///   - includeWindows: When `false` (rectangle/fullscreen/freeform modes) and display metadata is cached,
    ///     skips waiting for `SCShareableContent` so the overlay appears immediately.
    ///   - timeoutSeconds: Hard timeout protecting against wedged ScreenCaptureKit / replayd XPC calls.
    public func captureFrozenDisplays(
        includeWindows: Bool = true,
        timeoutSeconds: TimeInterval = 5.0
    ) async throws -> [FrozenDisplay] {
        let descriptors: [ScreenDescriptor] = await MainActor.run {
            NSScreen.screens.enumerated().compactMap { index, screen in
                guard let displayID = screen.displayID else { return nil }
                return ScreenDescriptor(
                    index: index,
                    screen: screen,
                    displayID: displayID,
                    backingScaleFactor: screen.backingScaleFactor,
                    frame: screen.frame
                )
            }
        }

        guard !descriptors.isEmpty else { throw CaptureError.noDisplaysFound }

        return try await withCaptureTimeout(seconds: timeoutSeconds) { [self] in
            try await self.performCapture(descriptors: descriptors, includeWindows: includeWindows)
        }
    }

    /// Fetches up-to-date window candidates for already-presented frozen displays (used to populate
    /// Window mode metadata asynchronously after an instant cached capture).
    public func fetchWindowsForDisplays(
        _ displayFrames: [(displayID: CGDirectDisplayID, frame: CGRect)]
    ) async -> [CGDirectDisplayID: DisplayWindowMetadata] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
            return [:]
        }
        storeMetadata(from: content)
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let eligibleWindows = filterEligibleWindows(from: content.windows, excludingPID: currentPID)
        let scWindowsByID = Dictionary(uniqueKeysWithValues: eligibleWindows.map { ($0.windowID, $0) })

        var result: [CGDirectDisplayID: DisplayWindowMetadata] = [:]
        for entry in displayFrames {
            let candidates = buildWindowCandidates(from: eligibleWindows, displayFrame: entry.frame)
            result[entry.displayID] = DisplayWindowMetadata(
                windows: candidates,
                scWindowsByID: scWindowsByID
            )
        }
        return result
    }

    private func performCapture(
        descriptors: [ScreenDescriptor],
        includeWindows: Bool
    ) async throws -> [FrozenDisplay] {
        // Fast path: if cached display handles match every current screen, capture immediately!
        if let cached = validCachedMetadata(for: descriptors) {
            do {
                if includeWindows {
                    // Overlap window enumeration with parallel display capture!
                    async let freshContentTask = try? SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                    let imagesByIndex = try await captureDisplaysConcurrently(
                        descriptors: descriptors,
                        displaysByID: cached.displaysByID,
                        ownApps: cached.ownApps
                    )
                    let freshContent = await freshContentTask
                    let currentPID = ProcessInfo.processInfo.processIdentifier
                    let eligibleWindows: [SCWindow]
                    if let freshContent {
                        storeMetadata(from: freshContent)
                        eligibleWindows = filterEligibleWindows(from: freshContent.windows, excludingPID: currentPID)
                    } else {
                        eligibleWindows = []
                    }
                    let scWindowsByID = Dictionary(uniqueKeysWithValues: eligibleWindows.map { ($0.windowID, $0) })

                    return buildFrozenDisplays(
                        descriptors: descriptors,
                        displaysByID: cached.displaysByID,
                        imagesByIndex: imagesByIndex,
                        eligibleWindows: eligibleWindows,
                        scWindowsByID: scWindowsByID,
                        hasLoadedWindows: freshContent != nil
                    )
                } else {
                    // Instant path for rectangle / fullscreen / freeform: zero SCShareableContent wait!
                    let imagesByIndex = try await captureDisplaysConcurrently(
                        descriptors: descriptors,
                        displaysByID: cached.displaysByID,
                        ownApps: cached.ownApps
                    )
                    return buildFrozenDisplays(
                        descriptors: descriptors,
                        displaysByID: cached.displaysByID,
                        imagesByIndex: imagesByIndex,
                        eligibleWindows: [],
                        scWindowsByID: [:],
                        hasLoadedWindows: false
                    )
                }
            } catch {
                // Stale cached SCDisplay handle (e.g. after monitor sleep/reconfig) — invalidate & retry fresh.
                invalidateCache()
            }
        }

        // Fresh path: fetch shareable content, update cache, then capture all displays concurrently.
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            if !hasScreenRecordingPermission() {
                requestScreenRecordingPermission()
                throw CaptureError.permissionDenied
            }
            throw CaptureError.captureFailed(error.localizedDescription)
        }

        let metadata = storeMetadata(from: content)
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let eligibleWindows = filterEligibleWindows(from: content.windows, excludingPID: currentPID)
        let scWindowsByID = Dictionary(uniqueKeysWithValues: eligibleWindows.map { ($0.windowID, $0) })

        let imagesByIndex = try await captureDisplaysConcurrently(
            descriptors: descriptors,
            displaysByID: metadata.displaysByID,
            ownApps: metadata.ownApps
        )

        let results = buildFrozenDisplays(
            descriptors: descriptors,
            displaysByID: metadata.displaysByID,
            imagesByIndex: imagesByIndex,
            eligibleWindows: eligibleWindows,
            scWindowsByID: scWindowsByID,
            hasLoadedWindows: true
        )

        guard !results.isEmpty else { throw CaptureError.noDisplaysFound }
        return results
    }

    private func captureDisplaysConcurrently(
        descriptors: [ScreenDescriptor],
        displaysByID: [CGDirectDisplayID: SCDisplay],
        ownApps: [SCRunningApplication]
    ) async throws -> [Int: CGImage] {
        let captureTargets: [(descriptor: ScreenDescriptor, scDisplay: SCDisplay)] = descriptors.compactMap { desc in
            guard let scDisplay = displaysByID[desc.displayID] else { return nil }
            return (desc, scDisplay)
        }
        guard !captureTargets.isEmpty else { throw CaptureError.noDisplaysFound }

        return try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for target in captureTargets {
                group.addTask(priority: .high) {
                    let scale = target.descriptor.backingScaleFactor
                    let filter = SCContentFilter(
                        display: target.scDisplay,
                        excludingApplications: ownApps,
                        exceptingWindows: []
                    )
                    let config = SCStreamConfiguration()
                    config.width = max(1, Int((CGFloat(target.scDisplay.width) * scale).rounded()))
                    config.height = max(1, Int((CGFloat(target.scDisplay.height) * scale).rounded()))
                    config.showsCursor = false
                    config.capturesAudio = false
                    config.scalesToFit = false
                    config.queueDepth = 1

                    do {
                        let image = try await SCScreenshotManager.captureImage(
                            contentFilter: filter,
                            configuration: config
                        )
                        return (target.descriptor.index, image)
                    } catch {
                        throw CaptureError.captureFailed(error.localizedDescription)
                    }
                }
            }

            var imagesByIndex: [Int: CGImage] = [:]
            imagesByIndex.reserveCapacity(captureTargets.count)
            for try await (index, image) in group {
                imagesByIndex[index] = image
            }
            return imagesByIndex
        }
    }

    private func buildFrozenDisplays(
        descriptors: [ScreenDescriptor],
        displaysByID: [CGDirectDisplayID: SCDisplay],
        imagesByIndex: [Int: CGImage],
        eligibleWindows: [SCWindow],
        scWindowsByID: [CGWindowID: SCWindow],
        hasLoadedWindows: Bool
    ) -> [FrozenDisplay] {
        var results: [FrozenDisplay] = []
        results.reserveCapacity(descriptors.count)

        for desc in descriptors {
            guard let scDisplay = displaysByID[desc.displayID],
                  let image = imagesByIndex[desc.index] else {
                continue
            }

            let displayWindows = hasLoadedWindows
                ? buildWindowCandidates(from: eligibleWindows, displayFrame: scDisplay.frame)
                : []

            results.append(FrozenDisplay(
                screen: desc.screen,
                displayID: desc.displayID,
                scDisplay: scDisplay,
                frozenImage: image,
                windows: displayWindows,
                scWindowsByID: hasLoadedWindows ? scWindowsByID : [:],
                hasLoadedWindows: hasLoadedWindows
            ))
        }
        return results
    }

    private func filterEligibleWindows(from windows: [SCWindow], excludingPID currentPID: pid_t) -> [SCWindow] {
        windows.filter { win in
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
    }

    private func buildWindowCandidates(from eligibleWindows: [SCWindow], displayFrame: CGRect) -> [WindowCandidate] {
        eligibleWindows.compactMap { win in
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
    }

    @discardableResult
    private func storeMetadata(from content: SCShareableContent) -> CachedShareableMetadata {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let displaysByID = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) })
        let freshOwnApps = content.applications.filter { $0.processID == currentPID }

        cacheLock.lock()
        if !freshOwnApps.isEmpty {
            persistedOwnApps = freshOwnApps
        }
        let effectiveOwnApps = persistedOwnApps
        let metadata = CachedShareableMetadata(displaysByID: displaysByID, ownApps: effectiveOwnApps)
        cachedMetadata = metadata
        cacheLock.unlock()
        return metadata
    }

    private func validCachedMetadata(for descriptors: [ScreenDescriptor]) -> CachedShareableMetadata? {
        cacheLock.lock()
        let cached = cachedMetadata
        cacheLock.unlock()

        guard let cached, !cached.displaysByID.isEmpty else { return nil }

        // Ensure every connected screen is present in cache with matching point dimensions.
        for desc in descriptors {
            guard let scDisplay = cached.displaysByID[desc.displayID] else {
                return nil
            }
            let expectedW = Int(desc.frame.width.rounded())
            let expectedH = Int(desc.frame.height.rounded())
            if scDisplay.width != expectedW || scDisplay.height != expectedH {
                return nil
            }
        }
        return cached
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
        config.queueDepth = 1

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
