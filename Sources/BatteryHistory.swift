import Foundation
import Combine

// Public-facing state lives on the main queue, while one utility queue owns
// the database. Creating a preview monitor never opens the user's database.
final class BatteryHistory: ObservableObject {
    private var browsing = false
    @Published private(set) var recent: [HistorySummary] = []
    @Published private(set) var failed = false
    private(set) var generation = 0
    private let url: URL
    private let queue = DispatchQueue(label: "MicPulsar.History", qos: .utility)
    private var store: HistoryStore?
    private var needsBoundary = false
    private var started = false
    private var sleeping = false
    private var keys: [String] = []

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.micbar.djiusb", isDirectory: true)
            .appendingPathComponent("BatteryHistory.sqlite3")
    }

    init(url: URL = BatteryHistory.file) {
        self.url = url
    }

    func start() {
        guard !started else { return }
        started = true
        submit { _ in }
    }

    private func submit(_ action: @escaping (HistoryStore) throws -> Void) {
        let selected = keys, full = browsing
        queue.async { [self] in
            do {
                let database = try store ?? HistoryStore(url: url)
                store = database
                if needsBoundary {
                    try database.interrupt("storage", at: Date())
                    needsBoundary = false
                }
                try action(database)
                let result = try database.recent(for: selected, full: full)
                DispatchQueue.main.async { [weak self] in
                    self?.recent = result
                    self?.failed = false
                }
            } catch {
                needsBoundary = true
                DispatchQueue.main.async { [weak self] in self?.failed = true }
            }
        }
    }

    func browse(_ active: Bool) {
        browsing = active
        if started { submit { _ in } }
    }

    // A rejected file must not interrupt collection or mark the database as unavailable.
    func perform<T>(_ work: @escaping (HistoryStore) throws -> T,
                    then callback: @escaping (Result<T, Error>) -> Void) {
        guard started else { return }
        queue.async { [self] in
            let result = Result {
                guard let store else { throw HistoryStore.Failure.invalidRecord }
                return try work(store)
            }
            DispatchQueue.main.async { callback(result) }
        }
    }

    func capture(_ units: [TX], state: String, at date: Date, interval: Int, generation token: Int) {
        guard started, !sleeping, token == generation else { return }
        let points = units.compactMap(HistoryPoint.init)
        let selected = points.map(\.key)
        keys = selected
        let unidentified = units.count != points.count
        submit { try $0.record(points, unidentified: unidentified, state: state, at: date, interval: interval) }
    }

    func interrupt(_ reason: String) {
        guard started else { return }
        generation += 1
        let now = Date()
        submit { try $0.interrupt(reason, at: now) }
    }

    func sleep() {
        sleeping = true
        interrupt("sleep")
    }

    func wake() {
        if !sleeping { interrupt("sleep") }
        sleeping = false
    }

    func finish() {
        guard started else { return }
        interrupt("quit")
        started = false
        queue.sync { store = nil }
    }
}
