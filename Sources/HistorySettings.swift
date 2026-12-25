import SwiftUI

struct HistorySettings: View {
    @ObservedObject var m: Monitor
    @ObservedObject var session: SettingsSession
    @ObservedObject private var history: BatteryHistory
    @ObservedObject private var nav: HistoryNavigation

    init(m: Monitor, session: SettingsSession) {
        self.m = m
        self.session = session
        nav = session.historyNavigation
        history = m.history
    }

    private var l: Labels { m.l }
    private var tx: TX? { session.current(in: m.units) }
    private var summary: HistorySummary? {
        guard let tx else { return history.recent.first }
        guard let key = tx.identity?.key else { return nil }
        return history.recent.first { $0.key == key }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var device: some View {
        if m.units.count > 1 {
            DevicePicker(m: m, session: session)
        } else if let tx {
            HStack {
                Button {
                    session.choose(tx)
                    session.select(.devices)
                } label: {
                    HStack { Text(m.name(tx)).lineLimit(1); Image(systemName: "info.circle") }
                }.buttonStyle(.link)
                Spacer()
                BatteryValue(tx: tx, l: l)
            }
        } else if let summary {
            HStack {
                Text(m.deviceNames[summary.key] ?? summary.model).fontWeight(.medium)
                Spacer()
                caption(l("最近记录的麦克风", "Last recorded microphone"))
            }
        }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Color.clear.frame(height: 0).id("start")
                    if nav.manage {
                        HistoryTransfer(m: m, nav: nav)
                    } else {
                        device
                        if history.failed {
                            Label(l("无法读写本机电量历史，请检查磁盘空间和文件权限。",
                                    "Battery history is unavailable. Check free space and file permissions."),
                                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        } else if let tx, tx.identity == nil {
                            caption(l("暂时无法确认这支麦克风的序列号。为避免混淆，这次读数不会保存。",
                                      "This reading won’t be saved because the microphone’s serial number is unavailable."))
                        } else if let summary, !summary.sessions.isEmpty {
                            HistoryDashboard(summary: summary, l: l, nav: nav, history: history)
                        } else {
                            ContentUnavailableView {
                                Label(l("暂无电量历史", "No battery history"), systemImage: "chart.bar")
                            } description: {
                                Text(l("连接麦克风后，使用和充电记录会自动保存在本机。",
                                       "Connect a microphone to start saving battery history on this computer."))
                            }.frame(minHeight: 180)
                        }
                        if nav.detail == nil {
                            HStack {
                                caption(l("电量历史保存在本机。应用不会录音。",
                                          "Battery history is stored on this computer. The app never records audio."))
                                Spacer()
                                Button(l("数据管理…", "Manage data…")) { nav.manage = true }
                                    .buttonStyle(.link).accessibilityIdentifier("history.manage")
                            }
                        }
                    }
                }
                .font(.system(size: 13)).padding(.top, -12)
                .frame(maxWidth: 830).frame(maxWidth: .infinity)
                .padding(.horizontal, 26).padding(.bottom, 20)
            }
            .onChange(of: nav.detail) { old, new in
                if new == nil, let old { scroll.scrollTo(old, anchor: .center) }
                else { scroll.scrollTo("start") }
            }
            .onChange(of: nav.manage) { _, _ in scroll.scrollTo("start") }
            .onChange(of: summary?.key) { _, _ in nav.reset() }
        }
        .onAppear { history.browse(true) }
        .onDisappear { history.browse(false) }
    }
}

final class HistoryNavigation: ObservableObject {
    @Published var range = HistoryRange.month
    @Published var metric = HistorySession.Kind.usage
    @Published var date: Date?
    @Published var zoom: [DateInterval] = []
    @Published var detail: Date?
    @Published var explanation = false
    @Published var manage = false
    @Published var limit = 25
    func reset() {
        zoom = []; date = nil; detail = nil; limit = 25
    }
}

private struct HistoryDashboard: View {
    let summary: HistorySummary
    let l: Labels
    @ObservedObject var nav: HistoryNavigation
    let history: BatteryHistory
    typealias Kind = HistorySession.Kind

    var body: some View {
        let report = HistoryAnalysis(summary.sessions, range: nav.range, zoom: nav.zoom.last)
        let selected = report.bins.first { $0.id == nav.date }
        let scope = selected?.span ?? report.span
        let days = report.days(in: scope)
        if nav.detail == nil { toolbar(report) }
        if let date = nav.detail ?? (nav.range == .today ? scope.start : nil),
           let span = report.calendar.dateInterval(of: .day, for: date) {
            let day = days.first { $0.id == date } ?? HistoryDay(span: span, rows: [])
            HistoryDetail(key: summary.key, day: day, l: l, nav: nav, history: history)
                .id(day.id).id(summary.key)
        } else {
            HistoryChart(report: report, l: l, nav: nav)
            daily(days, selected: selected.map { report.label($0, short: false, l: l) })
            references(report)
        }
    }

