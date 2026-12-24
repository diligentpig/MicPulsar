import SwiftUI

enum Style: Int, CaseIterable {
    // Preserve the numeric choices written by earlier builds.
    case ring = 1, digits = 0, stack = 2
    static func restored(_ stored: Int?) -> Style {
        stored.flatMap(Style.init(rawValue:)) ?? .ring
    }
    var label: String { ["极简数字","微型光环","双行仪表"][rawValue] }
}
struct TX: Identifiable {
    let id: Int, model: String, gauge: Int, charging: Bool
    var identity: DeviceIdentity? = nil
    // The USB gauge is a level index, not a percentage.
    static let levels = [100, 85, 70, 55, 40, 20, 5]
    static let thresholds = Array(levels.suffix(3).reversed())
    static func restoredThreshold(_ stored: Int) -> Int {
        thresholds.contains(stored) ? stored : 20
    }
    var pct: Int? { (1...Self.levels.count).contains(gauge) ? Self.levels[gauge - 1] : nil }
    // Icon colors and the critical warning are independent of alert preferences.
    var low: Bool { !charging && (pct ?? 101) <= 20 }
    var critical: Bool { !charging && pct == 5 }
    var bars: Int { pct == nil ? 0 : 8 - gauge }
    var color: Color { pct == nil ? .secondary : (charging ? .blue : (low ? .red : .green)) }
    var third: Bool { model.lowercased().hasPrefix("dji mic 3") }
    var mini: Bool { ["DJI Mic Mini","DJI Mic Mini 2","DJI Mic Mini 2S"].contains(model) }
}

enum Mark:Int, CaseIterable {
    case solid, wave, line, radio, pulsar
    var title:String { ["剪影","声波","线框","无线","星脉"][rawValue] }
    var key:String { ["A","B","C","D","E"][rawValue] }
}
enum Finish:Int, CaseIterable {
    case graphite, pearl, ink
    var title:String { ["墨灰","银白","线稿"][rawValue] }
    var key:String { ["甲","乙","丙"][rawValue] }
}
extension TX {
    var face:String {
        switch model {
        case "DJI Mic Mini": return "Mini"
        case "DJI Mic Mini 2": return "Mini 2"
        case "DJI Mic Mini 2S": return "Mini 2S"
        case "DJI Mic 3": return "Mic 3"
        default: return "Mic"
        }
    }
    var first:Bool {model=="DJI Mic Mini"}
    var studio:Bool {model=="DJI Mic Mini 2S"}
}

// Coordinates are in an 18 point square. All details are punched through a single tint.
struct Glyph:View {
    let third:Bool
    var small=false
    var mark:Mark = .wave
    var body:some View {
        let side:CGFloat = small ? 12.5:18
        let w:CGFloat = third ? 12.2:15.2
        let h:CGFloat = third ? 14.7:13.8
        ZStack {
            if mark == .pulsar { PulsarGlyph() } else if mark == .radio {
                ForEach(0..<2,id:\.self) {i in
                    let r:CGFloat = 5.25+CGFloat(i)*3
                    Path { p in
                        p.addArc(center:CGPoint(x:9,y:10.5),radius:r,startAngle:.degrees(-132),endAngle:.degrees(-48),clockwise:false)
                    }.stroke(style:StrokeStyle(lineWidth:small ? 1.95:1.65,lineCap:.round))
                }
                RoundedRectangle(cornerRadius:2.9).frame(width:11,height:9.2).offset(y:4.2)
                Capsule().frame(width:5.4,height:1.65).offset(y:3.1).blendMode(.destinationOut)
            } else {
                Capsule().frame(width:w*0.59,height:2.7).offset(y:-h/2+0.3)
                Capsule().frame(width:2.4,height:4.2).offset(x:-w/2+0.4,y:-0.9)
                RoundedRectangle(cornerRadius:4.2,style:.continuous).frame(width:w,height:h).offset(y:1.1)
                if mark == .line {
                    RoundedRectangle(cornerRadius:2.6).frame(width:w-3.4,height:h-3.4).offset(y:1.1).blendMode(.destinationOut)
                    Circle().frame(width:2.7,height:2.7).offset(x:2.6,y:-1.35)
                    Capsule().frame(width:6,height:1.65).offset(y:3.55)
                } else if mark == .solid {
                    Capsule().frame(width:4.8,height:1.9).offset(x:2.4,y:-2.0).blendMode(.destinationOut)
                    HStack(spacing:1.25) {
                        ForEach(0..<3,id:\.self) {_ in Circle().frame(width:1.55,height:1.55)}
                    }.offset(y:4.3).blendMode(.destinationOut)
                } else {
                    let heights:[CGFloat] = small || third ? [4,8,5]:[3.0,6.2,9,5.6,3.2]
                    HStack(spacing:small || third ? 1.3:1.05) {
                        ForEach(heights.indices,id:\.self){i in Capsule().frame(width:small || third ? 1.95:1.45,height:heights[i])}
                    }.offset(y:1.15).blendMode(.destinationOut)
                }
            }
        }.frame(width:18,height:18).drawingGroup()
         .rotationEffect(.degrees(mark == .solid && !small ? -10:0))
         .scaleEffect(side/18).frame(width:side+1,height:side+1)
    }
}

