import Foundation

struct HistoryReading: Codable, Equatable, Hashable, Identifiable {
    let timeMS: Int64
    let gauge: Int?
    let percent: Int?
    let charging: Bool?
    let connection: String
    let reason: String?
    var id: Int64 { timeMS }
    var date: Date { Date(timeIntervalSince1970: Double(timeMS) / 1000) }
}

struct HistoryBackup: Codable {
    enum Problem: Error { case invalid, version, changed, tooLarge, active }
    struct Device: Codable {
        let key: String
        func keyed(_ id: String) -> Self {
            Self(key:id, model:model, records:records, gaps:gaps, conflicts:conflicts)
        }
        let model: String
        let records: [Record]
        let gaps: [HistoryReading]
        // Conflicting observations survive a round trip but contribute no duration.
        var conflicts: [HistoryReading]? = nil
    }
    struct Record: Codable {
        let kind: String
        let startMS: Int64
        let endMS: Int64
        let first: Int
        let last: Int
        let reason: String?
        let readings: [HistoryReading]
        var isRise: Bool { kind == "rise" }
    }
    let format: String
    let version: Int
    let devices: [Device]
    let names: [String:String]
    // Missing in early v1 files. Freeze the exact namespace and encoding separately
    // from the JSON layout, so a new identity scheme can coexist with old keys.
    static let legacyScheme = "family-serial-sha256-v1"
    static let serialScheme = "serial-sha256-v1"
    var identityScheme: String? = Self.serialScheme
    var count: Int { devices.reduce(0) { $0 + $1.records.count } }

    struct Plan {
        let devices: [Device]
        let added: Int
        let merged: Int
        let skipped: Int
        let replaced: [String:[Int64]]
        let revision: Int64
        let dataVersion: Int32
        var conflicts: Int { devices.reduce(0) { $0 + ($1.conflicts?.count ?? 0) } }
        var events: Int { devices.reduce(0) { $0 + $1.gaps.count } }
        let names: [String:String]
        let keptNames: Int
        var hasChanges: Bool { added > 0 || merged > 0 || !names.isEmpty || events > 0 || conflicts > 0 }
    }

    static let maxReadingGapMS: Int64 = 455_000
    static let byteLimit = 256 * 1024 * 1024
    static func load(_ url: URL) throws -> HistoryBackup {
        let size = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard size.isRegularFile == true, let bytes = size.fileSize, bytes <= byteLimit else { throw Problem.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= byteLimit else { throw Problem.tooLarge }
        let backup = try JSONDecoder().decode(Self.self, from: data)
        try backup.validate()
        return backup
    }
    func save(_ url: URL) throws {
        try validate()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.byteLimit else { throw Problem.tooLarge }
        try data.write(to: url, options: .atomic)
    }

    private func validate() throws {
        guard format == "MicPulsar",
              (version == 3 && identityScheme == Self.serialScheme) ||
              ([1,2].contains(version) && (identityScheme == nil || identityScheme == Self.legacyScheme))
        else { throw Problem.version }
        func validKey(_ s: String) -> Bool {
            // Preserve an unresolved older ID until the original transmitter returns.
            let digest = version == 3 && s.hasPrefix("legacy:") ? String(s.dropFirst(7)) : s
            return digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard Set(devices.map(\.key)).count == devices.count,
              names.allSatisfy({ validKey($0.key) && (1...32).contains($0.value.count)
                  && $0.value.rangeOfCharacter(from: .controlCharacters) == nil }) else { throw Problem.invalid }
        let times = Int64(0)...Int64((Date().timeIntervalSince1970 + 86400) * 1000)
        let reasons = Set(["restart","quit","paused","storage","changed","sleep","identity","clock","gap","timeout",
                           "busy","unknown","legacy","start","gauge","reconnected","imported"] + HistoryStore.disconnects)
        for device in devices {
            guard validKey(device.key), device.model == "DJI Mic Mini 2" else { throw Problem.invalid }
            guard version >= 2 || device.conflicts == nil else { throw Problem.invalid }
            for r in device.conflicts ?? [] {
                guard times.contains(r.timeMS), let gauge = r.gauge, (1...TX.levels.count).contains(gauge),
                      r.percent == TX.levels[gauge-1], r.charging != nil,
                      r.reason == nil, r.connection == "connected" else { throw Problem.invalid }
            }
            var used = Set<Int64>()
            var rises = Set<Int64>()
            for record in device.records {
                guard times.contains(record.startMS), times.contains(record.endMS), record.startMS <= record.endMS,
                      TX.levels.contains(record.first), TX.levels.contains(record.last),
                      record.reason.map(reasons.contains) ?? true else { throw Problem.invalid }
                if record.isRise {
                    guard record.first < record.last, record.endMS > record.startMS,
                          record.readings.isEmpty, rises.insert(record.endMS).inserted else { throw Problem.invalid }
                    continue
                }
                guard ["usage","charging"].contains(record.kind),
                      record.readings.first?.timeMS == record.startMS, record.readings.last?.timeMS == record.endMS,
                      record.readings.first?.percent == record.first, record.readings.last?.percent == record.last
                else { throw Problem.invalid }
                var previous: Int64?
                for sample in record.readings {
                    guard let gauge = sample.gauge, (1...TX.levels.count).contains(gauge),
                          sample.percent == TX.levels[gauge-1], sample.charging == (record.kind == "charging"),
                          sample.connection == "connected", sample.reason == nil, times.contains(sample.timeMS),
                          used.insert(sample.timeMS).inserted else { throw Problem.invalid }
                    if let previous, !(1...Self.maxReadingGapMS).contains(sample.timeMS - previous) { throw Problem.invalid }
                    previous = sample.timeMS
                }
            }
            for gap in device.gaps {
                guard times.contains(gap.timeMS), gap.percent == nil, gap.reason.map(reasons.contains) == true,
                      ["connected","unknown","disconnected"].contains(gap.connection),
                      gap.gauge == nil || gap.gauge == 0
                else { throw Problem.invalid }
            }
            guard rises.isSubset(of: used) else { throw Problem.invalid }
        }
    }
}
