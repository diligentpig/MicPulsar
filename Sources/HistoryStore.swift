import Foundation
import SQLite3

// This is the extent of the hardware data that crosses the storage boundary.
struct HistoryPoint: Equatable {
    let serial: String
    let legacyKey: String
    let key: String
    let model: String
    let gauge: Int
    let percent: Int?
    let charging: Bool

    init?(_ tx: TX) {
        guard let identity = tx.identity else { return nil }
        serial = identity.serial
        legacyKey = identity.legacyKey
        key = identity.key
        model = tx.model
        gauge = tx.gauge
        percent = tx.pct
        charging = tx.charging
    }
}

struct HistorySession: Identifiable, Equatable {
    enum Kind: String { case usage, charging, rise }
    let id: Int64
    let kind: Kind
    let start: Date
    let end: Date
    let first: Int
    let last: Int
    let samples: Int
    let reason: String?
    // Snapshot the live endpoint so async detail reads stay consistent with the displayed row.
    var liveEndpoint: HistoryReading? = nil
    var duration: TimeInterval? { kind == .rise ? nil : end.timeIntervalSince(start) }

    // Retain a single session across midnight. Date boundaries are local and
    // need not be 24 hours apart on daylight saving transitions.
    func seconds(on day: Date, calendar: Calendar) -> TimeInterval {
        guard kind != .rise, let span = calendar.dateInterval(of: .day, for: day) else { return 0 }
        return max(0, min(end, span.end).timeIntervalSince(max(start, span.start)))
    }
}

struct HistorySummary {
    let key: String
    let model: String
    let sessions: [HistorySession]
    let lastAttempt: Date
    let lastReason: String?
}

// All access is serialized by BatteryHistory. The raw readings are retained
// independently of the session summaries so aggregation can evolve later.
final class HistoryStore {
    enum Failure: Error { case database(Int32), unsupportedVersion, invalidRecord }
    // One observation per active transmitter. Only the latest unchanged reading
    // needs to survive until a boundary. Never infer its time from the timer.
    private struct Live {
        let point: HistoryPoint
        let saved: Int64
        var observed: Int64
        var pending: Bool { observed > saved }
    }
    private var live: [String:Live] = [:]
    private static let spacingMS: Int64 = 120_000
    private static let jitterMS: Int64 = 2_000 // the refresh timer's tolerance

