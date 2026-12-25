import Foundation
import SQLite3

// Always exercise the real SQLite schema in an isolated temporary directory.
@MainActor func testHistory() throws {
    testHistoryDays()
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("MicPulsar-Test-" + UUID().uuidString)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appendingPathComponent("history.db")
    let base = Date(timeIntervalSince1970: 1_735_689_540) // one minute before midnight UTC
    func time(_ seconds: Int) -> Date { base.addingTimeInterval(Double(seconds)) }
    func mic(_ code: String, slot: Int = 1, gauge: Int = 3, charging: Bool = false) -> TX {
        TX(id: slot, model: "DJI Mic Mini 2", gauge: gauge, charging: charging,
           identity: DeviceIdentity(["serial": code], family: .mini2))
    }
    let a = mic("SAMPLE0000000A"), b = mic("SAMPLE0000000B", slot: 2)
    let key = a.identity!.key, other = b.identity!.key
    func charge(_ gauge: Int) -> TX { mic("SAMPLE0000000A", gauge: gauge, charging: true) }
    func rows(_ store: HistoryStore, _ key: String) throws -> [HistorySession] {
        try store.sessions(key, limit: 100)
    }
    func check(_ ok: Bool, line: UInt = #line) {
        precondition(ok, "History check failed at line \(line)")
    }
    for (duration, en, zh) in [
        (31.019, "31s", "31 秒"), (59.7, "1m", "1 分钟"),
        (179.388, "2m 59s", "2 分 59 秒"), (930.0, "15m 30s", "15 分 30 秒"),
        (3599.6, "1h", "1 小时"), (5025.0, "1h 23m", "1 小时 23 分")
    ] {
        check(Labels(zh: false).elapsed(duration) == en)
        check(Labels(zh: true).elapsed(duration) == zh)
    }
    func scalar(_ url: URL, _ sql: String) -> Int {
        var db: OpaquePointer?
        precondition(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        precondition(sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        precondition(sqlite3_step(stmt) == SQLITE_ROW)
        return Int(sqlite3_column_int64(stmt, 0))
    }

    do {
        let store = try HistoryStore(url: file)
        func read(_ t: Int, _ units: [TX], _ state: String = "ok") throws {
            let points = units.compactMap(HistoryPoint.init)
            try store.record(points, unidentified: points.count < units.count,
                             state: state, at: time(t), interval: 120)
        }
        try read(0, [charge(6), b])
        try read(0, [charge(6), b])
        try read(120, [mic("SAMPLE0000000B"), mic("SAMPLE0000000A", slot: 2, gauge: 4, charging: true)])
        let overnight = try rows(store, key)
        check(overnight.count == 1 && overnight[0].samples == 2 && overnight[0].duration == 120)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        check(overnight[0].seconds(on: base, calendar: utc) == 60)
        check(overnight[0].seconds(on: time(120), calendar: utc) == 60)
        try check(rows(store, other).first?.duration == 120)
        check(scalar(file, "SELECT COUNT(*) FROM samples") == 4)
        check(scalar(file, "SELECT COUNT(*) FROM samples WHERE gauge=6 AND percent=20 AND charging=1") == 1)
        try read(240, [a, b])
        try read(360, [a])
        try read(480, [], "unlinked")
        try read(600, [], "unlinked")
        try read(3600, [mic("SAMPLE0000000A", gauge: 1)])
        let history = try rows(store, key)
        check(history.map(\.kind) == [.usage,.rise,.usage,.charging])
        check(history[1].first == 70 && history[1].last == 100 && history[1].duration == nil)
        check(history[1].seconds(on: time(3600), calendar: utc) == 0)
        check(history[2].duration == 120 && history[2].reason == "unlinked")
        try check(rows(store, other).count == 1 && rows(store, other).first?.reason == "disconnected")
        check(scalar(file, "SELECT COUNT(*) FROM events WHERE connection='disconnected'") == 2)
        try read(3720, [], "timeout")
        try read(3840, [a])
        try read(3960, [mic("SAMPLE0000000A", gauge: 0)])
        try read(4080, [a])
        try read(4200, [a, a]) // ambiguous keys, never attribute the reading
        try read(4320, [a])
        try read(5000, [a])
        try read(4980, [a])
        let gaps = try rows(store, key)
        check(Array(gaps.prefix(6)).map(\.reason) == [nil,"clock","gap","identity","gauge","timeout"])
        check(gaps.prefix(6).allSatisfy { $0.duration == 0 })
        check(scalar(file, "SELECT COUNT(*) FROM events WHERE gauge=0") == 1)
        check(scalar(file, "SELECT COUNT(*) FROM events WHERE reason='timeout' AND connection='unknown'") == 1)
        check(HistoryPoint(TX(id: 1, model: a.model, gauge: 1, charging: false)) == nil)
        // Leave an open session to exercise crash recovery on the next launch.
    }
    do {
        let store = try HistoryStore(url: file)
        try check(rows(store, key).first?.reason == "restart")
        try check(store.recent(for: [other]).first?.key == other)
        try check(store.recent(for: []).first?.sessions.count == 8)
        check(scalar(file, "PRAGMA user_version") == 3)
        check(scalar(file, "SELECT count(*) FROM devices WHERE serial IN ('SAMPLE0000000A','SAMPLE0000000B')") == 2)
        check(scalar(file, "SELECT count(*) FROM pragma_table_info('samples') WHERE name='serial'") == 0)
        // Several uses spread over three days, with the same transmitter.
        for t in [10_000, 14_000, 100_000, 185_000] {
            try store.record([HistoryPoint(a)!], unidentified: false, state: "ok", at: time(t), interval: 60)
            try store.record([HistoryPoint(a)!], unidentified: false, state: "ok", at: time(t+60), interval: 60)
            try store.interrupt("absent", at: time(t+70))
        }
        let recent = try rows(store, key).prefix(4)
        check(recent.count == 4 && recent.allSatisfy { $0.kind == .usage && $0.duration == 60 })
    }

    let liveFile = dir.appendingPathComponent("controller.db")
    let controller = BatteryHistory(url: liveFile)
    controller.start()
    func collect(_ t: Int) {
        controller.capture([a], state: "ok", at: time(t), interval: 60, generation: controller.generation)
    }
    collect(0); collect(60)
    let stale = controller.generation
    controller.sleep()
    collect(120)
    controller.wake()
    controller.capture([a], state: "ok", at: time(180), interval: 60, generation: stale)
    collect(240)
    controller.sleep()
    collect(300)
    controller.wake()
    collect(360)
    controller.finish()
    check(scalar(liveFile, "SELECT COUNT(*) FROM samples") == 4)
    let reopened = try HistoryStore(url: liveFile)
    let kept = try rows(reopened, key)
    check(kept.map(\.reason) == ["quit","sleep","sleep"])
    check(kept.map(\.duration) == [0,0,60])
    let futureFile = dir.appendingPathComponent("future.db")
    var future: OpaquePointer?
    precondition(sqlite3_open(futureFile.path, &future) == SQLITE_OK)
    precondition(sqlite3_exec(future, "PRAGMA user_version=999", nil, nil, nil) == SQLITE_OK)
    sqlite3_close(future)
    do {
        _ = try HistoryStore(url: futureFile)
        preconditionFailure("Opened unsupported database")
    } catch HistoryStore.Failure.unsupportedVersion {}
    check(scalar(futureFile, "PRAGMA user_version") == 999)
    try testAnalysisAndBackup()
    try testHistoryMerges(dir, a)
    try testHistoryCadence(dir, a, b)
    try testHistoryMigration(dir, key)
    print("PASS: SQLite raw levels, privacy, duplicate and ambiguous reads, swaps, midnight, reconnect, gaps, sleep, restart, clock changes and schema guard")
}

@MainActor private func testAnalysisAndBackup() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = try HistoryStore(url: dir.appendingPathComponent("input.db"))
    let dst = try HistoryStore(url: dir.appendingPathComponent("output.db"))
    let path = dir.appendingPathComponent("transfer.json")
    let fake = "SAMPLE0000000A"
    let identity = DeviceIdentity(["serial": fake], family: .mini2)!
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSince1970: 1_735_689_600 + 86400)
    let day = 86400.0
    func point(_ t: Date, _ gauge: Int, _ charging: Bool) throws {
        let unit = TX(id: 1, model: "DJI Mic Mini 2", gauge: gauge, charging: charging, identity: identity)
        try src.record([HistoryPoint(unit)!], unidentified: false, state: "ok", at: t, interval: 300)
    }
    for i in 1...360 {
        let start = now.addingTimeInterval(-Double(i)*day - 600)
        try point(start, 1, false)
        try point(start.addingTimeInterval(300), 6, false)
        try point(start.addingTimeInterval(450), 6, true)
        try point(start.addingTimeInterval(750), 1, true)
        try src.interrupt("unlinked", at: start.addingTimeInterval(800))
    }
    let all = try src.recent(for: [identity.key], full: true)[0].sessions
    precondition(all.count == 720)
    let report = HistoryAnalysis(all,range:.all,now:now,calendar:utc)
    precondition(report.grain == .month && report.bins.count == 13)
    precondition(report.total(.usage).count == 360 && report.total(.charging).duration == 360*300)
    precondition(report.bins.reduce(0) { $0 + $1.charging.duration } == report.total(.charging).duration)
    let week = HistoryAnalysis(all,range:.week,now:now,calendar:utc)
    precondition(week.bins.count == 7 && week.bins.last?.known == false)
    precondition(week.bins[0].charging.duration == 300 && week.total(.charging).count == 6)
    precondition(week.total(.charging).duration == 1650)
    precondition(week.reference(.charging).median == 300 && week.reference(.charging).count == 5)
    let zoom = HistoryAnalysis(all,range:.all,zoom:report.bins.last!.span,now:now,calendar:utc)
    precondition(zoom.grain == .day && zoom.total(.charging).duration == 150)
    precondition(zoom.reference(.charging).median == nil)
    precondition(HistoryAnalysis.median([5,20,6,7]) == 6.5)
    for (age,expected) in [(29,HistoryAnalysis.Grain.day),(40,.week),(365,.month),(900,.quarter),(2400,.year)] {
        let date = now.addingTimeInterval(-Double(age)*day)
        let row = HistorySession(id:1,kind:.usage,start:date,end:date,first:100,last:100,samples:1,reason:nil)
        let result = HistoryAnalysis([row],range:.all,now:now,calendar:utc)
        precondition(result.grain == expected && result.bins.first?.known == true && result.total(.usage).count == 0)
    }
    let key = identity.key
    let backup = try src.backup(names: [key:"Interview mic"])
    try backup.save(path)
    let data = try Data(contentsOf:path)
    precondition(data.range(of: Data(fake.utf8)) == nil)
    let imported = try HistoryBackup.load(path)
    let plan = try dst.preview(imported, names:[:])
    precondition(plan.added == 720 && plan.skipped == 0 && plan.names[key] == "Interview mic")
    let untouched = try dst.sessions(key,limit:-1)
    precondition(untouched.isEmpty)
    try dst.restore(plan)
    let duplicate = try dst.preview(imported,names:[key:"Local"])
    precondition(!duplicate.hasChanges && duplicate.added == 0 && duplicate.skipped == 720 && duplicate.keptNames == 1)
    let restored = try dst.recent(for: [key], full:true)[0].sessions
    let samples = try dst.samples(key,for:restored[0])
    precondition(restored.count == 720 && samples.map(\.gauge) == [6,1])
    precondition(![samples[0]].hasLevelChange && ![samples[0],samples[0]].hasLevelChange)
    precondition(samples.hasLevelChange && [samples[0],samples[1],samples[0]].hasLevelChange)
    let restoredReport = HistoryAnalysis(restored,range:.all,now:now,calendar:utc)
    precondition(restoredReport.total(.charging).duration == report.total(.charging).duration)
    let partial = try HistoryStore(url: dir.appendingPathComponent("partial.db"))
    // A second computer independently identifies this mic after a firmware
    // change and a slot swap. Its other mic has the same model.
    let secondIdentity = DeviceIdentity(["serial":fake, "firmware":"02.04.00.01"],family:.mini2)!
    let other = DeviceIdentity(["serial":"SAMPLE0000000B"],family:.mini2)!
    precondition(secondIdentity.key == key && other.key != key)
    try partial.record([HistoryPoint(TX(id:2,model:"DJI Mic Mini 2",gauge:1,charging:false,identity:secondIdentity))!,
                        HistoryPoint(TX(id:1,model:"DJI Mic Mini 2",gauge:3,charging:false,identity:other))!],
                       unidentified:false,state:"ok",at:all.last!.start,interval:300)
    try partial.interrupt("quit",at:all.last!.end)
    let localNames = [secondIdentity.key:"Local name"]
    let merge = try partial.preview(imported,names:localNames)
    precondition(merge.skipped == 0 && merge.merged == 1 && merge.added == 719 && merge.names.isEmpty && merge.keptNames == 1)
    try partial.restore(merge)
    let combined = try partial.sessions(secondIdentity.key,limit:-1)
    let separate = try partial.sessions(other.key,limit:-1)
    precondition(combined.count == 720 && combined.allSatisfy { $0.samples == 2 })
    precondition(separate.count == 1 && separate.first?.first == 70)
    let again = try partial.preview(imported,names:localNames)
    precondition(!again.hasChanges && again.skipped == 720)
    print("PASS: cross-database identity, separate same-model mic, local nickname and overlapping record retained, flat and returning levels")
    var object = try JSONSerialization.jsonObject(with:data) as! [String:Any]
    object["version"] = 999
    try JSONSerialization.data(withJSONObject:object).write(to:path)
    do { _ = try HistoryBackup.load(path); preconditionFailure("Accepted newer format") }
    catch HistoryBackup.Problem.version {}
    try Data("{}".utf8).write(to:path)
    do { _ = try HistoryBackup.load(path); preconditionFailure("Accepted invalid backup") }
    catch is DecodingError {}
    print("PASS: 720 sessions, half-open day boundaries, five chart scales, drill-down, medians, JSON preview, restore, overlaps, de-duplication and unsupported files")
}

