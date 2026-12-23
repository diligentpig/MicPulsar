import SwiftUI
import ServiceManagement
import UserNotifications
import OSLog

enum Screen { case home, settings, icons, about, artwork }
final class Monitor: ObservableObject {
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
    @Published var interval = [30,60,120,300].contains(UserDefaults.standard.integer(forKey:"seconds")) ? UserDefaults.standard.integer(forKey:"seconds"):60 {
        didSet { prefs.set(interval,forKey:"seconds");schedule() }
    }
    @Published var alerts = false
    @Published private(set) var needsSettings = false
    private var wantsAlerts = UserDefaults.standard.bool(forKey:"alerts")
    private var permissionEpoch = 0
    private var linkedEpoch:Int?
    private var watchUntil = Date.distantPast
    @Published var hide = UserDefaults.standard.bool(forKey:"hide") {
        didSet { prefs.set(hide,forKey:"hide"); update() }
    }
    @Published var units:[TX]=[]
    @Published var state="start"
    @Published var last:Date?
    @Published var busy=false
    @Published var backHover=false
    @Published var hoveringIcon=false
    @Published var panelHeightLimit: CGFloat = .greatestFiniteMagnitude
    @Published var screen: Screen = .home {
        didSet {
            if screen == .home {backHover=false; hoveringIcon=false}
            if !previewOnly && screen == .settings { login=SMAppService.mainApp.status == .enabled }
            if !previewOnly && screen != oldValue { DispatchQueue.main.async { [weak self] in self?.update() } }
        }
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
    var focus: TX? {units.min { ($0.pct ?? 101) < ($1.pct ?? 101) }}
    var message:String { l.message(state) }
    private var timer:Timer?
    private var watcher:Timer?
    private var wakePending=false
    private var wakeRetry:Timer?
    private let presence:()->UInt64
    private let read:()->[String:Any]
    private let log:Logger
    convenience init(){
        self.init(presence:MBPresence,read:MBRead,log:Logger(subsystem:"local.micbar.djiusb",category:"Receiver"))
    }
    init(presence:@escaping ()->UInt64,read:@escaping ()->[String:Any],log:Logger=Logger(.disabled)){
        self.log=log
        self.presence=presence
        self.read=read
    }
    private var session:UInt64=0
    private var notified=Set<String>()
    func start(){
        login=SMAppService.mainApp.status == .enabled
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
    func refresh(afterWake:Bool=false){
        if busy {
            if afterWake {wakePending=true}
            return
        }
        wakeRetry?.invalidate()
        busy=true
        let before=presence()
        if before != session {
            log.notice("USB session changed, receiver present: \(before != 0,privacy:.public)")
            notified.removeAll()
            session=before
        }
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
                self.units=(data["tx"] as? [[String:Any]] ?? []).compactMap { u in
                    guard let id=u["id"] as? Int, let model=u["model"] as? String,
                          let g=u["gauge"] as? Int,let charging=u["charging"] as? Bool else{return nil}
                    return TX(id:id,model:model,gauge:g,charging:charging)
                }
                self.last=Date()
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
        login=SMAppService.mainApp.status == .enabled
        if enabled && !login && info.isEmpty {info="login"}
        if SMAppService.mainApp.status == .requiresApproval { info="login" }
    }
    // Remember intent separately from system authorization. A passive recheck
    // never opens System Settings and never requests additional permissions.
    func syncPermission(interactive:Bool = false) {
        guard !previewOnly, wantsAlerts else {return}
        let token=permissionEpoch
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard self.permissionEpoch == token, self.wantsAlerts else { return }
                let asked = self.prefs.bool(forKey:"alertPromptRequested")
                let route=NoticeAccess.route(settings.authorizationStatus,requested:asked)
                self.applyPermission(route,interactive:interactive)
            }
        }
    }
    private func applyPermission(_ route:NoticeRoute, interactive:Bool) {
        if route == .allow {
            if interactive && !alerts {permissionEpoch += 1}
            watchUntil = .distantPast
            let changed = !alerts
            alerts=true
            needsSettings=false
            if info=="notify" {info=""}
            if changed {checkBattery()}
            return
        }
        alerts=false
        needsSettings=true
        guard interactive else {return}
        watchUntil=Date().addingTimeInterval(180)
        if route == .settings {
            if linkedEpoch != permissionEpoch {showNotificationSettings()}
            return
        }
        let token=permissionEpoch
        prefs.set(true,forKey:"alertPromptRequested")
        // A macOS banner can disappear without a completion callback.
        DispatchQueue.main.asyncAfter(deadline:.now()+8) {
            guard self.permissionEpoch == token, self.wantsAlerts, !self.alerts,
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
            guard self.wantsAlerts && !self.alerts else {return}
            self.needsSettings=true
            if !NoticeAccess.open() { self.info="notify" }
        }
    }
    func setAlerts(_ enabled:Bool){
        guard !previewOnly else {return}
        info=""
        permissionEpoch += 1
        wantsAlerts=enabled
        prefs.set(enabled,forKey:"alerts")
        if !enabled {
            alerts=false;needsSettings=false;watchUntil = .distantPast
            notified.removeAll();return
        }
        syncPermission(interactive:true)
    }
    func checkBattery(){
        guard alerts else{return}
        for t in units where t.pct != nil {
            let key="TX\(t.id)-\(t.model)"
            if !t.low { notified.remove(key);continue }
            guard notified.insert(key).inserted else{continue}
            let note=UNMutableNotificationContent()
            note.title=l("麦克风电量低","Low mic battery")
            note.body=l.tip(t)
            UNUserNotificationCenter.current().add(.init(identifier:key,content:note,trigger:nil)){ error in
                if error != nil { DispatchQueue.main.async {self.info="delivery"} }
            }
        }
    }
}
