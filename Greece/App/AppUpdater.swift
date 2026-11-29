import AppKit
import Combine
import Sparkle
import SwiftUI

/// Keeps Greece up to date through Sparkle, from the appcast published with each GitHub release.
///
/// Sparkle only starts once the feed exists: until the first release with an appcast is out, a
/// quiet hourly check of the feed address stands in, so nobody sees an update error for a
/// release that hasn't happened yet. Every update is EdDSA-signed in CI and checked against the
/// public key in this app's Info.plist before it's installed.
@MainActor
final class AppUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = AppUpdater()

    @Published private(set) var canCheck = false
    @Published private(set) var automaticallyChecks = true
    @Published private(set) var automaticallyInstalls = true
    @Published private(set) var lastChecked: Date?
    @Published private(set) var status: String?
    @Published private(set) var probing = false
    @Published private(set) var frameworkChecking = false
    /// The version downloaded in the background, waiting for Greece to quit.
    @Published private(set) var readyVersion: String?
    private var installNow: (() -> Void)?

    /// A downloaded update waiting to install keeps Sparkle's session open; that isn't a check.
    var isChecking: Bool { probing || (frameworkChecking && readyVersion == nil) }
    var canRequestCheck: Bool { !isChecking && (!started || canCheck) }

    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private var started = false
    private var observing = false
    private var polling: Task<Void, Never>?
    private let feedProbe: @MainActor () async throws -> Int

    init(feedProbe: (@MainActor () async throws -> Int)? = nil) {
        self.feedProbe = feedProbe ?? Self.fetchFeedStatus
        super.init()
    }

    /// Called once the app has launched (never in the command-line or rendering modes).
    func start() {
        guard !observing else { return }
        #if DEBUG
        status = String(localized: "Automatic updates are available in release builds.", comment: "Settings › Updates, in development builds")
        #else
        observing = true
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticallyChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automaticallyInstalls)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastChecked)
        updater.publisher(for: \.sessionInProgress).assign(to: &$frameworkChecking)
        scheduleUntilPublished()
        #endif
    }

    // MARK: - Before the first release

    /// The feed Sparkle will read: like Sparkle, a `SUFeedURL` default overrides the Info.plist's.
    private static var feedURL: URL? {
        let value = UserDefaults.standard.string(forKey: "SUFeedURL")
            ?? Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
        return value.flatMap(URL.init(string:))
    }

    private static func fetchFeedStatus() async throws -> Int {
        guard let url = feedURL else { throw URLError(.badURL) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    /// True when the feed is published; otherwise says why not.
    @discardableResult
    func inspectFeed() async -> Bool {
        guard !probing else { return false }
        probing = true
        status = nil
        defer { probing = false; lastChecked = Date() }
        do {
            let code = try await feedProbe()
            switch code {
            case 200:
                return true
            case 404:
                status = String(localized: "No release has been published yet. Greece starts checking for updates once the first one is out.",
                                comment: "Settings › Updates, before the first release with an update feed")
            case 403, 429:
                status = String(localized: "GitHub is limiting update checks right now. Try again later.", comment: "Settings › Updates")
            default:
                status = String(localized: "The update server isn’t available. Try again later.", comment: "Settings › Updates")
            }
        } catch {
            status = String(localized: "Couldn’t reach the update server. Check your connection and try again.", comment: "Settings › Updates")
        }
        return false
    }

    private func startFramework() -> Bool {
        if started { return true }
        do {
            try controller.updater.start()
            started = true
            return true
        } catch {
            status = String(localized: "Updates couldn’t start. Try again, or download the latest release from GitHub.", comment: "Settings › Updates")
            return false
        }
    }

    private func scheduleUntilPublished() {
        guard observing, automaticallyChecks, !started, polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.automaticallyChecks, !self.started else { return }
                if !self.isChecking, await self.inspectFeed(), self.startFramework() {
                    return   // Sparkle owns the schedule once the feed is published.
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    // MARK: - Controls

    /// A check someone asked for: Sparkle shows what it finds, and anything that stops it before
    /// Sparkle runs is explained in an alert too, wherever the check was started.
    func check() {
        guard canRequestCheck else { return }
        Task { [weak self] in
            guard let self else { return }
            guard await self.inspectFeed(), self.startFramework() else { return self.explain() }
            NSApp.activate(ignoringOtherApps: true)
            self.controller.checkForUpdates(nil)
        }
    }

    private func explain() {
        guard let status else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = String(localized: "Greece couldn’t check for updates", comment: "Alert title after Check for Updates… fails")
        alert.informativeText = status
        alert.runModal()
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
        if !enabled { polling?.cancel(); polling = nil } else { scheduleUntilPublished() }
    }

    func setAutomaticInstalls(_ enabled: Bool) {
        controller.updater.automaticallyDownloadsUpdates = enabled
    }

    /// Installs the downloaded update now and reopens Greece, instead of waiting for it to quit.
    func installReadyUpdate() {
        installNow?()
    }

    // MARK: - SPUUpdaterDelegate

    /// Greece usually stays open in the menu bar, so an update that waits for it to quit could wait
    /// a long time: the menu bar and Settings offer to install it now. Sparkle only honours the
    /// immediate-install block when the delegate takes charge (returns true); it still installs
    /// the update when Greece quits, and the menu bar row replaces its reminder alert.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        readyVersion = item.displayVersionString
        installNow = immediateInstallHandler
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        frameworkChecking = false
        if let error = error as NSError? {
            if error.domain == SUSparkleErrorDomain && error.code == SUError.noUpdateError.rawValue {
                status = String(localized: "You’re up to date.", comment: "Settings › Updates")
            } else {
                status = String(localized: "The update check didn’t finish. Try again, or see the releases on GitHub.", comment: "Settings › Updates")
            }
        } else {
            status = nil
        }
    }
}

/// "Check for Updates…", for the app menu and Settings: disabled while a check is running, and
/// "Restart to Update" once an update is downloaded and waiting.
struct CheckForUpdatesButton: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        if updater.readyVersion != nil {
            Button(String(localized: "Restart to Update")) { updater.installReadyUpdate() }
        } else {
            Button(String(localized: "Check for Updates…", comment: "Menu item and button: looks for a new version of Greece")) { updater.check() }
                .disabled(!updater.canRequestCheck)
        }
    }
}
