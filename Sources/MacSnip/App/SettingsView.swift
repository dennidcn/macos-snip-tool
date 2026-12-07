import SwiftUI
import AppKit

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var isRecordingShortcut = false
    @Published public var hasPermission = ScreenCaptureEngine.shared.hasScreenRecordingPermission()
    public var keyMonitor: Any?

    public init() {}

    public func toggleRecording(settings: AppSettings) {
        if isRecordingShortcut {
            stopRecording()
        } else {
            startRecording(settings: settings)
        }
    }

    public func startRecording(settings: AppSettings) {
        stopRecording()
        isRecordingShortcut = true
        GlobalHotkeyManager.shared.suspend()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape cancels recording
                self.stopRecording()
                return nil
            }
            let carbonMods = HotkeyFormatter.carbonModifiers(from: event.modifierFlags)
            if carbonMods != 0 {
                settings.hotkey = HotkeyConfig(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
                self.stopRecording()
            }
            return nil
        }
    }

    public func stopRecording() {
        let wasRecording = isRecordingShortcut
        isRecordingShortcut = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if wasRecording {
            GlobalHotkeyManager.shared.resume()
        }
    }

    public func refreshPermission() {
        hasPermission = ScreenCaptureEngine.shared.hasScreenRecordingPermission()
    }
}

public struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var uiState: SettingsViewModel
    @ObservedObject var updater: UpdaterManager

    public init(settings: AppSettings, uiState: SettingsViewModel, updater: UpdaterManager) {
        self.settings = settings
        self.uiState = uiState
        self.updater = updater
    }

    private var autoCheckUpdatesBinding: Binding<Bool> {
        Binding(
            get: { updater.automaticallyChecksForUpdates },
            set: { updater.automaticallyChecksForUpdates = $0 }
        )
    }

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev"
    }

    public var body: some View {
        Form {
            Section("Global Shortcut") {
                HStack {
                    Text("Capture snip shortcut")
                    Spacer()
                    Button {
                        uiState.toggleRecording(settings: settings)
                    } label: {
                        Text(uiState.isRecordingShortcut ? "Press keys… (Esc to cancel)" : HotkeyFormatter.displayString(for: settings.hotkey))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(uiState.isRecordingShortcut ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(uiState.isRecordingShortcut ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(.plain)

                    Button("Reset") {
                        uiState.stopRecording()
                        settings.hotkey = .defaultSnip
                    }
                    .controlSize(.small)
                }

                Text("Note: macOS remaps swapped Control/Command keys before apps receive them. With Control and Command swapped in macOS Settings, ⌃⇧S is triggered by pressing your physical Command (Win) + Shift + S keys.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("After Taking a Snip") {
                Picker("Behavior", selection: $settings.postCaptureBehavior) {
                    ForEach(PostCaptureBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .pickerStyle(.radioGroup)

                Toggle("Automatically copy snips to clipboard", isOn: $settings.autoCopyToClipboard)
                Toggle("Automatically save original screenshots", isOn: $settings.autoSaveSnips)

                if settings.autoSaveSnips {
                    HStack {
                        Text("Save folder")
                        Spacer()
                        Text(settings.autoSaveDirectory)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 210, alignment: .trailing)
                        Button("Choose…") {
                            chooseSaveFolder()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Appearance") {
                Toggle("Show MacSnip in Dock (off = menu bar only)", isOn: $settings.showInDock)
                Toggle("Include drop shadow in Window snips", isOn: $settings.includeWindowShadow)
                Toggle("Add subtle outline border to snips", isOn: $settings.addBorderToSnips)
                Toggle("Play shutter sound when capturing", isOn: $settings.playCaptureSound)
            }

            Section("Permissions") {
                HStack {
                    Label(
                        uiState.hasPermission ? "Screen Recording: Granted" : "Screen Recording: Not Granted",
                        systemImage: uiState.hasPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundColor(uiState.hasPermission ? .green : .orange)

                    Spacer()

                    Button("Refresh") {
                        uiState.refreshPermission()
                    }
                    .controlSize(.small)

                    Button("Open System Settings") {
                        ScreenCaptureEngine.shared.openScreenRecordingPreferences()
                    }
                    .controlSize(.small)
                }
            }

            Section("Updates") {
                if updater.isAvailable {
                    Toggle("Automatically check for MacSnip updates", isOn: autoCheckUpdatesBinding)
                }

                LabeledContent("MacSnip \(appVersion)") {
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .controlSize(.small)
                    .disabled(updater.isAvailable && !updater.canCheckForUpdates)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 490, height: 575)
        .onDisappear {
            uiState.stopRecording()
        }
    }

    private func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: settings.autoSaveDirectory)
        if panel.runModal() == .OK, let url = panel.url {
            settings.autoSaveDirectory = url.path
        }
    }
}
