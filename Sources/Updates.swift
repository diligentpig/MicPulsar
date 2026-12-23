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

@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = Updates()
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    @Published private(set) var checks = false
    @Published private(set) var downloads = false
    @Published var phase: UpdatePhase = .idle
    private var install: (() -> Void)?

    // Sparkle's xml:lang selection does not see MicPulsar's in-app override.
    // Resolve the language for each check, including scheduled checks.
    static func notesFeed(_ base: URL, labels: Labels) -> URL {
        base.deletingLastPathComponent().appendingPathComponent(
            labels("appcast.zh.xml", "appcast.en.xml"))
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        guard let monitor = (NSApp.delegate as? Delegate)?.m,
              let raw = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let base = URL(string: raw), base.lastPathComponent == "appcast.xml" else { return nil }
        return Self.notesFeed(base, labels: monitor.l).absoluteString
    }

    func start() {
        controller.startUpdater()
        let updater = controller.updater
        checks = updater.automaticallyChecksForUpdates
        downloads = updater.automaticallyDownloadsUpdates
    }

    func setChecks(_ value: Bool) {
        let updater = controller.updater
        if !value { setDownloads(false) }
        updater.automaticallyChecksForUpdates = value
        checks = updater.automaticallyChecksForUpdates
        if checks && updater.canCheckForUpdates { updater.checkForUpdatesInBackground() }
    }

    func setDownloads(_ value: Bool) {
        let updater = controller.updater
        updater.automaticallyDownloadsUpdates = value && checks
        downloads = updater.automaticallyDownloadsUpdates
    }

    func check() {
        (NSApp.delegate as? Delegate)?.pop.close()
        NSApp.activate(ignoringOtherApps: true)
        if let install { install() }
        else { controller.checkForUpdates(nil) }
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
        phase = .downloading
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
        phase = .idle
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { clear() }
    func userDidCancelDownload(_ updater: SPUUpdater) { clear() }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) { clear() }
}

struct UpdateControls: View {
    let l: Labels
    @ObservedObject var updates: Updates = .shared

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text(l("软件更新", "Software Update")).fontWeight(.semibold)
                Spacer(minLength: 4)
                Button(updates.phase.action(l)) { updates.check() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .disabled(updates.phase == .downloading)
            }.frame(height: 20)
            Toggle(l("自动检查更新", "Automatically check for updates"),
                   isOn: Binding(get: { updates.checks }, set: updates.setChecks))
                .disabled(updates.phase == .ready)
            Toggle(l("自动下载并安装", "Automatically download and install"),
                   isOn: Binding(get: { updates.checks && updates.downloads }, set: updates.setDownloads))
                .disabled(!updates.checks || updates.phase == .ready)
                .opacity(updates.checks ? 1 : 0.82)
                .help(l("下载后可立即安装，或在退出时安装。", "Install when ready or when you quit."))
        }
        .toggleStyle(SmallSwitch(l: l))
    }
}
#endif