@MainActor private func testHistoryMerges(_ dir: URL, _ unit: TX) throws {
    let key = unit.identity!.key
    func db() throws -> HistoryStore { try HistoryStore(url:dir.appendingPathComponent(UUID().uuidString)) }
    let base = Date(timeIntervalSince1970:1_735_689_600.123)
    func record(_ store: HistoryStore, _ times: [Int], gauge: Int = 3, charging: Bool = false, live: Bool = false) throws {
        let mic = TX(id:1, model:unit.model, gauge:gauge, charging:charging, identity:unit.identity)
        for t in times {
            try store.record([HistoryPoint(mic)!], unidentified:false, state:"ok",
                             at:base.addingTimeInterval(Double(t)), interval:120)
            try store.flush() // Dense fixtures represent backups from earlier versions.
        }
        if !live { try store.interrupt("quit", at:base.addingTimeInterval(Double(times.last!+1))) }
    }
    let source = try db(), local = try db()
    try record(source,[0,60,120,180,240])
    try record(local,[60,90,120])
    try record(local,[180,210,240,300])
    let backup = try source.backup(names:[:])
    let plan = try local.preview(backup, names:[:])
    precondition(plan.merged == 1 && plan.added == 0 && plan.conflicts == 0)
    try local.restore(plan)
    let joined = try local.sessions(key,limit:-1)
    precondition(joined.count == 1 && joined[0].duration == 300)
    let result = try local.samples(key,for:joined[0])
    precondition(result.map { $0.timeMS - 1_735_689_600_123 } == [0,60000,90000,120000,180000,210000,240000,300000])
    let repeatPlan = try local.preview(backup,names:[:])
    precondition(!repeatPlan.hasChanges)
    let active = try db()
    try record(active,[180,240],live:true)
    let stale = try active.preview(backup,names:[:])
    try record(active,[300],live:true)
    do { try active.restore(stale); preconditionFailure("Applied stale merge") }
    catch HistoryBackup.Problem.changed {}
    try active.restore(active.preview(backup,names:[:]))
    try record(active,[360],live:true)
    let continued = try active.sessions(key,limit:-1)
    precondition(continued.count == 1 && continued[0].reason == nil && continued[0].duration == 360)
    let disputed = try db()
    try record(disputed,[60,120],charging:true)
    try record(disputed,[240],gauge:4)
    let mix = try disputed.preview(backup,names:[:])
    precondition(mix.conflicts == 3)
    try disputed.restore(mix)
    let output = try disputed.backup(names:[:])
    precondition(output.version == 3 && output.devices[0].conflicts?.count == 3)
    let known = output.devices[0].records.flatMap(\.readings)
    precondition(known.count == 5 && known.first { $0.timeMS == 1_735_689_840_123 }?.gauge == 4)
    let totals = try disputed.sessions(key,limit:-1)
    precondition(totals.filter { $0.kind == .usage }.compactMap(\.duration).reduce(0,+) == 60)
    precondition(totals.filter { $0.kind == .charging }.compactMap(\.duration).reduce(0,+) == 60)
    let duplicate = try disputed.preview(backup,names:[:])
    precondition(!duplicate.hasChanges)
    let file = dir.appendingPathComponent("mixed.json")
    try output.save(file)
    let restored = try db()
    try restored.restore(restored.preview(HistoryBackup.load(file),names:[:]))
    let roundTrip = try restored.backup(names:[:])
    precondition(roundTrip.devices[0].conflicts == output.devices[0].conflicts)
    let prefix = try db()
    try record(prefix,[0,60],live:true)
    do { _ = try prefix.preview(backup,names:[:]); preconditionFailure("Extended a live interval past its last reading") }
    catch HistoryBackup.Problem.active {}
    let oldKey = String(unit.identity!.legacyKey.dropFirst(7))
    precondition(key == "4299f7dd8b80ed515e17aa525eafd713a4016f48705fa482dfa568912dcb6b3a")
    precondition(backup.version == 3 && backup.devices[0].key == key && oldKey != key)
    let original = HistoryBackup(format:"MicPulsar",version:1,devices:[backup.devices[0].keyed(oldKey)],
                                 names:[oldKey:"Legacy mic"],identityScheme:HistoryBackup.legacyScheme)
    var oldJSON = try JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as! [String:Any]
    oldJSON.removeValue(forKey:"identityScheme")
    try JSONSerialization.data(withJSONObject:oldJSON).write(to:file)
    let legacy = try HistoryBackup.load(file)
    precondition(legacy.devices.first?.key == oldKey)
    let v2 = HistoryBackup(format:"MicPulsar", version:2, devices:legacy.devices, names:legacy.names,
                           identityScheme:HistoryBackup.legacyScheme)
    try v2.save(file)
    let previous = try HistoryBackup.load(file)
    let beforeReconnect = try db()
    let deferred = try beforeReconnect.preview(legacy,names:[:])
    try beforeReconnect.restore(deferred)
    let pending = try beforeReconnect.backup(names:deferred.names)
    precondition(pending.devices[0].key == unit.identity!.legacyKey)
    try pending.save(file)
    try record(beforeReconnect,[420])
    let identified = try beforeReconnect.backup(names:[:])
    precondition(identified.devices.count == 1 && identified.devices[0].key == key)
    precondition(identified.devices[0].records.flatMap(\.readings).count == 6)
    let again = try beforeReconnect.preview(previous,names:[key:"Local"])
    precondition(!again.hasChanges && again.keptNames == 1)
    let knownDevice = try db()
    try record(knownDevice,[420])
    let direct = try knownDevice.preview(legacy,names:[:])
    precondition(direct.names[key] == "Legacy mic")
    try knownDevice.restore(direct)
    let knownArchive = try knownDevice.backup(names:direct.names)
    try knownArchive.save(file)
    let portable = try String(contentsOf:file,encoding:.utf8)
    precondition(!portable.contains(oldKey) && !portable.contains(unit.identity!.serial))
    precondition(knownArchive.devices.count == 1 && knownArchive.devices[0].key == key)
    let mixed = try db()
    try mixed.restore(mixed.preview(previous,names:[:]))
    try mixed.restore(mixed.preview(backup,names:[:]))
    let offline = try mixed.backup(names:[:])
    try offline.save(file)
    let matched = try knownDevice.preview(HistoryBackup.load(file), names:[:])
    precondition(!matched.hasChanges && matched.devices.count == 1)
    try record(mixed,[420])
    let linked = try mixed.backup(names:[:])
    precondition(linked.devices.count == 1 && linked.devices[0].records.flatMap(\.readings).count == 6)
    print("PASS: serial-only SHA-256 vector, v1/v2 before and after reconnect, offline reconciliation, no raw serial in v3 backup")
    oldJSON["identityScheme"] = "unknown"
    try JSONSerialization.data(withJSONObject:oldJSON).write(to:file)
    do { _ = try HistoryBackup.load(file); preconditionFailure("Accepted unknown identifier scheme") }
    catch HistoryBackup.Problem.version {}
    print("PASS: partial and nested overlaps, millisecond union, stale and live merges, conflict archive, legacy IDs")
}

