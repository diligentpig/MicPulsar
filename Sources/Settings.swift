import SwiftUI

enum SettingsPage: CaseIterable {
    case general, appearance, notifications, history, devices, about

    func title(_ l: Labels) -> String {
        switch self {
        case .general: return l("通用", "General")
        case .appearance: return l("外观", "Appearance")
        case .notifications: return l("通知", "Notifications")
        case .history: return l("电量历史", "Battery History")
        case .devices: return l("设备", "Devices")
        case .about: return l("关于", "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "macwindow"
        case .notifications: return "bell.fill"
        case .history: return "chart.xyaxis.line"
        case .devices: return "mic.fill"
        case .about: return "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .blue
        case .notifications: return .red
        case .history: return .green
        case .devices: return .indigo
        case .about: return .purple
        }
    }
}

final class SettingsSession: ObservableObject {
    @Published var page: SettingsPage = .general
    @Published private var selectedKey: String?
    @Published private var selectedSlot: Int?
    func choose(_ tx: TX) {
        selectedKey = tx.identity?.key
        selectedSlot = tx.id
    }
    func current(in units: [TX]) -> TX? {
        if let key = selectedKey { return units.first { $0.identity?.key == key } ?? units.first }
        return units.first { $0.id == selectedSlot } ?? units.first
    }
    @Published var zoom = false
    @Published var hoveringIcon = false
    @Published var showBadge = false

    func select(_ page: SettingsPage) {
        zoom = false
        hoveringIcon = false
        self.page = page
    }
}

@MainActor final class SettingsWindow: NSWindow {
    static let initialSize = NSSize(width: 940, height: 582)
    let session: SettingsSession

    init(m: Monitor, session: SettingsSession) {
        self.session = session
        super.init(contentRect: NSRect(origin: .zero, size: Self.initialSize),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        minSize = NSSize(width: 690, height: 436)
        let host = NSHostingView(rootView: SettingsView(m: m, session: session).ignoresSafeArea())
        host.sizingOptions = []
        contentView = host
        setFrame(NSRect(origin: .zero, size: Self.initialSize), display: false)
        center()
    }

    override func cancelOperation(_ sender: Any?) {
        if session.zoom { session.zoom = false }
        else { performClose(sender) }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { clearButtonFocus() }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct SettingsView: View {
    @ObservedObject var m: Monitor
    @ObservedObject var session: SettingsSession
    @Environment(\.colorScheme) private var scheme
    private var l: Labels { m.l }
    private var dark: Bool { scheme == .dark }

    private func sidebarItem(_ tab: SettingsPage) -> some View {
        let selected = session.page == tab
        let badge = tab == .general && !selected && session.showBadge
        return Button { session.select(tab) } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background((selected ? Color.white.opacity(0.21) : tab.tint).gradient,
                                in: RoundedRectangle(cornerRadius: 6))
                Text(tab.title(l)).font(.system(size: 14, weight: selected ? .medium : .regular))
                    .lineLimit(1).minimumScaleFactor(0.88)
                Spacer()
                if badge { Circle().fill(Color(nsColor: .systemBlue)).frame(width: 7, height: 7) }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10).frame(height: 38)
            .background(selected ? Color(nsColor: .systemBlue) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.\(tab)")
        .accessibilityLabel(tab.title(l) + (badge ? l("，有可用更新", ", update available") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                AppArt(side: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.product).font(.system(size: 16, weight: .semibold))
                    Text(l.alternateName).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }.padding(.bottom, 12)
            ForEach(SettingsPage.allCases, id: \.self) { sidebarItem($0) }
            Spacer()
            Divider().padding(.horizontal, 7)
            Button { NSApp.terminate(nil) } label: {
                Label(l("退出麦冲星", "Quit MicPulsar"), systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 11).frame(height: 33).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.quit")
        }
        .padding(.top, 47).padding(.bottom, 12).padding(.horizontal, 12).frame(width: 184)
        .background(LinearGradient(colors: dark ? [Color(white: 0.18), Color(red: 0.11, green: 0.15, blue: 0.24)]
            : [Color(red: 0.88, green: 0.94, blue: 0.98), Color(red: 0.79, green: 0.87, blue: 0.99)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(session.page.title(l)).font(.system(size: 21, weight: .bold))
                    .padding(.horizontal, 27).frame(height: 60)
                    .accessibilityAddTraits(.isHeader)
                GeometryReader { available in
                    if session.page == .history {
                        HistorySettings(m: m, session: session)
                    } else {
                        ScrollView {
                            Group {
                                switch session.page {
                                case .general: GeneralSettings(m: m, compact: available.size.height < 500)
                                case .appearance: AppearanceSettings(m: m, wide: available.size.width >= 720)
                                case .notifications: NotificationSettings(m: m)
                                case .history: EmptyView()
                                case .devices: DeviceSettings(m: m, session: session)
                                case .about: AboutSettings(l: l, zoom: $session.zoom, hover: $session.hoveringIcon)
                                }
                            }
                            .frame(maxWidth: 830)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 26).padding(.bottom, 16)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .id(session.page)
                    }
                }
            }
        }
        .background(dark ? Color(white: 0.145) : Color(red: 0.965, green: 0.965, blue: 0.973))
#if SPARKLE_PREVIEW
        .onChange(of: l.zh) { _, _ in Updates.shared.languageChanged() }
#endif
        .allowsHitTesting(!session.zoom).accessibilityHidden(session.zoom)
        .overlay {
            if session.zoom {
                GeometryReader { space in
                    Button { session.zoom = false } label: {
                        AppArt(side: min(space.size.width, space.size.height, 720))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.regularMaterial).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel(l("返回关于麦冲星", "Back to About MicPulsar"))
                    .help(l("点击返回，或按 Esc", "Click or press Esc to return"))
                }
            }
        }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    var compact = false
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            Text(title).font(.system(size: 13.5, weight: .semibold))
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 15)
                .background(scheme == .dark ? Color(white: 0.19) : .white,
                            in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.10)))
        }
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn).labelsHidden()
        }
    }
}