    private func toolbar(_ report: HistoryAnalysis) -> some View {
        let span = nav.range == .today ? "" : l.day(report.span.start) + " – " + l.day(report.span.end.addingTimeInterval(-1))
        return ViewThatFits(in: .horizontal) {
            HStack { ranges; Spacer(); Text(span).font(.caption).foregroundStyle(.secondary).fixedSize() }
            VStack(alignment: .leading, spacing: 6) { ranges; Text(span).font(.caption).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var ranges: some View {
        if nav.zoom.isEmpty {
            Segments(title: l("时间范围", "Date range"), options: HistoryRange.allCases,
                     selection: Binding(get: { nav.range }, set: { nav.range = $0; nav.reset() })) { $0.name(l) }
        } else {
            Button { nav.date = nav.zoom.removeLast().start; nav.limit = 25 } label: {
                Label(l("返回上一级", "Back to overview"), systemImage: "chevron.left")
            }.buttonStyle(.link)
        }
    }

    private func references(_ report: HistoryAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l("续航与充电参考", "Runtime & charging")).fontWeight(.semibold)
                Spacer()
                Button { nav.explanation.toggle() } label: {
                    HStack(spacing: 4) { Text(l("典型时长", "Typical duration")); Image(systemName:"info.circle") }
                }.buttonStyle(.link)
            }
            VStack(spacing: 0) {
                ForEach([Kind.usage, .charging], id: \.self) { kind in
                    let estimate = report.reference(kind)
                    let use = kind == .usage
                    if !use { Divider() }
                    HStack(spacing: 10) {
                        Image(systemName: use ? "battery.75percent" : "bolt.fill")
                            .foregroundStyle(use ? Color.blue : .green).frame(width: 20)
                        Text(use ? l("续航", "Runtime") : l("充电", "Charging")).frame(width: 64, alignment: .leading)
                        Text(use ? "100% → 20%" : "20% → 100%").foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        if let median = estimate.median { Text(l.elapsed(median)).fontWeight(.medium) }
                        Text(l.completeRecords(estimate.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 10)
                }
                if nav.explanation {
                    Divider()
                    Text(l("完整记录必须从上方标注的起始档位持续到结束档位，期间读数不能中断。所选时间范围内有至少 3 条完整记录时，显示时长的中位数。",
                           "A complete record covers the battery levels shown from start to finish without gaps. Typical duration is the median of at least three complete records in the selected date range."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
                }
            }.padding(.horizontal, 13).historyCard()
        }
    }

    private func daily(_ list: [HistoryDay], selected: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l("每日汇总", "Daily summary")).fontWeight(.semibold)
                if let selected { Text(selected).foregroundStyle(.secondary) }
                Spacer()
                Text(l("选择日期查看时段", "Select a day to see periods"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 0) {
                if list.isEmpty {
                    Text(l("这段时间没有记录到使用或充电时长。", "No usage or charging time recorded."))
                        .foregroundStyle(.secondary).padding(22)
                } else {
                    HStack {
                        Text(l("日期", "Date")).frame(maxWidth: .infinity, alignment: .leading)
                        Label(l("使用", "Usage"), systemImage: "mic.fill").foregroundStyle(.blue)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Label(l("充电", "Charging"), systemImage: "bolt.fill").foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Spacer().frame(width: 16)
                    }.font(.callout).foregroundStyle(.secondary).padding(.vertical, 9)
                }
                ForEach(list.prefix(nav.limit)) { day in
                    Divider()
                    Button { nav.detail = day.id } label: {
                        HStack {
                            Text(l.day(day.id)).frame(maxWidth: .infinity, alignment: .leading)
                            Text(l.historyTime(day.usage)).frame(maxWidth: .infinity, alignment: .trailing)
                            Text(l.historyTime(day.charging)).frame(maxWidth: .infinity, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).frame(width: 16)
                        }.monospacedDigit().padding(.vertical, 11).contentShape(Rectangle())
                    }.buttonStyle(.plain).id(day.id)
                }
                if list.count > nav.limit {
                    Divider()
                    Button(l("显示更多", "Show more") + " · \(nav.limit) / \(list.count)") { nav.limit += 50 }
                        .buttonStyle(.link).padding(10)
                }
            }.padding(.horizontal, 13).historyCard()
        }
    }
}

extension View {
    func historyCard() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
    }
}
