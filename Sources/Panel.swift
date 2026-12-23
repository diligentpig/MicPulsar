import SwiftUI
struct Meter: View {
    var t:TX
    let l:Labels
    var body:some View {
        HStack(spacing:3){
            ForEach(0..<7,id:\.self){i in
                RoundedRectangle(cornerRadius:2.5).fill(i<t.bars ? t.color:Color.secondary.opacity(0.21))
            }
        }.frame(height:7).accessibilityLabel(l("剩余\(t.bars)格，共七格","Battery level \(t.bars) of 7"))
    }
}
struct Detail: View {
    let t:TX
    let l:Labels
    var finish:Finish = .graphite
    var reading:some View {
        HStack(alignment:.firstTextBaseline,spacing:3){
            if let n=t.pct {
                Text(l("约","≈")).font(.body).foregroundStyle(.secondary)
                Text("\(n)%").font(.system(size:31,weight:.semibold,design:.rounded)).monospacedDigit()
                    .foregroundStyle(t.low ? Color.red:Color.primary)
            } else {Text(l("电量未知","No reading")).font(.headline)}
        }
    }
    var status:some View {
        HStack(spacing:6){
            Circle().fill(t.color).frame(width:7,height:7)
            Text(l.status(t)).font(.system(size:12)).foregroundStyle(.secondary)
        }
    }
    var body:some View {
        VStack(spacing:10) {
            HStack(spacing:16){
                Product(tx:t,finish:finish).frame(width:64,height:64)
                VStack(alignment:.leading,spacing:3){reading;status}
                Spacer()
            }
            Meter(t:t,l:l)
        }
    }
}
struct SmallSwitch: ToggleStyle {
    let l:Labels
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer()
                Capsule().fill(configuration.isOn ? Color.green : Color.secondary.opacity(0.4))
                  .frame(width:31,height:19)
                  .overlay(alignment: configuration.isOn ? .trailing:.leading) {
                      Circle().fill(Color.white).frame(width:15,height:15).padding(2)
                         .shadow(color:.black.opacity(0.15),radius:1,y:1)
                  }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? l("开","On"):l("关","Off"))
    }
}

