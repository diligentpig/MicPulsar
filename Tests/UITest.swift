import SwiftUI
import UserNotifications

@MainActor private func testBatteryDelivery() {
    let m = Monitor(presence: { 1 }, read: { [:] })
    m.previewOnly = true
    m.setAlert(.low, enabled: true)
    m.setAlert(.top, enabled: false)
    m.setThreshold(20)
    m.applyPermission(.allow, interactive: false)
    m.state = "ok"
    let model = "DJI Mic Mini 2"
    func tx(_ slot: Int, _ gauge: Int, _ charging: Bool, _ sn: String? = nil) -> TX {
        let identity = sn.flatMap { DeviceIdentity(["serial": $0], family: .mini2) }
        return TX(id: slot, model: model, gauge: gauge, charging: charging, identity: identity)
    }
    for a in 0...7 {
        for b in 0...7 {
            for flags in 0...3 {
                m.units = [tx(1,a,flags&1 != 0), tx(2,b,flags&2 != 0)]
                let expected = m.units.filter { $0.low }.map { $0.gauge }.max()
                if let expected { precondition(m.focus?.low == true && m.focus?.gauge == expected) }
            }
        }
    }
    let sn = "SAMPLE0000000A"
    let a = tx(1,6,false,sn), moved = tx(2,6,false,sn)
    let b = tx(1,6,false,"SAMPLE0000000B")
    precondition(a.identity?.key == moved.identity?.key && a.identity?.key != b.identity?.key)
    precondition(a.identity?.key != DeviceIdentity(["serial":sn],family:.receiver)?.key)
    precondition(tx(1,6,false).identity == nil)
    var callbacks: [(Error?) -> Void] = []
    m.deliver = { request, done in
        precondition(!request.identifier.contains(sn) && !request.content.body.contains(sn))
        callbacks.append(done)
    }
    func read(_ units: [TX], state: String = "ok") {
        m.units = units
        m.state = state
        m.checkBattery()
    }
    func finish(_ index: Int, fail: Bool = false) {
        callbacks[index](fail ? NSError(domain: "test", code: 1) : nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }
    read([a]); read([a])
    precondition(callbacks.count == 1)
    finish(0,fail:true)
    precondition(m.info == "delivery")
    read([a]); finish(1)
    precondition(m.info.isEmpty)
    read([],state:"timeout")
    read([tx(1,0,false,sn)]); read([a]); read([moved])
    precondition(callbacks.count == 2)
    read([b,moved])
    precondition(callbacks.count == 3)
    read([moved])
    finish(2,fail:true) // callback for disconnected B
    precondition(m.info.isEmpty)
    read([b,moved]); finish(3)
    read([a,tx(2,6,false,"SAMPLE0000000B")])
    precondition(callbacks.count == 4)
    read([tx(1,7,true,sn)]); read([a]); finish(4)
    read([b]); finish(5) // same slot and model, different hardware
    read([],state:"unlinked"); read([b]); finish(6)
    precondition(callbacks.count == 7)

    var state = DeliveryState()
    let now = Date()
    for _ in 0..<3 {
        let token = state.observe([a],lowThreshold:20,top:false,authorized:true,now:now)[0].token
        precondition(state.complete(token,accepted:false,now:now))
    }
    precondition(state.observe([a],lowThreshold:20,top:false,authorized:true,now:now).isEmpty)
    let critical = tx(1,7,false,sn)
    let retry = state.observe([critical],lowThreshold:20,top:false,authorized:true,now:now)[0].token
    precondition(state.complete(retry,accepted:false,now:now))
    precondition(state.observe([critical],lowThreshold:20,top:false,authorized:true,now:now).isEmpty)
    precondition(state.observe([critical],lowThreshold:20,top:false,authorized:true,now:now.addingTimeInterval(901)).count == 1)
    print("PASS: 256 focus combinations, identity, slot swaps, reconnects, failed alerts, backoff and stale callbacks")
}

@MainActor private func testNotificationRules() {
    let first = "SAMPLE0000000A", second = "SAMPLE0000000B"
    func mic(_ slot: Int, _ gauge: Int, _ charging: Bool, _ serial: String? = nil) -> TX {
        TX(id: slot, model: "DJI Mic Mini 2", gauge: gauge, charging: charging,
           identity: serial.flatMap { DeviceIdentity(["serial": $0], family: .mini2) })
    }
    precondition(TX.thresholds == [5, 20, 40])
    for invalid in [-1, 0, 15, 30, 85] { precondition(TX.restoredThreshold(invalid) == 20) }
    for level in TX.thresholds {
        precondition(TX.restoredThreshold(level) == level)
        for gauge in 0...7 {
            for charging in [true, false] {
                var state = DeliveryState()
                let tx = mic(1, gauge, charging)
                let notices = state.observe([tx], lowThreshold: level, top: true, authorized: true)
                let shouldAlert = !charging && (tx.pct ?? 101) <= level
                precondition(notices.map(\.kind) == (shouldAlert ? [.low] : []))
            }
        }
    }

    var state = DeliveryState()
    func events(_ units: [TX], threshold: Int? = 20, top: Bool = true) -> [DeliveryState.Batch] {
        state.observe(units, lowThreshold: threshold, top: top, authorized: true)
    }
    let a = mic(1, 2, true, first), b = mic(2, 3, true, second)
    let fullA = mic(1, 1, true, first), fullB = mic(2, 1, true, second)
    let lowA = mic(1, 6, false, first), lowB = mic(2, 7, false, second)
    // A first reading at 100%, a gap, an offline rise, or a new device is not a charge event.
    precondition(events([fullA]).isEmpty)
    for gap in [[], [mic(1, 0, true, first)], [mic(1, 2, false, first)],
                [mic(1, 1, false, first)], [mic(1, 2, true, second)]] {
        precondition(events([a]).isEmpty && events(gap).isEmpty && events([fullA]).isEmpty)
    }
    precondition(events([a]).isEmpty)
    state.interruptCharging()
    precondition(events([fullA]).isEmpty)
    precondition(events([a,b]).isEmpty)
    let group = events([fullA,fullB])
    precondition(group.count == 1 && group[0].kind == .top && group[0].units.count == 2)
    precondition(events([fullA,fullB]).isEmpty)
    precondition(state.complete(group[0].token, accepted: true))
    precondition(events([a,b]).isEmpty && events([fullA,fullB]).isEmpty)
    let low = events([lowA,lowB])
    precondition(low.count == 1 && low[0].kind == .low && low[0].units.count == 2)
    precondition(events([lowA,b]).isEmpty)
    precondition(state.complete(low[0].token, accepted: false))
    let mixed = events([lowA,fullB])
    precondition(mixed.map(\.kind) == [.low,.top] && mixed.allSatisfy { $0.units.count == 1 })
    state.disable(.low)
    precondition(!state.complete(mixed[0].token, accepted: false))
    precondition(state.complete(mixed[1].token, accepted: false))
    let retry = events([lowA,fullB], threshold: nil)
    precondition(retry.count == 1 && retry[0].kind == .top)
    precondition(state.complete(retry[0].token, accepted: true))
    precondition(events([lowA,fullB], threshold: nil).isEmpty)
    precondition(events([a]).isEmpty)
    let swapped = events([mic(1, 1, true, second), mic(2, 1, true, first)])
    precondition(swapped.count == 1 && swapped[0].units.map(\.id) == [2])

    // Simulate a permission change and inspect real notification payloads without sending them.
    let m = Monitor()
    m.previewOnly = true
    m.language = .english
    m.setAlert(.low, enabled: true)
    m.setAlert(.top, enabled: true)
    m.setThreshold(5)
    m.setThreshold(30)
    precondition(m.threshold == 5)
    m.applyPermission(.settings, interactive: false)
    m.state = "ok"
    var notes: [UNNotificationContent] = []
    m.deliver = { request, done in
        precondition(!request.content.body.contains(first) && !request.content.body.contains(second))
        notes.append(request.content)
        done(nil)
    }
    m.units = [lowA,lowB]
    m.rename(lowA, to: "Left")
    m.rename(lowB, to: "Right")
    m.checkBattery()
    precondition(m.needsSettings && notes.isEmpty)
    m.setThreshold(20)
    m.applyPermission(.allow, interactive: false)
    precondition(!m.needsSettings && notes.count == 1)
    precondition(notes[0].body.contains("TX1 · Left") && notes[0].body.contains("TX2 · Right"))
    m.setAlert(.low, enabled: false)
    m.units = [a]; m.checkBattery()
    m.units = []; m.state = "timeout"; m.checkBattery()
    m.state = "ok"; m.units = [fullA]; m.checkBattery()
    precondition(notes.count == 1)
    m.units = [a]; m.checkBattery()
    m.language = .chinese
    m.units = [fullA]; m.checkBattery()
    precondition(notes.count == 2 && notes[1].title.contains("最高档"))
    precondition(notes[1].body == "Left · 约 100%")
    m.setAlert(.top, enabled: false)
    m.applyPermission(.settings, interactive: false)
    precondition(!m.needsSettings)
    print("PASS: 48 threshold cases, charge transitions, gaps, swaps, grouped callbacks, independent toggles and permission recovery")
}

@MainActor private func testPanelRefresh() {
    let sn = "SAMPLE0000000A"
    let rx = ["serial":"SAMPLE0000000R","firmware":"02.03.08.04"]
    var tx: [String:Any] = ["id":1,"model":"DJI Mic Mini 2","gauge":3,"charging":false,
                           "serial":sn,"firmware":"02.03.11.00"]
    let first: [String:Any] = ["state":"ok","tx":[tx],"receiver":rx]
    tx["gauge"] = 0
    var responses: [[String:Any]] = [first,["state":"ok","tx":[tx]],["state":"timeout"],
                                     ["state":"absent"],["state":"unlinked","receiver":rx]]
    var presence: UInt64 = 12
    let m = Monitor(presence:{ presence },read:{responses.removeFirst()})
    func waitForRead() {
        let deadline = Date().addingTimeInterval(2)
        while m.busy && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
        precondition(!m.busy)
    }
    m.refreshIfStale(); m.refreshIfStale(); waitForRead()
    let success = m.lastSuccess!
    precondition(m.receiver?.serial == rx["serial"] && m.receiver?.firmware == rx["firmware"])
    precondition(m.units.first?.identity?.firmware == "02.03.11.00")
    m.refreshIfStale(now:success.addingTimeInterval(60))
    precondition(!m.busy && responses.count == 4)
    m.refreshIfStale(now:success.addingTimeInterval(61)); waitForRead()
    precondition(m.previousReading(for:m.units[0]) == success && m.lastSuccess == success)
    m.refreshIfStale(now:m.lastAttempt!.addingTimeInterval(1))
    precondition(!m.busy)
    m.refreshIfStale(now:m.lastAttempt!.addingTimeInterval(6)); waitForRead()
    precondition(m.state == "timeout" && m.lastSuccess == success && m.lastAttempt! > success)
    presence = 0
    m.refreshIfStale(); waitForRead()
    precondition(m.receiver == nil && m.units.isEmpty && m.lastSuccess == success)
    presence = 55
    m.refreshIfStale(); waitForRead()
    precondition(m.lastSuccess == nil && m.receiver?.serial == rx["serial"] && responses.isEmpty)
    print("PASS: stale panel, coalesced reads, partial readings, last successful update and USB replacement")
}
import UserNotifications
// Completions arrive on the main queue, so the wake below always overlaps read 1.
@MainActor private func testWakeRefresh() {
    var responses:[[String:Any]]=[
        ["state":"unlinked"], ["state":"timeout"],
        ["state":"ok","tx":[["id":1,"model":"DJI Mic Mini 2","gauge":3,"charging":false]]]
    ]
    let monitor=Monitor(presence:{42},read:{responses.removeFirst()})
    var states=[String]()
    monitor.update={ [unowned monitor] in states.append(monitor.state) }
    monitor.refresh()
    monitor.refresh(afterWake:true)
    monitor.refresh(afterWake:true)
    var attempts=0
    let silent=Monitor(presence:{42},read:{attempts+=1;return ["state":"timeout"]})
    silent.refresh(afterWake:true)
    var manualReads=0
    let manual=Monitor(presence:{42},read:{manualReads+=1;return ["state":"timeout"]})
    manual.update={ [unowned manual] in if manualReads==1 {manual.refresh()} }
    manual.refresh(afterWake:true)
    RunLoop.main.run(until:Date().addingTimeInterval(6.5))
    precondition(states==["timeout","ok"] && monitor.focus?.gauge==3 && !monitor.busy)
    precondition(attempts==2 && !silent.busy && manualReads==2 && !manual.busy)
    print("PASS: same-session wake, stale result discarded, bounded retry and manual refresh")
}

@MainActor private func testDeviceNames() {
    precondition(SettingsPage.allCases == [.general, .appearance, .notifications, .history, .devices, .about])
    let m = Monitor()
    m.previewOnly = true
    let session = SettingsSession()
    let pair = samplePair()
    m.units = pair
    session.choose(pair[0])
    m.rename(pair[0], to: " First ")
    m.rename(pair[1], to: "First")
    let swapped = [TX(id: 1, model: pair[1].model, gauge: 6, charging: false, identity: pair[1].identity),
                   TX(id: 2, model: pair[0].model, gauge: 3, charging: true, identity: pair[0].identity)]
    m.units = swapped
    precondition(session.current(in: swapped)?.id == 2)
    m.rename(swapped[1], to: "Second")
    precondition(m.name(swapped[0]) == "First" && m.name(pair[0]) == "Second")
    precondition(m.description(for: swapped[1]).contains("TX2 · Second"))
    m.units = [swapped[0]]
    m.rename(pair[0], to: "stale")
    precondition(m.name(pair[0]) == "Second" && !m.description(for: swapped[0]).contains("TX1"))
    m.rename(swapped[0], to: "")
    precondition(m.name(swapped[0]) == pair[1].model)
    let unknown = unit(1)
    m.units = [unknown]
    m.rename(unknown, to: "Incorrect")
    precondition(m.name(unknown) == unknown.model)
    for style in Style.allCases {
        let icon = ImageRenderer(content: Bar(style: style, units: pair)).nsImage!
        precondition(icon.size.height == 22 && icon.size.width < 130)
        let alarm = TX(id: 2, model: unknown.model, gauge: 7, charging: false)
        precondition(alarm.critical && !pair[0].critical)
        let critical = ImageRenderer(content: Bar(style: style, units: [pair[0],alarm])).nsImage!
        precondition(critical.size.height == 22 && critical.tiffRepresentation != icon.tiffRepresentation)
    }
    print("PASS: six pages, names, reset, identity swap, stale editor, dual styles and 5% warning")
}

@MainActor func testUI() {
    do { try testHistory() } catch { fatalError("History tests failed: \(error)") }
    testDeviceNames()
    testBatteryDelivery()
    testNotificationRules()
    testPanelRefresh()
    testWakeRefresh()
    let m=Monitor()
    m.previewOnly=true
#if SPARKLE_PREVIEW
    precondition(Updates.shared.responds(to:NSSelectorFromString("feedURLStringForUpdater:")))
    let feed = URL(string:"https://example.org/main/appcast.xml")!
    func checkFeed(_ language: Language, _ system: [String], _ expected: String) {
        m.preferred = system
        m.language = language
        let actual = Updates.notesFeed(feed, labels:m.l)
        precondition(actual.absoluteString == "https://example.org/main/appcast.\(expected).xml")
    }
    checkFeed(.chinese, ["en-US"], "zh")
    checkFeed(.english, ["zh-Hans"], "en")
    checkFeed(.system, ["zh-Hant", "en-US"], "zh")
    checkFeed(.system, ["en-US", "zh-Hans"], "en")
    checkFeed(.system, ["de-DE"], "en")
    m.preferred = Locale.preferredLanguages
    print("PASS: update notes use the app language, including system and fallback")
#endif
    let host=NSHostingController(rootView:Panel(m:m))
    host.sizingOptions=[.preferredContentSize,.intrinsicContentSize]
    var count=0, menuCount=0
    precondition(Mark.allCases == [.solid,.wave,.line,.radio,.pulsar])
    for (index,mark) in Mark.allCases.enumerated() {
        precondition(mark.rawValue == index)
        for zh in [true,false] {
            let name = Labels(zh:zh).mark(mark)
            let size = (name as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:11,weight:.semibold)])
            precondition(size.width <= (Panel.width-32-20)/5-6)
        }
    }
    precondition(Labels(zh:true).product == "麦冲星" && Labels(zh:false).product == "MicPulsar")
    let isTrial = Bundle.main.bundleIdentifier == "local.micbar.phasetwo"
    precondition(Bundle.main.object(forInfoDictionaryKey:"CFBundleName") as? String == (isTrial ? "MicPulsar Trial" : "MicPulsar"))
    let art = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }
    precondition(art?.representations.contains { $0.pixelsWide == 1024 } == true)
    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
    precondition(version.range(of: #"^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}\z"#, options:.regularExpression) != nil,
                 "Expected a MAJOR.MINOR.PATCH release version, got '\(version)'")
    precondition(Style.allCases == [.ring,.digits,.stack])
    precondition(Style.restored(nil) == .ring)
    precondition(Style.restored(0) == .digits && Style.restored(1) == .ring && Style.restored(2) == .stack)
    precondition(NoticeAccess.route(.notDetermined,requested:false) == .ask)
    precondition(NoticeAccess.route(.notDetermined,requested:true) == .settings)
    precondition(NoticeAccess.route(.denied,requested:false) == .settings)
    precondition(NoticeAccess.route(.denied,requested:true) == .settings)
    precondition(NoticeAccess.route(.authorized,requested:true) == .allow)
    precondition(NoticeAccess.target.query == (isTrial ? "id=local.micbar.phasetwo" : "id=local.micbar.djiusb"))
    precondition(NSWorkspace.shared.urlForApplication(toOpen:NoticeAccess.target) != nil)
    print("Notification link:",NoticeAccess.target)
    precondition(Monitor.refreshInterval(0) == 120 && Monitor.refreshInterval(999) == 120)
    for seconds in [30, 60, 120, 300] { precondition(Monitor.refreshInterval(seconds) == seconds) }
    for gauge in 0...7 {
        for charging in [true, false] {
            let unit = TX(id: 1, model: "DJI Mic Mini 2", gauge: gauge, charging: charging)
            precondition(unit.low == (!charging && gauge >= 6))
        }
    }
#if SPARKLE_PREVIEW
    precondition(Bundle.main.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool == true)
    precondition(Bundle.main.object(forInfoDictionaryKey: "SUAutomaticallyUpdate") as? Bool == false)
    var progress = DownloadProgress()
    progress.append(1)
    precondition(progress.percentage == nil)
    progress.total = 1000
    progress.append(419)
    precondition(progress.percentage == 42)
    progress.total = 500
    precondition(progress.percentage == 84)
    progress.append(80)
    precondition(progress.percentage == 100)
    progress.append(10)
    precondition(progress.percentage == nil)
    for percent in 1...100 {
        var sample = DownloadProgress(total: 100)
        sample.append(UInt64(percent))
        precondition(sample.percentage == percent)
    }
    print("PASS: automatic checks on, downloads off, cumulative and unknown download sizes")
#endif
    for style in Style.allCases {
        for unit in [TX(id:1,model:"DJI Mic Mini 2",gauge:1,charging:true),TX(id:1,model:"DJI Mic Mini 2",gauge:7,charging:false),nil] {
            for symbol in Mark.allCases {
                let natural = ImageRenderer(content: StatusArt(style:style,units:unit.map { [$0] } ?? [],mark:symbol,minimumWidth:0))
                let held = ImageRenderer(content: StatusArt(style:style,units:unit.map { [$0] } ?? [],mark:symbol,minimumWidth:60))
                natural.scale=3; held.scale=3
                let size=natural.nsImage!.size
                precondition(size.height==22 && size.width <= 78 && size.width > 10)
                precondition(abs(held.nsImage!.size.width - max(60, size.width)) < 0.5)
            }
        }
    }
    let names=["DJI Mic Mini","DJI Mic Mini 2","DJI Mic Mini 2S","DJI Mic 3"]
    precondition(Language.system.usesChinese(["zh-Hans-CN","en-US"]))
    precondition(Language.system.usesChinese(["fr-FR","zh-Hant"]))
    precondition(!Language.system.usesChinese(["en-GB","zh-Hans"]))
    precondition(!Language.system.usesChinese(["de-DE"]))
    for lang in [Language.chinese,.english] {
    m.language=lang
    precondition(m.l.zh == (lang == .chinese))
    for style in Style.allCases {
        m.style=style
        for slotCount in [0,1,2,4] {
            m.state=slotCount==0 ? "unlinked":"ok"
            m.units=(0..<slotCount).map{TX(id:$0+1,model:names[($0+style.rawValue)%4],gauge:6-$0,charging:$0==2)}
            for mark in Mark.allCases {
                menuCount+=1
                m.mark=mark
                let image=ImageRenderer(content:Bar(style:m.style,units:m.units,mark:mark)).nsImage!
                precondition(image.size.height<=22 && image.size.width>10)
            }
            precondition(m.focus?.id == (slotCount == 0 ? nil : 1))
            for finish in Finish.allCases {
                m.finish = finish
                host.rootView = Panel(m: m)
                RunLoop.main.run(until:Date().addingTimeInterval(0.025))
                let size = host.sizeThatFits(in: NSSize(width: Panel.width, height: CGFloat.greatestFiniteMagnitude))
                precondition(size.width == Panel.width && size.height > 100 && size.height < 610)
                if slotCount == 4 { precondition(size.height > 350) }
                count += 1
            }
        }
    }
    }
    let sample = Home(m:m, preview: samplePair()).units
    precondition(sample.count == 2 && sample[0].pct == 70 && sample[1].pct == 20 && m.units.count == 4)
    m.language = .system
    m.preferred=["zh-CN"]
    precondition(m.l.zh && m.l.alternateName == "MicPulsar")
    m.preferred=["en-US"]
    precondition(!m.l.zh && m.l.alternateName == "麦冲星")
    print("PASS: \(count) battery layouts, \(menuCount) menu images, dual preview, language fallback")
}

