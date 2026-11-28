import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = AppSettings.shared
    private let settingsViewModel = SettingsViewModel()
    private let editorViewModel = SnipEditorViewModel()
    private let overlayController = CaptureOverlayController()
    private let countdownHUD = DelayCountdownHUD()
    private let toastController = FloatingToastController()

    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    private var editorWasVisibleBeforeSnip = false
    private var isCaptureInFlight = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        setupStatusBarItem()
        setupGlobalHotkey()
        createEditorWindow()
        showEditorWindow()

        // Prompt screen recording permission gently on first run if missing
        if !ScreenCaptureEngine.shared.hasScreenRecordingPermission() {
            ScreenCaptureEngine.shared.requestScreenRecordingPermission()
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditorWindow()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        GlobalHotkeyManager.shared.unregister()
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
        window.title = "Snipping Tool"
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
                contentRect: NSRect(x: 0, y: 0, width: 490, height: 470),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Snipping Tool Settings"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(settings: settings, uiState: settingsViewModel))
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
            let icon = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Snipping Tool")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "Snipping Tool (\(HotkeyFormatter.displayString(for: settings.hotkey)))"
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

        let openItem = NSMenuItem(title: "Open Snipping Tool", action: #selector(menuOpenWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Snipping Tool", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.toolTip = "Snipping Tool (\(HotkeyFormatter.displayString(for: settings.hotkey)))"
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

    // MARK: - Main App Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Snipping Tool", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Snipping Tool", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Snipping Tool", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        guard !isCaptureInFlight else { return }
        if overlayController.isActive {
            overlayController.cancel()
            return
        }

        isCaptureInFlight = true
        toastController.dismiss()
        editorWasVisibleBeforeSnip = editorWindow?.isVisible ?? false
        editorWindow?.orderOut(nil)
        settingsWindow?.orderOut(nil)

        let mode = modeOverride ?? settings.defaultMode
        let delaySeconds = respectDelay ? settings.defaultDelay.rawValue : 0

        if delaySeconds > 0 {
            countdownHUD.start(
                seconds: delaySeconds,
                onFire: { [weak self] in
                    self?.freezeAndShowOverlay(mode: mode)
                },
                onCancel: { [weak self] in
                    self?.isCaptureInFlight = false
                    if self?.editorWasVisibleBeforeSnip == true {
                        self?.showEditorWindow()
                    }
                }
            )
        } else {
            // Brief yield so editorWindow.orderOut finishes compositing before freezing the screen
            Task {
                try? await Task.sleep(nanoseconds: 90_000_000)
                self.freezeAndShowOverlay(mode: mode)
            }
        }
    }

    private func freezeAndShowOverlay(mode: SnipMode) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let frozenDisplays = try await ScreenCaptureEngine.shared.captureFrozenDisplays()
                self.overlayController.present(frozenDisplays: frozenDisplays, initialMode: mode) { [weak self] capturedImage in
                    self?.handleCaptureFinished(image: capturedImage)
                }
            } catch {
                self.isCaptureInFlight = false
                self.editorViewModel.errorMessage = error.localizedDescription
                self.showEditorWindow()
            }
        }
    }

    private func handleCaptureFinished(image: CGImage?) {
        isCaptureInFlight = false

        guard let image else {
            if editorWasVisibleBeforeSnip {
                showEditorWindow()
            }
            return
        }

        if settings.playCaptureSound {
            NSSound(named: NSSound.Name("Pop"))?.play()
        }

        editorViewModel.loadNewSnip(image)

        let exportImg = editorViewModel.renderedImage() ?? image
        if settings.autoCopyToClipboard {
            ImageProcessing.copyToPasteboard(exportImg)
        }
        if settings.autoSaveSnips {
            _ = ImageProcessing.autoSaveImage(exportImg, directoryPath: settings.autoSaveDirectory)
        }

        switch settings.postCaptureBehavior {
        case .openEditor:
            showEditorWindow()
            if settings.autoCopyToClipboard {
                editorViewModel.showStatus("Snip copied to clipboard")
            }

        case .showToast:
            toastController.show(
                image: exportImg,
                copied: settings.autoCopyToClipboard,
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