private func testHistoryMigration(_ dir: URL, _ key: String) throws {
    let path = dir.appendingPathComponent("legacy.sqlite")
    var handle: OpaquePointer?
    precondition(sqlite3_open(path.path,&handle) == SQLITE_OK)
    let sql = """
        CREATE TABLE readings(id INTEGER PRIMARY KEY,device_key TEXT,model TEXT,at_ms INTEGER,gauge INTEGER,
            percent INTEGER,charging INTEGER,connection TEXT,success INTEGER,reason TEXT);
        CREATE TABLE sessions(id INTEGER PRIMARY KEY,device_key TEXT,kind TEXT,start_ms INTEGER,end_ms INTEGER,
            first_pct INTEGER,last_pct INTEGER,samples INTEGER,end_reason TEXT);
        INSERT INTO readings VALUES(1,'\(key)','DJI Mic Mini 2',123,2,85,0,'connected',1,NULL),
            (2,'\(key)','DJI Mic Mini 2',30124,2,85,0,'connected',1,NULL),
            (3,'\(key)','DJI Mic Mini 2',60125,NULL,NULL,NULL,'unknown',0,'timeout');
        INSERT INTO sessions VALUES(1,'\(key)','usage',123,30124,85,85,2,'timeout');
        PRAGMA user_version=1;
        """
    precondition(sqlite3_exec(handle,sql,nil,nil,nil) == SQLITE_OK)
    sqlite3_close(handle)
    for _ in 0..<2 {
        let store = try HistoryStore(url:path)
        let device = try store.backup(names:[:]).devices[0]
        precondition(device.records.count == 1 && device.records[0].readings.map(\.timeMS) == [123,30124])
        precondition(device.gaps.count == 1 && device.gaps[0].reason == "timeout")
    }
    print("PASS: atomic migration from SQLite v1 and reopen")
}