private func samplePair() -> [TX] {
    [TX(id: 1, model: "DJI Mic Mini 2", gauge: 3, charging: true,
        identity: DeviceIdentity(["serial": "SAMPLE0000000A", "firmware": "02.03.11.00"], family: .mini2)),
     TX(id: 2, model: "DJI Mic Mini 2", gauge: 6, charging: false,
        identity: DeviceIdentity(["serial": "SAMPLE0000000B", "firmware": "02.03.11.00"], family: .mini2))]
}

private func unit(_ index: Int) -> TX {
    TX(id: 1, model: ["DJI Mic Mini","DJI Mic Mini 2","DJI Mic Mini 2S"][index], gauge: 3, charging: false)
}

@MainActor private func capture(_ window: NSWindow, _ path: String) {
    let view = window.contentView!
    window.displayIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath:path))
}

// Render native controls using a real host rather than ImageRenderer placeholders.
@MainActor func preview(_ file:String) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let history = BatteryHistory(url: directory.appendingPathComponent("preview.sqlite3"))
    let m = Monitor(presence: { 0 }, read: { [:] }, history: history)
    defer { history.finish(); try? FileManager.default.removeItem(at: directory) }
    history.start()
    let day = Calendar.current.startOfDay(for: Date())
    for back in 1...28 where back % 5 != 0 {
        let start = day.addingTimeInterval(Double(-back * 86400 + 32400))
        let length = 20 + back * 7 % 16
        for i in 0...length {
            let sample = TX(id: 1, model: "DJI Mic Mini 2", gauge: 1 + 5*i/length,
                            charging: false, identity: samplePair()[0].identity)
            history.capture([sample], state: "ok", at: start.addingTimeInterval(Double(i*300)),
                            interval: 300, generation: history.generation)
        }
        history.interrupt("unlinked")
    }
    m.previewOnly = true
    m.style = .ring; m.mark = .wave; m.finish = .graphite
    m.units = [unit(1)]; m.state = "ok"
    m.setAlert(.low, enabled: true)
    m.setAlert(.top, enabled: false)
    m.setThreshold(20)
    m.applyPermission(.allow, interactive: false)
    let session = SettingsSession()
    let window = SettingsWindow(m: m, session: session)
    window.orderFrontRegardless()
    defer { window.close() }
    func snapshot(_ name: String) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.21))
        capture(window, file + name + ".png")
    }
    for lang in [Language.chinese, .english] {
        let suffix = lang == .chinese ? "-ZH" : "-EN"
        m.language = lang
        m.hide = false
        window.appearance = NSAppearance(named: .aqua)
        session.select(.general)
        snapshot(suffix)
        session.select(.appearance)
        m.units = [unit(1)]
        snapshot(suffix + "-Appearance")
        m.units = samplePair()
        m.style = .digits
        window.appearance = NSAppearance(named: .darkAqua)
        snapshot(suffix + "-Dual")
        m.rename(m.units[0], to: lang == .chinese ? "采访主麦" : "Interview mic")
        session.select(.devices)
        snapshot(suffix + "-DevicesDual")
        m.units = [m.units[0]]
        window.appearance = NSAppearance(named: .aqua)
        snapshot(suffix + "-Devices")
        session.select(.notifications)
        snapshot(suffix + "-Notifications")
        m.units = samplePair()
        m.setAlert(.top, enabled: true)
        m.setThreshold(40)
        window.appearance = NSAppearance(named: .darkAqua)
        snapshot(suffix + "-NotificationsDual")
        m.setAlert(.top, enabled: false)
        m.setThreshold(20)
        m.units = [m.units[0]]
        window.appearance = NSAppearance(named: .aqua)
        session.select(.history)
        snapshot(suffix + "-History")
        window.setContentSize(NSSize(width: 690, height: 490))
        snapshot(suffix + "-HistoryNarrow")
        window.setContentSize(SettingsWindow.initialSize)
        m.style = .ring
        m.units = [unit(1)]
        window.appearance = NSAppearance(named: .aqua)
        session.select(.about)
        snapshot(suffix + "-About")
        session.select(.general)
#if SPARKLE_PREVIEW
        Updates.shared.phase = .available("1.3.4")
        snapshot(suffix + "-Update")
        Updates.shared.beginDownload(length: 1000)
        Updates.shared.received(420)
        snapshot(suffix + "-Download")
        Updates.shared.phase = .idle
#endif
        png(Panel(m:m).background(Color(white:0.98)).environment(\.colorScheme, .light), file + suffix + "-Battery.png")
    }
}

