import SwiftUI
import Combine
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
    let diagnostics: Diagnostics
    private var historyErrors: AnyCancellable?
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
    private var permissionWatch: Timer?
    private var watchUntil = Date.distantPast
    private func endPermissionWatch() {
        permissionWatch?.invalidate()
        permissionWatch = nil
    }
    private func watchPermissionBriefly() {
        watchUntil = Date().addingTimeInterval(180)
        guard permissionWatch == nil else { return }
        permissionWatch = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard self.watchUntil > Date() else { self.endPermissionWatch(); return }
            if !self.sleeping { self.syncPermission() }
        }
        permissionWatch?.tolerance = 1
    }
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
    enum Recovery { case none, retrying, waiting, reconnecting, cooldown, failed }
    @Published private(set) var recovery: Recovery = .none
    private var sleeping = false
    private var manualRecovery = false
    private var attemptedRecovery = false
    private var lastReconnect: TimeInterval?
    private let readDate: () -> Date
    private let uptime: () -> TimeInterval
    private let receiverIdle: () -> Bool
    var message:String {
        switch recovery {
        case .none: return l.message(state)
        case .retrying: return l("已识别接收器，正在重试读取电量…", "Receiver detected. Retrying battery read…")
        case .waiting: return l("麦克风正在使用或无法确认空闲。确认空闲后会自动恢复电量读取。", "The microphone is in use or its activity is unknown. Recovery will resume when it’s idle.")
        case .reconnecting: return l("正在重新连接 USB 接收器…", "Reconnecting USB receiver…")
        case .cooldown: return l("刚刚尝试过重连，稍后会自动重试。", "Recently tried reconnecting. Will retry shortly.")
        case .failed: return l("重连后仍未收到电量数据。点 ↻ 重试。若仍无效，请在录音或通话结束后重新插拔接收器。", "Still no battery data. Click ↻ to retry. If that fails, replug the receiver after recordings or calls.")
        }
    }

    func prepareForSleep() {
        diagnostics.interrupted(.sleep)
        diagnostics.flush()
        sleeping = true
        stopReceiverEvents()
        wakePending = false
        readRetry?.invalidate()
        recovery = .none
        manualRecovery = false
        history.sleep()
    }

    private func retryRead(in delay: TimeInterval) {
        diagnostics.record(.retry, ms: Int(delay * 1000))
        readRetry?.invalidate()
        readRetry = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.refresh(source: .retry)
        }
    }

    // While recording, poll only Core Audio. Normal battery polling continues independently.
    private func waitForIdle() {
        if recovery != .waiting {
            diagnostics.record(.waitingForIdle, manual: manualRecovery)
            recovery = .waiting
            update()
        }
        readRetry?.invalidate()
        readRetry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            guard let self, !self.busy, !self.sleeping, self.recovery == .waiting else { return }
            let expected = self.session
            DispatchQueue.global(qos: .utility).async {
                let idle = self.receiverIdle()
                DispatchQueue.main.async {
                    guard !self.busy, !self.sleeping, self.session == expected, self.recovery == .waiting else { return }
                    if idle || self.presence() != expected {
                        if idle { self.diagnostics.record(.idle) }
                        self.refresh(source: .idle)
                    }
                    else { self.waitForIdle() }
                }
            }
        }
    }

    // Only called after two silent reads on one session. A valid report ends the
    // outage. Re-enumeration alone must not replenish the automatic reset budget.
    private func recover(_ expected: UInt64, idleBeforeRead: Bool) {
        if attemptedRecovery && !manualRecovery {
            if recovery != .failed { diagnostics.record(.recoveryFailed) }
            recovery = .failed
            update()
            return
        }
        if let lastReconnect {
            let remaining = (manualRecovery ? 30.0 : 300.0) - (uptime() - lastReconnect)
            if remaining > 0 {
                diagnostics.record(.cooldown, ms: Int(remaining * 1000), manual: manualRecovery)
                recovery = .cooldown
                retryRead(in: remaining)
                update()
                return
            }
        }
        guard idleBeforeRead else { waitForIdle(); return }
        let explicit = manualRecovery
        diagnostics.record(.reconnectRequested, manual: explicit)
        busy = true
        recovery = .reconnecting
        update()
        DispatchQueue.global(qos:.utility).async { [self] in
            // The USB implementation checks audio again before opening the device
            // and immediately before the reset. It rejects a changed session.
            let outcome = reconnect(expected)
            DispatchQueue.main.async { [self] in
#if DEVELOPER_TRIAL
                if diagnostics.enabled { log.notice("USB reconnect result: \(outcome.rawValue,privacy:.public)") }
#endif
                if !sleeping { diagnostics.reconnect(outcome, session: expected, manual: explicit) }
                busy = false
                if outcome != .inUse {
                    lastReconnect = uptime()
                    attemptedRecovery = true
                    manualRecovery = false
                }
                guard !sleeping else { return }
                if wakePending || presence() != expected || outcome == .restarted {
                    let wake = wakePending
                    wakePending = false
                    recovery = .none
                    refresh(afterWake: wake, afterReconnect: outcome == .restarted)
                } else if outcome == .inUse {
                    waitForIdle()
                } else {
                    recovery = .failed
                    update()
                }
            }
        }
    }
    private var timer:Timer?
    typealias USBSubscription = (@escaping (Bool) -> Void) -> NSObject?
    private let observeReceiver: USBSubscription
    private var receiverObserver: NSObject?
    private var observationGeneration = 0
    private var subscriptionLost = false
    private var usbSettle: Timer?
    private var fallback: Timer?
    var usingReceiverFallback: Bool { fallback != nil }
    private var wakePending=false
    private var readRetry:Timer?
    private let reconnect:(UInt64)->MBReconnectResult
    private let presence:()->UInt64
    private let read:()->[String:Any]
