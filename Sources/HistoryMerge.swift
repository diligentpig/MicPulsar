import Foundation

// Preview is read-only. Rebuild only the summaries touched by an overlap.
// Existing samples are immutable, including ones between two incoming readings.
struct HistoryMerge {
    typealias Record = HistoryBackup.Record
    private struct Span {
        let start: Int64
        let end: Int64
        let kind: String
        let local: HistorySession?
        let incoming: Record?
    }
    private(set) var records: [Record] = []
    private(set) var replaced: [Int64] = []
    private(set) var conflicts: [HistoryReading] = []
    private(set) var added = 0
    private(set) var merged = 0
    private(set) var skipped = 0

    init(existing: [HistorySession], incoming: [Record], archived: Set<HistoryReading>,
         load: (HistorySession) throws -> [HistoryReading]) throws {
        func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
        let local = existing.filter { $0.kind != .rise }.map {
            Span(start:ms($0.start), end:ms($0.end), kind:$0.kind.rawValue, local:$0, incoming:nil)
        }.sorted { $0.start < $1.start }
        let active = local.first { $0.local?.reason == nil }
        var spans = local
        var cursor = 0
        var previousEnd: Int64 = -1
        var known = archived
        var disagreements = Set<Int64>()
        // A charge reading cannot extend a battery-powered interval, or vice versa.
        // Split around the disputed range even if it falls BETWEEN incoming samples.
        for row in incoming.filter({ !$0.isRise }).sorted(by: { $0.startMS < $1.startMS }) {
            guard row.startMS > previousEnd else { throw HistoryBackup.Problem.invalid }
            previousEnd = row.endMS
            if let active, row.endMS > active.end { throw HistoryBackup.Problem.active }
            while cursor < local.count && local[cursor].end < row.startMS { cursor += 1 }
            var first = 0
            func fragment(to stop: Int) {
                guard first < stop else { return }
                let part = Self.record(Array(row.readings[first..<stop]),
                                       reason: stop == row.readings.count ? row.reason ?? "imported" : "imported")
                spans.append(Span(start:part.startMS, end:part.endMS, kind:part.kind, local:nil, incoming:part))
            }
            for span in local[cursor...] {
                if span.start > row.endMS { break }
                guard span.kind != row.kind else { continue }
                var i = first
                while i < row.readings.count && row.readings[i].timeMS < span.start { i += 1 }
                fragment(to:i)
                while i < row.readings.count && row.readings[i].timeMS <= span.end {
                    let sample = row.readings[i]
                    disagreements.insert(sample.timeMS)
                    if known.insert(sample).inserted { conflicts.append(sample) }
                    i += 1
                }
                first = i
            }
            fragment(to:row.readings.count)
        }

        // Only overlapping intervals prove continuity. Adjacent disjoint intervals
        // stay separate regardless of how small the gap is.
        spans.sort { $0.start < $1.start }
        var i = 0
        while i < spans.count {
            let start = i
            var end = spans[i].end
            i += 1
            while i < spans.count && spans[i].start <= end {
                end = max(end, spans[i].end)
                i += 1
            }
            let group = spans[start..<i]
            let incomingRows = group.compactMap(\.incoming)
            if incomingRows.isEmpty { continue }
            let current = group.compactMap(\.local)
            if current.isEmpty {
                records += incomingRows
                added += incomingRows.count
                continue
            }
            var readings: [Int64: HistoryReading] = [:]
            for row in current {
                guard row.kind.rawValue == incomingRows[0].kind else { throw HistoryBackup.Problem.invalid }
                for r in try load(row) { readings[r.timeMS] = r }
            }
            let priorCount = readings.count
            for row in incomingRows {
                for r in row.readings {
                    if let original = readings[r.timeMS] {
                        if original != r && known.insert(r).inserted { conflicts.append(r) }
                    } else {
                        readings[r.timeMS] = r
                    }
                }
            }
            if current.count == 1 && readings.count == priorCount {
                skipped += incomingRows.count
                continue
            }
            let reason: String?
            if let last = current.first(where: { ms($0.end) == end }) {
                reason = last.reason // includes an in-progress local interval
            } else {
                reason = incomingRows.last?.reason ?? "imported"
            }
            replaced += current.map(\.id)
            records.append(Self.record(readings.values.sorted { $0.timeMS < $1.timeMS }, reason:reason))
            merged += incomingRows.count
        }
        var rises = Set(existing.filter { $0.kind == .rise }.map { ms($0.end) })
        for row in incoming where row.isRise {
            if !disagreements.contains(row.endMS), rises.insert(row.endMS).inserted {
                records.append(row)
                added += 1
            } else { skipped += 1 }
        }
    }

    // Backup validation guarantees nonempty, ordered samples with known percentages.
    private static func record(_ readings: [HistoryReading], reason: String?) -> Record {
        let first = readings.first!, last = readings.last!
        return Record(kind:first.charging == true ? "charging" : "usage", startMS:first.timeMS,
                      endMS:last.timeMS, first:first.percent!, last:last.percent!, reason:reason, readings:readings)
    }
}