    private let db: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                   withIntermediateDirectories: true,
                                                   attributes: [.posixPermissions: 0o700])
        }
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(url?.path ?? ":memory:", &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard rc == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.database(rc)
        }
        db = handle
        sqlite3_busy_timeout(db, 1000)
        let version = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first
        guard let version, (0...3).contains(version) else { throw Failure.unsupportedVersion }
        try execute("PRAGMA foreign_keys=ON")
        try transaction {
            if version == 0 {
                try execute("""
                    CREATE TABLE sessions (
                      id INTEGER PRIMARY KEY, device_key TEXT NOT NULL, kind TEXT NOT NULL,
                      start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL,
                      first_pct INTEGER NOT NULL, last_pct INTEGER NOT NULL,
                      samples INTEGER NOT NULL, end_reason TEXT,
                      CHECK(end_ms >= start_ms)
                    );
                    CREATE INDEX device_sessions ON sessions(device_key, id DESC);
                    CREATE UNIQUE INDEX one_open ON sessions(device_key) WHERE end_reason IS NULL;
                    """)
            }
            if version < 2 {
                try execute("""
                    CREATE TABLE devices (
                      id INTEGER PRIMARY KEY, device_key TEXT UNIQUE NOT NULL, model TEXT NOT NULL
                    );
                    CREATE TABLE samples (
                      device INTEGER NOT NULL REFERENCES devices(id), at_ms INTEGER NOT NULL,
                      gauge INTEGER NOT NULL, percent INTEGER NOT NULL, charging INTEGER NOT NULL,
                      PRIMARY KEY(device, at_ms)
                    ) WITHOUT ROWID;
                    CREATE TABLE conflicts (
                      device INTEGER NOT NULL REFERENCES devices(id), at_ms INTEGER NOT NULL,
                      gauge INTEGER NOT NULL, percent INTEGER NOT NULL, charging INTEGER NOT NULL,
                      PRIMARY KEY(device,at_ms,gauge,percent,charging)
                    ) WITHOUT ROWID;
                    CREATE TABLE events (
                      device INTEGER NOT NULL REFERENCES devices(id), at_ms INTEGER NOT NULL,
                      gauge INTEGER, charging INTEGER, connection TEXT NOT NULL, reason TEXT NOT NULL
                    );
                    CREATE INDEX event_time ON events(device,at_ms);
                    CREATE INDEX IF NOT EXISTS session_time ON sessions(device_key, start_ms DESC);
                    CREATE INDEX IF NOT EXISTS session_latest ON sessions(device_key, (end_reason IS NULL) DESC, end_ms DESC, id DESC);
                    """)
                if version == 1 {
                    // Fail the entire migration on an inconsistent device or duplicate reading.
                    try execute("""
                        INSERT INTO devices(device_key,model) SELECT DISTINCT device_key,model FROM readings;
                        INSERT INTO samples
                          SELECT d.id,at_ms,gauge,percent,charging FROM readings JOIN devices d USING(device_key)
                          WHERE success=1 ORDER BY d.id,at_ms;
                        INSERT INTO events
                          SELECT d.id,at_ms,gauge,charging,connection,reason FROM readings JOIN devices d USING(device_key)
                          WHERE success=0 ORDER BY readings.id;
                        """)
                    let counts = try query("""
                        SELECT (SELECT count(*) FROM readings) =
                               (SELECT count(*) FROM samples) + (SELECT count(*) FROM events)
                        """) { sqlite3_column_int($0, 0) }
                    guard counts == [1] else { throw Failure.invalidRecord }
                    try execute("DROP TABLE readings")
                }
            }
            if version < 3 {
                try execute("""
                    ALTER TABLE devices ADD COLUMN serial TEXT;
                    UPDATE devices SET device_key='legacy:' || device_key;
                    UPDATE sessions SET device_key='legacy:' || device_key;
                    PRAGMA user_version=3;
                    """)
            }
            // An unclean shutdown cannot extend an interval into the next run.
            try execute("UPDATE sessions SET end_reason='restart' WHERE end_reason IS NULL")
        }
        // Once only, reclaim a large old index set. Free pages remain reusable if space is tight.
        if version == 1, let pages = try? query("PRAGMA freelist_count", row: { sqlite3_column_int($0,0) }).first,
           pages >= 128 { try? execute("VACUUM") }
        try execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA wal_autocheckpoint=64; PRAGMA journal_size_limit=262144")
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        if rc != SQLITE_OK { throw Failure.database(rc) }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private enum Value { case text(String), number(Int64), null }
    private func query<T>(_ sql: String, _ values: [Value] = [],
                          row: (OpaquePointer) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { throw Failure.database(code) }
        defer { sqlite3_finalize(statement) }
        var result: [T] = []
        for (index, value) in values.enumerated() {
            let n = Int32(index + 1)
            let rc: Int32
            switch value {
            case .text(let text): rc = sqlite3_bind_text(statement, n, text, -1, Self.transient)
            case .number(let number): rc = sqlite3_bind_int64(statement, n, number)
            case .null: rc = sqlite3_bind_null(statement, n)
            }
            if rc != SQLITE_OK { throw Failure.database(rc) }
        }
        while true {
            let rc = sqlite3_step(statement)
            switch rc {
            case SQLITE_ROW: result.append(try row(statement))
            case SQLITE_DONE: return result
            default: throw Failure.database(rc)
            }
        }
    }

    private func write(_ sql: String, _ values: [Value]) throws {
        _ = try query(sql, values) { _ in () }
    }

    private func string(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }

    private func openKeys() throws -> [String] {
        try query("SELECT device_key FROM sessions WHERE end_reason IS NULL") { string($0, 0) ?? "" }
    }

    private func end(_ key: String, reason: String) throws {
        try write("UPDATE sessions SET end_reason=? WHERE device_key=? AND end_reason IS NULL",
                  [.text(reason), .text(key)])
    }

    private func gap(_ key: String, reason: String, at time: Int64) throws {
        let disconnected = Self.disconnects.contains(reason)
        try end(key, reason: reason)
        try write("""
            INSERT INTO events(device,at_ms,connection,reason)
            SELECT id,?,?,? FROM devices WHERE device_key=?
            """, [.number(time), .text(disconnected ? "disconnected" : "unknown"), .text(reason), .text(key)])
    }

    private func deviceID(_ key: String, _ model: String) throws -> Value {
        if let id = try query("SELECT id FROM devices WHERE device_key=? AND model=?", [.text(key),.text(model)],
                              row: { sqlite3_column_int64($0,0) }).first { return .number(id) }
        try write("INSERT INTO devices(device_key,model) VALUES(?,?)", [.text(key),.text(model)])
        return .number(sqlite3_last_insert_rowid(db))
    }

    // Only an unambiguous, live transmitter can supply a serial. Backups never do.
    private func identify(_ point: HistoryPoint) throws -> Value {
        let key = Value.text(point.key), old = Value.text(point.legacyKey)
        let current = try query("SELECT id,serial FROM devices WHERE device_key=? AND model=?",
                                [key,.text(point.model)]) { (sqlite3_column_int64($0,0),string($0,1)) }.first
        if let (id, stored) = current, let serial = stored {
            guard serial == point.serial else { throw Failure.invalidRecord }
            return .number(id)
        }
        let prior = try query("SELECT id FROM devices WHERE device_key=? AND model=?",
                              [old,.text(point.model)]) { sqlite3_column_int64($0,0) }.first
        if let prior {
            if current == nil {
                try write("UPDATE devices SET device_key=? WHERE id=?", [key,.number(prior)])
                try write("UPDATE sessions SET device_key=? WHERE device_key=?", [key,old])
            } else {
                // Both backup generations arrived before the hardware did. Join
                // their evidence atomically using the same overlap rules as import.
                let previous = try snapshot(point.legacyKey, model:point.model).keyed(point.key)
                let plan = try makePlan(HistoryBackup(format:"MicPulsar", version:3, devices:[previous], names:[:]), names:[:])
                try apply(plan)
                for table in ["samples","events","conflicts"] {
                    try write("DELETE FROM \(table) WHERE device=?", [.number(prior)])
                }
                try write("DELETE FROM sessions WHERE device_key=?", [old])
                try write("DELETE FROM devices WHERE id=?", [.number(prior)])
            }
        }
        let id = try deviceID(point.key, point.model)
        try write("UPDATE devices SET serial=? WHERE id=?", [.text(point.serial),id])
        return id
    }

    private func saveEvent(_ r: HistoryReading, device: Value) throws {
        try write("INSERT INTO events(device,at_ms,gauge,charging,connection,reason) VALUES(?,?,?,?,?,?)",
                  [device,.number(r.timeMS),r.gauge.map { .number(Int64($0)) } ?? .null,
                   r.charging.map { .number($0 ? 1 : 0) } ?? .null,.text(r.connection),r.reason.map(Value.text) ?? .null])
    }

    static let disconnects = ["absent", "unlinked", "disconnected", "receiverChanged"]

    func interrupt(_ reason: String, at date: Date) throws {
        try transaction {
            for key in try openKeys() {
                try saveEndpoint(key)
                try gap(key, reason: reason, at: Self.millis(date))
            }
        }
        live.removeAll()
    }

    private static func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    private func saveEndpoint(_ key: String) throws {
        guard let last = live[key], last.pending else { return }
        try append(last.point, at:last.observed)
    }

    // Make the latest observed endpoint durable before exporting or planning a merge.
    func flush() throws {
        let pending = live.filter { $0.value.pending }
        guard !pending.isEmpty else { return }
        try transaction {
            for key in pending.keys { try saveEndpoint(key) }
        }
        for (key, last) in pending {
            live[key] = Live(point:last.point, saved:last.observed, observed:last.observed)
        }
    }

    func record(_ points: [HistoryPoint], unidentified: Bool, state: String,
                at date: Date, interval: Int) throws {
        let time = Self.millis(date)
        let groups = Dictionary(grouping: points, by: \.key)
        let valid = state == "ok" ? groups.compactMapValues { $0.count == 1 ? $0.first : nil } : [:]
        var next = [String:Live]()
        var writes = [HistoryPoint]()
        var boundaries = [String:String]()
        let maxGap = Int64(interval * 1500 + 5000)
        for point in valid.values {
            let key = point.key
            if let last = live[key], point.percent != nil {
                // Test continuity against the preceding poll, not the saved sample.
                let elapsed = time - last.observed
                if elapsed == 0 { next[key] = last; continue }
                if elapsed < 0 { boundaries[key] = "clock" }
                else if elapsed > maxGap { boundaries[key] = "gap" }
                else if last.point.charging != point.charging { boundaries[key] = "changed" }
                else if last.point == point && time - last.saved < Self.spacingMS - Self.jitterMS {
                    next[key] = Live(point:point, saved:last.saved, observed:time)
                    continue
                }
            }
            writes.append(point)
            if point.percent != nil { next[key] = Live(point:point, saved:time, observed:time) }
        }
        let missing = live.keys.filter { valid[$0] == nil }
        if !writes.isEmpty || !missing.isEmpty {
            try transaction {
                for key in missing {
                    let uncertain = unidentified || groups[key] != nil
                    let reason = state == "ok" ? (uncertain ? "identity" : "disconnected") : state
                    try saveEndpoint(key)
                    try gap(key, reason:reason, at:time)
                }
                for point in writes {
                    let key = point.key
                    if let reason = boundaries[key] {
                        try saveEndpoint(key)
                        try end(key, reason:reason)
                    } else if point.percent == nil || (live[key].map { time - $0.saved > HistoryBackup.maxReadingGapMS } ?? false) {
                        // Also preserve the prior endpoint when switching to slow polling.
                        try saveEndpoint(key)
                    }
                    try append(point, at:time)
                }
            }
        }
        // A rolled-back transaction must leave the last good endpoint available.
        live = next
    }

    private func append(_ point: HistoryPoint, at time: Int64) throws {
        let key = point.key
        let device = try identify(point)
        guard let percent = point.percent else {
            let known = try query("SELECT 1 FROM events WHERE device=? AND at_ms=? AND gauge IS NOT NULL",
                                  [device,.number(time)]) { _ in true }
            if !known.isEmpty { return }
            try saveEvent(HistoryReading(timeMS:time, gauge:point.gauge, percent:nil, charging:point.charging,
                                         connection:"connected", reason:"gauge"), device:device)
            try end(key, reason: "gauge")
            return
        }
        try write("""
            INSERT INTO samples VALUES(?,?,?,?,?) ON CONFLICT(device,at_ms) DO NOTHING
            """, [device,.number(time),.number(Int64(point.gauge)),.number(Int64(percent)),.number(point.charging ? 1 : 0)])
        guard sqlite3_changes(db) == 1 else { return }
        let kind: HistorySession.Kind = point.charging ? .charging : .usage
        let prior = try sessions(key, limit: 1, latest: true).first
        if let prior, prior.reason == nil {
            guard prior.kind == kind, time > Self.millis(prior.end) else { throw Failure.invalidRecord }
            try write("UPDATE sessions SET end_ms=?,last_pct=?,samples=samples+1 WHERE id=?",
                      [.number(time), .number(Int64(percent)), .number(prior.id)])
            return
        } else if let prior, Self.disconnects.contains(prior.reason ?? ""),
                  time > Self.millis(prior.end), percent > prior.last {
            // These endpoints are evidence of a change only, never of its duration.
            try write("""
                INSERT INTO sessions(device_key,kind,start_ms,end_ms,first_pct,last_pct,samples,end_reason)
                VALUES(?,'rise',?,?,?,?,0,'reconnected')
                """, [.text(key), .number(Self.millis(prior.end)), .number(time),
                      .number(Int64(prior.last)), .number(Int64(percent))])
        }
        try write("""
            INSERT INTO sessions(device_key,kind,start_ms,end_ms,first_pct,last_pct,samples)
            VALUES(?,?,?,?,?,?,1)
            """, [.text(key), .text(kind.rawValue), .number(time), .number(time),
                  .number(Int64(percent)), .number(Int64(percent))])
    }

    func sessions(_ key: String, limit: Int, latest: Bool = false) throws -> [HistorySession] {
        let order = latest ? "(end_reason IS NULL) DESC, end_ms DESC, id DESC" : "id DESC"
        return try query("""
            SELECT id,kind,start_ms,end_ms,first_pct,last_pct,samples,end_reason FROM sessions
            WHERE device_key=? ORDER BY \(order) LIMIT ?
            """, [.text(key), .number(Int64(limit))]) { row in
            guard let kind = HistorySession.Kind(rawValue: string(row, 1) ?? "") else { throw Failure.invalidRecord }
            return HistorySession(id: sqlite3_column_int64(row, 0), kind: kind,
                                  start: Self.date(sqlite3_column_int64(row, 2)),
                                  end: Self.date(sqlite3_column_int64(row, 3)),
                                  first: Int(sqlite3_column_int(row, 4)), last: Int(sqlite3_column_int(row, 5)),
                                  samples: Int(sqlite3_column_int(row, 6)), reason: string(row, 7))
        }
    }

    func recent(for keys: [String], full: Bool = false) throws -> [HistorySummary] {
        // Two indexed seeks per device. No per-reading index for the last connected device.
        let summaries = try query("""
            SELECT device_key,model,(SELECT max(at_ms) FROM samples WHERE device=d.id),
                   (SELECT max(at_ms) FROM events WHERE device=d.id),
                   (SELECT reason FROM events WHERE device=d.id ORDER BY at_ms DESC,rowid DESC LIMIT 1)
            FROM devices d
            """) { row -> (String,String,Int64,String?) in
                let sample = sqlite3_column_type(row,2) == SQLITE_NULL ? -1 : sqlite3_column_int64(row,2)
                let event = sqlite3_column_type(row,3) == SQLITE_NULL ? -1 : sqlite3_column_int64(row,3)
                return (string(row,0) ?? "", string(row,1) ?? "", max(sample,event), event >= sample ? string(row,4) : nil)
            }
        let selected = keys.isEmpty ? summaries.max { $0.2 < $1.2 }.map { [$0] } ?? [] :
            keys.compactMap { key in summaries.first { $0.0 == key } }
        return try selected.map { key, model, time, reason in
            var rows = try sessions(key, limit: full ? -1 : 8, latest: true)
            if let last = live[key], last.pending, let row = rows.first, row.reason == nil {
                let point = last.point
                let endpoint = HistoryReading(timeMS:last.observed, gauge:point.gauge, percent:point.percent,
                                              charging:point.charging, connection:"connected", reason:nil)
                rows[0] = HistorySession(id:row.id, kind:row.kind, start:row.start, end:endpoint.date,
                                         first:row.first, last:row.last, samples:row.samples+1, reason:nil,
                                         liveEndpoint:endpoint)
                return HistorySummary(key:key, model:model, sessions:rows, lastAttempt:endpoint.date, lastReason:nil)
            }
            return HistorySummary(key:key, model:model, sessions:rows, lastAttempt:Self.date(time), lastReason:reason)
        }
    }
}

