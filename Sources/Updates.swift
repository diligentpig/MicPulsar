#if SPARKLE_PREVIEW
import SwiftUI
import Sparkle

@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    @Published private(set) var automatic = false
    @Published private(set) var ready = false
    private var install: (() -> Void)?

    func start() {
        controller.startUpdater()
        let updater = controller.updater
        automatic = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }

    func setAutomatic(_ value: Bool) {
        let updater = controller.updater
        updater.automaticallyDownloadsUpdates = value
        updater.automaticallyChecksForUpdates = value
        automatic = value
        if value && updater.canCheckForUpdates { updater.checkForUpdatesInBackground() }
    }

    func check() {
        (NSApp.delegate as? Delegate)?.pop.close()
        NSApp.activate(ignoringOtherApps: true)
        if let install { install() }
        else { controller.checkForUpdates(nil) }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock handler: @escaping () -> Void) -> Bool {
        // Never interrupt a recording. Sparkle also installs on normal quit.
        install = handler
        ready = true
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        install = nil
        ready = false
    }
}

struct UpdateControls: View {
    let l: Labels
    @ObservedObject private var updates = Updates.shared
    var body: some View {
        Button(updates.ready ? l("安装并重新启动", "Install and Relaunch")
                             : l("检查更新…", "Check for Updates…")) {
            updates.check()
        }.controlSize(.regular)
        Toggle(l("自动检查并下载更新", "Automatically check and download"),
               isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
            .font(.callout).toggleStyle(.checkbox).disabled(updates.ready)
        if updates.ready {
            Text(l("也可在退出时安装", "Or install on quit")).font(.caption)
        }
    }
}
#endif
