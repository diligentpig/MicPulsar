#if SPARKLE_PREVIEW
import SwiftUI
import Sparkle

enum UpdatePhase: Equatable {
    case idle, available(String), downloading, ready

    var hasBadge: Bool { self != .idle }

    func action(_ l: Labels) -> String {
        switch self {
        case .idle: return l("检查更新…", "Check for Updates…")
        case .available(let version): return l("发现 \(version)", "View \(version)")
        case .downloading: return l("正在下载…", "Downloading…")
        case .ready: return l("安装并重新启动", "Install and Relaunch")
        }
    }
}

// Keep the color independent of the status item's monochrome template image.
// The marker lives inside the existing button and never takes mouse events.
final class StatusUpdateDot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        NSColor.systemBlue.setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        circle.lineWidth = 0.8
        circle.stroke()
    }
}

// A data callback reports the latest chunk, not the cumulative total.
// Sparkle can revise its estimate or omit it on a background transfer.
struct DownloadProgress {
    var total: UInt64 = 0
    private(set) var received: UInt64 = 0

    mutating func append(_ bytes: UInt64) {
        let sum = received.addingReportingOverflow(bytes)
        received = sum.overflow ? UInt64.max : sum.partialValue
    }

    var percentage: Int? {
        guard total > 0, received > 0, received <= total else { return nil }
        return Int(total.dividingFullWidth(received.multipliedFullWidth(by: 100)).quotient)
    }
}

// Preserve all standard Sparkle dialogs and cancel buttons. Only observe
// byte counts that Sparkle delivers to the foreground user driver.
@MainActor final class ProgressDriver: SPUStandardUserDriver {
    weak var owner: Updates?

    override func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        super.showDownloadDidReceiveExpectedContentLength(length)
        owner?.expected(length)
    }

    override func showDownloadDidReceiveData(ofLength length: UInt64) {
        super.showDownloadDidReceiveData(ofLength: length)
        owner?.received(length)
    }
}

@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = Updates()
    private lazy var updater: SPUUpdater = {
        let driver = ProgressDriver(hostBundle: .main, delegate: self)
        driver.owner = self
        return SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
    }()
    private var bytes = DownloadProgress()
    @Published private(set) var percentage: Int?

    func beginDownload(length: UInt64) {
        bytes = DownloadProgress(total: length)
        percentage = nil
        phase = .downloading
    }

    fileprivate func expected(_ length: UInt64) {
        guard phase == .downloading, length > 0 else { return }
        bytes.total = length
        if bytes.percentage != percentage { percentage = bytes.percentage }
    }

    func received(_ length: UInt64) {
        guard phase == .downloading else { return }
        bytes.append(length)
        if bytes.percentage != percentage { percentage = bytes.percentage }
    }

    @Published private(set) var checks = true
    @Published private(set) var downloads = false
    @Published var phase: UpdatePhase = .idle
    private var install: (() -> Void)?

    // Sparkle's xml:lang selection does not see MicPulsar's in-app override.
    // Resolve the language for each check, including scheduled checks.
    static func notesFeed(_ base: URL, labels: Labels) -> URL {
        base.deletingLastPathComponent().appendingPathComponent(
            labels("appcast.zh.xml", "appcast.en.xml"))
    }

    // Before the first localized release the public repository only contains
    // appcast.xml. Local trials can use it while the other URLs are unavailable.
    private let isTrial = Bundle.main.object(forInfoDictionaryKey: "MPLocalTrial") as? Bool == true
    private var published = Set<URL>()
    private var pending = Set<URL>()

    func feedURLString(for updater: SPUUpdater) -> String? {
        guard let monitor = (NSApp.delegate as? Delegate)?.m,
              let raw = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let base = URL(string: raw), base.lastPathComponent == "appcast.xml" else { return nil }
        let feed = Self.notesFeed(base, labels: monitor.l)
        if isTrial && !published.contains(feed) { return nil }
        return feed.absoluteString
    }

    private func discoverFeed() {
        guard isTrial, let monitor = (NSApp.delegate as? Delegate)?.m,
              let raw = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let base = URL(string: raw) else { return }
        let feed = Self.notesFeed(base, labels: monitor.l)
        guard !published.contains(feed), pending.insert(feed).inserted else { return }
        // A HEAD response only selects the URL. Sparkle still verifies both signatures.
        Task {
            defer { pending.remove(feed) }
            var request = URLRequest(url: feed, timeoutInterval: 5)
            request.httpMethod = "HEAD"
            if let (_, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 { published.insert(feed) }
        }
    }

    func languageChanged() {
        if checks { discoverFeed() }
    }

    func start() {
        do { try updater.start() }
        catch {
            NSLog("Sparkle startup failed: %@", error.localizedDescription)
            checks = false
            return
        }
        checks = updater.automaticallyChecksForUpdates
        downloads = updater.automaticallyDownloadsUpdates
        if checks { discoverFeed() }
    }

    func setChecks(_ value: Bool) {
        if !value { setDownloads(false) }
        updater.automaticallyChecksForUpdates = value
        checks = updater.automaticallyChecksForUpdates
        if checks { discoverFeed() }
        if checks && updater.canCheckForUpdates { updater.checkForUpdatesInBackground() }
    }

    func setDownloads(_ value: Bool) {
        updater.automaticallyDownloadsUpdates = value && checks
        downloads = updater.automaticallyDownloadsUpdates
    }

    func check() {
        (NSApp.delegate as? Delegate)?.pop?.close()
        NSApp.activate(ignoringOtherApps: true)
        if let install { install() }
        else { discoverFeed(); updater.checkForUpdates() }
    }

    // Use the menu indicator for scheduled checks. Keep the standard Sparkle
    // window for manual checks, critical updates and hidden menu items.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                             andInImmediateFocus immediateFocus: Bool) -> Bool {
        update.isCriticalUpdate || (NSApp.delegate as? Delegate)?.item?.isVisible != true
    }

    func standardUserDriverWillHandleShowingUpdate(_ handle: Bool, forUpdate item: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        if install == nil { phase = .available(item.displayVersionString) }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        phase = .available(item.displayVersionString)
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem,
                 with request: NSMutableURLRequest) {
        beginDownload(length: item.contentLength)
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        if phase == .downloading { percentage = 100 }
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { clear() }
        else if choice == .dismiss { phase = .available(item.displayVersionString) }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock handler: @escaping () -> Void) -> Bool {
        // Never interrupt a recording. Sparkle also installs on normal quit.
        install = handler
        phase = .ready
        return true
    }

    private func clear() {
        install = nil
        percentage = nil
        phase = .idle
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { clear() }
    func userDidCancelDownload(_ updater: SPUUpdater) { clear() }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) { clear() }
}

