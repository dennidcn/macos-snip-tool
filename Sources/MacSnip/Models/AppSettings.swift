import Foundation
import Combine
import Carbon

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    @Published public var defaultMode: SnipMode {
        didSet { defaults.set(defaultMode.rawValue, forKey: Keys.defaultMode) }
    }

    @Published public var defaultDelay: SnipDelay {
        didSet { defaults.set(defaultDelay.rawValue, forKey: Keys.defaultDelay) }
    }

    @Published public var postCaptureBehavior: PostCaptureBehavior {
        didSet { defaults.set(postCaptureBehavior.rawValue, forKey: Keys.postCaptureBehavior) }
    }

    @Published public var autoCopyToClipboard: Bool {
        didSet { defaults.set(autoCopyToClipboard, forKey: Keys.autoCopyToClipboard) }
    }

    @Published public var autoSaveSnips: Bool {
        didSet { defaults.set(autoSaveSnips, forKey: Keys.autoSaveSnips) }
    }

    @Published public var autoSaveDirectory: String {
        didSet { defaults.set(autoSaveDirectory, forKey: Keys.autoSaveDirectory) }
    }

    @Published public var includeWindowShadow: Bool {
        didSet { defaults.set(includeWindowShadow, forKey: Keys.includeWindowShadow) }
    }

    @Published public var playCaptureSound: Bool {
        didSet { defaults.set(playCaptureSound, forKey: Keys.playCaptureSound) }
    }

    @Published public var addBorderToSnips: Bool {
        didSet { defaults.set(addBorderToSnips, forKey: Keys.addBorderToSnips) }
    }

    @Published public var showInDock: Bool {
        didSet {
            defaults.set(showInDock, forKey: Keys.showInDock)
            onShowInDockChanged?(showInDock)
        }
    }

    @Published public var hotkey: HotkeyConfig {
        didSet {
            if let data = try? JSONEncoder().encode(hotkey) {
                defaults.set(data, forKey: Keys.hotkey)
            }
            onHotkeyChanged?(hotkey)
        }
    }

    public var onHotkeyChanged: ((HotkeyConfig) -> Void)?
    public var onShowInDockChanged: ((Bool) -> Void)?

    private enum Keys {
        static let defaultMode = "macsnip.defaultMode"
        static let defaultDelay = "macsnip.defaultDelay"
        static let postCaptureBehavior = "macsnip.postCaptureBehavior"
        static let autoCopyToClipboard = "macsnip.autoCopyToClipboard"
        static let autoSaveSnips = "macsnip.autoSaveSnips"
        static let autoSaveDirectory = "macsnip.autoSaveDirectory"
        static let includeWindowShadow = "macsnip.includeWindowShadow"
        static let playCaptureSound = "macsnip.playCaptureSound"
        static let addBorderToSnips = "macsnip.addBorderToSnips"
        static let showInDock = "macsnip.showInDock"
        static let hotkey = "macsnip.hotkey"
    }

    private init() {
        if let raw = defaults.string(forKey: Keys.defaultMode), let m = SnipMode(rawValue: raw) {
            self.defaultMode = m
        } else {
            self.defaultMode = .rectangle
        }

        if defaults.object(forKey: Keys.defaultDelay) != nil,
           let d = SnipDelay(rawValue: defaults.integer(forKey: Keys.defaultDelay)) {
            self.defaultDelay = d
        } else {
            self.defaultDelay = .none
        }

        if let raw = defaults.string(forKey: Keys.postCaptureBehavior),
           let b = PostCaptureBehavior(rawValue: raw) {
            self.postCaptureBehavior = b
        } else {
            self.postCaptureBehavior = .showToast
        }

        self.autoCopyToClipboard = defaults.object(forKey: Keys.autoCopyToClipboard) as? Bool ?? true
        self.autoSaveSnips = defaults.object(forKey: Keys.autoSaveSnips) as? Bool ?? false
        let picturesDir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Screenshots").path ?? (NSHomeDirectory() + "/Pictures/Screenshots")
        self.autoSaveDirectory = defaults.string(forKey: Keys.autoSaveDirectory) ?? picturesDir
        self.includeWindowShadow = defaults.object(forKey: Keys.includeWindowShadow) as? Bool ?? false
        self.playCaptureSound = defaults.object(forKey: Keys.playCaptureSound) as? Bool ?? false
        self.addBorderToSnips = defaults.object(forKey: Keys.addBorderToSnips) as? Bool ?? false
        self.showInDock = defaults.object(forKey: Keys.showInDock) as? Bool ?? false

        if let data = defaults.data(forKey: Keys.hotkey),
           let saved = try? JSONDecoder().decode(HotkeyConfig.self, from: data) {
            self.hotkey = saved
        } else {
            self.hotkey = .defaultSnip
        }
    }
}
