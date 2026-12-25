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
            if t.critical { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            else { Circle().fill(t.color).frame(width:7,height:7) }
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
struct BatteryValue: View {
    let tx: TX
    let l: Labels
    var body: some View {
        HStack(spacing: 3) {
            if tx.critical { Image(systemName: "exclamationmark.triangle.fill") }
            else if tx.charging { Image(systemName: "bolt.fill") }
            Text(l.value(tx)).monospacedDigit()
        }.foregroundStyle(tx.low ? Color.red : (tx.charging ? .blue : .primary))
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
    var preview: [TX]? = nil
    var sample: Bool { preview != nil }
    var units: [TX] { preview ?? m.units }
    var single: Bool { units.count == 1 }
    var panelTitle: String {
        if single, let tx = units.first { return m.name(tx) }
        return Set(units.map(\.model)).count == 1 ? (units.first.map(l.model) ?? l.product) : l.product
    }
    var width:CGFloat {Panel.width}
    func summary(_ t:TX) -> some View {
        VStack(spacing:8) {
            HStack {
                Product(tx:t,finish:m.finish).frame(width:32,height:32)
                VStack(alignment:.leading,spacing:2){
                    Text(single ? l.status(t):"TX\(t.id) · \(m.name(t))").font(.system(size:12,weight:.medium))
                        .lineLimit(1).truncationMode(.middle)
                    if !single {Text(l.status(t)).font(.caption).foregroundStyle(.secondary)}
                }
                Spacer()
                BatteryValue(tx: t, l: l).layoutPriority(1)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            Meter(t:t,l:l)
            if !sample, let date = m.previousReading(for: t) {
                Text(l.lastReading(date)).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(10).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder var header:some View {
        HStack(spacing:6) {
            Button { if !sample { m.showPage(.devices, single ? units.first : nil) } } label: {
                HStack(spacing: 4) {
                    Text(panelTitle).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain).help(panelTitle + " · " + l("查看设备", "View devices"))
                .accessibilityIdentifier("panel.devices")
            if AppBuild.isTrial && !sample {
                Text("Trial").font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule()).fixedSize()
            }
            Spacer()
            Button {if !sample {m.refresh(manual:true)}} label:{
                Group {
                    if m.busy && !sample {ProgressView().controlSize(.small)}
                    else {Image(systemName:"arrow.clockwise").font(.system(size:13,weight:.medium))}
                }.frame(width:23,height:22).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!sample && m.busy).help(l("立即刷新","Refresh now")).accessibilityLabel(l("立即刷新","Refresh now"))
            Button { if !sample { m.showPage(.history, single ? units.first : nil) } } label: {
                Image(systemName: SettingsPage.history.symbol).font(.system(size: 14, weight: .semibold))
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).help(SettingsPage.history.title(l)).accessibilityLabel(SettingsPage.history.title(l))
                .accessibilityIdentifier("panel.history")
            Button {if !sample {m.showSettings()}} label:{
                Image(systemName:"gearshape").font(.system(size:15,weight:.semibold)).frame(width:22,height:22).contentShape(Rectangle())
#if SPARKLE_PREVIEW
                    .overlay(alignment:.topTrailing) {
                        if !sample && updates.phase.hasBadge {
                            Circle().fill(Color(nsColor:.systemBlue)).frame(width:6,height:6)
                                .offset(x:2,y:-1).allowsHitTesting(false)
                        }
                    }
#endif
            }.buttonStyle(.plain).help(l("打开设置","Open Settings")+updateHint)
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
                ForEach(units) { t in
                    Button { if !sample { m.showPage(.devices, t) } } label: { summary(t) }
                        .buttonStyle(.plain).help(m.description(for: t))
                }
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
            if !sample {
                if units.isEmpty, let date = m.lastSuccess {
                    Text(l.lastReading(date)).font(.caption).foregroundStyle(.secondary)
                } else if single, m.style != .stack, let tx = units.first, let date = m.previousReading(for: tx) {
                    Text(l.lastReading(date)).font(.caption).foregroundStyle(.secondary)
                } else if let date = m.lastSuccess, units.contains(where: { $0.pct != nil }) {
                    // Keep this line in the layout across stale, busy and fresh states.
                    Text(l.lastReading(date)).font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            if !sample && (m.needsSettings || m.info == "delivery") {
                Button { m.showPage(.notifications, nil) } label: {
                    Label(m.needsSettings ? l("需要允许通知", "Allow notifications") : l.info(m.info),
                          systemImage: "exclamationmark.circle")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }.buttonStyle(.link)
            }
        }.padding(16).frame(width:width).fixedSize(horizontal:false,vertical:true)
    }
}

struct Panel: View {
    static let width: CGFloat = 346
    @ObservedObject var m: Monitor

    var body: some View {
        ViewThatFits(in: .vertical) {
            Home(m: m)
            ScrollView { Home(m: m) }
        }
        .frame(width: Self.width)
        .frame(maxHeight: m.panelHeightLimit)
        .fixedSize(horizontal: false, vertical: true)
    }
}
