import AppKit
import Combine
import Sparkle

/// Wraps Sparkle 2's `SPUStandardUpdaterController` for EdDSA-signed GitHub Releases updates.
@MainActor
public final class UpdaterManager: NSObject, ObservableObject {
    private var updaterController: SPUStandardUpdaterController?
    private var canCheckCancellable: AnyCancellable?

    @Published public private(set) var canCheckForUpdates = false

    public var isAvailable: Bool { updaterController != nil }

    public static func hasValidConfiguration(
        bundleExtension: String,
        feedURL: String?,
        publicEDKey: String?
    ) -> Bool {
        guard bundleExtension == "app" else { return false }
        let feed = (feedURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pubKey = (publicEDKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feed.isEmpty,
              let parsedFeed = URL(string: feed),
              parsedFeed.scheme?.lowercased() == "https",
              parsedFeed.host != nil,
              !pubKey.isEmpty,
              !pubKey.hasPrefix("__") else {
            return false
        }
        return true
    }

    public override init() {
        super.init()
        // Sparkle requires running from a properly configured .app bundle with SUFeedURL and SUPublicEDKey.
        let bundleExt = Bundle.main.bundleURL.pathExtension
        let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
        let pubKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String

        if Self.hasValidConfiguration(bundleExtension: bundleExt, feedURL: feedURL, publicEDKey: pubKey) {
            let controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
            self.updaterController = controller
            self.canCheckForUpdates = controller.updater.canCheckForUpdates
            self.canCheckCancellable = controller.updater
                .publisher(for: \.canCheckForUpdates)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] canCheck in
                    self?.canCheckForUpdates = canCheck
                }
        }
    }

    public func checkForUpdates() {
        if let updaterController {
            NSApp.activate(ignoringOtherApps: true)
            updaterController.checkForUpdates(nil)
        } else {
            let alert = NSAlert()
            alert.messageText = "Updates Not Available in Dev Build"
            alert.informativeText = "Automatic updates work in packaged MacSnip.app releases from GitHub."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    public var automaticallyChecksForUpdates: Bool {
        get { updaterController?.updater.automaticallyChecksForUpdates ?? true }
        set {
            objectWillChange.send()
            updaterController?.updater.automaticallyChecksForUpdates = newValue
        }
    }
}
