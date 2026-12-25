import SwiftUI
import Combine
import UserNotifications
import OSLog

struct MenuContent:View {
    let m:Monitor
    let resize:(CGFloat)->Void
    var body:some View {
        Panel(m:m).fixedSize()
            .onGeometryChange(for:CGFloat.self){$0.size.height} action: {resize($0)}
    }
}

@MainActor
final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate,UNUserNotificationCenterDelegate {
    let m=Monitor(diagnostics: .application())
    var item:NSStatusItem!
    var pop:MenuPanel!
    var host:NSHostingController<MenuContent>!
    var reveal=false
    let settingsSession = SettingsSession()
    private(set) var settingsWindow: SettingsWindow?
    private var lastStyle: Style?
    private var heldWidth: CGFloat = 0
    private var shrinkTimer: Timer?

#if SPARKLE_PREVIEW
    private(set) var updateDot = StatusUpdateDot(frame:.zero)
    private var updateObservation: AnyCancellable?
#endif
    private(set) var buttonReady=false
    func configureItem() {
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        host=NSHostingController(rootView:MenuContent(m:m){ [weak self] height in
            // Apply the height from this SwiftUI layout pass. AppKit's fitting
            // size can still describe the previous page during navigation.
            DispatchQueue.main.async {self?.pop?.resizeContent(height:height)}
        })
        host.sizingOptions = []
        pop=MenuPanel(body:host.view)
        pop.delegate=self
        m.showSettings = { [weak self] in self?.openSettings() }
        m.showPage = { [weak self] page, tx in self?.openSettings(page, device: tx) }
        m.update={ [weak self] in self?.draw() }
        // On macOS 27 even the first read of .button can re-enter AppKit
        // layout as it creates the per-display status item snapshots. There
        // is no public completion callback. Defer only that first access.
        if #available(macOS 27.0, *) {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
                self?.connectButton()
            }
        } else {
            connectButton()
        }
    }
    private func connectButton(attempt: Int = 0){
        guard !buttonReady else { return }
        guard let button=item.button else {
            if attempt < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.connectButton(attempt: attempt + 1)
                }
            }
            return
        }
        button.target=self
        button.action=#selector(toggle)
        button.imagePosition = .imageOnly
        button.sendAction(on:.leftMouseDown)
#if SPARKLE_PREVIEW
        // A separate subview keeps the status icon templated and its width stable.
        let y = button.isFlipped ? 2 : button.bounds.height - 9
        updateDot.frame = NSRect(x:button.bounds.width-8,y:y,width:7,height:7)
        updateDot.autoresizingMask = [.minXMargin, button.isFlipped ? .maxYMargin : .minYMargin]
        updateDot.isHidden = true
        button.addSubview(updateDot)
        updateObservation = Updates.shared.$phase.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.draw() }