struct Product: View {
    let tx:TX
    var finish:Finish = .graphite
    private var pearl:Bool {finish == .pearl}
    private var ink:Bool {finish == .ink}
    private var color:Color {ink ? .primary : (pearl ? Color(white:0.34):Color(white:0.89))}
    private var width:CGFloat {tx.third ? 67 : (tx.mini ? 82:65)}
    private var height:CGFloat {tx.third ? 86: (tx.studio ? 81:76)}
    private var radius:CGFloat {tx.first ? 14:(tx.third ? 17:22)}
    private var edge:[Color] {
        (pearl ? [0.98,0.7,0.55,0.83] : [0.51,0.21,0.075,0.26]).map{Color(white:$0)}
    }
    private var front:[Color] {
        (pearl ? [1,0.94,0.83] : [0.32,0.206,0.108]).map{Color(white:$0)}
    }
    var shell:some View {
        ZStack {
            RoundedRectangle(cornerRadius:5).fill(ink ? Color.primary:Color(white:pearl ? 0.57:0.21))
                .frame(width:width*0.6,height:14)
                .overlay(HStack(spacing:2) {
                    ForEach(0..<9,id:\.self){_ in Capsule().fill(ink ? Color(nsColor:.windowBackgroundColor):.black.opacity(0.8)).frame(width:2,height:8)}
                }).offset(y:-height/2-1)
            RoundedRectangle(cornerRadius:3).fill(ink ? Color.primary:Color(white:pearl ? 0.58:0.19))
                .frame(width:7,height:15).offset(x:-width/2,y:-9)
            if ink {
                RoundedRectangle(cornerRadius:radius,style:.continuous).fill(Color(nsColor:.windowBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).strokeBorder(Color.primary,lineWidth:4))
                    .frame(width:width,height:height)
            } else {
                RoundedRectangle(cornerRadius:radius,style:.continuous)
                    .fill(LinearGradient(colors:edge,startPoint:.topLeading,endPoint:.bottomTrailing))
                    .frame(width:width,height:height)
                    .overlay(RoundedRectangle(cornerRadius:radius-3,style:.continuous)
                        .fill(LinearGradient(colors:front,startPoint:.topLeading,endPoint:.bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius:radius-3,style:.continuous).stroke(.white.opacity(pearl ? 0.56:0.18),lineWidth:1)).padding(3))
            }
        }
    }
    var body:some View {
        GeometryReader { g in
            let size=min(g.size.width,g.size.height)
            ZStack {
                shell
                if ink {
                    HStack(spacing:4) {
                        ForEach(0..<5,id:\.self){i in Capsule().fill(Color.primary).frame(width:4.5,height:[10.0,21,30,18,11][i])}
                    }.offset(y:3)
                } else {
                    Text(tx.face).font(.system(size:tx.studio ? 15.5:17.5,weight:.semibold,design:.rounded)).tracking(-0.4).foregroundStyle(color).offset(y:2)
                }
                Capsule().fill(tx.color).frame(width:tx.studio ? 16:10,height:4).offset(x:tx.first ? 0:width*0.26,y:-height*0.31)
                if tx.studio || tx.third {
                    HStack(spacing:3){ForEach(0..<5,id:\.self){_ in Capsule().fill(color.opacity(0.65)).frame(width:2.6,height:4)}}
                        .offset(y:height*0.32)
                }
            }.frame(width:100,height:100).offset(y:4).scaleEffect(size/100).frame(width:size,height:size)
        }.aspectRatio(1,contentMode:.fit)
         .rotationEffect(.degrees(ink ? 0:(pearl ? -8:8)))
         .shadow(color:.black.opacity(ink ? 0:0.20),radius:3,y:4)
         .accessibilityHidden(true)
    }
}
// All three layouts use the same glyph, flags and gauge in the menu and the preview.
struct Bar: View {
    let style: Style
    let units: [TX]
    var mark: Mark = .wave
    private var multiple: Bool { units.count > 1 }
    private var first: TX? { units.first }
    private var colored: Bool { multiple || first?.low == true }
    private func tint(_ tx: TX) -> Color { colored ? tx.color : .primary }