// Use the same status item, popover, hosting controller and draw path as the app.
// No live USB reads, permission prompts or defaults writes.
@MainActor func testAnchor(){
    let delegate=Delegate()
    let m=delegate.m
    m.previewOnly=true
    m.language = .english
    m.mark = .pulsar
    m.style = Style(rawValue:Int(CommandLine.arguments.last ?? "") ?? 1) ?? .ring
    m.units=[unit(1)]
    delegate.configureItem()
    defer {NSStatusBar.system.removeStatusItem(delegate.item)}
    func step(_ delay:Double) {RunLoop.main.run(until:Date().addingTimeInterval(delay))}
    if #available(macOS 27.0, *) {
        // A result can arrive before AppKit finishes creating the status item.
        m.update()
        precondition(!delegate.buttonReady)
    }
    let deadline=Date().addingTimeInterval(2)
    while !delegate.buttonReady && Date()<deadline {step(0.02)}
    precondition(delegate.buttonReady)
    step(0.2)
    let button=delegate.item.button!
    precondition(button.action == #selector(Delegate.toggle) && button.image != nil)
    // AppKit can give the status item a zero-height window while the bar is hidden.
    let simulated=button.window?.frame.height==0
    let screen=NSScreen.main!.visibleFrame
    let frame=NSRect(x:screen.midX,y:screen.maxY-30,width:button.bounds.width,height:22)
    let bar=NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:true)
    let trigger:NSButton
    if simulated {
        print("Testing with simulated menu bar placement")
        trigger=NSButton(frame:bar.contentView!.bounds)
        trigger.autoresizingMask=[.width,.height]
        trigger.target=button.target
        trigger.action=button.action
        bar.contentView!.addSubview(trigger)
        bar.orderFrontRegardless()
    } else {trigger=button}
    defer {bar.orderOut(nil)}
    func click(){trigger.performClick(nil)}
    func checkArrow(){
        let rect=trigger.window!.convertToScreen(trigger.convert(trigger.bounds,to:nil))
        let tip=delegate.pop.frame.minX+delegate.pop.arrowX
        let material=delegate.pop.contentView as! NSVisualEffectView
        let mask=material.maskImage!
        let bitmap=NSBitmapImageRep(data:mask.tiffRepresentation!)!
        let scale=CGFloat(bitmap.pixelsWide)/mask.size.width
        let row=Int(4*scale)
        let pixels=(0..<bitmap.pixelsWide).filter {bitmap.colorAt(x:$0,y:row)!.alphaComponent>0.5}
        precondition(!pixels.isEmpty && CGFloat(pixels.count)<20*scale)
        let renderedX=CGFloat(pixels.first!+pixels.last!+1)/(2*scale)
        precondition(abs(renderedX-delegate.pop.arrowX)<=0.5)
        precondition(abs(tip-rect.midX)<=0.5)
    }
    let compact=button.image!.size.width
