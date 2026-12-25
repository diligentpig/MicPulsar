import Foundation
import SwiftUI

enum HistoryRange: Int, CaseIterable {
    case today = 1, week = 7, month = 30, year = 365, all = 0
    func name(_ l: Labels) -> String {
        switch self {
        case .today: return l("今天", "Today")
        case .week: return l("近 7 天", "7 days")
        case .month: return l("近 30 天", "30 days")
        case .year: return l("近一年", "1 year")
        case .all: return l("全部时间", "All time")
        }
    }
}

extension HistorySession {
    func included(in span: DateInterval) -> Bool {
        if kind == .rise || start == end { return span.start <= end && end < span.end }
        return start < span.end && end > span.start
    }

    func seconds(in span: DateInterval) -> Double {
        kind == .rise ? 0 : max(0, min(end, span.end).timeIntervalSince(max(start, span.start)))
    }

    var comparable: Bool {
        guard samples > 1, let reason else { return false }
        return ["changed","unlinked","absent","disconnected","receiverChanged"].contains(reason)
    }
}

extension HistorySession.Kind {
    func name(_ l: Labels) -> String {
        switch self {
        case .usage: return l("使用", "Usage")
        case .charging: return l("充电", "Charging")
        case .rise: return l("重新连接后电量升高", "Higher battery after reconnection")
        }
    }
}

extension Labels {
    func elapsed(_ duration: Double) -> String {
        let seconds = Int(duration.rounded())
        if seconds < 60 { return self("\(seconds) 秒", "\(seconds)s") }
        let minutes = seconds / 60
        if minutes < 60 {
            let s = seconds % 60
            if s == 0 { return self("\(minutes) 分钟", "\(minutes)m") }
            return self("\(minutes) 分 \(s) 秒", "\(minutes)m \(s)s")
        }
        let h = minutes / 60, m = minutes % 60
        return self("\(h) 小时", "\(h)h") + (m == 0 ? "" : self(" \(m) 分", " \(m)m"))
    }
    func completeRecords(_ n: Int) -> String {
        if n < 3 { return self("完整记录 \(n) / 3 条", "\(n) of 3 complete records") }
        return self("\(n) 条完整记录", "\(n) complete records")
    }
    func day(_ date: Date, year: Bool = true) -> String {
        let locale = Locale(identifier: zh ? "zh_CN" : "en_US")
        let style = Date.FormatStyle().month(.abbreviated).day().locale(locale)
        return date.formatted(year ? style.year() : style)
    }
}

struct HistoryAnalysis {
    typealias Kind = HistorySession.Kind
    enum Grain { case day, week, month, quarter, year }
    struct Total {
        var duration = 0.0
        var count = 0
        mutating func add(_ seconds: Double) {
            if seconds > 0 { duration += seconds; count += 1 }
        }
    }
    struct Bin: Identifiable {
        let span: DateInterval
        var id: Date { span.start }
        var usage = Total(), charging = Total()
        var known = false
        var rise = false
        func total(_ metric: Kind) -> Total { metric == .usage ? usage : charging }
    }

    let span: DateInterval
    let grain: Grain
    let bins: [Bin]
    let sessions: [HistorySession]
    let calendar: Calendar
    private let preceding: HistorySession?
    private let usage: Total
    private let charging: Total
    func total(_ metric: Kind) -> Total { metric == .usage ? usage : charging }

