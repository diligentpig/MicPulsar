import SwiftUI

struct AppearanceSettings: View {
    @ObservedObject var m: Monitor
    @ObservedObject var session: SettingsSession
    let wide: Bool
    @Environment(\.colorScheme) private var scheme
    private var l: Labels { m.l }

    private func choice<Content: View>(_ name: String, active: Bool, height: CGFloat,
                                      action: @escaping () -> Void,
                                      @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, minHeight: height)
                .background(scheme == .dark ? Color(white: 0.19) : .white, in: RoundedRectangle(cornerRadius: 11))
                .overlay {
                    RoundedRectangle(cornerRadius: 11)
                        .fill(Color.blue.opacity(active ? 0.06 : 0))
                        .strokeBorder(active ? Color(nsColor: .systemBlue) : .primary.opacity(0.11), lineWidth: active ? 2 : 1)
                }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func caption(_ text: String, selected: Bool) -> some View {
        Text(text).font(.system(size: 12, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color(nsColor: .systemBlue) : Color.primary)
            .lineLimit(1).minimumScaleFactor(0.8)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 23) {
            VStack(alignment: .leading, spacing: 8) {
                Text(l("电量显示样式", "Battery style")).font(.headline)
                ForEach(Style.allCases, id: \.self) { style in
                    let selected = style == m.style
                    choice(l.style(style), active: selected, height: 47, action: { m.style = style }) {
                        HStack(spacing: 13) {
                            Bar(style: style, tx: m.example, mark: m.mark).frame(width: 69)
                            Text(l.style(style)).foregroundStyle(selected ? Color(nsColor: .systemBlue) : Color.primary)
                                .fontWeight(selected ? .semibold : .regular)
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(selected ? Color(nsColor: .systemBlue) : .secondary.opacity(0.45))
                        }.padding(.horizontal, 15)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(l("菜单栏图标", "Menu bar icon")).font(.headline)
                HStack(spacing: 6) {
                    ForEach(Mark.allCases, id: \.self) { mark in
                        choice(l.mark(mark), active: mark == m.mark, height: 76, action: { m.mark = mark }) {
                            VStack(spacing: 6) {
                                Glyph(third: false, mark: mark).scaleEffect(1.32).frame(height: 28)
                                caption(l.mark(mark), selected: mark == m.mark)
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(l("展开后的发射器", "Transmitter artwork")).font(.headline)
                HStack(spacing: 8) {
                    ForEach(Finish.allCases, id: \.self) { finish in
                        choice(l.finish(finish), active: finish == m.finish, height: 96, action: { m.finish = finish }) {
                            VStack(spacing: 7) {
                                Product(tx: m.example, finish: finish).frame(width: 45, height: 45)
                                caption(l.finish(finish), selected: finish == m.finish)
                            }
                        }
                    }
                }
            }
        }
    }

    private var preview: some View {
        VStack(spacing: 10) {
            HStack {
                Text(l("实时预览", "Live preview")).font(.headline)
                Spacer()
                Text(l("模拟电量", "Sample data")).font(.callout).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                HStack(spacing: 15) {
                    Image(systemName: "battery.75percent").font(.system(size: 16))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Bar(style: m.style, tx: sample, mark: m.mark)
                        .foregroundStyle(sample.low ? Color.red : .primary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                    HStack(spacing: 14) {
                        Image(systemName: "wifi")
                        Text("11:06").fontWeight(.medium)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 35).background(.regularMaterial)
                Home(m: m, sampleCount: session.dual ? 2 : 1)
                    .background(scheme == .dark ? Color(white: 0.15) : Color(white: 0.985),
                                in: RoundedRectangle(cornerRadius: 18))
                    .overlay(alignment: .top) {
                        Image(systemName: "arrowtriangle.up.fill").resizable()
                            .frame(width: 23, height: 15).offset(y: -14)
                            .foregroundStyle(scheme == .dark ? Color(white: 0.15) : Color(white: 0.985))
                    }
                    .shadow(color: .black.opacity(0.12), radius: 9, y: 5)
                    .scaleEffect(0.85, anchor: .top)
                    .frame(width: 300, height: 277, alignment: .top).padding(.top, 12)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Spacer(minLength: 12)
                HStack(spacing: 4) {
                    ForEach([false,true], id: \.self) { dual in
                        Button { session.dual = dual } label: {
                            Text(dual ? l("双麦", "Dual") : l("单麦", "Single"))
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 14).frame(height: 27)
                                .foregroundStyle(session.dual == dual ? Color.white : .primary)
                                .background(session.dual == dual ? Color(nsColor: .systemBlue) : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(session.dual == dual ? .isSelected : [])
                    }
                }.padding(4).background(.regularMaterial, in: Capsule()).padding(.bottom, 17)
            }
            .frame(maxWidth: .infinity, minHeight: 420)
            .background { PreviewWallpaper().brightness(scheme == .dark ? -0.34 : 0) }
            .clipShape(RoundedRectangle(cornerRadius: 15))
        }
    }

    private var sample: TX {
        session.dual ? TX(id: 2, model: m.example.model, gauge: 6, charging: false) : m.example
    }

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .top, spacing: 25) {
                    choices
                    preview.frame(minWidth: 326, idealWidth: 360, maxWidth: 400)
                }
            } else {
                VStack(spacing: 22) { choices; preview }
            }
        }.padding(.top, 5)
    }
}

// A small, resolution-independent desktop for the sample menu and transmitter.
private struct PreviewWallpaper: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let colors: [Color] = [Color(red: 0.78, green: 0.94, blue: 0.99),
                                   Color(red: 0.38, green: 0.82, blue: 0.9),
                                   Color(red: 0.3, green: 0.63, blue: 0.95),
                                   Color(red: 0.26, green: 0.44, blue: 0.74),
                                   Color(red: 0.47, green: 0.55, blue: 0.9)]
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colors[0]))
            for i in 1...4 {
                let y = CGFloat(i) * 0.19 * h
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addCurve(to: CGPoint(x: w, y: y - h * 0.08),
                              control1: CGPoint(x: w * 0.3, y: y - h * 0.14),
                              control2: CGPoint(x: w * 0.56, y: y + h * 0.56))
                path.addLine(to: CGPoint(x: w, y: h))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.closeSubpath()
                context.fill(path, with: .linearGradient(Gradient(colors: [colors[i].opacity(0.8), colors[i], .indigo]),
                                                         startPoint: CGPoint(x: 0, y: y - 45), endPoint: CGPoint(x: w * 0.1, y: h + 65)))
            }
        }
    }
}