extension HistoryStore {
    func samples(_ key: String, for record: HistorySession) throws -> [HistoryReading] {
        guard record.kind != .rise else { return [] }
        var samples = try query("""
            SELECT at_ms,gauge,percent,charging,'connected',NULL FROM samples
            WHERE device=(SELECT id FROM devices WHERE device_key=?) AND at_ms BETWEEN ? AND ?
            AND charging=? ORDER BY at_ms
            """, [.text(key), .number(Self.millis(record.start)), .number(Self.millis(record.end)),
                  .number(record.kind == .charging ? 1 : 0)], row: reading)
        if let endpoint = record.liveEndpoint, samples.last?.timeMS != endpoint.timeMS {
            samples.append(endpoint)
        }
        guard samples.count == record.samples else { throw Failure.invalidRecord }
        return samples
    }

    private func reading(_ row: OpaquePointer) -> HistoryReading {
        func optional(_ i: Int32) -> Int? {
            sqlite3_column_type(row, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int(row, i))
        }
        return HistoryReading(timeMS: sqlite3_column_int64(row, 0), gauge: optional(1), percent: optional(2),
                              charging: optional(3).map { $0 == 1 }, connection: string(row, 4) ?? "", reason: string(row, 5))
    }

    private func gaps(_ key: String) throws -> [HistoryReading] {
        try query("""
            SELECT at_ms,gauge,NULL,charging,connection,reason FROM events
            WHERE device=(SELECT id FROM devices WHERE device_key=?) ORDER BY at_ms,rowid
            """, [.text(key)], row: reading)
    }

