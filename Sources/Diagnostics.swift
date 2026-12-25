import Foundation
import Combine

// Only typed events cross this boundary. Never pass device dictionaries, error
// descriptions, serials, battery levels, nicknames or microphone input here.
final class Diagnostics: ObservableObject {
    enum Event: String, Codable {
        case usbSubscribed, usbEvent, usbFallback
        case launch, enabled, quit, sleep, wake, attached, detached, read, staleRead
        case timeout, retry, waitingForIdle, idle, cooldown, reconnectRequested, reconnectBlocked
        case reconnectAccepted, reconnectRejected, recoveryFailed, batteryRestored, reportsOnly
        case recoveredWithoutReset, verificationExpired, historyUnavailable, historyAvailable
    }
    enum Trigger: String, Codable { case launch, scheduled, panel, manual, wake, usb, fallback, retry, idle, reconnect }
#if DEVELOPER_TRIAL
    static func application() -> Diagnostics {
        guard AppBuild.isTrial else { return Diagnostics() }
        return Diagnostics(defaults: .standard, enabled: true)
    }

    struct Entry: Codable {
        let time: Date
        let version: String
        let run: String
        let event: Event
        let trigger: Trigger?
        let state: String?
        let ms: Int?
        let manual: Bool?
    }

    private let queue = DispatchQueue(label: "MicPulsar.Diagnostics", qos: .utility)
    private let defaults: UserDefaults?
    private let run = String(UUID().uuidString.prefix(8))
    private let key = "localDiagnostics"
    private let verifiedKey = "lastVerifiedAutoRecovery"
    private var pending: (session: UInt64, at: Date, manual: Bool)?
    private var outage: Date?
    private var resetTried = false
    let folder: URL
    @Published private(set) var enabled: Bool
    @Published private(set) var failed = false
    @Published private(set) var lastAuto: Date?

    init(folder: URL? = nil, defaults: UserDefaults? = nil, enabled: Bool = false) {
        self.folder = folder ?? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "MicPulsar", isDirectory: true)
        self.defaults = defaults
        self.enabled = defaults?.object(forKey: key) as? Bool ?? enabled
        if let verified = defaults?.object(forKey: verifiedKey) as? Date,
           Date().timeIntervalSince(verified) < 14 * 86400 { lastAuto = verified }
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        enabled = value
        defaults?.set(value, forKey: key)
        if value { record(.enabled) }
        else {
            flush()
            pending = nil
            outage = nil
            resetTried = false
            lastAuto = nil
            defaults?.removeObject(forKey: verifiedKey)
        }
    }

    func record(_ event: Event, trigger: Trigger? = nil, state: String? = nil,
                ms: Int? = nil, manual: Bool? = nil, at now: Date = Date()) {
        guard enabled else { return }
        let allowed = ["start", "ok", "absent", "unlinked", "timeout", "unknown", "busy", "legacy"]
        let entry = Entry(time: now, version: AppBuild.version, run: run, event: event, trigger: trigger,
                          state: state.flatMap { allowed.contains($0) ? $0 : "unknown" }, ms: ms, manual: manual)
        queue.async { [self] in
            let writeFailed: Bool
            do { try append(entry); writeFailed = false } catch { writeFailed = true }
            DispatchQueue.main.async { [weak self] in
                if self?.failed != writeFailed { self?.failed = writeFailed }
            }
        }
    }

    func interrupted(_ event: Event) {
        if let pending { record(.verificationExpired, manual: pending.manual) }
        pending = nil
        outage = nil
        resetTried = false
        record(event)
    }

    func reconnect(_ result: MBReconnectResult, session: UInt64, manual: Bool, at now: Date = Date()) {
        guard enabled else { return }
        switch result {
        case .restarted:
            if let pending { record(.verificationExpired, manual: pending.manual, at: now) }
            resetTried = true
            pending = (session, now, manual)
            record(.reconnectAccepted, manual: manual, at: now)
        case .inUse: record(.reconnectBlocked, manual: manual, at: now)
        default:
            resetTried = true
            record(.reconnectRejected, manual: manual, at: now)
        }
    }

    // A successful reset request is not a successful battery read. Require a
    // changed USB session, a usable gauge and a short association window.
    func reading(_ state: String, readable: Bool, session: UInt64, trigger: Trigger,
                 ms: Int, at now: Date = Date()) {
        guard enabled else { return }
        record(.read, trigger: trigger, state: state, ms: ms, at: now)
        if state == "timeout" && outage == nil {
            outage = now
            record(.timeout, trigger: trigger, at: now)
        }
        if let attempt = pending {
            let elapsed = now.timeIntervalSince(attempt.at)
            if !(0...60).contains(elapsed) {
                record(.verificationExpired, manual: attempt.manual, at: now)
                pending = nil
            } else if state == "unlinked" || state == "ok" {
                if state == "ok" && readable && session != 0 && session != attempt.session {
                    record(.batteryRestored, ms: Int(elapsed * 1000), manual: attempt.manual, at: now)
                    if !attempt.manual {
                        lastAuto = now
                        defaults?.set(now, forKey: verifiedKey)
                    }
                    pending = nil
                } else {
                    record(.reportsOnly, state: state, manual: attempt.manual, at: now)
                }
            }
        }
        if state == "ok" || state == "unlinked" {
            if let outage, !resetTried, readable {
                record(.recoveredWithoutReset, ms: Int(now.timeIntervalSince(outage) * 1000), at: now)
            }
            outage = nil
            resetTried = false
        }
    }

    func flush() { queue.sync {} }

    private func append(_ entry: Entry) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.calendar = Calendar(identifier: .gregorian)
        day.dateFormat = "yyyy-MM-dd"
        let filename = "MicPulsar-" + day.string(from: entry.time) + ".log"
        let url = folder.appendingPathComponent(filename)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        var line = try encoder.encode(entry)
        line.append(10)
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var stats = stat()
        guard fstat(fd, &stats) == 0, stats.st_mode & S_IFMT == S_IFREG, stats.st_nlink == 1 else {
            throw CocoaError(.fileWriteUnknown)
        }
        if stats.st_size + Int64(line.count) > 8 * 1024 * 1024 { try file.truncate(atOffset: 0) }
        try file.write(contentsOf: line)
        let cutoff = "MicPulsar-" + day.string(from: day.calendar.date(byAdding: .day, value: -13, to: entry.time)!) + ".log"
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        var bytes = 0
        for path in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            let name = path.lastPathComponent
            guard name.range(of: #"^MicPulsar-[0-9]{4}-[0-9]{2}-[0-9]{2}\.log$"#, options: .regularExpression) != nil else { continue }
            let info = try path.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { continue }
            bytes += info.fileSize ?? 0
            if name != filename && (name < cutoff || bytes > 8 * 1024 * 1024) { try fm.removeItem(at: path) }
        }
    }
#else
    // No file writer, paths, settings, preferences or recovery metadata in public builds.
    static func application() -> Diagnostics { Diagnostics() }
    func record(_ event: Event, trigger: Trigger? = nil, state: String? = nil, ms: Int? = nil, manual: Bool? = nil) {}
    func interrupted(_ event: Event) {}
    func reconnect(_ result: MBReconnectResult, session: UInt64, manual: Bool) {}
    func reading(_ state: String, readable: Bool, session: UInt64, trigger: Trigger, ms: Int) {}
    func flush() {}
#endif
}