@MainActor private func testHistoryCadence(_ dir: URL, _ a: TX, _ b: TX) throws {
    let key = a.identity!.key, other = b.identity!.key
    let base = Date(timeIntervalSince1970:1_735_689_540.123)
    func time(_ seconds: Int) -> Date { base.addingTimeInterval(Double(seconds)) }
    func reading(_ unit: TX, _ gauge: Int = 3, charging: Bool = false) -> HistoryPoint {
        HistoryPoint(TX(id:unit.id, model:unit.model, gauge:gauge, charging:charging, identity:unit.identity))!
    }
    let use = reading(a), charge = reading(a, charging:true), second = reading(b)
    // Mini 2 field test. Preserve the measured endpoints, simulate the intermediate polls.
    do {
        let store = try HistoryStore(url:nil)
        let plugged = reading(a, 4, charging:true)
        func sample(_ ms: Int, _ point: HistoryPoint?) throws {
            try store.record(point.map { [$0] } ?? [], unidentified:false,
                             state:point == nil ? "unlinked" : "ok",
                             at:base.addingTimeInterval(Double(ms)/1000),interval:30)
        }
        try sample(-32339, use)
        for t in [0,30000,60000,90000,119235,150000,179388] { try sample(t, plugged) }
        try sample(208407, use)
        try sample(239426, use)
        try sample(269426, nil)
        let rows = try store.sessions(key,limit:-1)
        precondition(rows.map(\.kind) == [.usage,.charging,.usage])
        precondition(rows.map(\.first) == [70,55,70] && rows.map(\.last) == [70,55,70])
        precondition(rows.map { Int(($0.duration! * 1000).rounded()) } == [31019,179388,0])
        precondition(Labels(zh:false).elapsed(rows[1].duration!) == "2m 59s")
    }
    let compact = try HistoryStore(url:nil), dense = try HistoryStore(url:nil)
    func compare() throws {
        for k in [key,other] {
            let current = try compact.recent(for:[k],full:true).first?.sessions ?? []
            let all = try dense.sessions(k,limit:-1,latest:true)
            precondition(current.count == all.count)
            for (row, reference) in zip(current,all) {
                precondition(row.start == reference.start && row.end == reference.end &&
                             row.kind == reference.kind && row.duration == reference.duration &&
                             row.first == reference.first && row.last == reference.last && row.reason == reference.reason)
            }
            if let row = current.first, row.kind != .rise {
                let detail = try compact.samples(k,for:row)
                precondition(detail.last?.date == row.end && detail.count == row.samples)
            }
        }
    }
    func poll(_ t: Int, _ points: [HistoryPoint], state: String = "ok", interval: Int = 30) throws {
        for db in [compact,dense] {
            try db.record(points,unidentified:false,state:state,at:time(t),interval:interval)
        }
        try dense.flush()
        try compare()
    }
    try poll(0,[use,second])
    try poll(30,[second,use])
    let snapshot = try compact.recent(for:[key])[0].sessions[0]
    try poll(60,[use,second])
    try poll(90,[use,second])
    let early = try compact.sessions(key,limit:1)[0]
    let staleDetail = try compact.samples(key,for:snapshot)
    precondition(early.samples == 1 && staleDetail.last?.date == time(30))
    try poll(120,[use,second])
    let stored = try compact.sessions(key,limit:1)[0]
    precondition(stored.samples == 2 && stored.duration == 120)
    try poll(150,[use,second])
    try poll(180,[charge,second])
    try poll(210,[charge,second])
    try poll(240,[second])
    let completed = try compact.sessions(key,limit:-1)
    precondition(completed.map(\.duration) == [30,150] && completed.map(\.reason) == ["disconnected","changed"])
    let continuous = try compact.sessions(other,limit:-1)
    precondition(continuous.count == 1 && continuous[0].samples == 3 && continuous[0].duration == 240)
    try poll(270,[reading(a,1),second])
    try poll(300,[reading(a,1),second])
    try poll(330,[reading(a,2),second])
    let changed = try compact.sessions(key,limit:2)
    precondition(changed[0].last == 85 && changed[0].samples == 2 && changed[1].kind == .rise)
    try poll(360,[reading(a,2),second])
    try poll(390,[],state:"timeout")
    try poll(420,[use])
    try poll(450,[use])
    try poll(510,[use]) // one missed 30 s poll inside the two-minute window
    try poll(540,[use])
    try poll(570,[reading(a,0)])
    let gaps = try compact.sessions(key,limit:3)
    precondition(gaps.map(\.reason) == ["gauge","gap","timeout"] && gaps.map(\.duration) == [30,30,90])
    try poll(600,[charge])
    try poll(630,[charge])
    try poll(660,[use])
    try poll(690,[use])
    try poll(720,[use,use])
    try poll(750,[charge])
    try poll(780,[charge])
    for db in [compact,dense] { try db.interrupt("sleep",at:time(801)) }
    try compare()
    try poll(900,[use])
    try poll(930,[use])
    let file = dir.appendingPathComponent("live.json")
    try compact.backup(names:[:]).save(file)
    let backup = try HistoryBackup.load(file)
    let live = backup.devices.first { $0.key == key }!.records[0]
    precondition(live.readings.last?.date == time(930) && live.endMS-live.startMS == 30000)
    let plan = try compact.preview(backup,names:[:])
    try poll(960,[use])
    do { try compact.restore(plan); preconditionFailure("Missed a new in-memory reading") }
    catch HistoryBackup.Problem.changed {}
    try poll(1020,[use],interval:60)
    try poll(1450,[use],interval:300) // legal slow poll following a pending endpoint
    try compact.backup(names:[:]).save(file)
    try poll(1750,[use],interval:300)
    try poll(1780,[use])
    for db in [compact,dense] { try db.interrupt("quit",at:time(1800)) }
    try compare()
    for (interval,count) in [(30,31),(60,31),(120,31),(300,13)] {
        let store = try HistoryStore(url:nil)
        for t in stride(from:0,through:3600,by:interval) {
            try store.record([use],unidentified:false,state:"ok",at:time(t),interval:interval)
        }
        let rows = try store.sessions(key,limit:-1)
        precondition(rows.count == 1 && rows[0].samples == count && rows[0].duration == 3600)
    }
    print("PASS: timed history vs every poll, dual mics, both charge transitions, hidden gaps, invalid readings, sleep, quit, live detail, backup, 4 cadences")
}