    init(_ rows: [HistorySession], range: HistoryRange, zoom: DateInterval? = nil,
         now: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        let stop = calendar.date(byAdding: .day, value: 1, to: today)!
        let first: Date
        switch range {
        case .all: first = calendar.startOfDay(for: min(today, rows.map(\.start).min() ?? today))
        case .year:
            first = calendar.date(byAdding: .month, value: -11, to: calendar.dateInterval(of: .month, for: today)!.start)!
        default: first = calendar.date(byAdding: .day, value: -range.rawValue, to: stop)!
        }
        let period = zoom ?? DateInterval(start: first, end: stop)
        span = period
        let days = calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 1
        let unit: Grain
        if zoom != nil { unit = days <= 31 ? .day : .month }
        else if range == .year { unit = .month }
        else if days <= 30 { unit = .day }
        else if days <= 183 { unit = .week }
        else if days <= 731 { unit = .month }
        else if days <= 2192 { unit = .quarter }
        else { unit = .year }
        grain = unit
        var cursor = period.start
        var columns: [Bin] = []
        while cursor < period.end {
            let next: Date
            switch unit {
            case .day, .week: next = calendar.date(byAdding: .day, value: unit == .day ? 1 : 7, to: cursor)!
            case .month: next = calendar.dateInterval(of: .month, for: cursor)!.end
            case .quarter:
                let months = 3 - (calendar.component(.month, from: cursor) - 1) % 3
                next = calendar.date(byAdding: .month, value: months, to: calendar.dateInterval(of: .month, for: cursor)!.start)!
            case .year: next = calendar.dateInterval(of: .year, for: cursor)!.end
            }
            let end = min(next, period.end)
            columns.append(Bin(span: DateInterval(start: cursor, end: end)))
            cursor = end
        }
        let selected = rows.filter { $0.included(in: period) }
        sessions = selected
        preceding = rows.lazy.filter { $0.kind != .rise && $0.start < period.start && $0.end <= period.start }
            .max { ($0.end, $0.id) < ($1.end, $1.id) }
        var use = Total(), charge = Total()
        for row in selected {
            // Count a session once for the range, even if it spans several bars.
            if row.kind == .usage { use.add(row.seconds(in: period)) }
            if row.kind == .charging { charge.add(row.seconds(in: period)) }
            for i in columns.indices where row.included(in: columns[i].span) {
                let seconds = row.seconds(in: columns[i].span)
                switch row.kind {
                case .usage: columns[i].usage.add(seconds)
                case .charging: columns[i].charging.add(seconds)
                case .rise: columns[i].rise = true
                }
                if row.kind != .rise { columns[i].known = true }
            }
        }
        bins = columns
        usage = use
        charging = charge
    }

    func reference(_ kind: Kind) -> (count: Int, median: Double?) {
        let values = sessions.compactMap { row -> Double? in
            guard row.kind == kind, row.comparable, row.start >= span.start, row.end <= span.end,
                  row.first == (kind == .usage ? 100 : 20), row.last == (kind == .usage ? 20 : 100)
            else { return nil }
            return row.duration
        }
        return (values.count, Self.median(values))
    }

    static func median(_ values: [Double]) -> Double? {
        guard values.count >= 3 else { return nil }
        let sorted = values.sorted()
        return (sorted[(values.count - 1)/2] + sorted[values.count/2]) / 2
    }

    func label(_ bin: Bin, short: Bool, l: Labels) -> String {
        let d = bin.span.start
        let year = calendar.component(.year, from: d), month = calendar.component(.month, from: d)
        let day = calendar.component(.day, from: d)
        switch grain {
        case .day: return short ? "\(month)/\(day)" : l.day(d)
        case .week: return short ? "\(month)/\(day)" : l.day(d, year: false) + " – " + l.day(bin.span.end.addingTimeInterval(-1))
        case .month: return short ? "\(year % 100)/\(month)" : l("\(year) 年 \(month) 月", d.formatted(.dateTime.month().year().locale(Locale(identifier:"en_US"))))
        case .quarter: return "\(short ? year % 100 : year) Q\((month-1)/3+1)"
        case .year: return String(year)
        }
    }
}

