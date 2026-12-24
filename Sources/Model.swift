import SwiftUI
import ServiceManagement
import UserNotifications
import OSLog
import CryptoKit

struct DeviceIdentity {
    let serial: String
    let firmware: String?
    let key: String
    let legacyKey: String

    static func digest(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func legacyTransmitterKey(_ serial: String) -> String {
        "legacy:" + digest(Family.mini2.rawValue + "/" + serial)
    }

    enum Family: String {
        // Frozen namespace for matching pre-v3 backups.
        case mini2 = "DJI/MicMini2"
        case receiver = "DJI/Receiver"
    }

    init?(_ fields: [String:Any]?, family: Family) {
        guard let serial = fields?["serial"] as? String, !serial.isEmpty else { return nil }
        self.serial = serial
        firmware = fields?["firmware"] as? String
        // Only the transmitter serial's exact UTF-8 bytes enter the portable ID.
        // Receivers are never included in battery backups.
        legacyKey = "legacy:" + Self.digest(family.rawValue + "/" + serial)
        key = family == .mini2 ? Self.digest(serial) : Self.digest(family.rawValue + "/" + serial)
    }
}

final class Monitor: ObservableObject {
    let history: BatteryHistory
    private let prefs = UserDefaults.standard
    var previewOnly=false
    @Published var preferred = Locale.preferredLanguages
    @Published var language = Language(rawValue:UserDefaults.standard.string(forKey:"language") ?? "") ?? .system {
        didSet {
            guard !previewOnly else {return}
            prefs.set(language.rawValue,forKey:"language")
            update()
        }
    }
    var l:Labels { Labels(zh:language.usesChinese(preferred)) }
    func syncLocale() {
        if language == .system && preferred != Locale.preferredLanguages {
            preferred=Locale.preferredLanguages
            update()
        }
    }
    @Published var style = Style.restored(UserDefaults.standard.object(forKey:"style") as? Int) {
        didSet { if !previewOnly {prefs.set(style.rawValue,forKey:"style");update()} }
    }
    static func refreshInterval(_ stored: Int) -> Int {
        [30, 60, 120, 300].contains(stored) ? stored : 120
    }
    @Published var interval = Monitor.refreshInterval(UserDefaults.standard.integer(forKey:"seconds")) {
        didSet { if !previewOnly { prefs.set(interval,forKey:"seconds"); schedule() } }
    }
    @Published private(set) var alerts = UserDefaults.standard.bool(forKey: "alerts")
    @Published private(set) var chargeAlerts = UserDefaults.standard.bool(forKey: "chargeAlerts")
    @Published private(set) var threshold = TX.restoredThreshold(UserDefaults.standard.integer(forKey: "alertThreshold"))
    @Published private(set) var permission: NoticeRoute?
    private var wantsAlerts: Bool { alerts || chargeAlerts }
    var needsSettings: Bool { wantsAlerts && permission != nil && permission != .allow }
    private var permissionEpoch = 0
    private var linkedEpoch:Int?
    private var watchUntil = Date.distantPast
    @Published var hide = UserDefaults.standard.bool(forKey:"hide") {
        didSet { if !previewOnly { prefs.set(hide,forKey:"hide"); update() } }
    }
    @Published var units:[TX]=[]
    @Published var state="start"
    @Published private(set) var receiver: DeviceIdentity?
    @Published private(set) var lastAttempt: Date?
    @Published private(set) var lastSuccess: Date?
    private var successfulReadings: [String:Date] = [:]
    @Published var busy=false
    @Published var panelHeightLimit = CGFloat.greatestFiniteMagnitude
    var showSettings: () -> Void = {}
    var showPage: (SettingsPage, TX?) -> Void = { _, _ in }
    @Published private(set) var deviceNames: [String:String] = {
        let prefs = UserDefaults.standard
        if let names = prefs.dictionary(forKey: "deviceNamesV3") as? [String:String] { return names }
        let old = prefs.dictionary(forKey: "deviceNames") as? [String:String] ?? [:]
        return Dictionary(uniqueKeysWithValues: old.map { ("legacy:" + $0.key, $0.value) })
    }()