#if DEVELOPER_TRIAL
@MainActor func testDiagnostics() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("MicPulsar-Logs-" + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let d = Diagnostics(folder: root)
    d.record(.launch)
    d.flush()
    precondition(!fm.fileExists(atPath: root.path))
    let now = Date()
    d.setEnabled(true)
    d.flush()
    try Data().write(to: root.appendingPathComponent("MicPulsar-2001-01-01.log"))
    try Data().write(to: root.appendingPathComponent("unrelated.log"))
    d.reading("SAMPLE0000000A", readable: false, session: 12345, trigger: .launch, ms: 10)
    d.reading("timeout", readable: false, session: 12345, trigger: .wake, ms: 4000)
    d.reconnect(.inUse, session: 12345, manual: false)
    d.reconnect(.restarted, session: 12345, manual: false, at: now)
    d.reading("ok", readable: true, session: 12345, trigger: .reconnect, ms: 10)
    d.reading("unlinked", readable: false, session: 12346, trigger: .reconnect, ms: 10)
    d.reading("ok", readable: false, session: 12346, trigger: .reconnect, ms: 10)
    precondition(d.lastAuto == nil)
    d.reading("ok", readable: true, session: 12346, trigger: .retry, ms: 10, at: now.addingTimeInterval(3))
    precondition(d.lastAuto == now.addingTimeInterval(3))
    d.reconnect(.restarted, session: 12346, manual: true, at: now)
    d.reading("ok", readable: true, session: 12347, trigger: .manual, ms: 10, at: now.addingTimeInterval(5))
    d.reconnect(.restarted, session: 12347, manual: false, at: now)
    d.reading("ok", readable: true, session: 12348, trigger: .scheduled, ms: 10, at: now.addingTimeInterval(90))
    precondition(d.lastAuto == now.addingTimeInterval(3))
    d.setEnabled(false)
    d.record(.sleep)
    d.flush()
    let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    precondition(files.contains { $0.lastPathComponent == "unrelated.log" })
    precondition(!files.contains { $0.lastPathComponent == "MicPulsar-2001-01-01.log" })
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let events = try files.flatMap { file -> [Diagnostics.Entry] in
        let text = try String(contentsOf: file, encoding: .utf8)
        precondition(!text.contains("SAMPLE0000000A") && !text.contains("12345,"))
        return try text.split(separator:"\n").map { try decoder.decode(Diagnostics.Entry.self, from: Data($0.utf8)) }
    }
    precondition(events.filter { $0.event == .batteryRestored && $0.manual == false }.count == 1)
    precondition(events.filter { $0.event == .batteryRestored && $0.manual == true }.count == 1)
    precondition(events.contains { $0.event == .verificationExpired })
    precondition(!events.contains { $0.event == .sleep })
    print("PASS: local log privacy, retention, disable, manual vs automatic recovery and verified post-reset readings")
}
#endif