// Presentation only. Store sessions and the samples used for backup and runtime
// estimates stay intact. Build periods before filtering so charging always breaks usage.
struct HistoryPeriod: Identifiable, Equatable {
    let span: DateInterval
    var parts: [HistorySession]
    var id: Int64 { parts[0].id }
    var kind: HistorySession.Kind { parts[0].kind }
    var start: Date { max(span.start, parts[0].start) }
    var end: Date { min(span.end, parts.last!.end) }
    var duration: Double { parts.reduce(0) { $0 + $1.seconds(in: span) } }
    var live: Bool { parts.last!.reason == nil && parts.last!.end < span.end }
    var levels: String? {
        guard let a = parts.first, let b = parts.last, a.start >= span.start, b.end <= span.end else { return nil }
        return a.first == b.last ? "≈\(a.first)%" : "≈\(a.first)% → ≈\(b.last)%"
    }
    // Only the end reason is stored. Describe the observed transition, never
    // infer a physical unplug, a power button press or the exact event time.
    let previousReason: String?
    func startLabel(_ l: Labels) -> String {
        if parts[0].start < span.start { return l("从前一天延续", "From previous day") }
        switch previousReason {
        case "absent": return l("USB 接收器恢复连接", "USB receiver reconnected")
        case "receiverChanged": return l("USB 接收器已连接", "USB receiver connected")
        case "unlinked", "disconnected": return l("发射器恢复连接", "Transmitter reconnected")
        case "changed": return kind == .usage ? l("充电结束", "Charging stopped") : l("开始充电", "Charging started")
        case "sleep": return l("Mac 唤醒后", "After wake")
        case "quit", "restart": return l("应用重新启动后", "After app restart")
        case "busy", "timeout", "unknown", "gauge", "gap", "identity", "storage":
            return l("恢复读取", "Readings resumed")
        default: return l("开始记录", "First reading")
        }
    }

    func endLabel(_ l: Labels) -> String {
        let last = parts[parts.count - 1]
        if last.end > span.end || (last.end == span.end && last.reason == nil) {
            return l("延续至次日", "Into next day")
        }
        switch last.reason {
        case nil: return l("进行中", "In progress")
        case "absent": return l("USB 接收器断开", "USB receiver disconnected")
        case "receiverChanged": return l("USB 连接变化", "USB connection changed")
        case "unlinked", "disconnected": return l("发射器断开", "Transmitter disconnected")
        case "changed": return kind == .usage ? l("开始充电", "Charging started") : l("充电结束", "Charging stopped")
        case "sleep": return l("Mac 休眠", "Mac asleep")
        case "quit": return l("应用退出", "App closed")
        case "restart": return l("应用中断", "App interrupted")
        case "busy", "timeout", "unknown", "gauge", "gap", "identity", "storage":
            return l("读取中断", "Readings interrupted")
        case "clock": return l("系统时间变化", "Clock changed")
        default: return l("记录结束", "Last reading")
        }
    }

    func joins(_ next: HistorySession) -> Bool {
        guard let previous = parts.last, let reason = previous.reason,
              ["quit","restart","timeout","busy","unknown"].contains(reason),
              previous.kind == next.kind, next.kind != .rise,
              (0...120).contains(next.start.timeIntervalSince(previous.end)) else { return false }
        return kind == .usage ? next.first <= previous.last : next.first >= previous.last
    }
}

struct HistoryDay: Identifiable, Equatable {
    let span: DateInterval
    var id: Date { span.start }
    let periods: [HistoryPeriod]
    var usage: Double { total(.usage) }
    var charging: Double { total(.charging) }
    func total(_ kind: HistorySession.Kind) -> Double {
        periods.reduce(0) { $0 + ($1.kind == kind ? $1.duration : 0) }
    }
    init(span: DateInterval, rows: [HistorySession], preceding: HistorySession? = nil) {
        var previous = preceding
        self.span = span
        var grouped: [HistoryPeriod] = []
        func time(_ row: HistorySession) -> Date { row.kind == .rise ? row.end : row.start }
        for row in rows.sorted(by: { (time($0), $0.id) < (time($1), $1.id) }) {
            if grouped.last?.joins(row) == true {
                grouped[grouped.count-1].parts.append(row)
            } else {
                let reason = previous.flatMap { $0.end <= row.start ? $0.reason : nil }
                grouped.append(HistoryPeriod(span: span, parts: [row], previousReason: reason))
            }
            // Keep single readings as boundary evidence even when not shown as
            // periods. Offline rises only describe a level change across a gap.
            if row.kind != .rise { previous = row }
        }
        periods = grouped.reversed().filter { $0.duration > 0 || $0.live || $0.kind == .rise }
    }
}