#if SPARKLE_PREVIEW
    let updates = Updates.shared
    for selector in ["updater:didFindValidUpdate:", "updater:userDidMakeChoice:forUpdate:state:",
                     "updater:willDownloadUpdate:withRequest:", "updater:willInstallUpdateOnQuit:immediateInstallationBlock:",
                     "standardUserDriverWillHandleShowingUpdate:forUpdate:state:"] {
        precondition(updates.responds(to:NSSelectorFromString(selector)), "Missing Sparkle callback: \(selector)")
    }
    precondition(delegate.updateDot.isHidden)
    updates.phase = .available("1.3.4")
    step(0.1)
    let dot = delegate.updateDot
    print("Badge bounds",button.bounds,dot.frame)
    precondition(!dot.isHidden && dot.hitTest(.zero) == nil && dot.superview === button)
    precondition(button.image!.size.width == compact && button.bounds.width == frame.width)
    if button.bounds.height >= 9 { precondition(button.bounds.contains(dot.frame)) }
#endif
    click()
    step(0.5)
#if SPARKLE_PREVIEW
    precondition(dot.isHidden)
#endif
    guard let window=delegate.host.view.window,window.isVisible else {print("No visible test window");exit(2)}
    precondition(button.image!.size.width==compact && button.bounds.width==frame.width)
    click()
    step(0.1)
    precondition(!delegate.pop.isVisible)