    private func conflicts(_ key: String) throws -> [HistoryReading] {
        try query("""
            SELECT at_ms,gauge,percent,charging,'connected',NULL FROM conflicts
            WHERE device=(SELECT id FROM devices WHERE device_key=?) ORDER BY at_ms,gauge,charging
            """, [.text(key)], row: reading)
    }

    private func snapshot(_ key: String, model: String) throws -> HistoryBackup.Device {
        let records = try sessions(key, limit: -1).map { row in
            HistoryBackup.Record(kind:row.kind.rawValue, startMS:Self.millis(row.start), endMS:Self.millis(row.end),
                                 first:row.first, last:row.last, reason:row.reason, readings:try samples(key,for:row))
        }
        let archived = try conflicts(key)
        return HistoryBackup.Device(key:key, model:model, records:records, gaps:try gaps(key),
                                    conflicts:archived.isEmpty ? nil : archived)
    }

    func backup(names: [String:String]) throws -> HistoryBackup {
        try flush()
        let devices = try query("SELECT device_key,model,serial FROM devices ORDER BY device_key") {
            (string($0,0) ?? "", string($0,1) ?? "", string($0,2))
        }
        let data = try devices.map { key, model, serial in
            if let serial, key != DeviceIdentity.digest(serial) { throw Failure.invalidRecord }
            return try snapshot(key,model:model)
        }
        return HistoryBackup(format:"MicPulsar", version:3, devices:data, names:names)
    }