extension HistoryAnalysis {
    func days(in scope: DateInterval) -> [HistoryDay] {
        var rows: [Date:[HistorySession]] = [:]
        for row in sessions where row.included(in: scope) {
            var day = calendar.startOfDay(for: row.kind == .rise ? row.end : max(scope.start, row.start))
            repeat {
                rows[day, default: []].append(row)
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            } while day < min(row.end, scope.end)
        }
        var previous = preceding
        if scope.start > span.start {
            previous = sessions.lazy.filter { $0.kind != .rise && $0.start < scope.start && $0.end <= scope.start }
                .max { ($0.end, $0.id) < ($1.end, $1.id) } ?? previous
        }
        var result: [HistoryDay] = []
        for start in rows.keys.sorted() {
            let records = rows[start]!
            let day = HistoryDay(span: calendar.dateInterval(of: .day, for: start)!, rows: records, preceding: previous)
            if !day.periods.isEmpty { result.append(day) }
            previous = records.lazy.filter { $0.kind != .rise }.max { ($0.end, $0.id) < ($1.end, $1.id) } ?? previous
        }
        return result.reversed()
    }
}

extension Labels {
    func historyTime(_ seconds: Double) -> String {
        guard seconds >= 60 else { return seconds > 0 ? self("不足 1 分钟","< 1 min") : "—" }
        return elapsed((seconds / 60).rounded() * 60)
    }
}

private final class ChartHover: ObservableObject {
    @Published var date: Date?
}

struct HistoryChart: View {
    typealias Kind = HistorySession.Kind
    let report: HistoryAnalysis
    let l: Labels
    @ObservedObject var nav: HistoryNavigation
    @StateObject private var hover = ChartHover()
    private var use: Bool { nav.metric == .usage }
    private var color: Color { use ? .blue : .green }
    private var maximum: Double {
        let peak = report.bins.map { $0.total(nav.metric).duration }.max() ?? 0
        return [60,120,300,600,1200,1800,3600,7200,14400,21600,28800,43200,86400,172800,360000,720000,1800000]
            .first(where: { $0 >= peak }) ?? ceil(peak / 360000) * 360000
    }