    private func resolveNames() {
        guard !previewOnly else { return }
        var names = deviceNames
        for identity in units.compactMap(\.identity) {
            if let old = names.removeValue(forKey: identity.legacyKey), names[identity.key] == nil {
                names[identity.key] = old
            }
        }
        if names != deviceNames {
            deviceNames = names
            prefs.set(names, forKey:"deviceNamesV3")
        }
    }
    func name(_ tx: TX) -> String {
        tx.identity.flatMap { deviceNames[$0.key] } ?? l.model(tx)
    }
    func mergeNames(_ aliases: [String:String]) {
        guard !previewOnly else { return }
        deviceNames.merge(aliases) { local, _ in local }
        resolveNames()
        prefs.set(deviceNames, forKey: "deviceNamesV3")
        update()
    }
    func rename(_ tx: TX, to value: String) {
        // Never bind a rename from a stale editor to another transmitter in this slot.
        guard let key = tx.identity?.key, units.contains(where: { $0.identity?.key == key }) else { return }
        let name = String(value.prefix(32)).trimmingCharacters(in: .whitespacesAndNewlines)
        let alias = name.isEmpty || name == l.model(tx) ? nil : name
        guard deviceNames[key] != alias else { return }
        deviceNames[key] = alias
        if !previewOnly {
            prefs.set(deviceNames, forKey: "deviceNamesV3")
            update()
        }
    }
    func description(for tx: TX) -> String {
        let prefix = units.count > 1 ? "TX\(tx.id) · " : ""
        return prefix + name(tx) + " · " + l.value(tx) + " · " + l.status(tx)
    }
    func syncLogin() {
        if !previewOnly { login = SMAppService.mainApp.status == .enabled }
    }
    @Published var mark = Mark(rawValue:UserDefaults.standard.integer(forKey:"markChoice")-1) ?? .wave {
        didSet { if !previewOnly {prefs.set(mark.rawValue+1,forKey:"markChoice");update()} }
    }
    @Published var finish = Finish(rawValue:UserDefaults.standard.integer(forKey:"bodyChoice")) ?? .graphite {
        didSet { if !previewOnly {prefs.set(finish.rawValue,forKey:"bodyChoice");update()} }
    }
    var example:TX {TX(id:1,model:focus?.model ?? "DJI Mic Mini 2",gauge:3,charging:false)}
    @Published var info=""
    @Published var login=false
    var update:()->Void={}
    var focus: TX? {
        units.min {
            if $0.low != $1.low { return $0.low }
            return ($0.pct ?? 101) < ($1.pct ?? 101)
        }
    }
    var message:String { l.message(state) }
    private var timer:Timer?
    private var watcher:Timer?
    private var wakePending=false
    private var wakeRetry:Timer?
    private let presence:()->UInt64
    private let read:()->[String:Any]
    private let log:Logger
    convenience init(){
        self.init(presence:MBPresence,read:MBDisplayRead,log:Logger(subsystem:"local.micbar.djiusb",category:"Receiver"))
    }
    init(presence:@escaping ()->UInt64,read:@escaping ()->[String:Any],log:Logger=Logger(.disabled),history:BatteryHistory = BatteryHistory()){
        self.history = history
        self.log=log
        self.presence=presence
        self.read=read
    }
    private var session:UInt64=0
    private var deliveries = DeliveryState()
    var deliver: (UNNotificationRequest, @escaping (Error?) -> Void) -> Void = { request, done in
        UNUserNotificationCenter.current().add(request, withCompletionHandler: done)
    }
    func start(){
        history.start()
        syncLogin()
        syncPermission()
        session=presence()
        schedule()
        refresh()
        // A local registry check detects replugging. It does not open a USB pipe.
        watcher=Timer.scheduledTimer(withTimeInterval:4,repeats:true){[weak self] _ in
            guard let self else{return}
            if self.watchUntil > Date() {self.syncPermission()}
            if !self.busy && self.presence() != self.session {self.refresh()}
        }
        watcher?.tolerance=1
    }
    func schedule(){
        timer?.invalidate()
        timer=Timer.scheduledTimer(withTimeInterval:Double(interval),repeats:true){[weak self] _ in self?.refresh()}
        timer?.tolerance=2
    }
    func refreshIfStale(now: Date = Date()) {
        guard !busy else { return }
        if presence() == session {
            if let attempt = lastAttempt, (0..<5).contains(now.timeIntervalSince(attempt)) { return }
            if let lastSuccess, (0...60).contains(now.timeIntervalSince(lastSuccess)),
               state == "ok", units.allSatisfy({ $0.pct != nil }) { return }
        }
        refresh()
    }

