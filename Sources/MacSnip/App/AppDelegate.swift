import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = AppSettings.shared
    private let settingsViewModel = SettingsViewModel()
    private lazy var updater = UpdaterManager()
    private let editorViewModel = SnipEditorViewModel()
    private let overlayController = CaptureOverlayController()
    private let countdownHUD = DelayCountdownHUD()
    private let toastController = FloatingToastController()

    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    private var appNapActivity: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    private var editorWasVisibleBeforeSnip = false
    private var previousFrontmostApp: NSRunningApplication?
    private var captureStateMachine = CaptureSessionStateMachine()
    private var captureTask: Task<Void, Never>?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        applyActivationPolicy()

        // Prevent macOS App Nap from throttling global hotkey wakeups when no windows are visible.
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Keep global snip hotkey responsive"
        )

        setupMainMenu()
        setupStatusBarItem()
        setupGlobalHotkey()
        setupSettingsObservers()
        setupSystemObservers()
        _ = updater
        createEditorWindow()
        if settings.showInDock {
            showEditorWindow()
        }

        // Pre-warm the floating capture toolbar and ScreenCaptureKit metadata so the first hotkey press is instant.
        overlayController.prewarmToolbar()
        if ScreenCaptureEngine.shared.hasScreenRecordingPermission() {
            ScreenCaptureEngine.shared.warmUp()
        } else {
            // Prompt screen recording permission gently on first run if missing
            ScreenCaptureEngine.shared.requestScreenRecordingPermission()
        }
    }

    private func setupSettingsObservers() {
        settings.onShowInDockChanged = { [weak self] _ in
            self?.applyActivationPolicy(keepSettingsFront: true)
        }
    }

    private func applyActivationPolicy(keepSettingsFront: Bool = false) {
        let policy: NSApplication.ActivationPolicy = settings.showInDock ? .regular : .accessory
        NSApp.setActivationPolicy(policy)
        if keepSettingsFront {
            settingsWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditorWindow()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        captureTask?.cancel()
        GlobalHotkeyManager.shared.unregister()
        if let observer = screenParamsObserver {
            NotificationCenter.default.removeObserver(observer)
            screenParamsObserver = nil
        }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
        if let activity = appNapActivity {
            ProcessInfo.processInfo.endActivity(activity)
            appNapActivity = nil
        }
    }

    private func setupSystemObservers() {
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            ScreenCaptureEngine.shared.invalidateCache()
            ScreenCaptureEngine.shared.warmUp()
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            ScreenCaptureEngine.shared.invalidateCache()
            ScreenCaptureEngine.shared.warmUp()
        }
    }

    // MARK: - Window Setup

    private func createEditorWindow() {
        let rootView = SnipEditorView(
            viewModel: editorViewModel,
            settings: settings,
            onNewSnip: { [weak self] in
                self?.startSnip(modeOverride: nil, respectDelay: true)
            },
            onOpenSettings: { [weak self] in
                self?.showSettingsWindow()
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MacSnip"
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: rootView)
        self.editorWindow = window
    }

    public func showEditorWindow() {
        if editorWindow == nil {
            createEditorWindow()
        }
        editorWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func showSettingsWindow() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 490, height: 575),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "MacSnip Settings"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings, uiState: settingsViewModel, updater: updater))
            self.settingsWindow = window
        }
        settingsViewModel.refreshPermission()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let icon = NSImage(systemSymbolName: "scissors", accessibilityDescription: "MacSnip")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "MacSnip (\(HotkeyFormatter.displayString(for: settings.hotkey)))"
        }
        self.statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()

        let newSnipItem = NSMenuItem(
            title: "New Snip (\(HotkeyFormatter.displayString(for: settings.hotkey)))",
            action: #selector(menuNewSnip),
            keyEquivalent: ""
        )
        newSnipItem.target = self
        menu.addItem(newSnipItem)

        menu.addItem(.separator())

        for mode in SnipMode.allCases {
            let mi = NSMenuItem(title: "\(mode.rawValue) Snip", action: #selector(menuCaptureMode(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = mode.rawValue
            mi.image = NSImage(systemSymbolName: mode.systemImage, accessibilityDescription: mode.rawValue)
            menu.addItem(mi)
        }

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open MacSnip", action: #selector(menuOpenWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(menuCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MacSnip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.toolTip = "MacSnip (\(HotkeyFormatter.displayString(for: settings.hotkey)))"
    }

    @objc private func menuNewSnip() {
        startSnip(modeOverride: nil, respectDelay: false)
    }

    @objc private func menuCaptureMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = SnipMode(rawValue: raw) {
            settings.defaultMode = mode
            startSnip(modeOverride: mode, respectDelay: false)
        }
    }

    @objc private func menuOpenWindow() {
        showEditorWindow()
    }

    @objc private func menuOpenSettings() {
        showSettingsWindow()
    }

    @objc private func menuCheckForUpdates() {
        updater.checkForUpdates()
    }

    // MARK: - Main App Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About MacSnip", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let checkUpdatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(menuCheckForUpdates), keyEquivalent: "")
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide MacSnip", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit MacSnip", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        let newItem = NSMenuItem(title: "New Snip", action: #selector(menuNewSnipWithDelay), keyEquivalent: "n")
        newItem.target = self
        fileMenu.addItem(newItem)
        let saveItem = NSMenuItem(title: "Save As…", action: #selector(menuSave), keyEquivalent: "s")
        saveItem.target = self
        fileMenu.addItem(saveItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        let undoItem = NSMenuItem(title: "Undo", action: #selector(menuUndo), keyEquivalent: "z")
        undoItem.target = self
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: "Redo", action: #selector(menuRedo), keyEquivalent: "Z")
        redoItem.target = self
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        let copyItem = NSMenuItem(title: "Copy", action: #selector(menuCopy), keyEquivalent: "c")
        copyItem.target = self
        editMenu.addItem(copyItem)
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        let zoomInItem = NSMenuItem(title: "Zoom In", action: #selector(menuZoomIn), keyEquivalent: "+")
        zoomInItem.target = self
        viewMenu.addItem(zoomInItem)
        let zoomOutItem = NSMenuItem(title: "Zoom Out", action: #selector(menuZoomOut), keyEquivalent: "-")
        zoomOutItem.target = self
        viewMenu.addItem(zoomOutItem)
        let fitItem = NSMenuItem(title: "Zoom to Fit", action: #selector(menuZoomFit), keyEquivalent: "0")
        fitItem.target = self
        viewMenu.addItem(fitItem)
        viewMenuItem.submenu = viewMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuNewSnipWithDelay() { startSnip(modeOverride: nil, respectDelay: true) }
    @objc private func menuSave() { editorViewModel.saveWithPanel() }
    @objc private func menuUndo() { editorViewModel.undo() }
    @objc private func menuRedo() { editorViewModel.redo() }
    @objc private func menuCopy() { editorViewModel.copyToClipboard() }
    @objc private func menuZoomIn() { editorViewModel.zoomIn() }
    @objc private func menuZoomOut() { editorViewModel.zoomOut() }
    @objc private func menuZoomFit() { editorViewModel.resetZoomToFit() }

    // MARK: - Global Hotkey

    private func setupGlobalHotkey() {
        GlobalHotkeyManager.shared.register(config: settings.hotkey) { [weak self] in
            self?.startSnip(modeOverride: nil, respectDelay: false)
        }
        settings.onHotkeyChanged = { [weak self] newConfig in
            guard let self else { return }
            GlobalHotkeyManager.shared.register(config: newConfig) { [weak self] in
                self?.startSnip(modeOverride: nil, respectDelay: false)
            }
            self.rebuildStatusMenu()
        }
    }

    // MARK: - Capture Orchestration

    public func startSnip(modeOverride: SnipMode?, respectDelay: Bool) {
        let mode = modeOverride ?? settings.defaultMode
        let delaySeconds = respectDelay ? settings.defaultDelay.rawValue : 0

        let action = captureStateMachine.handleTrigger(delaySeconds: delaySeconds)
        switch action {
        case .cancelOverlay:
            overlayController.cancel()
            return
        case .cancelCountdown:
            countdownHUD.cancel()
            return
        case .ignore:
            return
        case .startCountdown, .startCapture:
            break
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let ownPID = ProcessInfo.processInfo.processIdentifier
        previousFrontmostApp = (frontApp?.processIdentifier == ownPID) ? nil : frontApp

        editorWasVisibleBeforeSnip = editorWindow?.isVisible ?? false
        toastController.dismiss()
        editorWindow?.orderOut(nil)
        settingsWindow?.orderOut(nil)

        switch action {
        case .startCountdown:
            countdownHUD.start(
                seconds: delaySeconds,
                onFire: { [weak self] in
                    guard let self, let gen = self.captureStateMachine.beginCaptureAfterCountdown() else { return }
                    self.launchFreezeAndPresent(mode: mode, generation: gen)
                },
                onCancel: { [weak self] in
                    guard let self else { return }
                    self.captureStateMachine.cancelCountdown()
                    self.restoreFocusAfterCancel()
                }
            )
        case .startCapture(let gen):
            // SCContentFilter excludes MacSnip's own windows at the compositor level in both cached and fresh paths.
            launchFreezeAndPresent(mode: mode, generation: gen)
        case .cancelOverlay, .cancelCountdown, .ignore:
            break
        }
    }

    private func launchFreezeAndPresent(mode: SnipMode, generation: UInt64) {
        captureTask?.cancel()
        captureTask = Task(priority: .high) { [weak self] in
            guard let self else { return }
            await self.runFreezeAndPresent(mode: mode, generation: generation)
        }
    }

    private func runFreezeAndPresent(mode: SnipMode, generation: UInt64) async {
        do {
            let frozenDisplays = try await ScreenCaptureEngine.shared.captureFrozenDisplays(
                includeWindows: mode == .window
            )
            guard self.captureStateMachine.finishCapture(generation: generation, succeeded: true) else {
                return
            }
            self.overlayController.present(frozenDisplays: frozenDisplays, initialMode: mode) { [weak self] capturedImage in
                self?.handleCaptureFinished(image: capturedImage)
            }
        } catch {
            guard self.captureStateMachine.finishCapture(generation: generation, succeeded: false) else {
                return
            }
            self.previousFrontmostApp = nil
            self.editorViewModel.errorMessage = error.localizedDescription
            self.showEditorWindow()
            if ScreenCaptureEngine.shared.hasScreenRecordingPermission() {
                ScreenCaptureEngine.shared.warmUp()
            }
        }
    }

    private func restoreFocusAfterCancel() {
        let prevApp = previousFrontmostApp
        previousFrontmostApp = nil
        if editorWasVisibleBeforeSnip {
            showEditorWindow()
        } else if let prevApp {
            prevApp.activate()
        }
    }

    private func handleCaptureFinished(image: CGImage?) {
        captureStateMachine.finishOverlay()

        guard let image else {
            restoreFocusAfterCancel()
            return
        }

        if settings.playCaptureSound {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }

        editorViewModel.loadNewSnip(image)

        let exportImg = editorViewModel.renderedImage() ?? image
        let shouldCopy = settings.autoCopyToClipboard
        let shouldAutoSave = settings.autoSaveSnips
        let autoSaveDir = settings.autoSaveDirectory

        // Encode PNG at most once when both clipboard copy and auto-save are enabled.
        let sharedPNG: Data? = (shouldCopy || shouldAutoSave) ? ImageProcessing.pngData(from: exportImg) : nil

        if shouldCopy {
            ImageProcessing.copyToPasteboard(exportImg, precomputedPNG: sharedPNG)
        }
        if shouldAutoSave {
            // Write auto-save file off the main thread so post-capture presentation stays instantaneous.
            Task.detached(priority: .utility) {
                _ = ImageProcessing.autoSaveImage(exportImg, directoryPath: autoSaveDir, precomputedPNG: sharedPNG)
            }
        }

        let prevApp = previousFrontmostApp
        previousFrontmostApp = nil

        switch settings.postCaptureBehavior {
        case .openEditor:
            showEditorWindow()
            if shouldCopy {
                editorViewModel.showStatus("Snip copied to clipboard")
            }

        case .showToast:
            if let prevApp {
                prevApp.activate()
            }
            toastController.show(
                image: exportImg,
                copied: shouldCopy,
                onOpenEditor: { [weak self] in
                    self?.showEditorWindow()
                },
                onCopy: { [weak self] in
                    self?.editorViewModel.copyToClipboard()
                },
                onSave: { [weak self] in
                    self?.showEditorWindow()
                    self?.editorViewModel.saveWithPanel()
                }
            )
        }
    }
}
