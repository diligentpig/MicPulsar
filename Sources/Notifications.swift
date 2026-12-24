import AppKit
import UserNotifications

enum NoticeRoute:Equatable {case allow, ask, settings}
enum NoticeAccess {
    static func route(_ status:UNAuthorizationStatus, requested:Bool) -> NoticeRoute {
        switch status {
        case .authorized,.provisional: return .allow
        case .notDetermined where !requested: return .ask
        default:return .settings
        }
    }
    static let pane = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    static var target:URL {
        var c=URLComponents(string:pane)!
        c.queryItems=[URLQueryItem(name:"id",value:Bundle.main.bundleIdentifier ?? "local.micbar.djiusb")]
        return c.url!
    }
    @MainActor static func open() -> Bool {
        // macOS can choose to show only the Notifications list on some releases.
        NSWorkspace.shared.open(target) || NSWorkspace.shared.open(URL(string:pane)!)
    }
}

enum BatteryAlert: CaseIterable {
    case low, top
}

// Both kinds use the same identity matching and submission retry rules.
// A transmitter can be in at most one episode at a time.
struct DeliveryState {
    struct Batch {
        let kind: BatteryAlert
        let token: UUID
        var units: [TX]
    }
    private struct Entry {
        var hardware: String?
        let kind: BatteryAlert
        var sawLowerLevel = false
        var pending: UUID?
        var accepted = false
        var failures = 0
        var retryAfter = Date.distantPast
        var triedCritical = false

        mutating func breakChargeSequence() {
            sawLowerLevel = false
            if !accepted {
                pending = nil
                failures = 0
                retryAfter = .distantPast
            }
        }
    }
    private var slots: [Int:Entry] = [:]
    var hasFailures: Bool { slots.values.contains { $0.failures > 0 } }

    mutating func disable(_ kind: BatteryAlert) {
        slots = slots.filter { $0.value.kind != kind }
    }

    // A gap breaks the evidence for a new charging transition. Keep suppression
    // of accepted notifications, but don't retry a stale charge event.
    mutating func interruptCharging() {
        for slot in slots.keys where slots[slot]?.kind == .top {
            slots[slot]?.breakChargeSequence()
        }
    }

    mutating func observe(_ units: [TX], lowThreshold: Int?, top: Bool,
                          authorized: Bool, now: Date = Date()) -> [Batch] {
        let known = Set(units.compactMap { $0.identity?.key })
        var next: [Int:Entry] = [:]
        var batches: [BatteryAlert:Batch] = [:]
        for tx in units {
            let kind: BatteryAlert = tx.charging ? .top : .low
            if tx.charging {
                guard top else { continue }
            } else {
                guard let threshold = lowThreshold, tx.pct.map({ $0 <= threshold }) ?? true else { continue }
            }
            let key = tx.identity?.key
            var entry = Entry(hardware: key, kind: kind)
            if let key, let match = slots.values.first(where: { $0.hardware == key }) {
                if match.kind == kind { entry = match }
            } else if let prior = slots[tx.id], prior.kind == kind,
                      prior.hardware.map({ !known.contains($0) }) ?? true,
                      key == nil || prior.hardware == nil {
                // A slot can suppress duplicate alerts, but a change of identity
                // confidence must not manufacture a new charging transition.
                entry = prior
                if kind == .top && entry.hardware != key { entry.breakChargeSequence() }
                if let key { entry.hardware = key }
            }
            let eligible: Bool
            if tx.charging {
                let highest = tx.pct == TX.levels.first
                eligible = highest && entry.sawLowerLevel
                if tx.pct == nil { entry.breakChargeSequence() }
                else if !highest { entry.sawLowerLevel = true }
            } else {
                eligible = tx.pct != nil
            }
            let critical = tx.critical
            if authorized && eligible && !entry.accepted && entry.pending == nil &&
               (now >= entry.retryAfter || (critical && !entry.triedCritical)) {
                if batches[kind] == nil {
                    batches[kind] = Batch(kind: kind, token: UUID(), units: [])
                }
                batches[kind]?.units.append(tx)
                entry.pending = batches[kind]?.token
                entry.triedCritical = entry.triedCritical || critical
            }
            next[tx.id] = entry
        }
        slots = next
        return BatteryAlert.allCases.compactMap { batches[$0] }
    }

    // Only surviving members of a batch still own its token after a swap,
    // disconnect, recovery or settings change.
    mutating func complete(_ token: UUID, accepted: Bool, now: Date = Date()) -> Bool {
        var matched = false
        for (slot, previous) in slots where previous.pending == token {
            matched = true
            var entry = previous
            entry.pending = nil
            entry.accepted = accepted
            if accepted {
                entry.failures = 0
            } else {
                entry.failures += 1
                if entry.failures >= 3 { entry.retryAfter = now.addingTimeInterval(15 * 60) }
            }
            slots[slot] = entry
        }
        return matched
    }
}