#if SPARKLE_PREVIEW
    precondition(!dot.isHidden)
    updates.phase = .idle
    step(0.08)
    precondition(dot.isHidden)
#endif
    precondition(button.image!.size.width==compact && button.bounds.width==frame.width)
    click()
    step(0.15)
    guard let window=delegate.host.view.window,window.isVisible else {exit(2)}
    checkArrow()
    let initial=window.frame
    var maxX:CGFloat=0, maxTop:CGFloat=0, samples=0
    print("Initial",initial)
    for i in 0..<18 {
        m.units = (0..<[1,2,4][i%3]).map { TX(id:$0+1,model:"DJI Mic Mini 2",gauge:3+$0,charging:false) }
        delegate.draw()
        if simulated {
            var f = frame
            f.origin.x += i.isMultiple(of: 2) ? 5 : -5
            bar.setFrame(f,display:true)
        }
        for _ in 0..<10 {
            step(0.01)
            let f=window.frame
            maxX=max(maxX,abs(f.minX-initial.minX),abs(f.maxX-initial.maxX))
            maxTop=max(maxTop,abs(f.maxY-initial.maxY))
            samples+=1
            precondition(window.isVisible)
        }
        checkArrow()
        let reference=ImageRenderer(content:Home(m:m)).nsImage!.size
        let body=delegate.host.view
        let actual=window.convertToScreen(body.convert(body.bounds,to:nil))
        precondition(abs(actual.height-reference.height)<1 && actual.width==Panel.width)
        precondition(window.frame.contains(actual) && body.visibleRect.contains(body.bounds))
        precondition(window.frame.height==actual.height+10)
        precondition((window.contentView as! NSVisualEffectView).maskImage?.size==window.frame.size)
    }
    print("Samples",samples,"max horizontal drift",maxX,"max top drift",maxTop)
    precondition(maxX<=0.5 && maxTop<=0.5)
    m.panelHeightLimit=300
    step(0.2)
    precondition(window.frame.height==310)
    m.units=[unit(1)]
    delegate.draw()
    step(0.15)
    precondition(button.image!.size.width == compact)
    m.showSettings()
    step(0.45)
    guard let settings=delegate.settingsWindow else { fatalError("Missing settings window") }
    let session = delegate.settingsSession
    precondition(settings.isVisible && !delegate.pop.isVisible && session.page == .general)
    precondition(settings.frame.size == SettingsWindow.initialSize)
    precondition(settings.firstResponder === settings, "Settings selected an initial button")
    settings.selectNextKeyView(nil)
    step(0.1)
    precondition(settings.firstResponder !== settings, "Keyboard navigation did not reach settings")
    settings.clearButtonFocus()
    print("PASS: initial window focus, keyboard navigation and pointer focus reset")
    let settingsFrame = settings.frame
    for page in SettingsPage.allCases {
        session.select(page)
        step(0.12)
        precondition(settings.frame == settingsFrame && button.image!.size.width == compact)
    }
    session.zoom = true
    step(0.12)
    settings.cancelOperation(nil)
    precondition(settings.isVisible && !session.zoom)
    session.select(.appearance)
    for style in [Style.digits, .ring, .stack, .digits, .stack, .ring] {
        let previous = button.image!.size.width
        m.style = style
        delegate.draw()
        step(0.045)
        precondition(button.image!.size.width >= previous - 0.5)
    }
    step(0.65)
    let ringWidth=button.image!.size.width
    precondition(ringWidth < 30)
    for mark in Mark.allCases {
        for finish in Finish.allCases {
            m.mark = mark
            m.finish = finish
            delegate.draw()
            step(0.025)
            precondition(button.image!.size.width == ringWidth && m.units.count == 1)
        }
    }
    print("PASS: settings, zoom, compact width after burst and live preview")
