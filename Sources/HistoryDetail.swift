import SwiftUI

extension Array where Element == HistoryReading {
    // Compare every reading. A drop and recovery may have identical endpoints.
    var hasLevelChange: Bool {
        guard let first else { return false }
        return dropFirst().contains { $0.percent != first.percent }
    }
}

private final class DayTrace: ObservableObject {
    @Published var segments: [[HistoryReading]] = []
    @Published var failed = false
    private var request = UUID()

    func load(key: String, day: HistoryDay, history: BatteryHistory) {
        let token = UUID()
        request = token
        failed = false
        let rows = day.periods.filter { $0.kind != .rise }.flatMap(\.parts)
        history.perform({ store in
            try rows.map { row -> [HistoryReading] in
                let points = try store.samples(key, for: row)
                if points.count > 2, !points.hasLevelChange { return [points[0], points[points.count - 1]] }
                // Keep the endpoints and each change. Never draw across a gap.
                return points.indices.compactMap { i in
                    i == 0 || i == points.count - 1 || points[i-1].percent != points[i].percent ? points[i] : nil
                }
            }
        }) { [weak self] result in
            guard let self, self.request == token else { return }
            switch result {
            case .success(let segments): self.segments = segments
            case .failure: self.failed = true
            }
        }
    }
}

struct HistoryDetail: View {
    let key: String
    let day: HistoryDay
    let l: Labels
    @ObservedObject var nav: HistoryNavigation
    let history: BatteryHistory
    @StateObject private var trace = DayTrace()
    private var periods: [HistoryPeriod] { day.periods.filter { $0.kind != .rise } }

    private func time(_ date: Date) -> String {
        if date == day.span.end { return "24:00" }
        return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier:"en_GB")))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if nav.detail != nil {
                    Button { nav.detail = nil } label: {
                        Label(l("每日汇总", "Daily summary"), systemImage: "chevron.left")
                    }.buttonStyle(.link)
                    Spacer()
                }
                Text(l.day(day.id)).font(.headline)
            }
            if let start = periods.last?.start, let end = periods.first?.end {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        total(true, day.usage)
                        Divider()
                        total(false, day.charging)
                    }.fixedSize(horizontal: false, vertical: true)
                    if trace.failed {
                        Text(l("暂时无法显示电量曲线。", "Battery chart unavailable.")).foregroundStyle(.secondary)
                    } else if end > start {
                        chart(start, end)
                    }
                }.padding(14).historyCard()
                Text(l("使用与充电时段", "Usage & charging periods")).font(.headline)
                LazyVStack(spacing: 0) {
                    ForEach(periods) { period in
                        if period.id != periods.first?.id { Divider() }
                        row(period)
                    }
                }.padding(.horizontal, 14).historyCard()
                Text(l("使用指麦克风已连接且由电池供电。时间范围按有效读数显示，断开等变化可能稍后才检测到。中断期间不计时。",
                       "Usage means connected and running on battery. Times reflect readings. A disconnect may be detected later. Gaps are excluded."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(l("当天没有记录到使用或充电时长。", "No usage or charging time recorded on this day."))
                    .foregroundStyle(.secondary).padding(.vertical, 18)
            }
            if day.periods.contains(where: { $0.kind == .rise }) {
                Label(l("电量曾在离线期间回升，无法确定充电时长。", "Battery increased while offline. Charging time is unknown."),
                      systemImage: "battery.75percent").font(.callout).foregroundStyle(.secondary)
            }
        }.onChange(of: day, initial: true) { _, current in
            trace.load(key: key, day: current, history: history)
        }
    }

    private func total(_ use: Bool, _ seconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(use ? l("累计使用","Total usage") : l("累计充电","Total charging"),
                  systemImage: use ? "mic.fill" : "bolt.fill").foregroundStyle(use ? Color.blue : .green)
            Text(l.historyTime(seconds)).font(.title2).fontWeight(.semibold)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }

    private func row(_ period: HistoryPeriod) -> some View {
        let use = period.kind == .usage
        let from = period.startLabel(l), to = period.endLabel(l)
        return HStack(spacing: 9) {
            Image(systemName: use ? "mic.fill" : "bolt.fill")
                .foregroundStyle(use ? Color.blue : .green).frame(width: 16)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(time(period.start) + " – " + (period.live ? l("现在", "Now") : time(period.end)))
                        .fontWeight(.medium)
                    Spacer(minLength: 1)
                    if let levels = period.levels { Text(levels).foregroundStyle(.secondary) }
                    Text(period.duration == 0 ? l("刚开始", "Just started") : l.historyTime(period.duration))
                        .fontWeight(.medium).frame(minWidth: 90, alignment: .trailing)
                }.monospacedDigit()
                Text(period.kind.name(l) + "  ·  " + from + "  →  " + to)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(period.kind.name(l) + l("，开始于", ", started with ") + from + l("，结束状态为", ", end state ") + to)
            }
        }.padding(.vertical, 9)
    }

    private func chart(_ start: Date, _ end: Date) -> some View {
        GeometryReader { geo in
            let w = geo.size.width - 44, h = geo.size.height - 32
            let x: (Date) -> CGFloat = { w * $0.timeIntervalSince(start) / end.timeIntervalSince(start) }
            let y: (Int) -> CGFloat = { 8 + h * (1 - Double($0) / 100) }
            ZStack(alignment: .topLeading) {
                ForEach([0, 50, 100], id: \.self) { pct in
                    HStack {
                        Text("\(pct)%").frame(width: 34, alignment: .trailing)
                        Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                    }.frame(height: 16).offset(y: y(pct) - 8)
                }
                Canvas { context, _ in
                    for segment in trace.segments {
                        var path = Path()
                        var last: CGFloat?
                        let color: Color = segment.first?.charging == true ? .green : .blue
                        for point in segment {
                            guard let pct = point.percent else { continue }
                            let pos = CGPoint(x: x(point.date), y: y(pct))
                            if let last {
                                path.addLine(to: CGPoint(x: pos.x, y: last))
                                path.addLine(to: pos)
                            } else { path.move(to: pos) }
                            if segment.count == 1 || (last != nil && last != pos.y) {
                                context.fill(Path(ellipseIn: CGRect(x: pos.x-2.5, y: pos.y-2.5, width: 5, height: 5)), with: .color(color))
                            }
                            last = pos.y
                        }
                        context.stroke(path, with: .color(color), lineWidth: 2)
                    }
                }.frame(width: w).clipped().offset(x: 42)
                HStack {
                    Text(time(start))
                    Spacer()
                    if end.timeIntervalSince(start) > 600 {
                        Text(time(start.addingTimeInterval(end.timeIntervalSince(start) / 2)))
                        Spacer()
                    }
                    if time(start) != time(end) { Text(time(end)) }
                }.padding(.leading, 40).offset(y: h + 18)
            }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }.frame(height: 125)
    }
}
