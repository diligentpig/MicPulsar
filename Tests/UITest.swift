import SwiftUI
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

@MainActor func testUI() {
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
    precondition(Bundle.main.object(forInfoDictionaryKey:"CFBundleName") as? String == "MicPulsar")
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
    precondition(NoticeAccess.target.query == "id=local.micbar.djiusb")
    precondition(NSWorkspace.shared.urlForApplication(toOpen:NoticeAccess.target) != nil)
    print("Notification link:",NoticeAccess.target)
    var editSize=Set<String>()
    for style in Style.allCases {
        for unit in [TX(id:1,model:"DJI Mic Mini 2",gauge:1,charging:true),TX(id:1,model:"DJI Mic Mini 2",gauge:7,charging:false),nil] {
            for symbol in Mark.allCases {
            let editing=ImageRenderer(content:StatusArt(style:style,tx:unit,mark:symbol,expanded:true))
            let closed=ImageRenderer(content:StatusArt(style:style,tx:unit,mark:symbol,expanded:false))
            editing.scale=3; closed.scale=3
            let size=editing.nsImage!.size
            print("Footprint",style,size,closed.nsImage!.size)
            precondition(size.width==78 && size.height==22 && closed.nsImage!.size.width<=size.width)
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
                let image=ImageRenderer(content:Bar(style:m.style,tx:m.focus,mark:mark)).nsImage!
                precondition(image.size.height<=22 && image.size.width>10)
            }
            var aboutSize = NSSize.zero
            for screen in [Screen.home,.settings,.icons,.about,.artwork] {
                m.screen=screen
                m.finish=Finish.allCases[(slotCount+style.rawValue)%3]
                host.rootView=Panel(m:m)
                RunLoop.main.run(until:Date().addingTimeInterval(0.065))
                host.view.layoutSubtreeIfNeeded()
                let size=host.view.fittingSize
                if screen == .about {aboutSize = size}
                if screen == .artwork {precondition(size == aboutSize)}
                if screen == .settings {
                    editSize.insert(NSStringFromSize(size))
                }
                print(style.label,slotCount,screen,size)
                let expected=Panel.width
                precondition(abs(size.width-expected)<1 && size.height>100 && size.height<610 && (slotCount != 4 || screen != .home || size.height>350))
                count+=1
            }
        }
    }
    }
    precondition(editSize.count == 1)
    m.language = .system
    m.preferred=["zh-CN"]
    precondition(m.l.zh)
    m.preferred=["en-US"]
    precondition(!m.l.zh)
    print("PASS: \(count) native layouts, \(menuCount) menu images, language fallback")
}