struct UpdateControls: View {
    let l: Labels
    let compact: Bool
    @ObservedObject var updates: Updates = .shared

    private var description: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        switch updates.phase {
        case .idle: return l("当前版本 ", "Current version ") + version
        case .available(let v): return l("发现新版本 \(v)", "Version \(v) is available")
        case .downloading: return l("正在下载更新…", "Downloading update…")
        case .ready: return l("更新已就绪", "Ready to install")
        }
    }

    var body: some View {
        SettingsGroup(title: l("软件更新", "Software Update"), compact: compact) {
            SettingsRow(compact: compact) {
                HStack(spacing: 7) {
                    if updates.phase.hasBadge { Image(systemName: "arrow.up.circle") }
                    Text(description).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(updates.phase.hasBadge ? Color(nsColor: .systemBlue) : .primary)
                Spacer()
                if updates.phase == .downloading {
                    if let percent = updates.percentage {
                        Text("\(percent)%").monospacedDigit().foregroundStyle(Color(nsColor: .systemBlue))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else if updates.phase.hasBadge {
                    Button(updates.phase == .ready ? updates.phase.action(l) : l("查看更新…", "View Update…")) {
                        updates.check()
                    }.buttonStyle(.borderedProminent).controlSize(.regular)
                } else {
                    Button(updates.phase.action(l)) { updates.check() }.controlSize(.regular)
                        .accessibilityIdentifier("settings.check")
                }
            }
            Divider()
            SettingsRow(compact: compact) {
                SettingsSwitch(l("自动检查更新", "Automatically check for updates"),
                       isOn: Binding(get: { updates.checks }, set: updates.setChecks))
                    .disabled(updates.phase == .ready)
            }
            Divider()
            SettingsRow(compact: compact) {
                VStack(alignment: .leading, spacing: 3) {
                    SettingsSwitch(l("自动下载并安装", "Automatically download and install"),
                           isOn: Binding(get: { updates.checks && updates.downloads }, set: updates.setDownloads))
                        .disabled(!updates.checks || updates.phase == .ready)
                    if updates.checks && updates.downloads {
                        Text(l("下载后可立即安装，或在退出时安装。", "Install when ready or when you quit."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
#endif