#endif
        buttonReady=true
        draw()
        if !m.previewOnly {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.checkStartup() }
        }
        if reveal && !pop.isVisible {toggle(button)}
    }
    private func checkStartup() {
        guard !m.hide || m.state != "absent" else { return }
        guard let button = item.button else { return }
        if button.image == nil || !item.isVisible || button.bounds.width == 0 {
            draw()
        }
#if DEVELOPER_TRIAL
        guard m.diagnostics.enabled else { return }
        let frame = button.window?.frame ?? .zero
        Logger(subsystem: "local.micbar.djiusb", category: "MenuBar")
            .notice("Startup: visible=\(self.item.isVisible), image=\(button.image != nil), width=\(frame.width), height=\(frame.height)")
#endif
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        configureItem()
#if SPARKLE_PREVIEW
        Updates.shared.start()
#endif
        UNUserNotificationCenter.current().delegate=self
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(willSleep),name:NSWorkspace.willSleepNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(wake),name:NSWorkspace.didWakeNotification,object:nil)
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(showAgain),name:Notification.Name("local.micbar.show"),object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(localeChanged),name:NSLocale.currentLocaleDidChangeNotification,object:nil)
        m.start()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { showAgain();return true }
    @objc func showAgain(){
        reveal=true
        guard buttonReady else{return}
        draw()
        if !pop.isVisible,let button=item.button {toggle(button)}
    }
    func openSettings(_ page: SettingsPage = .general, device: TX? = nil) {
        pop.close()
        m.syncLocale()
        m.syncPermission()
        m.syncLogin()
        if let device { settingsSession.choose(device) }
        settingsSession.select(page)
        let window: SettingsWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            window = SettingsWindow(m: m, session: settingsSession)
            settingsWindow = window
            window.delegate = self
        }
        window.title = m.l("麦冲星设置", "MicPulsar Settings")
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.presentWithoutSelectingButton()
        draw()
    }

    private func releaseWidth() {
        shrinkTimer?.invalidate()
        shrinkTimer = nil
        heldWidth = 0
    }

    private func trackStyleChange() {
        defer { lastStyle = m.style }
        guard let lastStyle, lastStyle != m.style, settingsWindow?.isVisible == true else { return }
        heldWidth = max(heldWidth, item.button?.image?.size.width ?? 0)
        shrinkTimer?.invalidate()
        let timer = Timer(timeInterval: 0.55, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.releaseWidth()
                self?.draw()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        shrinkTimer = timer
    }

    @objc func localeChanged(){m.syncLocale()}
    func applicationWillTerminate(_ notification: Notification) {
        m.stopMonitoring()
        m.history.finish()
        m.diagnostics.interrupted(.quit)
        m.diagnostics.flush()
    }
    @objc func willSleep() { m.prepareForSleep() }
    @objc func wake(){m.resumeFromSleep()}
    func applicationDidBecomeActive(_ notification:Notification) { m.syncPermission(); m.syncLogin() }
    func draw(){
        guard buttonReady else{return}
        trackStyleChange()
        settingsWindow?.title = m.l("麦冲星设置", "MicPulsar Settings")
        let dark = item.button?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let renderer=ImageRenderer(content:StatusArt(style:m.style,units:m.units,mark:m.mark,minimumWidth:heldWidth)
            .environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale=3
        let image=renderer.nsImage
        image?.isTemplate = m.units.count < 2 && m.units.first?.low != true
        if let image, image.size.height > 22 {
            image.size=NSSize(width:22*image.size.width/image.size.height,height:22)
        }
        if shrinkTimer != nil { heldWidth = max(heldWidth, image?.size.width ?? 0) }
        var tip=m.units.isEmpty ? m.message:m.units.map { m.description(for: $0) }.joined(separator:"\n")
        if AppBuild.isTrial { tip = "MicPulsar Trial\n" + tip }
#if SPARKLE_PREVIEW
        let phase=Updates.shared.phase
        let inSettings = settingsWindow?.isKeyWindow == true && settingsWindow?.isMiniaturized == false
        settingsSession.showBadge = phase.hasBadge && inSettings && !pop.isVisible
        updateDot.isHidden = !phase.hasBadge || pop.isVisible || inSettings
        if phase.hasBadge { tip += "\n" + m.l("软件更新","Software Update") + " · " + phase.action(m.l) }
#endif
        if let image { item.button?.image=image }
        item.button?.toolTip=tip
        item.button?.setAccessibilityLabel(m.l.product+" · "+tip)
        item.isVisible = reveal || pop.isVisible || !m.hide || m.state != "absent"
    }
    @objc func toggle(_ button:NSButton){
        if pop.isVisible {pop.close();return}
        m.syncLocale()
        if !m.previewOnly { m.refreshIfStale() }
        m.syncPermission()
        if heldWidth > 0 { releaseWidth(); draw() }
        if let window = button.window, let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            let rect = window.convertToScreen(button.convert(button.bounds, to:nil))
            let top = window.frame.height > 0 ? min(rect.minY,visible.maxY) : visible.maxY
            m.panelHeightLimit = max(180, floor(top - visible.minY - 16))
        }
        let home=host.sizeThatFits(in:NSSize(width:Panel.width,height:CGFloat.greatestFiniteMagnitude))
        pop.show(on:button,height:home.height)
#if SPARKLE_PREVIEW
        if pop.isVisible { updateDot.isHidden = true; settingsSession.showBadge = false }
#endif
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === pop {
            reveal = false
        } else if notification.object as? NSWindow === settingsWindow {
            releaseWidth()
            settingsSession.zoom = false
        }
        refreshWindowState()
    }
    func windowDidBecomeKey(_ notification: Notification) { refreshWindowState() }
    func windowDidResignKey(_ notification: Notification) { refreshWindowState() }
    func windowDidMiniaturize(_ notification: Notification) { refreshWindowState() }
    private func refreshWindowState() {
        DispatchQueue.main.async { [weak self] in self?.draw() }
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void){
        completionHandler([.banner,.list])
    }
}
@MainActor func png<V:View>(_ view:V,_ path:String,_ scale:CGFloat=2){
    let render=ImageRenderer(content:view)
    render.scale=scale
    guard let cg=render.cgImage,let data=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else{fatalError("render")}
    try! data.write(to:URL(fileURLWithPath:path))
}
@main struct MicPulsarMain { @MainActor static func main() {
let args=CommandLine.arguments
if args.contains("--read"){
    let data=MBRead()
    print(String(decoding:try! JSONSerialization.data(withJSONObject:data,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self))
    exit(data["state"] as? String == "ok" ? 0:1)
}
let app=NSApplication.shared
if args.contains("--test-ui") {testUI();exit(0)}
if args.contains("--test-anchor") {testAnchor();exit(0)}
if args.count==3 && args[1]=="--icon" {png(AppArt(),args[2],4);exit(0)}
if args.count==3 && args[1]=="--preview" {preview(args[2]);exit(0)}
if let id=Bundle.main.bundleIdentifier,NSRunningApplication.runningApplications(withBundleIdentifier:id).contains(where:{$0.processIdentifier != ProcessInfo.processInfo.processIdentifier}){
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.micbar.show"),object:nil,userInfo:nil,deliverImmediately:true)
    exit(0)
}
let delegate=Delegate()
app.delegate=delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
}}
