import AppKit
import SwiftUI

/// Borderless key-capable panel used for both the full-screen frozen overlay and the floating top toolbar.
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class OverlayToolbarState: ObservableObject {
    @Published var mode: SnipMode
    init(mode: SnipMode) { self.mode = mode }
}

private struct FloatingCaptureToolbar: View {
    @ObservedObject var state: OverlayToolbarState
    let onSelectMode: (SnipMode) -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SnipMode.allCases) { mode in
                Button {
                    onSelectMode(mode)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 14, weight: .medium))
                        Text(shortLabel(for: mode))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .foregroundColor(state.mode == mode ? .white : Color.white.opacity(0.85))
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(state.mode == mode
                                  ? Color(red: 0.0, green: 0.47, blue: 0.84)
                                  : Color.white.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .help(mode.tooltip)
            }

            Divider()
                .frame(height: 20)
                .background(Color.white.opacity(0.25))
                .padding(.horizontal, 4)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.9))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("Cancel snip (Esc)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.13, green: 0.14, blue: 0.16).opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
        )
    }

    private func shortLabel(for mode: SnipMode) -> String {
        switch mode {
        case .rectangle: return "Rectangle"
        case .window: return "Window"
        case .fullScreen: return "Full screen"
        case .freeform: return "Freeform"
        }
    }
}

/// Coordinates frozen overlay windows across all connected displays plus the Windows 11 top capture bar.
@MainActor
public final class CaptureOverlayController {
    private var overlayPanels: [NSPanel] = []
    private var overlayViews: [CaptureOverlayView] = []

    // Pre-warmed & reused floating toolbar panel to eliminate SwiftUI layout cost on every snip trigger.
    private var toolbarPanel: NSPanel?
    private var toolbarState: OverlayToolbarState?
    private var toolbarSize: NSSize = NSSize(width: 430, height: 46)

    private var keyMonitor: Any?
    private var windowHydrationTask: Task<Void, Never>?

    private var onComplete: ((CGImage?) -> Void)?
    private var activeFrozenDisplays: [FrozenDisplay] = []

    public var isActive: Bool { !overlayPanels.isEmpty }

    public init() {}

    /// Pre-creates and lays out the floating capture toolbar once so snip presentation is instantaneous.
    public func prewarmToolbar() {
        ensureToolbarReady(initialMode: AppSettings.shared.defaultMode)
    }