    @ViewBuilder private func flag(_ tx: TX, size: CGFloat = 10) -> some View {
        if tx.charging {
            Image(systemName: "bolt.fill").font(.system(size: size, weight: .bold))
        } else if tx.critical {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size, weight: .bold))
        }
    }

    private func ring(_ tx: TX?) -> some View {
        ZStack {
            Circle().stroke(lineWidth: 2).opacity(0.23)
            Circle().trim(from: 0, to: CGFloat(tx?.pct ?? 0) / 100)
                .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
            if multiple, let tx, tx.critical || tx.charging {
                flag(tx, size: 11)
            } else if multiple && tx?.pct == nil {
                Text("?").font(.system(size: 11, weight: .bold))
            } else {
                Glyph(third: tx?.third ?? false, small: true, mark: mark)
            }
        }.frame(width: 19, height: 19).padding(1)
    }

    private func strip(_ tx: TX?) -> some View {
        HStack(spacing: 1.5) {
            ForEach(0..<7, id: \.self) { i in
                RoundedRectangle(cornerRadius: 0.6).frame(width: 2.6, height: 5)
                    .opacity(i < (tx?.bars ?? 0) ? 1 : 0.21)
            }
        }
    }

    private var digits: some View {
        HStack(spacing: 3) {
            ForEach(units) { tx in
                if tx.id != first?.id { Text("/").opacity(0.52) }
                HStack(spacing: 1) {
                    flag(tx)
                    Text(tx.pct.map { "\($0)%" } ?? "?")
                }.foregroundStyle(tint(tx))
            }
            if units.isEmpty { Text("—") }
        }.font(.system(size: 13, weight: .semibold)).monospacedDigit()
    }

    private func stacked(_ pair: ArraySlice<TX>) -> some View {
        VStack(spacing: 1) {
            ForEach(pair) { tx in
                HStack(spacing: 2) {
                    ZStack {
                        if tx.pct == nil { Text("?").font(.system(size: 9, weight: .bold)) }
                        else { flag(tx, size: 8) }
                    }.frame(width: 10, height: 9)
                    strip(tx)
                }.foregroundStyle(tint(tx))
            }
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            switch style {
            case .digits:
                Glyph(third: first?.third ?? false, mark: mark)
                digits
            case .ring:
                if multiple {
                    ForEach(units) { tx in ring(tx).foregroundStyle(tint(tx)) }
                } else { ring(first) }
            case .stack:
                Glyph(third: first?.third ?? false, mark: mark)
                if multiple {
                    stacked(units.prefix(2))
                    if units.count > 2 { stacked(units.dropFirst(2)) }
                } else {
                    VStack(spacing: 1) {
                        Text("MIC").font(.system(size: 9, weight: .bold)).tracking(0.5)
                        strip(first)
                    }
                }
            }
            if !multiple && style != .digits {
                if let tx = first {
                    if tx.charging || tx.critical { flag(tx) }
                    else if tx.pct == nil { Text("?").font(.system(size: 11)) }
                } else { Text("–").font(.system(size: 11)) }
            }
        }.foregroundStyle(!multiple && first?.low == true ? Color.red : .primary)
            .frame(height: 22).padding(.horizontal, 1).fixedSize()
    }
}

// Retain the widest image only during a burst of style changes.
struct StatusArt: View {
    let style: Style, units: [TX], mark: Mark, minimumWidth: CGFloat
    var body: some View {
        Bar(style: style, units: units, mark: mark)
            .frame(minWidth: minimumWidth, alignment: .center)
    }
}

struct PulsarGlyph: View {
    var body: some View {
        let c = CGPoint(x: 9,y:6.85)
        ZStack {
            Circle().frame(width:7.25,height:7.25).offset(y:-2.15)
            Circle().frame(width:2.7,height:2.7).offset(y:-2.15).blendMode(.destinationOut)
            Path { p in
                p.move(to:CGPoint(x:12.65,y:3.8))
                p.addLine(to:CGPoint(x:16.05,y:0.95))
                p.move(to:CGPoint(x:3.25,y:11.69))
                p.addLine(to:CGPoint(x:0.85,y:13.70))
            }.stroke(style:StrokeStyle(lineWidth:1.65,lineCap:.round))
            ForEach(0..<3,id:\.self) { i in
                let half=[83.0,31,13][i]
                Path { p in
                    p.addArc(center:c, radius:5.65+CGFloat(i)*2.28,startAngle:.degrees(90-half),endAngle:.degrees(90+half),clockwise:false)
                }.stroke(style:StrokeStyle(lineWidth:i == 0 ? 1.55:1.35,lineCap:.round))
            }
        }.frame(width:18,height:18).drawingGroup()
    }
}