private let products=["DJI Mic Mini","DJI Mic Mini 2","DJI Mic Mini 2S"]
private func unit(_ index:Int)->TX {TX(id:1,model:products[index],gauge:3,charging:false)}
@MainActor func preview(_ file:String) {
    for lang in [Language.chinese,.english] {
        let zh=lang == .chinese
        let models=[Screen.home,.settings,.about,.icons,.artwork].map { screen -> Monitor in
            let m=Monitor();m.previewOnly=true;m.screen=screen;m.style = .ring
            m.mark = .pulsar;m.finish = .graphite;m.units=[unit(1)];m.alerts=true;m.state="ok"
            m.language=lang
            return m
        }
        let names=zh ? ["首屏","设置","关于"]:["Battery","Settings","About"]
        let view=HStack(alignment:.top,spacing:18){
            ForEach(0..<3,id:\.self){i in
                VStack(spacing:12){
                    Text(names[i]).font(.system(size:15,weight:.semibold))
                    if i==0 {
                        HStack(spacing:15){
                            Image(systemName:"battery.75percent").font(.system(size:16))
                            Bar(style:.ring,tx:unit(1),mark:.pulsar).padding(.horizontal,6).padding(.vertical,3).background(.black.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
                            Image(systemName:"wifi").font(.system(size:14))
                            Text("11:06").font(.system(size:13,weight:.medium))
                        }.frame(width:Panel.width,height:34).background(.white.opacity(0.55),in:RoundedRectangle(cornerRadius:10))
                    }
                    Panel(m:models[i]).background(Color(white:0.98),in:RoundedRectangle(cornerRadius:18)).shadow(color:.black.opacity(0.12),radius:10,y:5)
                }
            }
        }.padding(24).background(LinearGradient(colors:[Color(red:0.87,green:0.94,blue:0.96),Color(red:0.75,green:0.84,blue:0.89),Color(red:0.83,green:0.86,blue:0.94)],startPoint:.topLeading,endPoint:.bottomTrailing)).environment(\.colorScheme,.light)
        png(view,file+(zh ? "-ZH":"-EN")+".png")
#if SPARKLE_PREVIEW
        // The production feed has no newer release during local development.
        Updates.shared.phase = .available("1.3.4")
        let reminder = HStack(alignment:.top,spacing:16) {
            ForEach([0,1], id:\.self) { i in
                Panel(m:models[i]).background(Color(white:0.98),in:RoundedRectangle(cornerRadius:18))
            }
        }.padding(22).background(Color(red:0.83,green:0.88,blue:0.93)).environment(\.colorScheme,.light)
        png(reminder,file+(zh ? "-ZH":"-EN")+"-Update.png")
        Updates.shared.phase = .idle
#endif
        let gallery = HStack(alignment:.top,spacing:16) {
            ForEach([3,2,4],id:\.self) { i in
                Panel(m:models[i]).background(Color(white:0.98),in:RoundedRectangle(cornerRadius:16))
                    .shadow(color:.black.opacity(0.12),radius:8,y:4)
            }
        }.padding(20).background(Color(red:0.82,green:0.87,blue:0.93)).environment(\.colorScheme,.light)
        png(gallery,file+(zh ? "-ZH":"-EN")+"-Overview.png")
        models[3].style = .ring
        let dark=Panel(m:models[3]).background(Color(white:0.16)).environment(\.colorScheme,.dark)
        png(dark,file+(zh ? "-ZH":"-EN")+"-Icons.png")
        if !zh {
            models[1].style = .stack
            models[1].info="move"
            let darkSettings=Panel(m:models[1]).background(Color(white:0.16)).environment(\.colorScheme,.dark)
            png(darkSettings,file+"-stack.png")
        }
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
    let expandedWidth=frame.width+78-compact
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
    let changes:[(Screen,Style)]=[
        (.settings,m.style),(.icons,m.style),(.settings,m.style),(.home,m.style),
        (.settings,.ring),(.icons,.ring),(.settings,.ring),(.about,.ring),(.artwork,.ring),(.about,.ring),(.settings,.ring),
        (.home,.ring),(.settings,.ring),(.settings,.digits),(.home,.digits),(.settings,.digits),
        (.icons,.digits),(.settings,.digits),(.settings,.stack),(.home,.stack),(.settings,.stack),
        (.about,.stack),(.artwork,.stack),(.about,.stack),(.settings,.stack),(.settings,.ring),(.home,.ring)]
    for (screen,style) in changes {
        m.style=style
        m.screen=screen
        delegate.draw()
        if simulated {
            var frame=bar.frame
            frame.origin.x=frame.maxX-expandedWidth
            frame.size.width=expandedWidth
            bar.setFrame(frame,display:true)
        }
        for _ in 0..<14 {
            step(0.009)
            let f=window.frame
            maxX=max(maxX,abs(f.minX-initial.minX),abs(f.maxX-initial.maxX))
            maxTop=max(maxTop,abs(f.maxY-initial.maxY))
            samples+=1
            precondition(window.isVisible && delegate.item.button?.image?.size.width == 78)
        }
        checkArrow()
        print("Anchor",screen,style,window.frame)
        // An outer frame and its cached fitting size can agree while both
        // still describe the home page. Compare against a fresh page layout.
        let reference=ImageRenderer(content:Panel(m:m).fixedSize()).nsImage!.size
        let body=delegate.host.view
        let actual=window.convertToScreen(body.convert(body.bounds,to:nil))
        precondition(abs(actual.height-reference.height)<1 && actual.width==Panel.width)
        precondition(window.frame.contains(actual) && body.visibleRect.contains(body.bounds))
        precondition(window.frame.height==actual.height+10)
        precondition((window.contentView as! NSVisualEffectView).maskImage?.size==window.frame.size)
    }
    m.screen = .home
    m.screen = .icons
    m.screen = .home
    m.screen = .settings
    step(0.12)
    precondition(window.frame.height==ImageRenderer(content:Panel(m:m)).nsImage!.size.height+10)
#if SPARKLE_PREVIEW
    let fullHeight = window.frame.height
    for phase:UpdatePhase in [.available("1.3.4"), .downloading, .ready, .idle] {
        updates.phase = phase
        step(0.1)
        precondition(window.frame.height == fullHeight && dot.isHidden)
    }
    let limit=m.panelHeightLimit
    m.panelHeightLimit=430
    step(0.3)
    print("Short screen",window.frame.height)
    precondition(window.frame.height == 440)
    m.panelHeightLimit=limit
    step(0.2)
    precondition(window.frame.height == fullHeight)
    print("PASS: Sparkle callbacks, badge handoff, stable update rows and height limit")
#endif
    m.style=Style(rawValue:Int(CommandLine.arguments.last ?? "") ?? 1) ?? .ring
    m.screen = .icons
    delegate.draw()
    step(0.1)
    click()
    precondition(!delegate.pop.isVisible)
    step(0.12)
    print("Samples",samples,"max horizontal drift",maxX,"max top drift",maxTop)
    guard maxX<=0.5 && delegate.item.button?.image?.size.width==compact else {exit(3)}
    if simulated {bar.setFrame(frame,display:true)}
    click()
    step(0.15)
    precondition(delegate.pop.isVisible && m.screen == .home && button.image!.size.width==compact)
    m.screen = .settings
    delegate.draw()
    step(0.1)
    click()
    precondition(!delegate.pop.isVisible)
    step(0.1)
    click()
    step(0.15)
    delegate.pop.cancelOperation(nil)
    precondition(!delegate.pop.isVisible)
    print("PASS: toggle from home, settings and icons, Escape, arrow alignment and compact reopen")
}
