import SwiftUI

struct NotificationSettings: View {
    @ObservedObject var m: Monitor
    private var l: Labels { m.l }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsGroup(title: l("电量提醒", "Battery alerts")) {
                VStack(alignment: .leading, spacing: 5) {
                    SettingsSwitch(l("低电量提醒", "Low battery alerts"),
                                   isOn: Binding(get: { m.alerts }, set: { m.setAlert(.low, enabled: $0) }))
                    detail(m.alerts
                        ? l("未充电时，电量降到约 \(m.threshold)% 或以下提醒一次。",
                            "Notify once at about \(m.threshold)% or below when the microphone isn’t charging.")
                        : l("状态图标仍会标示低电量。", "The status icon still shows low battery."))
                }.padding(.vertical, 12)
                if m.alerts {
                    Divider()
                    SettingsRow(compact: false) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(l("提醒阈值", "Alert threshold"))
                            detail(l("按麦克风实际可读的电量档位选择。", "Choose from the levels the microphone reports."))
                        }
                        Spacer(minLength: 0)
                        Segments(title: l("提醒阈值", "Alert threshold"), options: TX.thresholds,
                                 selection: Binding(get: { m.threshold }, set: m.setThreshold)) { "\($0)%" }
                    }.padding(.vertical, 4)
                }
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    SettingsSwitch(l("充至最高档", "Top battery level"),
                                   isOn: Binding(get: { m.chargeAlerts }, set: { m.setAlert(.top, enabled: $0) }))
                    detail(l("麦克风在充电过程中首次上报最高电量档位（约 100%）时提醒一次。",
                             "Notify once when the microphone’s battery gauge rises to its highest level (about 100%) during charging."))
                }.padding(.vertical, 12)
            }
            if m.units.count > 1 {
                detail(l("每支麦克风单独判断，同时触发的同类提醒会合并为一条。",
                         "Each microphone is checked separately. Simultaneous alerts of the same type are grouped."))
            }
            if m.needsSettings {
                Text(l("需要允许系统通知才能收到电量提醒。",
                       "Allow notifications in System Settings to receive battery alerts."))
                Button {
                    if m.permission == .ask { m.syncPermission(interactive: true) }
                    else { m.showNotificationSettings() }
                } label: {
                    if m.permission == .ask {
                        Label(l("允许通知", "Allow notifications"), systemImage: "bell")
                    } else {
                        Label(l("打开系统通知设置", "Open Notification Settings"), systemImage: "arrow.up.forward.square")
                    }
                }.buttonStyle(.link)
            }
            if ["notify", "delivery"].contains(m.info) { detail(l.info(m.info)) }
        }.font(.system(size: 13)).toggleStyle(.switch).controlSize(.small)
    }
}

// The selection follows a known transmitter across slots. An unknown slot
// can be selected for display, but cannot be used to save a name.
struct DevicePicker: View {
    @ObservedObject var m: Monitor
    @ObservedObject var session: SettingsSession

