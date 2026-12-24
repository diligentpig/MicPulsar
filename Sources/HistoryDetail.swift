import SwiftUI

extension Array where Element == HistoryReading {
    // Compare every reading. A drop and recovery may have identical endpoints.
    var hasLevelChange: Bool {
        guard let first else { return false }
        return dropFirst().contains { $0.percent != first.percent }
    }
}

private final class ReadingSelection: ObservableObject {
    @Published var samples: [HistoryReading] = []
    @Published var failed = false
    @Published var selected: Int64?
    @Published var expanded = false
    @Published var limit = 50
    var request = UUID()

    func load(key: String, row: HistorySession, history: BatteryHistory) {
        let token = UUID()
        request = token
        selected = nil
        failed = false
        samples = []
        guard row.kind != .rise else { return }
        history.perform({ try $0.samples(key, for: row) }) { [weak self] result in
            guard let self, self.request == token else { return }
            switch result {
            case .success(let readings): self.samples = readings
            case .failure: self.failed = true
            }
        }
    }
}

struct HistoryDetail: View {
    let key: String
    let rows: [HistorySession]
    let index: Int
    let l: Labels
    @ObservedObject var nav: HistoryNavigation
    let history: BatteryHistory
    @StateObject private var selection = ReadingSelection()
    private var row: HistorySession { rows[index] }
    private var color: Color { row.kind == .usage ? .blue : .green }
    private func date(_ d: Date) -> String { l.day(d) + " · " + d.formatted(date:.omitted,time:.standard) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { nav.detail = nil } label: {
                    Label(l("返回记录列表", "Back to records"), systemImage: "chevron.left")
                }.buttonStyle(.link)
                Spacer()
                Button { nav.detail = rows[index-1].id } label: { Image(systemName:"chevron.left") }
                    .disabled(index == 0).accessibilityLabel(l("上一条", "Previous record"))
                Text("\(index+1) / \(rows.count)").foregroundStyle(.secondary).monospacedDigit()
                Button { nav.detail = rows[index+1].id } label: { Image(systemName:"chevron.right") }
                    .disabled(index+1 == rows.count).accessibilityLabel(l("下一条", "Next record"))
            }
            if row.kind == .rise { reconnection }
            else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(row.kind.name(l)).fontWeight(.semibold)
                        if row.reason == nil { Text(l("进行中", "In progress")).foregroundStyle(.secondary) }
                        Spacer()
                        if row.first != row.last {
                            Text("≈\(row.first)% → ≈\(row.last)%").monospacedDigit()
                        } else if row.samples == 1 {
                            Text("≈\(row.first)%").monospacedDigit()
                        }
                    }
                    Text(row.samples == 1 ? l("仅 1 次读数", "1 reading") : l.elapsed(row.duration ?? 0))
                        .font(.title2).bold()
                    Text(row.samples == 1 ? date(row.start) : date(row.start) + " – " + date(row.end))
                        .foregroundStyle(.secondary)
                    if selection.failed {
                        Text(l("无法读取这段记录的电量明细。", "Couldn’t load the battery readings."))
                    } else if selection.samples.isEmpty { ProgressView().controlSize(.small) }
                    else if selection.samples.hasLevelChange { trace }
                    else if row.samples > 1 {
                        Label(l("这段时间的 \(row.samples) 次读数均为约 \(row.first)%。",
                                "All \(row.samples) readings showed about \(row.first)%."),
                              systemImage: "equal.circle")
                    }
                }.padding(16).historyCard()
                if !selection.samples.isEmpty { raw }
            }
        }.onChange(of: "\(key)-\(row.id)-\(row.samples)-\(row.end.timeIntervalSince1970)", initial: true) { _, _ in
            selection.load(key: key, row: row, history: history)
        }
    }

    private var reconnection: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(row.kind.name(l)).fontWeight(.semibold)
            ForEach([false,true],id: \.self) { after in
                HStack {
                    Text(after ? l("重新连接", "Reconnected") : l("断开前", "Before disconnection"))
                    Spacer()
                    Text(date(after ? row.end : row.start)).foregroundStyle(.secondary)
                    Text("≈\(after ? row.last : row.first)%").fontWeight(.semibold)
                }
            }
            Divider()
            Text(l("设备断开时无法读取电量，因此无法确定充电用了多久。这段时间不计入充电统计。",
                   "Battery readings were unavailable while the microphone was disconnected. Charging time is unknown and is excluded from the total."))
                .fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
        }.padding(16).historyCard()
    }

    private var trace: some View {
        let points = selection.samples
        let current = points.first { $0.id == selection.selected } ?? points[points.count - 1]
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                let width = geo.size.width - 49, height = geo.size.height - 32
                let duration = max(1, row.end.timeIntervalSince(row.start))
                let x: (HistoryReading) -> CGFloat = { 43 + width * $0.date.timeIntervalSince(row.start) / duration }
                let y: (Int) -> CGFloat = { 8 + height * (1 - Double($0) / 100) }
                ZStack(alignment: .topLeading) {
                    ForEach([0,20,40,70,100], id:\.self) { pct in
                        HStack {
                            Text("\(pct)%").frame(width: 35, alignment: .trailing)
                            Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                        }.frame(height: 16).offset(y: y(pct) - 8)
                    }
                    Path { path in
                        var prior: CGFloat?
                        for point in points {
                            let level = y(point.percent ?? 0)
                            if let prior {
                                path.addLine(to: CGPoint(x:x(point), y:prior))
                                path.addLine(to: CGPoint(x:x(point), y:level))
                            } else { path.move(to: CGPoint(x:x(point), y:level)) }
                            prior = level
                        }
                    }.stroke(color, lineWidth: 2)
                    ForEach(points.indices.filter { $0 == 0 || $0 == points.count-1 || points[$0].percent != points[$0-1].percent }, id: \.self) { i in
                        let point = points[i]
                        Button { selection.selected = point.id } label: {
                            Circle().fill(color).frame(width: 8, height: 8).padding(4).contentShape(Rectangle())
                        }.buttonStyle(.plain).position(x:x(point),y:y(point.percent ?? 0))
                            .help(date(point.date) + " · ≈\(point.percent ?? 0)%")
                    }
                    Circle().fill(color).overlay(Circle().stroke(.background,lineWidth:2))
                        .frame(width: 12, height: 12).position(x:x(current),y:y(current.percent ?? 0)).allowsHitTesting(false)
                    HStack {
                        Text(row.start.formatted(date:.omitted,time:.standard))
                        Spacer()
                        if points.count > 1 { Text(row.end.formatted(date:.omitted,time:.standard)) }
                    }.padding(.leading, 38).offset(y: height + 18)
                }.font(.caption).foregroundStyle(.secondary)
            }.frame(height: 176)
            Text(date(current.date) + " · ≈\(current.percent ?? 0)%").foregroundStyle(color).fontWeight(.medium)
        }
    }

    private var raw: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button { selection.expanded.toggle() } label: {
                Label(l("原始读数", "Battery readings") + " · \(selection.samples.count)",
                      systemImage: selection.expanded ? "chevron.down" : "chevron.right")
            }.buttonStyle(.link)
            if selection.expanded {
                LazyVStack(spacing: 0) {
                    HStack {
                        Text(l("时间", "Time"))
                        Spacer()
                        Text(l("原始档位", "Raw level")).frame(width: 95)
                        Text(l("估算电量", "Estimate")).frame(width: 80, alignment: .trailing)
                    }.font(.caption).foregroundStyle(.secondary).padding(.vertical, 9)
                    ForEach(selection.samples.prefix(selection.limit)) { point in
                        Divider()
                        Button { selection.selected = point.id } label: {
                            HStack {
                                Text(date(point.date))
                                Spacer()
                                Text("\(point.gauge ?? 0)").frame(width: 95)
                                Text("≈\(point.percent ?? 0)%").frame(width: 80, alignment: .trailing)
                            }.monospacedDigit().padding(.vertical, 7).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(selection.selected == point.id ? color : .primary)
                    }
                    if selection.limit < selection.samples.count {
                        Button(l("显示更多", "Show more")) { selection.limit += 100 }.buttonStyle(.link).padding(8)
                    }
                }.padding(.horizontal, 14).historyCard()
            }
        }
    }
}
