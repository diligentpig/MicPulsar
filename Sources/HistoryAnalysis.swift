import Foundation
import SwiftUI

enum HistoryRange: Int, CaseIterable {
    case week = 7, month = 30, year = 365, all = 0
    func name(_ l: Labels) -> String {
        switch self {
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
                Text(report.bins.contains(where: \.known) ? l.elapsed(total.duration) : "—")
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
