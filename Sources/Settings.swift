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
    let historyNavigation = HistoryNavigation()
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
        // Control-only keys may bypass performKeyEquivalent and go straight to keyDown.
        if event.type == .keyDown, handleEditingKey(event) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        if handleEditingKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    // This menu bar app has no Edit menu to route shortcuts to the field editor.
    // Keep deletion, navigation and input method composition native.
    private func handleEditingKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let editor = firstResponder as? NSTextView,
              editor.isFieldEditor, editor.isEditable, !editor.hasMarkedText() else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == .control && (key == "a" || key == "\u{1}") {
            editor.selectAll(nil)
            return true
        }
        if key == "z", flags == .command || flags == [.command, .shift] {
            let before = editor.string
            if flags.contains(.shift) { editor.undoManager?.redo() }
            else { editor.undoManager?.undo() }
            // Undo can update the field editor without notifying the SwiftUI binding.
            if before != editor.string { editor.didChangeText() }
            return true
        }
        guard flags == .command else { return false }
        switch key {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "v": editor.paste(nil)
        default: return false
        }
        return true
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

// Apply to the whole group OR to individual rows in a shared group.
enum SettingsAvailability {
    case shared
    case trialOnly(Labels)

    var visible: Bool {
        switch self {
        case .shared: return true
        case .trialOnly:
#if DEVELOPER_TRIAL
            return AppBuild.isTrial
#else
            return false
#endif
        }
    }

    @ViewBuilder var badge: some View {
#if DEVELOPER_TRIAL
        if case let .trialOnly(l) = self, visible {
            Text(l("仅 Trial", "Trial only"))
                .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.12), in: Capsule()).fixedSize()
                .help(l("仅开发者 Trial 版本提供此功能。", "Available only in the developer Trial build."))
        }
#else
        EmptyView()
#endif
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    var compact = false
    var availability: SettingsAvailability = .shared
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if availability.visible {
            VStack(alignment: .leading, spacing: compact ? 5 : 7) {
                HStack(spacing: 7) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    availability.badge
                }
                VStack(spacing: 0) { content() }
                    .padding(.horizontal, 15)
                    .background(scheme == .dark ? Color(white: 0.19) : .white,
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.10)))
            }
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
    var availability: SettingsAvailability = .shared
    @ViewBuilder var content: () -> Content
    var body: some View {
        if availability.visible {
            HStack(spacing: 12) {
                availability.badge
                content()
            }
            .padding(.vertical, compact ? 5 : 8)
            .frame(maxWidth: .infinity, minHeight: compact ? 35 : 40)
        }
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
            Text(l("打开面板时，间隔内的有效读数会直接显示。点 ↻ 可随时刷新。",
                   "Opening the panel reuses valid readings within this interval. Click ↻ to refresh now."))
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
#if DEVELOPER_TRIAL
            if AppBuild.isTrial { DiagnosticSettings(diagnostics: m.diagnostics, l: l, compact: compact) }
#endif
            if ["login", "move"].contains(m.info) {
                Text(l.info(m.info)).foregroundStyle(.secondary).font(.callout)
            }
        }
        .toggleStyle(.switch).controlSize(.small)
        .font(.system(size: 13))
    }
}

#if DEVELOPER_TRIAL
private struct DiagnosticSettings: View {
    @ObservedObject var diagnostics: Diagnostics
    let l: Labels
    let compact: Bool

    var body: some View {
        SettingsGroup(title: l("本机诊断", "Local diagnostics"), compact: compact, availability: .trialOnly(l)) {
            SettingsRow(compact: compact) {
                SettingsSwitch(l("保存诊断日志", "Save diagnostic logs"),
                               isOn: Binding(get: { diagnostics.enabled }, set: diagnostics.setEnabled))
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if diagnostics.enabled {
                    if let date = diagnostics.lastAuto {
                        Text(l("上次自动重连后读到电量", "Last verified automatic recovery") + " · " +
                             date.formatted(date: .abbreviated, time: .standard))
                    } else {
                        Text(l("尚无已验证的自动重连记录", "No verified automatic recovery yet"))
                    }
                    if diagnostics.failed {
                        Text(l("无法写入诊断日志，请检查磁盘空间和权限。", "Couldn’t save logs. Check free space and permissions.")).foregroundStyle(.orange)
                    }
                }
                Text(l("仅在本机记录读取与重连事件，保留近 14 天。不含音频、序列号或电量数值。关闭后停止写入，已有文件保留。",
                       "Read and recovery events stay on this Mac for up to 14 days. No audio, serials or battery levels. Turning this off stops logging and keeps existing files."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(l("打开日志文件夹", "Open Log Folder")) {
                    diagnostics.flush()
                    NSWorkspace.shared.open(diagnostics.folder)
                }.buttonStyle(.link)
                    .disabled(!diagnostics.enabled && !FileManager.default.fileExists(atPath: diagnostics.folder.path))
            }.padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#endif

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
            Text(l("版本 ", "Version ") + AppBuild.version)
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
