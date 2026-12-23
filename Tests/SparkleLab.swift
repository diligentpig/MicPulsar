import AppKit
import Sparkle

// Only the isolated lab bundle has this updater. The host drives background checks
// using Sparkle's API and lets Sparkle do the actual replacement and relaunch.
@MainActor final class SparkleLab: NSObject, SPUUpdaterDelegate {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private let bundle = Bundle.main

    private func event(_ line: String) {
        // Quarantined apps can run from a read-only, randomized mount.
        guard let id = bundle.bundleIdentifier,
              let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let url = cache.appendingPathComponent(id + ".events.log")
        do {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data("\(getpid()) \(line)\n".utf8))
        } catch {
            NSLog("SparkleLab log write failed: %@", error.localizedDescription)
        }
    }

    func start() {
        guard bundle.bundleIdentifier?.hasPrefix("local.micpulsar.lab.") == true,
              let feed = bundle.object(forInfoDictionaryKey:"SUFeedURL") as? String,
              URL(string:feed)?.host == "127.0.0.1" else { NSApp.terminate(nil); return }
        let version = bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as! String
        #if LAB_TARGET
        event("target \(version) \(bundle.bundlePath)")
        #else
        event("source \(version) \(bundle.bundlePath)")
        #endif
        controller.startUpdater()
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [self] in
            let updater = controller.updater
            guard updater.canCheckForUpdates else {return}
            event("check automaticDownload=\(updater.automaticallyDownloadsUpdates)")
            updater.checkForUpdatesInBackground()
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        event("found \(item.versionString)")
    }
    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        event("downloaded")
    }
    func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        event("extracted")
    }
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        event("ready")
        DispatchQueue.main.async { [self] in
            event("installAndRelaunch")
            install()
        }
        return true
    }
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) { event("relaunching") }
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        event("noUpdate")
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let failure = error as NSError
        event("abort \(failure.domain) \(failure.code) \(failure.userInfo)")
    }
}

@main
@MainActor final class LabHost: NSObject, NSApplicationDelegate {
    private let lab = SparkleLab()

    static func main() {
        let app = NSApplication.shared
        let delegate = LabHost()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        lab.start()
    }
}