// The live panel and its miniature use exactly the same content and spacing.
struct Home: View {
    @ObservedObject var m:Monitor
#if SPARKLE_PREVIEW
    @ObservedObject private var updates = Updates.shared
    private var updateHint: String {
        !sample && updates.phase.hasBadge ? " · " + updates.phase.action(l) : ""
    }
#else
    private var updateHint: String { "" }
#endif
    var l:Labels {m.l}
    var sample=false
    var units:[TX] { sample ? [m.example]:m.units }
    var single:Bool { units.count == 1 }
    var panelTitle:String { Set(units.map(\.model)).count==1 ? (units.first.map(l.model) ?? l.product):l.product }
    var width:CGFloat {Panel.width}
    func summary(_ t:TX) -> some View {
        VStack(spacing:8) {
            HStack {
                Product(tx:t,finish:m.finish).frame(width:32,height:32)
                VStack(alignment:.leading,spacing:2){
                    Text(single ? l.status(t):"TX\(t.id) · \(l.model(t))").font(.system(size:12,weight:.medium))
                    if !single {Text(l.status(t)).font(.caption).foregroundStyle(.secondary)}
                }
                Spacer()
                Text(l.value(t)).monospacedDigit().foregroundStyle(t.low ? Color.red:Color.primary)
            }
            Meter(t:t,l:l)
        }.padding(10).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder var header:some View {
        HStack(spacing:6) {
            Text(panelTitle).font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.85)
            Spacer()
            Button {if !sample {m.refresh()}} label:{
                Group {
                    if m.busy && !sample {ProgressView().controlSize(.small)}
                    else {Image(systemName:"arrow.clockwise").font(.system(size:13,weight:.medium))}
                }.frame(width:23,height:22).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!sample && m.busy).help(l("立即刷新","Refresh now")).accessibilityLabel(l("立即刷新","Refresh now"))
            Button {if !sample {m.screen = .settings}} label:{
                Image(systemName:"ellipsis").font(.system(size:15,weight:.semibold)).frame(width:22,height:22).contentShape(Rectangle())
#if SPARKLE_PREVIEW
                    .overlay(alignment:.topTrailing) {
                        if !sample && updates.phase.hasBadge {
                            Circle().fill(Color(nsColor:.systemBlue)).frame(width:6,height:6)
                                .offset(x:2,y:-1).allowsHitTesting(false)
                        }
                    }
#endif
            }.buttonStyle(.plain).help(l("外观与设置","Appearance and settings")+updateHint)
                .accessibilityLabel(l("设置","Settings")+updateHint)
        }
    }
    var body:some View {
        VStack(spacing:12) {
            header
            if units.isEmpty {
                VStack(spacing:10){
                    Glyph(third:false,mark:m.mark).scaleEffect(1.5).padding(8).opacity(0.55)
                    Text(m.message).font(.callout).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }.padding(.vertical,10)
            } else if units.count>1 || m.style == .stack {
                ForEach(units){t in summary(t)}
                HStack{Label(l("USB 接收器","USB receiver"),systemImage:"cable.connector");Spacer();Text(l("已连接","Connected"))}.font(.caption).foregroundStyle(.secondary)
            } else if let t=units.first {
                if m.style == .ring {
                    VStack(spacing:5){
                        ZStack{
                            Circle().stroke(Color.secondary.opacity(0.18),lineWidth:6)
                            Circle().trim(from:0,to:CGFloat(t.pct ?? 0)/100)
                                .stroke(t.color,style:StrokeStyle(lineWidth:6,lineCap:.round)).rotationEffect(.degrees(-90))
                            Product(tx:t,finish:m.finish).frame(width:60,height:60)
                        }.frame(width:94,height:94).padding(.vertical,4)
                        Detail(t:t,l:l).reading
                        Detail(t:t,l:l).status
                    }
                } else {Detail(t:t,l:l,finish:m.finish)}
            }
            if !m.info.isEmpty && !sample {Text(l.info(m.info)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
            if !sample && m.needsSettings {
                Button {m.showNotificationSettings()} label: {
                    Label(l("打开通知设置","Open Notification Settings"),systemImage:"arrow.up.forward.square")
                        .font(.system(size:12,weight:.medium))
                        .frame(maxWidth:.infinity,minHeight:26).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.09),in:RoundedRectangle(cornerRadius:7))
            }
            Divider()
            Toggle(isOn:Binding(get:{m.alerts},set:{v in if !sample {m.setAlerts(v)}})){
                Label(l("低电量提醒","Low battery alerts"),systemImage:"bell")
            }.toggleStyle(SmallSwitch(l:l))
        }.padding(16).frame(width:width).fixedSize(horizontal:false,vertical:true)
    }
}

struct PreviewBlock:View {
    @ObservedObject var m:Monitor
    var compact = false
    var l:Labels {m.l}
    @Environment(\.colorScheme) var scheme
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12){
                Text(l("菜单栏","Menu bar")).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName:"battery.75percent").font(.system(size:15))
                Bar(style:m.style,tx:m.example,mark:m.mark).padding(.horizontal,5).padding(.vertical,2).background(.primary.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                Image(systemName:"wifi").font(.system(size:13))
                Text("11:06").font(.system(size:12,weight:.medium))
            }.padding(.horizontal,12).frame(height:35).background(.primary.opacity(0.06))
            ZStack(alignment:.topLeading) {
                Text(l("展开后","Panel")).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary).padding(.leading,12).padding(.top,12)
                Home(m:m,sample:true).background(scheme == .dark ? Color(white:0.22):.white,in:RoundedRectangle(cornerRadius:16))
                    .shadow(color:.black.opacity(0.14),radius:8,y:4)
                    .scaleEffect(compact ? 0.53 : 0.68)
                    .frame(width:compact ? 184 : 236,height:compact ? 151 : 194)
                    .frame(maxWidth:.infinity).offset(x:21)
            }.frame(height:compact ? 160 : 208)
        }.background(LinearGradient(colors:[Color.blue.opacity(0.12),Color.indigo.opacity(0.085)],startPoint:.topLeading,endPoint:.bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius:13)).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct BackStyle:ButtonStyle {
    var hovering:Bool
    func makeBody(configuration:Configuration)->some View {
        configuration.label.background(.primary.opacity(configuration.isPressed ? 0.13 : (hovering ? 0.065:0)),in:RoundedRectangle(cornerRadius:7))
    }
}
struct Panel: View {
    static let width:CGFloat=346
    @ObservedObject var m:Monitor
    var l:Labels {m.l}
    func nav(_ title:String, back:Screen)->some View{
        HStack(spacing:0) {
            Button {m.screen=back;m.info=""} label:{
                HStack(spacing:6){
                    Image(systemName:"chevron.left").frame(width:18)
                    Text(title).font(.system(size:14,weight:.semibold))
                }
                .padding(.horizontal,7).frame(minHeight:32).contentShape(Rectangle())
            }
            .buttonStyle(BackStyle(hovering:m.backHover))
            .onHover {m.backHover=$0}
            .accessibilityLabel(l("返回","Back") + " · " + title)
            .help(l("返回","Back"))
            .keyboardShortcut("[", modifiers:.command)
            .padding(.leading,-7)
            Spacer(minLength:0)
        }
    }
    var styles:some View {
        HStack(spacing:2){
            ForEach(Style.allCases,id:\.rawValue){s in
                Button {
                    m.style=s
                } label: {
                    Text(l.style(s)).font(.system(size:12,weight:m.style==s ? .semibold:.regular))
                        .frame(maxWidth:.infinity,minHeight:24).contentShape(Rectangle())
                        .background(m.style==s ? Color(nsColor:.controlBackgroundColor):.clear,in:RoundedRectangle(cornerRadius:7))
                        .shadow(color:.black.opacity(m.style==s ? 0.06:0),radius:2,y:1)
                }.buttonStyle(.plain).accessibilityAddTraits(m.style==s ? .isSelected:[])
            }
        }.padding(3).background(.primary.opacity(0.085),in:RoundedRectangle(cornerRadius:9))
    }
    var subtitle:some View {
        HStack{
            Text(l("单麦预览","Preview")).font(.system(size:12,weight:.medium))
            Spacer()
            Text(l("模拟电量","Sample data")).font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder var settings:some View {
        HStack{
            nav(l("麦冲星设置","MicPulsar Settings"),back:.home)
            Button{m.screen = .icons} label:{HStack(spacing:4){Text(l("图标","Icons"));Image(systemName:"chevron.right").font(.caption)}.padding(.horizontal,5).frame(minHeight:32).contentShape(Rectangle())}.buttonStyle(.plain).foregroundStyle(Color.accentColor)
        }
        ViewThatFits(in: .vertical) {
            settingsOptions.fixedSize(horizontal:false, vertical:true)
            ScrollView { settingsOptions }
                .scrollBounceBehavior(.basedOnSize)
        }
#if SPARKLE_PREVIEW
        Divider()
        UpdateControls(l:l).fixedSize(horizontal:false,vertical:true)
#endif
        Divider()
        HStack{
            Button{m.screen = .about}label:{Label(l("关于麦冲星","About MicPulsar"),systemImage:"info.circle")}.buttonStyle(.plain)
            Spacer()
            Button{NSApp.terminate(nil)}label:{Text(l("退出麦冲星","Quit MicPulsar")).padding(.horizontal,10).padding(.vertical,5).background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:7))}.buttonStyle(.plain)
        }.fixedSize(horizontal:false, vertical:true)
    }
    var settingsOptions:some View {
        VStack(spacing:8) {
            styles
            subtitle
#if SPARKLE_PREVIEW
            PreviewBlock(m:m, compact:true)
#else
            PreviewBlock(m:m)
#endif
            HStack {
                Text(l("自动刷新","Auto refresh")).lineLimit(1).minimumScaleFactor(0.90)
                Spacer()
                HStack(spacing:2){
                    ForEach([30,60,120,300],id:\.self){s in
                        Button{m.interval=s} label:{
                            Text(s==30 ? l("30 秒","30 sec"):l("\(s/60) 分钟","\(s/60) min")).font(.system(size:11,weight:m.interval==s ? .semibold:.regular))
                                .frame(width:51,height:22).contentShape(Rectangle())
                                .background(m.interval==s ? Color(nsColor:.controlBackgroundColor):.clear,in:RoundedRectangle(cornerRadius:6))
                        }.buttonStyle(.plain).accessibilityAddTraits(m.interval==s ? .isSelected:[])
                    }
                }.padding(2).background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
            }
            HStack {
                Text(l("语言","Language"))
                Spacer()
                HStack(spacing:2){
                    ForEach(Language.allCases,id:\.rawValue){choice in
                        Button{m.language=choice} label:{
                            Text(l.language(choice)).font(.system(size:11,weight:m.language==choice ? .semibold:.regular))
                                .frame(width:68.65,height:22).contentShape(Rectangle())
                                .background(m.language==choice ? Color(nsColor:.controlBackgroundColor):.clear,in:RoundedRectangle(cornerRadius:6))
                        }.buttonStyle(.plain).accessibilityAddTraits(m.language==choice ? .isSelected:[])
                    }
                }.padding(2).background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
            }
            Group {
                Toggle(l("登录时启动","Open at login"),isOn:Binding(get:{m.login},set:m.setLogin))
                Toggle(l("拔下接收器后隐藏图标","Hide icon when receiver is unplugged"),isOn:$m.hide)
            }.toggleStyle(SmallSwitch(l:l))
            if m.hide {Text(l("重新打开麦冲星或插入接收器可恢复图标。","Reopen MicPulsar or plug in the receiver to bring the icon back.")).font(.caption).foregroundStyle(.secondary)}
            if !m.info.isEmpty {Text(l.info(m.info)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
        }
    }
    func choice<V:View>(_ label:String,active:Bool,action:@escaping ()->Void,@ViewBuilder icon:()->V)->some View {
        Button(action:action){
            VStack(spacing:5){
                icon().frame(height:36)
                Text(label).font(.system(size:11,weight:active ? .semibold:.regular)).lineLimit(1).minimumScaleFactor(0.90)
            }.frame(maxWidth:.infinity).padding(.vertical,7)
             .background(active ? Color.accentColor.opacity(0.10):Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
             .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(active ? Color.accentColor:Color.clear,lineWidth:1.5))
             .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected:[])
    }
    @ViewBuilder var icons:some View {
        nav(l("图标","Icons"),back:.settings)
        subtitle
        PreviewBlock(m:m)
        Text(l("菜单栏图标","Menu bar icon")).font(.headline).frame(maxWidth:.infinity,alignment:.leading)
        HStack(spacing:5){
            ForEach(Mark.allCases,id:\.rawValue){v in
                choice(l.mark(v),active:m.mark==v,action:{m.mark=v}) {
                    Glyph(third:false,mark:v).scaleEffect(1.32)
                }
            }
        }
        Text(l("展开后的发射器","Transmitter artwork")).font(.headline).frame(maxWidth:.infinity,alignment:.leading)
        HStack(spacing:6){
            ForEach(Finish.allCases,id:\.rawValue){v in
                choice(l.finish(v),active:m.finish==v,action:{m.finish=v}) {
                    Product(tx:m.example,finish:v).frame(width:39,height:39)
                }
            }
        }
    }
    @ViewBuilder var about:some View {
        nav(l("关于麦冲星","About MicPulsar"),back:.settings)
        VStack(spacing:6) {
            Button {
                m.hoveringIcon = false
                m.screen = .artwork
            } label: {
                AppArt(side: 148)
                    .overlay(alignment: .bottomTrailing) {
                        if m.hoveringIcon {
                            Image(systemName:"plus.magnifyingglass")
                                .font(.system(size:14,weight:.medium))
                                .frame(width:28,height:28)
                                .background(.regularMaterial,in:Circle())
                                .padding(7)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { m.hoveringIcon = $0 }
            .accessibilityLabel(l("放大应用图标","Enlarge app icon"))
            .help(l("点击放大","Click to enlarge"))
            Text(l.product).font(.system(size:22,weight:.bold,design:.rounded))
            if let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String {
                Text(l("版本 ","Version ") + version).font(.callout).foregroundStyle(.secondary)
            }
            Text("diligentpig & Codex").font(.system(size:13,weight:.medium)).padding(.top,2).accessibilityLabel(l("作者 diligentpig & Codex","By diligentpig & Codex"))
        }.padding(.bottom,6)
        VStack(alignment:.leading,spacing:7){
            Label(l("电量为什么是估算值？","Why is the percentage an estimate?"),systemImage:"battery.75percent").font(.system(size:13,weight:.semibold))
            Text(l("接收器只会上报发射器的 7 个电量档位。麦冲星将每一档换算成大致的百分比，因此电量会分段变化。","The receiver reports seven battery levels. MicPulsar estimates a percentage for each level, so the reading changes in steps.")).font(.callout).lineSpacing(3).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.padding(13).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }
    var body: some View {
        if m.screen == .home { Home(m:m) }
        else {
            VStack(spacing:m.screen == .settings ? 8 : 10){
                switch m.screen {
                case .settings: settings
                case .icons: icons
                case .about, .artwork: about
                case .home: EmptyView()
                }
            }.padding(16).frame(width:Self.width)
            .frame(maxHeight:m.screen == .settings ? m.panelHeightLimit : nil)
            .fixedSize(horizontal:false,vertical:true)
            // Preserve the measured About height so zoom never moves the popover.
            .opacity(m.screen == .artwork ? 0 : 1)
            .allowsHitTesting(m.screen != .artwork)
            .accessibilityHidden(m.screen == .artwork)
            .overlay {
                if m.screen == .artwork {
                    Button { m.screen = .about } label: {
                        // The visible tile occupies 824 of 1024 points in the ICNS.
                        AppArt(side: (Self.width - 24) * 1024 / 824)
                            .frame(width:Self.width,height:Self.width)
                            .frame(maxHeight:.infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(l("返回关于麦冲星","Back to About MicPulsar"))
                    .help(l("点击返回，或按 Esc","Click or press Esc to return"))
                }
            }
        }
    }
}