#if DEVELOPER_TRIAL
    private let log = Logger(subsystem:"local.micbar.djiusb",category:"Receiver")
#endif
    convenience init(diagnostics: Diagnostics = Diagnostics()){
        self.init(presence:MBPresence,read:MBDisplayRead,observeReceiver:MBObserveReceiver,receiverIdle:MBReceiverIdle,reconnect:MBReconnect,diagnostics:diagnostics)
    }
    init(presence:@escaping ()->UInt64,read:@escaping ()->[String:Any],
         observeReceiver:@escaping USBSubscription = { _ in nil },
         receiverIdle:@escaping ()->Bool = { false },
         reconnect:@escaping (UInt64)->MBReconnectResult = { _ in .unavailable },
         readDate:@escaping ()->Date = Date.init,
         uptime:@escaping ()->TimeInterval = { ProcessInfo.processInfo.systemUptime },
         diagnostics: Diagnostics = Diagnostics(),
         history:BatteryHistory = BatteryHistory()){
        self.diagnostics=diagnostics
        self.observeReceiver=observeReceiver
        self.receiverIdle=receiverIdle
        self.readDate=readDate
        self.uptime=uptime
        self.reconnect=reconnect
        self.history = history
        self.presence=presence
        self.read=read
    }
    private var session:UInt64=0
    private var deliveries = DeliveryState()
    var deliver: (UNNotificationRequest, @escaping (Error?) -> Void) -> Void = { request, done in
        UNUserNotificationCenter.current().add(request, withCompletionHandler: done)
    }
    func start(){
        diagnostics.record(.launch)
        historyErrors = history.$failed.removeDuplicates().dropFirst().sink { [weak self] failed in
            self?.diagnostics.record(failed ? .historyUnavailable : .historyAvailable)
        }
        history.start()
        syncLogin()
        syncPermission()
        startReceiverMonitoring()
    }

    // Arm before taking a snapshot, including after sleep. IOService callbacks
    // are hints; only the registry session can authorize a state transition.
    func startReceiverMonitoring() {
        subscribeToReceiver()
        session = presence()
        schedule()
        refresh(source: .launch)
    }

    func resumeFromSleep() {
        diagnostics.record(.wake)
        history.wake()
        syncLocale()
        syncPermission()
        subscribeToReceiver()
        refresh(afterWake: true)
    }

    private func stopReceiverEvents() {
        observationGeneration &+= 1
        receiverObserver = nil
        usbSettle?.invalidate()
        usbSettle = nil
        fallback?.invalidate()
        fallback = nil
    }

    func stopMonitoring() {
        stopReceiverEvents()
        timer?.invalidate()
        readRetry?.invalidate()
        endPermissionWatch()
    }

    private func subscribeToReceiver() {
        stopReceiverEvents()
        let generation = observationGeneration
        receiverObserver = observeReceiver { [weak self] valid in
            guard let self, self.observationGeneration == generation, !self.sleeping else { return }
            self.diagnostics.record(.usbEvent)
            // Coalesce related changes and let the registry settle. Do not
            // release the native token from inside its own IOKit callback.
            if !valid { self.subscriptionLost = true }
            guard self.usbSettle == nil else { return }
            self.usbSettle = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self] _ in
                guard let self, self.observationGeneration == generation else { return }
                self.usbSettle = nil
                if self.subscriptionLost { self.subscribeToReceiver() }
                self.reconcileReceiver(.usb)
            }
        }
        subscriptionLost = false
        if receiverObserver != nil {
            diagnostics.record(.usbSubscribed)
        } else {
            diagnostics.record(.usbFallback)
            // Only after failure. Retry registration at the next regular poll or wake.
            fallback = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                self.reconcileReceiver(.fallback)
            }
            fallback?.tolerance = 1
        }
    }

    private func reconcileReceiver(_ trigger: Diagnostics.Trigger) {
        guard !sleeping else { return }
        let current = presence()
        guard current != session else { return }
        if busy {
            // An in-flight read/reset rechecks the session before committing.
            // Clear stale UI immediately without starting a concurrent USB operation.
            adoptSession(current, trigger: trigger)
        } else {
            refresh(source: trigger)
        }
    }

    private func adoptSession(_ current: UInt64, trigger: Diagnostics.Trigger) {
        guard current != session else { return }
        let clearDisplay = session != 0 || state != "start"
        diagnostics.record(current == 0 ? .detached : .attached, trigger: trigger)
        recovery = .none
        manualRecovery = false
        history.interrupt(current == 0 ? "absent" : "receiverChanged")
#if DEVELOPER_TRIAL
        if diagnostics.enabled { log.notice("USB session changed, receiver present: \(current != 0,privacy:.public)") }
#endif
        resetDeliveries()
        receiver = nil
        units = []
        state = current == 0 ? "absent" : "start"
        successfulReadings.removeAll()
        if current != 0 { lastSuccess = nil }
        session = current
        if clearDisplay { update() }
    }

    @discardableResult func schedule() -> Timer {
        timer?.invalidate()
        let poll = Timer.scheduledTimer(withTimeInterval:Double(interval),repeats:true){[weak self] _ in
            guard let self, !self.sleeping else { return }
            if self.fallback != nil { self.subscribeToReceiver() }
            self.refresh()
        }
        poll.tolerance = 2
        timer = poll
        return poll
    }
    func refreshIfStale(now: Date = Date()) {
        guard !busy else { return }
        if presence() == session {
            // Leave the refresh button available for explicit retries after a failure.
            if recovery == .failed { return }
            if let attempt = lastAttempt, (0..<5).contains(now.timeIntervalSince(attempt)) { return }
            // A healthy reading stays valid for the user's selected interval.
            if let lastSuccess, (0..<Double(interval)).contains(now.timeIntervalSince(lastSuccess)),
               state == "ok", !units.isEmpty, units.allSatisfy({ $0.pct != nil }) { return }
        }
        refresh(source: .panel)
    }

    func previousReading(for tx: TX) -> Date? {
        guard tx.pct == nil, let key = tx.identity?.key else { return nil }
        return successfulReadings[key]
    }

    func refresh(afterWake:Bool=false, manual:Bool=false, afterReconnect:Bool=false,
                 source: Diagnostics.Trigger = .scheduled){
        if afterWake {
            sleeping = false
            deliveries.interruptCharging()
            recovery = .none
            manualRecovery = false
        }
        guard !sleeping else { return }
        if busy {
            if afterWake {wakePending=true}
            return
        }
        readRetry?.invalidate()
        busy=true
        let before=presence()
        let trigger: Diagnostics.Trigger = manual ? .manual : afterWake ? .wake : afterReconnect ? .reconnect : source
        let justConnected = before != 0 && (before != session || source == .usb || source == .fallback)
        adoptSession(before, trigger: trigger)
        if manual { manualRecovery = true }
        let verifyIdle = recovery != .none
        let historyToken = history.generation
        DispatchQueue.global(qos:.utility).async { [self] in
            let idleBeforeRead = verifyIdle && receiverIdle()
            let started = ProcessInfo.processInfo.systemUptime
            let data=read()
            let readMS = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            DispatchQueue.main.async { [self] in
                self.busy=false
                guard !sleeping else { return }
                // A read started before sleep can complete on the same USB session.
                if self.wakePending {
                    diagnostics.record(.staleRead, trigger: trigger)
                    self.wakePending=false
                    self.refresh(afterWake:true)
                    return
                }
                if self.session != before || self.presence() != before {
                    diagnostics.record(.staleRead, trigger: trigger)
                    self.refresh(afterWake:afterWake, afterReconnect:afterReconnect, source: .usb)
                    return
                }
                let result=data["state"] as? String ?? "unknown"
#if DEVELOPER_TRIAL
                if diagnostics.enabled && (result != state || afterWake) {
                    log.notice("Receiver: \(self.state,privacy:.public) -> \(result,privacy:.public), after wake: \(afterWake,privacy:.public)")
                }
#endif
                let silent = before != 0 && result == "timeout" && data["canReconnect"] as? Bool == true
                if silent && verifyIdle {
                    diagnostics.reading(result, readable: false, session: before, trigger: trigger, ms: readMS)
                    recover(before, idleBeforeRead: idleBeforeRead)
                    return
                }
                if !silent { manualRecovery = false }
                if result == "ok" || result == "unlinked" { attemptedRecovery = false }
                recovery = silent ? .retrying : .none
                self.state=result
                let settling = afterWake || afterReconnect || justConnected
                if silent || (settling && ["timeout","busy","unknown","unlinked","absent"].contains(result)) {
                    retryRead(in: 3)
                }
                self.receiver = DeviceIdentity(data["receiver"] as? [String:Any], family: .receiver)
                self.units=(data["tx"] as? [[String:Any]] ?? []).compactMap { u in
                    guard let id=u["id"] as? Int, let model=u["model"] as? String,
                          let g=u["gauge"] as? Int,let charging=u["charging"] as? Bool else{return nil}
                    let identity = model == "DJI Mic Mini 2" ? DeviceIdentity(u, family: .mini2) : nil
                    return TX(id:id,model:model,gauge:g,charging:charging,identity:identity)
                }
                let now = readDate()
                self.history.capture(self.units, state: result, at: now, interval: self.interval, generation: historyToken)
                self.resolveNames()
                self.lastAttempt = now
                let readable = self.units.filter { $0.pct != nil }
                diagnostics.reading(result, readable: !readable.isEmpty, session: before, trigger: trigger, ms: readMS)
                if !readable.isEmpty { self.lastSuccess = now }
                // A complete on-demand read replaces the next poll. Keep periodic
                // reads on their own cadence and recovery on its separate retry timer.
                if result == "ok", !readable.isEmpty, readable.count == units.count,
                   trigger != .scheduled && trigger != .launch {
                    timer?.fireDate = now.addingTimeInterval(Double(interval))
                }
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
            endPermissionWatch()
            if info == "notify" { info = "" }
            if (changed || interactive) && wantsAlerts { checkBattery() }
            return
        }
        guard interactive, wantsAlerts, !previewOnly else { return }
        watchPermissionBriefly()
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
        watchPermissionBriefly()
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
            endPermissionWatch()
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