    private func choice(_ kind: Kind) -> some View {
        let isUse = kind == .usage, selected = nav.metric == kind
        let tone: Color = isUse ? .blue : .green
        let total = report.total(kind)
        return Button { nav.metric = kind } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: isUse ? "battery.75percent" : "bolt.fill").foregroundStyle(tone)
                    Text(isUse ? l("累计使用", "Total usage") : l("累计充电", "Total charging"))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(tone) }
                }
                Text(l.historyTime(total.duration))
                    .font(.system(size: 21, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }.padding(.horizontal, 13).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                .background(tone.opacity(selected ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? tone.opacity(0.55) : Color.clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var heading: String {
        let prefix: String
        switch report.grain {
        case .day: prefix = l("每日", "Daily ")
        case .week: prefix = l("每周", "Weekly ")
        case .month: prefix = l("每月", "Monthly ")
        case .quarter: prefix = l("每季度", "Quarterly ")
        case .year: prefix = l("每年", "Annual ")
        }
        return prefix + (use ? l("累计使用", "usage") : l("累计充电", "charging"))
    }
    private func value(_ bin: HistoryAnalysis.Bin) -> String {
        let total = bin.total(nav.metric)
        if total.count > 0 { return l.elapsed(total.duration) }
        if !use && bin.rise { return l("无法确定充电时长", "Charging time unknown") }
        if !bin.known { return l("此期间没有电量记录", "No readings for this period") }
        return use ? l("未记录到使用时长", "No usage time recorded") : l("未记录到充电时长", "No charging time recorded")
    }

    private func axis(_ n: Double) -> String {
        if n == 0 { return "0" }
        if n < 3600 { return n < 60 ? l.elapsed(n) : String(format: "%g", n / 60) + l(" 分", "m") }
        return String(format: "%g", n/3600) + l(" 时","h")
    }
    private func select(_ date: Date?) {
        if report.grain == .day, let date {
            nav.detail = date
            return
        }
        nav.date = date
        nav.limit = 25
    }

    private func bar(_ bin: HistoryAnalysis.Bin, height: CGFloat, scale: Double) -> some View {
        let amount = bin.total(nav.metric).duration
        let active = nav.date == bin.id || hover.date == bin.id
        let description = report.label(bin, short: false, l: l) + " · " + value(bin)
        return Button { select(nav.date == bin.id ? nil : bin.id) } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4).fill(active ? color.opacity(0.12) : Color.clear)
                if amount > 0 {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color.opacity(active || nav.date == nil ? 0.92 : 0.35))
                        .frame(maxWidth: 34).frame(height: max(2, height * amount / scale))
                        .padding(.horizontal, 2)
                } else {
                    Text(bin.known ? "·" : "–").foregroundStyle(.secondary).fontWeight(.bold)
                }
            }.frame(maxWidth: .infinity).frame(height: height).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(description).help(description)
            .accessibilityAddTraits(nav.date == bin.id ? .isSelected : [])
            .onHover { inside in
                if inside { hover.date = bin.id }
                else if hover.date == bin.id { hover.date = nil }
            }
    }

    private var chart: some View {
        let scale = maximum, bins = report.bins
        let steps = min(bins.count, bins.count <= 7 && report.grain == .day ? 7 : 5)
        let ticks = (0..<steps).map { Int((Double($0 * (bins.count - 1)) / Double(max(1,steps - 1))).rounded()) }
        return GeometryReader { geometry in
            let height = geometry.size.height - 25
            let width = geometry.size.width - 53
            ZStack(alignment: .topLeading) {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 8) {
                        Text(axis(scale * Double(2 - index) / 2)).frame(width: 45, alignment: .trailing)
                        Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
                    }.frame(height: 14).offset(y: height * CGFloat(index) / 2 - 7)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(bins) { bin in bar(bin, height: height, scale: scale) }
                }.frame(width: width).offset(x: 53)
                ForEach(ticks, id: \.self) { i in
                    let x = width * (CGFloat(i) + 0.5) / CGFloat(bins.count)
                    Text(report.label(bins[i], short: true, l: l)).fixedSize()
                        .position(x: 53 + min(width-18, max(12,x)), y: height + 15)
                }
            }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }.frame(height: 143).padding(.top, 5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) { choice(.usage); choice(.charging) }
            HStack {
                Text(heading).fontWeight(.semibold)
                Spacer()
                if let bin = report.bins.first(where: { $0.id == hover.date }) {
                    Text(report.label(bin, short: true, l: l) + " · " + value(bin)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Menu {
                    Button(l("全部日期", "All dates")) { select(nil) }
                    Divider()
                    ForEach(report.bins.reversed()) { bin in
                        Button(report.label(bin, short: false, l: l)) { select(bin.id) }
                    }
                } label: {
                    Text(report.bins.first(where: { $0.id == nav.date }).map { report.label($0,short:false,l:l) }
                         ?? l("全部日期", "All dates"))
                }.fixedSize().controlSize(.small)
            }
            chart
            if let selected = report.bins.first(where: { $0.id == nav.date }) {
                HStack {
                    Text(value(selected)).fontWeight(.medium)
                    Spacer()
                    if report.grain != .day {
                        Button([.week,.month].contains(report.grain) ? l("按天查看", "View days") : l("按月查看", "View months")) {
                            nav.zoom.append(selected.span); select(nil); hover.date = nil
                        }.buttonStyle(.link)
                    }
                    Button { select(nil) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel(l("清除日期选择","Clear date selection"))
                }.padding(8).background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            }
            HStack(alignment: .top, spacing: 12) {
                Text(use ? l("使用时长只计算麦克风已连接到接收器并由电池供电的时间。无法读取电量时暂停计时。",
                             "Usage time includes only periods when the microphone is connected to the receiver and running on battery power. Timing pauses when battery readings are unavailable.")
                         : l("只统计麦克风连接到接收器时记录到的充电时间。",
                             "Charging time includes only the time your mic was connected to the receiver and reported charging."))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(l("· 无累计时长   – 无记录", "· No time logged   – No data")).fixedSize()
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(12).historyCard()
    }
}