struct SettingsRow<Content: View>: View {
    let compact: Bool
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 12) { content() }
            .padding(.vertical, compact ? 5 : 8)
            .frame(maxWidth: .infinity, minHeight: compact ? 35 : 40)
    }
}

struct Segments<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let name: (Option) -> String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.self) { option in
                let active = selection == option
                Button { selection = option } label: {
                    Text(name(option))
                        .font(.system(size: 12, weight: active ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(scheme == .dark ? Color(white: 0.37) : .white)
                                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(3).frame(width: CGFloat(options.count) * 67 + 6)
            .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var m: Monitor
    let compact: Bool
    private var l: Labels { m.l }

    var body: some View {
        VStack(spacing: compact ? 10 : 15) {
            SettingsGroup(title: l("电量监测", "Monitoring"), compact: compact) {
                SettingsRow(compact: compact) {
                    Text(l("自动刷新", "Auto refresh"))
                    Spacer()
                    Segments(title: l("自动刷新", "Auto refresh"), options: [30, 60, 120, 300], selection: $m.interval) {
                        $0 == 30 ? l("30 秒", "30 sec") : l("\($0 / 60) 分钟", "\($0 / 60) min")
                    }
                }
            }
            Text(l("打开面板时，如果电量数据已超过 60 秒，会自动刷新。",
                   "Opening the panel refreshes battery readings older than 60 seconds."))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            SettingsGroup(title: l("启动与显示", "Startup and display"), compact: compact) {
                SettingsRow(compact: compact) {
                    SettingsSwitch(l("登录时启动", "Open at login"), isOn: Binding(get: { m.login }, set: m.setLogin))
                }
                Divider()
                SettingsRow(compact: compact) {
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsSwitch(l("拔下接收器后隐藏菜单栏图标", "Hide menu bar icon when unplugged"), isOn: $m.hide)
                        if m.hide {
                            Text(l("重新打开麦冲星或插入接收器可恢复图标。",
                                   "Reopen MicPulsar or connect the receiver to restore the icon."))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                SettingsRow(compact: compact) {
                    Text(l("语言", "Language"))
                    Spacer()
                    Segments(title: l("语言", "Language"), options: Language.allCases, selection: $m.language, name: l.language)
                }
            }
#if SPARKLE_PREVIEW
            UpdateControls(l: l, compact: compact)
#endif
            if ["login", "move"].contains(m.info) {
                Text(l.info(m.info)).foregroundStyle(.secondary).font(.callout)
            }
        }
        .toggleStyle(.switch).controlSize(.small)
        .font(.system(size: 13))
    }
}

private struct AboutSettings: View {
    let l: Labels
    @Binding var zoom: Bool
    @Binding var hover: Bool

    var body: some View {
        VStack(spacing: 6) {
            Button { zoom = true } label: {
                AppArt(side: 146)
                    .overlay(alignment: .bottomTrailing) {
                        if hover {
                            Image(systemName: "plus.magnifyingglass")
                                .frame(width: 28, height: 28)
                                .background(.regularMaterial, in: Circle()).padding(7)
                        }
                    }.contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hover = $0 }
                .accessibilityLabel(l("放大应用图标", "Enlarge app icon"))
                .help(l("点击放大", "Click to enlarge"))
            Text(l.product).font(.system(size: 22, weight: .bold, design: .rounded))
            Text(l.alternateName).font(.system(size: 14)).foregroundStyle(.secondary)
            Text(l("版本 ", "Version ") + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                .foregroundStyle(.secondary).padding(.top, 4)
            Text("diligentpig & Codex").padding(.top, 5)
            SettingsGroup(title: l("电量为什么是估算值？", "Why is the percentage an estimate?")) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(l("接收器只上报七个电量档位。麦冲星把每一档换算成大致的百分比，所以电量会分段变化。",
                           "The receiver reports seven battery levels. MicPulsar maps each level to an estimated percentage, so readings change in steps."))
                        .font(.callout).lineSpacing(3).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        ForEach(1...7, id: \.self) { gauge in
                            let t = TX(id: 1, model: "", gauge: gauge, charging: false)
                            VStack {
                                Capsule().fill(t.color).frame(height: 6)
                                Text("\(t.pct ?? 0)%").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(.vertical, 16)
            }.frame(maxWidth: 510).padding(.top, 16)
            Label(l("应用通过 USB 读取接收器的设备状态，不读取或录制音频。",
                    "The app reads device status over USB. It never accesses or records microphone audio."),
                  systemImage: "hand.raised")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 510, alignment: .leading).padding(.top, 8)
        }.frame(maxWidth: .infinity)
    }
}