    private func dataVersion() throws -> Int32 {
        try query("PRAGMA data_version") { sqlite3_column_int($0,0) }.first ?? 0
    }

    func preview(_ backup: HistoryBackup, names: [String:String]) throws -> HistoryBackup.Plan {
        try flush()
        return try makePlan(backup, names:names)
    }

    private func makePlan(_ backup: HistoryBackup, names: [String:String]) throws -> HistoryBackup.Plan {
        let version = try dataVersion()
        var added = 0, merged = 0, skipped = 0
        var replaced: [String:[Int64]] = [:]
        let aliases = try query("SELECT device_key,serial FROM devices WHERE serial IS NOT NULL") {
            (DeviceIdentity.legacyTransmitterKey(string($0,1) ?? ""), string($0,0) ?? "")
        }
        let lookup = Dictionary(uniqueKeysWithValues: aliases)
        func resolved(_ input: String) -> String {
            let tagged = backup.version < 3 ? "legacy:" + input : input
            return lookup[tagged] ?? tagged
        }
        // A third computer can know that two previously offline keys refer
        // to the same transmitter. Coalesce them without mutating the user's DB.
        let groups = Dictionary(grouping:backup.devices) { resolved($0.key) }
        let devices = try groups.keys.sorted().map { key in
            guard let sources = groups[key], var device = sources.first else { throw HistoryBackup.Problem.invalid }
            if sources.count > 1 {
                let scratch = try HistoryStore(url:nil)
                for source in sources.sorted(by: { $0.key < $1.key }) {
                    let part = HistoryBackup(format:"MicPulsar", version:3, devices:[source.keyed(key)], names:[:])
                    try scratch.restore(scratch.preview(part,names:[:]))
                }
                device = try scratch.snapshot(key,model:device.model)
            }
            let existing = try sessions(key, limit: -1)
            var knownGaps = Set(try gaps(key))
            var archived = Set(try conflicts(key))
            let imported = (device.conflicts ?? []).filter { archived.insert($0).inserted }
            let changes = try HistoryMerge(existing:existing, incoming:device.records, archived:archived) {
                try samples(key, for:$0)
            }
            added += changes.added
            merged += changes.merged
            skipped += changes.skipped
            replaced[key] = changes.replaced
            return HistoryBackup.Device(key:key, model:device.model, records:changes.records,
                                        gaps:device.gaps.filter { knownGaps.insert($0).inserted },
                                        conflicts:imported + changes.conflicts)
        }
        var missing: [String:String] = [:]
        for (original, name) in backup.names {
            let key = resolved(original)
            if names[key] == nil && (missing[key] == nil || original == key) { missing[key] = name }
        }
        return HistoryBackup.Plan(devices:devices, added:added, merged:merged, skipped:skipped,
                                  replaced:replaced, revision:sqlite3_total_changes64(db), dataVersion:version,
                                  names:missing, keptNames:backup.names.count - missing.count)
    }