    func previousReading(for tx: TX) -> Date? {
        guard tx.pct == nil, let key = tx.identity?.key else { return nil }
        return successfulReadings[key]
    }

    func refresh(afterWake:Bool=false){
        if afterWake { deliveries.interruptCharging() }
        if busy {
            if afterWake {wakePending=true}
            return
        }
        wakeRetry?.invalidate()
        busy=true
        let before=presence()
        if before != session {
            history.interrupt(before == 0 ? "absent" : "receiverChanged")
            log.notice("USB session changed, receiver present: \(before != 0,privacy:.public)")
            resetDeliveries()
            receiver = nil
            units = []
            state = before == 0 ? "absent" : "start"
            successfulReadings.removeAll()
            if before != 0 { lastSuccess = nil }
            session=before
        }
        let historyToken = history.generation
        DispatchQueue.global(qos:.utility).async { [self] in
            let data=read()
            DispatchQueue.main.async { [self] in
                self.busy=false
                // A read started before sleep can complete on the same USB session.
                if self.wakePending {
                    self.wakePending=false
                    self.refresh(afterWake:true)
                    return
                }
                if self.presence() != before { self.refresh(afterWake:afterWake);return }
                let result=data["state"] as? String ?? "unknown"
                if result != state || afterWake {
                    log.notice("Receiver: \(self.state,privacy:.public) -> \(result,privacy:.public), after wake: \(afterWake,privacy:.public)")
                }
                self.state=result
                // Give the receiver one more chance to resume its status stream.
                // Any intervening refresh supersedes this one-shot retry.
                if afterWake && ["timeout","busy","unknown","unlinked"].contains(self.state) {
                    self.wakeRetry=Timer.scheduledTimer(withTimeInterval:3,repeats:false){[weak self] _ in
                        self?.refresh()
                    }
                }
                self.receiver = DeviceIdentity(data["receiver"] as? [String:Any], family: .receiver)
                self.units=(data["tx"] as? [[String:Any]] ?? []).compactMap { u in
                    guard let id=u["id"] as? Int, let model=u["model"] as? String,
                          let g=u["gauge"] as? Int,let charging=u["charging"] as? Bool else{return nil}
                    let identity = model == "DJI Mic Mini 2" ? DeviceIdentity(u, family: .mini2) : nil
                    return TX(id:id,model:model,gauge:g,charging:charging,identity:identity)
                }
                let now = Date()
                self.history.capture(self.units, state: result, at: now, interval: self.interval, generation: historyToken)
                self.resolveNames()
                self.lastAttempt = now
                let readable = self.units.filter { $0.pct != nil }
                if !readable.isEmpty { self.lastSuccess = now }
                for tx in readable {
                    if let key = tx.identity?.key { self.successfulReadings[key] = now }
                }
                self.update()
                self.checkBattery()
            }
        }
    }
    func setLogin(_ enabled:Bool){
        info=""
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {info="move"}
        syncLogin()
        if enabled && !login && info.isEmpty {info="login"}
        if SMAppService.mainApp.status == .requiresApproval { info="login" }
    }
    // Remember intent separately from system authorization. A passive recheck
    // never opens System Settings and never requests additional permissions.
    func syncPermission(interactive:Bool = false) {
        guard !previewOnly else {return}
        let token=permissionEpoch
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard self.permissionEpoch == token else { return }
                let asked = self.prefs.bool(forKey:"alertPromptRequested")
                let route=NoticeAccess.route(settings.authorizationStatus,requested:asked)
                self.applyPermission(route,interactive:interactive)
            }
        }
    }
    func applyPermission(_ route: NoticeRoute, interactive: Bool) {
        let changed = permission != route
        permission = route
        if route == .allow {
            watchUntil = .distantPast
            if info == "notify" { info = "" }
            if (changed || interactive) && wantsAlerts { checkBattery() }
            return
        }
        guard interactive, wantsAlerts, !previewOnly else { return }
        watchUntil=Date().addingTimeInterval(180)
        if route == .settings {
            if linkedEpoch != permissionEpoch {showNotificationSettings()}
            return
        }
        let token=permissionEpoch
        prefs.set(true,forKey:"alertPromptRequested")
        // A macOS banner can disappear without a completion callback.
        DispatchQueue.main.asyncAfter(deadline:.now()+8) {
            guard self.permissionEpoch == token, self.wantsAlerts, self.permission != .allow,
                  self.linkedEpoch != token else {return}
            self.syncPermission(interactive:true)
        }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert]){granted,_ in
            DispatchQueue.main.async {
                guard token == self.permissionEpoch, self.wantsAlerts else {return}
                if granted {self.syncPermission()}
                else if self.linkedEpoch != token {self.showNotificationSettings()}
            }
        }
    }
    func showNotificationSettings(){
        guard !previewOnly else {return}
        linkedEpoch=permissionEpoch
        watchUntil=Date().addingTimeInterval(180)
        Task { @MainActor in
            guard self.needsSettings else {return}
            if !NoticeAccess.open() { self.info="notify" }
        }
    }
    func setAlert(_ kind: BatteryAlert, enabled: Bool) {
        switch kind {
        case .low:
            guard alerts != enabled else { return }
            alerts = enabled
            if !previewOnly { prefs.set(enabled, forKey: "alerts") }
        case .top:
            guard chargeAlerts != enabled else { return }
            chargeAlerts = enabled
            if !previewOnly { prefs.set(enabled, forKey: "chargeAlerts") }
        }
        if !enabled {
            deliveries.disable(kind)
            updateDeliveryError()
            // An outstanding permission request may still serve the other alert.
            if wantsAlerts { return }
            permissionEpoch += 1
            watchUntil = .distantPast
            if info == "notify" { info = "" }
            return
        }
        permissionEpoch += 1
        if !previewOnly {
            syncPermission(interactive: true)
        }
    }
    func setThreshold(_ value: Int) {
        guard TX.thresholds.contains(value), value != threshold else { return }
        threshold = value
        if !previewOnly {
            prefs.set(value, forKey: "alertThreshold")
            if alerts { checkBattery() }
        }
    }
    private func resetDeliveries() {
        deliveries = DeliveryState()
        if info == "delivery" { info = "" }
    }
    private func updateDeliveryError() {
        if deliveries.hasFailures {
            if info.isEmpty { info = "delivery" }
        } else if info == "delivery" { info = "" }
    }
    func checkBattery() {
        guard !busy else { return }
        guard state == "ok" || state == "unlinked" else {
            deliveries.interruptCharging()
            updateDeliveryError()
            return
        }
        let requests = deliveries.observe(units, lowThreshold: alerts ? threshold : nil,
                                          top: chargeAlerts, authorized: permission == .allow)
        updateDeliveryError()
        for batch in requests {
            let note = UNMutableNotificationContent()
            let devices = batch.units.map { tx in
                let prefix = units.count > 1 ? "TX\(tx.id) · " : ""
                return prefix + name(tx) + " · " + l.value(tx)
            }
            switch batch.kind {
            case .low:
                note.title = l("麦克风电量低", "Low mic battery")
                note.body = devices.joined(separator: "\n")
            case .top:
                note.title = l("麦克风已充至最高档", "Mic reached the top battery level")
                note.body = devices.joined(separator: "\n")
            }
            let token = batch.token
            deliver(.init(identifier: token.uuidString, content: note, trigger: nil)) { [weak self] error in
                DispatchQueue.main.async {
                    guard let self, self.deliveries.complete(token, accepted: error == nil) else { return }
                    self.updateDeliveryError()
                }
            }
        }
    }
}
