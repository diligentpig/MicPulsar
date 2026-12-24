import SwiftUI
import UniformTypeIdentifiers

private final class TransferState: ObservableObject {
    @Published var busy = false
    @Published var plan: HistoryBackup.Plan?
    @Published var message = ""
    @Published var error = false

    func begin() {
        busy = true
        error = false
        message = ""
        plan = nil
    }
    func fail(_ problem: Error, l: Labels) {
        busy = false
        error = true
        switch problem {
        case HistoryBackup.Problem.version:
            message = l("此备份的格式或版本不受支持。", "Unsupported backup format or version.")
        case HistoryBackup.Problem.tooLarge:
            message = l("请选择不超过 256 MB 的 JSON 文件。", "Choose a JSON file up to 256 MB.")
        case HistoryBackup.Problem.active:
            message = l("备份中的读数比本机正在更新的记录新。请等下一次电量刷新后再导入。",
                        "The backup extends beyond the latest reading on this computer. Try importing again after the next battery update.")
        case HistoryBackup.Problem.changed:
            message = l("历史记录已变化，请重新预览。", "Your history has changed. Preview the file again.")
        case HistoryBackup.Problem.invalid, is DecodingError:
            message = l("备份内容无效。未更改本机记录。", "Invalid backup. Local history is unchanged.")
        default:
            message = l("操作失败，请检查文件权限、剩余空间及备份内容。", "Check the file permissions, available space and backup contents.")
        }
    }
}

struct HistoryTransfer: View {
    @ObservedObject var m: Monitor
    @ObservedObject var nav: HistoryNavigation
    @StateObject private var state = TransferState()
    private var l: Labels { m.l }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { nav.manage = false } label: {
                Label(l("返回电量历史", "Back to battery history"), systemImage: "chevron.left")
            }.buttonStyle(.link).disabled(state.busy)
            SettingsGroup(title: l("备份与迁移", "Backup and transfer")) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(l("麦克风序列号保存在本机。JSON 备份包含昵称、电量历史和由序列号生成的设备标识，不包含序列号原文。",
                           "Microphone serial numbers are stored on this computer. JSON backups include nicknames, battery history and an ID derived from each serial number. The serial numbers themselves are omitted."))
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                    Text(l("选择备份文件后，可以先查看将要导入的记录。确认后才会写入本机。",
                           "Choose a backup file to review the changes before confirming the import."))
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                    HStack {
                        Button(l("导出…", "Export…"), action: exportFile)
                        Button(l("导入…", "Import…"), action: preview)
                        Spacer()
                        if state.busy { ProgressView().controlSize(.small) }
                    }.disabled(state.busy)
                }.padding(.vertical, 14)
            }
            if let plan = state.plan {
                SettingsGroup(title: l("导入预览", "Import preview")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(l("新增 \(plan.added) 条记录，合并 \(plan.merged) 条重叠记录，跳过 \(plan.skipped) 条已有记录。",
                               "New records · \(plan.added)     Merged · \(plan.merged)     Already saved · \(plan.skipped)"))
                        if plan.devices.contains(where: { $0.key.hasPrefix("legacy:") }) {
                            Text(l("部分旧记录需要重新连接对应的麦克风才能与新记录匹配。",
                                   "Reconnect the original microphones to match older records with their newer history."))
                                .foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
                        }
                        if plan.conflicts > 0 {
                            Text(l("另存 \(plan.conflicts) 次有冲突的读数。这些读数会随备份导出，不计入统计。本机读数保持不变。",
                                   "Conflicting readings · \(plan.conflicts). These are saved separately and included in backups. Only local readings count toward totals for the disputed times."))
                                .foregroundStyle(.orange).fixedSize(horizontal:false, vertical:true)
                        }
                        if plan.events > 0 {
                            Text(l("新增 \(plan.events) 条电量读取中断记录。", "New interruptions in battery readings · \(plan.events)"))
                                .foregroundStyle(.secondary)
                        }
                        Text(l("新增 \(plan.names.count) 个昵称，保留 \(plan.keptNames) 个已有昵称。",
                               "Add \(plan.names.count) nicknames and keep \(plan.keptNames) existing names."))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button(l("取消", "Cancel")) { state.plan = nil }
                            Spacer()
                            Button(l("确认导入", "Confirm Import")) { confirm(plan) }
                                .buttonStyle(.borderedProminent).disabled(!plan.hasChanges)
                        }
                    }.padding(.vertical, 14)
                }
            }
            if !state.message.isEmpty {
                Label(state.message, systemImage: state.error ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(state.error ? Color.orange : Color.primary)
            }
        }
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "MicPulsar-\(Date().ISO8601Format().prefix(10)).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.begin()
        let names = m.deviceNames
        m.history.perform({ database in
            let backup = try database.backup(names: names)
            try backup.save(url)
            return backup.count
        }) { result in
            state.busy = false
            switch result {
            case .success(let n): state.message = l("已导出 \(n) 条记录。", "Exported \(n) records.")
            case .failure(let error): state.fail(error, l: l)
            }
        }
    }

    private func preview() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.begin()
        let names = m.deviceNames
        m.history.perform({ database in
            try database.preview(HistoryBackup.load(url), names: names)
        }) { result in
            state.busy = false
            switch result {
            case .success(let plan): state.plan = plan
            case .failure(let error): state.fail(error, l: l)
            }
        }
    }

    private func confirm(_ plan: HistoryBackup.Plan) {
        state.begin()
        m.history.perform({ try $0.restore(plan) }) { result in
            state.busy = false
            switch result {
            case .success:
                m.mergeNames(plan.names)
                m.history.browse(true)
                state.message = l("导入完成。新增 \(plan.added) 条记录，合并 \(plan.merged) 条，另存 \(plan.conflicts) 次冲突读数。",
                                  "Import complete. New records · \(plan.added)     Merged · \(plan.merged)     Conflicting readings saved separately · \(plan.conflicts)")
            case .failure(let error): state.fail(error, l: l)
            }
        }
    }
}