    func restore(_ plan: HistoryBackup.Plan) throws {
        guard !live.values.contains(where: \.pending) else { throw HistoryBackup.Problem.changed }
        try transaction { try apply(plan) }
    }

    private func apply(_ plan: HistoryBackup.Plan) throws {
        // Reject stale previews before changing any summaries, including changes
        // made by another SQLite connection or by an automatic refresh.
        guard plan.revision == sqlite3_total_changes64(db), plan.dataVersion == (try dataVersion())
        else { throw HistoryBackup.Problem.changed }
        for device in plan.devices {
            let key = Value.text(device.key)
            let id = try deviceID(device.key, device.model)
            for old in plan.replaced[device.key] ?? [] {
                try write("DELETE FROM sessions WHERE device_key=? AND id=?", [key,.number(old)])
                guard sqlite3_changes(db) == 1 else { throw HistoryBackup.Problem.changed }
            }
            func values(_ r: HistoryReading) throws -> [Value] {
                guard let gauge = r.gauge, let percent = r.percent else { throw Failure.invalidRecord }
                return [id,.number(r.timeMS),.number(Int64(gauge)),.number(Int64(percent)),.number(r.charging == true ? 1 : 0)]
            }
            for row in device.records {
                try write("""
                    INSERT INTO sessions(device_key,kind,start_ms,end_ms,first_pct,last_pct,samples,end_reason)
                    VALUES(?,?,?,?,?,?,?,?)
                    """, [key, .text(row.kind), .number(row.startMS), .number(row.endMS),
                          .number(Int64(row.first)), .number(Int64(row.last)), .number(Int64(row.readings.count)),
                          row.reason.map(Value.text) ?? .null])
                for r in row.readings {
                    try write("INSERT INTO samples VALUES(?,?,?,?,?) ON CONFLICT(device,at_ms) DO NOTHING", values(r))
                }
            }
            for gap in device.gaps { try saveEvent(gap, device:id) }
            for r in device.conflicts ?? [] {
                try write("INSERT INTO conflicts VALUES(?,?,?,?,?)", values(r))
            }
        }
    }
}