#if SPARKLE_PREVIEW
    for phase: UpdatePhase in [.available("1.3.4"), .downloading, .ready, .idle] {
        updates.phase = phase
        step(0.10)
        precondition(settings.frame == settingsFrame)
        precondition(delegate.settingsSession.showBadge == (phase.hasBadge && settings.isKeyWindow))
    }
    print("PASS: Sparkle callbacks and badge handoff")
#endif
    for width in [690, 940] {
        let size=NSSize(width:width,height:width==690 ? 436:582)
        settings.setFrame(NSRect(origin:settingsFrame.origin,size:size),display:true)
        for language in [Language.english, .chinese] {
            m.language=language
            for page in SettingsPage.allCases {
                session.select(page)
                step(0.08)
                precondition(settings.contentView?.bounds.size == size && settings.frame.size == size)
            }
        }
    }
    click()
    step(0.16)
    precondition(delegate.pop.isVisible)
    m.showSettings()
    step(0.2)
    precondition(delegate.settingsWindow === settings && !delegate.pop.isVisible && session.page == .general)
    settings.performClose(nil)
    step(0.3)
    precondition(!settings.isVisible && delegate.item.isVisible)
    click()
    step(0.15)
    precondition(delegate.pop.isVisible && button.image!.size.width == ringWidth)
    precondition(delegate.pop.firstResponder === delegate.pop, "Panel selected an initial button")
    delegate.pop.cancelOperation(nil)
    precondition(!delegate.pop.isVisible)
    print("PASS: single settings window, two sizes × two languages × six tabs, close, reopen, Escape and arrow")
}