private func testHistoryDays() {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(secondsFromGMT: 0)!
    let date = Date(timeIntervalSince1970: 1_735_689_600)
    func row(_ i: Int64, _ start: Double, _ end: Double, _ reason: String?,
             _ kind: HistorySession.Kind = .usage, _ level: Int = 70) -> HistorySession {
        HistorySession(id: i, kind: kind, start: date.addingTimeInterval(start), end: date.addingTimeInterval(end),
                       first: level, last: level, samples: start == end ? 1 : 2, reason: reason)
    }
    let rows = [row(1,-150,60,"quit"), row(2,80,120,"timeout"), row(3,240,300,"unlinked"),
                row(4,330,350,"changed"), row(5,355,395,"quit",.charging), row(6,400,420,"changed",.charging,85),
                row(7,425,500,"restart"), row(8,520,530,"busy",.usage,85), row(9,651,660,"sleep"),
                row(10,665,685,"absent"), row(11,700,700,"quit"), row(12,850,850,nil)]
    let report = HistoryAnalysis(rows.reversed(),range:.week,now:date,calendar:utc)
    let days = report.days(in:report.span)
    precondition(days.count == 2 && days[1].usage == 150 && days[1].periods[0].levels == nil)
    let today = days[0]
    precondition(today.periods.map { $0.parts.map(\.id) } == [[12],[10],[9],[8],[7],[5,6],[4],[1,2,3]])
    precondition(today.periods.last!.duration == 160 && today.periods.first!.live)
    precondition(today.charging == 60 && today.usage == report.bins.last!.usage.duration)
    precondition(today.usage + days[1].usage == report.total(.usage).duration)
    let single = HistoryAnalysis(rows,range:.today,now:date,calendar:utc)
    precondition(single.days(in:single.span) == [today])
    let rise = HistoryAnalysis([row(13,-100,20,"reconnected",.rise)],range:.week,now:date,calendar:utc)
    precondition(rise.days(in:rise.span).map(\.id) == [date] && rise.total(.charging).duration == 0)
    let zh = Labels(zh:true), en = Labels(zh:false)
    precondition(days[1].periods[0].endLabel(zh) == "延续至次日")
    precondition(today.periods.last!.startLabel(zh) == "从前一天延续")
    precondition(today.periods[6].startLabel(zh) == "发射器恢复连接")
    precondition(today.periods[6].endLabel(en) == today.periods[5].startLabel(en))
    precondition(today.periods[5].endLabel(zh) == today.periods[4].startLabel(zh))
    precondition(today.periods[1].startLabel(zh) == "Mac 唤醒后")
    // A quit and a single-sample last read preceded the real USB disconnect.
    let usb = HistoryAnalysis([row(15,-300,-120,"unlinked"), row(16,60,300,"quit"),
                               row(17,402,402,"absent"), row(18,402,480,"reconnected",.rise),
                               row(19,480,720,nil)],range:.today,now:date,calendar:utc)
    let periods = usb.days(in:usb.span)[0].periods.filter { $0.kind != .rise }
    precondition(periods.count == 2 && periods[1].duration == 240)
    precondition(periods[1].startLabel(zh) == "发射器恢复连接" && periods[1].endLabel(zh) == "USB 接收器断开")
    precondition(periods[0].startLabel(en) == "USB receiver reconnected" && periods[0].endLabel(zh) == "进行中")
    let imported = HistoryDay(span:single.span,rows:[row(20,40,80,"imported")]).periods[0]
    precondition(imported.startLabel(zh) == "开始记录" && imported.endLabel(en) == "Last reading")
    print("PASS: period reasons, USB replug, unknown history, intervening rise, short quit and midnight")
    var pacific = utc
    pacific.timeZone = TimeZone(identifier:"America/Los_Angeles")!
    let boundary = pacific.date(from:DateComponents(year:2026,month:3,day:8))!
    let offset = boundary.timeIntervalSince(date)
    let dst = HistoryAnalysis([row(14,offset,offset+86400,"quit")],range:.week,
                              now:boundary.addingTimeInterval(86400),calendar:pacific)
    precondition(dst.days(in:dst.span).map(\.usage) == [3600,23*3600])
    print("PASS: daily summaries, short interruptions, disconnects, charge transitions, midnight and DST")
}