    private func ensureToolbarReady(initialMode: SnipMode) {
        if let state = toolbarState, toolbarPanel != nil {
            state.mode = initialMode
            return
        }

        let state = OverlayToolbarState(mode: initialMode)
        self.toolbarState = state

        let toolbarView = FloatingCaptureToolbar(
            state: state,
            onSelectMode: { [weak self] mode in
                self?.setMode(mode)
            },
            onCancel: { [weak self] in
                self?.cancel()
            }
        )

        let hosting = NSHostingView(rootView: toolbarView)
        let fitting = hosting.fittingSize
        let size = NSSize(width: max(430, fitting.width), height: max(46, fitting.height))
        self.toolbarSize = size

        let panel = OverlayPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]
        panel.contentView = hosting
        self.toolbarPanel = panel
    }

    public func present(
        frozenDisplays: [FrozenDisplay],
        initialMode: SnipMode,
        onComplete: @escaping (CGImage?) -> Void
    ) {
        dismiss()
        self.onComplete = onComplete
        self.activeFrozenDisplays = frozenDisplays

        ensureToolbarReady(initialMode: initialMode)

        // Determine active screen (where the mouse currently is) for the top floating toolbar
        let mouseLoc = NSEvent.mouseLocation
        let activeScreen = frozenDisplays.first { $0.screen.frame.contains(mouseLoc) }?.screen
            ?? NSScreen.main
            ?? frozenDisplays.first?.screen

        var activePanel: NSPanel?

        for display in frozenDisplays {
            let screenFrame = display.screen.frame
            let panel = OverlayPanel(
                contentRect: screenFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .screenSaver
            panel.backgroundColor = .black
            panel.isOpaque = true
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]

            let view = CaptureOverlayView(
                frame: NSRect(origin: .zero, size: screenFrame.size),
                frozenDisplay: display,
                mode: initialMode
            )
            view.onCapture = { [weak self] result in
                self?.handleOverlayCapture(result)
            }
            view.onCancel = { [weak self] in
                self?.cancel()
            }
            view.onModeShortcut = { [weak self] newMode in
                self?.setMode(newMode)
            }

            panel.contentView = view
            panel.setFrame(screenFrame, display: false)
            panel.orderFrontRegardless()
            if display.screen == activeScreen {
                activePanel = panel
            }

            overlayPanels.append(panel)
            overlayViews.append(view)
        }

        // Present the Windows 11-style floating top capture pill above the overlays
        if let targetScreen = activeScreen {
            presentFloatingToolbar(on: targetScreen)
        }

        // Activate so Esc, 1-4 mode shortcuts, and the crosshair cursor work immediately without clicking first.
        NSApp.activate(ignoringOtherApps: true)
        activePanel?.makeKeyAndOrderFront(nil)

        // Local monitor so Esc and 1-4 mode shortcuts work reliably regardless of whether an overlay or toolbar is key.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.cancel()
                return nil
            }
            if event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                switch event.charactersIgnoringModifiers {
                case "1":
                    self.setMode(.rectangle)
                    return nil
                case "2":
                    self.setMode(.window)
                    return nil
                case "3":
                    self.setMode(.fullScreen)
                    return nil
                case "4":
                    self.setMode(.freeform)
                    return nil
                default:
                    break
                }
            }
            return event
        }

        // If displays were captured via the fast cached path without waiting for window enumeration,
        // hydrate window metadata asynchronously in the background so switching to Window mode is seamless.
        if frozenDisplays.contains(where: { !$0.hasLoadedWindows }) {
            let displayFrames = frozenDisplays.map { ($0.displayID, $0.scDisplay.frame) }
            windowHydrationTask = Task(priority: .userInitiated) { [weak self] in
                let metadataByDisplayID = await ScreenCaptureEngine.shared.fetchWindowsForDisplays(displayFrames)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.isActive else { return }
                    for view in self.overlayViews {
                        if let meta = metadataByDisplayID[view.frozenDisplay.displayID] {
                            view.updateWindows(meta.windows, scWindowsByID: meta.scWindowsByID)
                        }
                    }
                }
            }
        }
    }

    private func presentFloatingToolbar(on screen: NSScreen) {
        guard let panel = toolbarPanel else { return }
        let width = toolbarSize.width
        let height = toolbarSize.height

        let frame = NSRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - height - 22,
            width: width,
            height: height
        )
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
    }

    public func setMode(_ mode: SnipMode) {
        toolbarState?.mode = mode
        AppSettings.shared.defaultMode = mode
        for view in overlayViews {
            view.mode = mode
        }
    }

    public func cancel() {
        let callback = onComplete
        dismiss()
        callback?(nil)
    }

    private func handleOverlayCapture(_ result: OverlayCaptureResult) {
        let callback = onComplete
        let includeShadow = AppSettings.shared.includeWindowShadow
        dismiss()

        switch result {
        case .rectangle(let display, let pixelRect):
            let cropped = ImageProcessing.cropRectangle(image: display.frozenImage, rectInPixels: pixelRect)
            callback?(cropped)

        case .freeform(let display, let pixelPolygon):
            let cropped = ImageProcessing.cropFreeform(image: display.frozenImage, polygonInPixels: pixelPolygon)
            callback?(cropped)

        case .fullScreen(let display):
            callback?(display.frozenImage)

        case .window(let display, let candidate):
            let scale = display.screen.backingScaleFactor
            if let scWindow = display.scWindowsByID[candidate.id] {
                Task {
                    let isolated = await ScreenCaptureEngine.shared.captureIsolatedWindow(
                        scWindow: scWindow,
                        scale: scale,
                        includeShadow: includeShadow
                    )
                    let finalImage: CGImage?
                    if let isolated = isolated {
                        finalImage = isolated
                    } else {
                        let scaleX = CGFloat(display.frozenImage.width) / max(1, display.screen.frame.width)
                        let scaleY = CGFloat(display.frozenImage.height) / max(1, display.screen.frame.height)
                        let pxRect = CGRect(
                            x: candidate.localFrame.minX * scaleX,
                            y: candidate.localFrame.minY * scaleY,
                            width: candidate.localFrame.width * scaleX,
                            height: candidate.localFrame.height * scaleY
                        )
                        finalImage = ImageProcessing.cropRectangle(image: display.frozenImage, rectInPixels: pxRect)
                    }
                    await MainActor.run {
                        callback?(finalImage)
                    }
                }
            } else {
                let scaleX = CGFloat(display.frozenImage.width) / max(1, display.screen.frame.width)
                let scaleY = CGFloat(display.frozenImage.height) / max(1, display.screen.frame.height)
                let pxRect = CGRect(
                    x: candidate.localFrame.minX * scaleX,
                    y: candidate.localFrame.minY * scaleY,
                    width: candidate.localFrame.width * scaleX,
                    height: candidate.localFrame.height * scaleY
                )
                let cropped = ImageProcessing.cropRectangle(image: display.frozenImage, rectInPixels: pxRect)
                callback?(cropped)
            }
        }
    }

    public func dismiss() {
        windowHydrationTask?.cancel()
        windowHydrationTask = nil
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        toolbarPanel?.orderOut(nil)
        for panel in overlayPanels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        overlayPanels.removeAll()
        overlayViews.removeAll()
        activeFrozenDisplays.removeAll()
        onComplete = nil
    }
}