    var body: some View {
        if m.units.count > 1 {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(m.units) { tx in
                    let selected = session.current(in: m.units)?.id == tx.id
                    Button { session.choose(tx) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Text("TX\(tx.id)").fontWeight(.semibold)
                                if let serial = tx.identity?.serial {
                                    Text("···· \(serial.suffix(4))").font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                            }
                            HStack(spacing: 4) {
                                Text(m.name(tx)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                BatteryValue(tx: tx, l: m.l).layoutPriority(1)
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 9)
                            .background(selected ? Color.accentColor.opacity(0.07) : Color(nsColor: .controlBackgroundColor),
                                        in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11)
                                .strokeBorder(selected ? Color.accentColor : .primary.opacity(0.1), lineWidth: selected ? 1.5 : 1))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(m.description(for: tx))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

private final class NicknameDraft: ObservableObject {
    @Published var value: String
    init(_ value: String) { self.value = value }
}

private struct NicknameEditor: View {
    @ObservedObject var m: Monitor
    let tx: TX
    @StateObject private var draft: NicknameDraft
    @FocusState private var editing: Bool

    init(m: Monitor, tx: TX) {
        self.m = m
        self.tx = tx
        _draft = StateObject(wrappedValue: NicknameDraft(m.name(tx)))
    }

    var body: some View {
        let l = m.l
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(l("设备昵称", "Nickname")).frame(width: 95, alignment: .leading)
                if tx.identity != nil {
                    TextField(l("设备昵称", "Nickname"), text: Binding(get: { draft.value }, set: { input in
                        draft.value = String(input.prefix(32))
                        m.rename(tx, to: draft.value)
                    }))
                    .textFieldStyle(.roundedBorder).focused($editing)
                    .onSubmit { editing = false }
                    .onChange(of: editing) { _, focused in if !focused { draft.value = m.name(tx) } }
                    .accessibilityIdentifier("devices.nickname")
                    Button {
                        draft.value = l.model(tx)
                        m.rename(tx, to: "")
                    } label: {
                        Label(l("恢复默认", "Reset"), systemImage: "arrow.uturn.backward")
                    }.buttonStyle(.link).disabled(draft.value == l.model(tx))
                } else {
                    Spacer()
                    Text(l("无法设置昵称", "Nickname unavailable")).foregroundStyle(.secondary)
                }
            }
            Text(tx.identity == nil
                 ? l("未读到可靠的发射器序列号，无法区分同型号的麦克风。",
                     "A reliable serial number is needed to distinguish microphones of the same model.")
                 : l("此昵称仅用于本机。", "This nickname is used only on this computer."))
                .font(.caption).foregroundStyle(.secondary).padding(.leading, tx.identity == nil ? 0 : 107)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 11)
    }
}

struct DeviceSettings: View {
    @ObservedObject var m: Monitor
    @ObservedObject var session: SettingsSession
    private var l: Labels { m.l }

    private func field(_ title: String, _ value: String?, copy: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                if copy {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .help(l("复制序列号", "Copy serial number"))
                    .accessibilityLabel(l("复制序列号", "Copy serial number"))
                }
            } else {
                Text(l("未读取到", "Unavailable")).foregroundStyle(.secondary)
            }
        }.frame(minHeight: 35)
    }

    @ViewBuilder private func identifiers(_ identity: DeviceIdentity?) -> some View {
        field(l("序列号", "Serial number"), identity?.serial, copy: true)
        Divider()
        field(l("固件版本", "Firmware version"), identity?.firmware)
    }

    private func summary(_ tx: TX) -> some View {
        HStack(spacing: 15) {
            ZStack {
                Circle().stroke(.secondary.opacity(0.17), lineWidth: 4)
                Circle().trim(from: 0, to: CGFloat(tx.pct ?? 0)/100)
                    .stroke(tx.color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                Product(tx: tx, finish: m.finish).frame(width: 41, height: 41)
            }.frame(width: 66, height: 66).padding(3)
            VStack(alignment: .leading, spacing: 5) {
                Text(m.name(tx)).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    .help(m.name(tx)).accessibilityIdentifier("devices.currentName")
                HStack(spacing: 6) {
                    Circle().fill(tx.color).frame(width: 7, height: 7)
                    Text(l.status(tx))
                    Text(l("无线发射器", "Wireless transmitter")).foregroundStyle(.secondary)
                }.font(.callout)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                BatteryValue(tx: tx, l: l).font(.title2.weight(.semibold))
                Button(l("查看历史", "View history")) {
                    session.choose(tx)
                    session.select(.history)
                }.buttonStyle(.link)
            }.fixedSize()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DevicePicker(m: m, session: session)
            if let tx = session.current(in: m.units) {
                summary(tx)
                SettingsGroup(title: l("发射器", "Transmitter")) {
                    NicknameEditor(m: m, tx: tx).id(tx.identity?.key ?? "slot-\(tx.id)-\(tx.model)")
                    Divider()
                    field(l("产品型号", "Model"), l.model(tx))
                    Divider()
                    identifiers(tx.identity)
                }
            } else {
                Label(m.message, systemImage: "mic.slash").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            }
            SettingsGroup(title: l("USB 接收器", "USB receiver")) {
                HStack {
                    Image(systemName: "cable.connector")
                    Text(l("连接状态", "Connection"))
                    Spacer()
                    if m.state == "absent" {
                        Text(l("未连接", "Disconnected")).foregroundStyle(.secondary)
                    } else if m.state == "start" {
                        Text(l("正在检查…", "Checking…")).foregroundStyle(.secondary)
                    } else {
                        Circle().fill(Color.green).frame(width: 7, height: 7)
                        Text(l("已连接", "Connected"))
                    }
                }.frame(minHeight: 35)
                if m.state != "absent" && m.state != "start" {
                    Divider()
                    identifiers(m.receiver)
                }
            }
        }.font(.system(size: 13))
    }
}
