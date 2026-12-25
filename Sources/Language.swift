import Foundation

enum AppBuild {
#if DEVELOPER_TRIAL
    static let isTrial = Bundle.main.bundleIdentifier == "local.micbar.phasetwo"
#else
    static let isTrial = false
#endif
    static let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        + (isTrial ? " · Trial" : "")
}

enum Language: String, CaseIterable {
    case system, english, chinese

    func usesChinese(_ preferred: [String]) -> Bool {
        switch self {
        case .english: return false
        case .chinese: return true
        case .system:
            for id in preferred {
                let base = id.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
                if base == "zh" { return true }
                if base == "en" { return false }
            }
            return false
        }
    }
}

// Values come from the active monitor, including in off-screen previews.
// No application or system language overrides are written to AppleLanguages.
struct Labels {
    let zh: Bool
    var product:String { self("麦冲星","MicPulsar") }
    var alternateName:String { self("MicPulsar","麦冲星") }
    func callAsFunction(_ chinese: String, _ english: String) -> String { zh ? chinese : english }
    func language(_ choice: Language) -> String {
        switch choice {
        case .system: return self("跟随系统", "System")
        case .chinese: return "中文"
        case .english: return "English"
        }
    }
    func style(_ s:Style) -> String {
        self(s.label, ["Percent", "Ring", "Stacked"][s.rawValue])
    }
    func mark(_ s:Mark) -> String {
        self(s.title, ["Solid","Wave","Outline","Wireless","Pulsar"][s.rawValue])
    }
    func finish(_ s:Finish) -> String {
        self(s.title, ["Graphite","Silver","Line Art"][s.rawValue])
    }
    func model(_ t:TX) -> String {
        t.model == "DJI Mic（型号未知）" ? self(t.model,"DJI Mic (unknown model)") : t.model
    }
    func status(_ t:TX) -> String {
        if t.charging { return self("充电中","Charging") }
        if t.low { return t.gauge == 7 ? self("即将耗尽","Critically low") : self("低电量","Low battery") }
        return self("已连接","Connected")
    }
    func value(_ t:TX) -> String {
        t.pct.map { self("约 \($0)%","≈\($0)%") } ?? self("电量未知","Unknown")
    }
    func tip(_ t:TX) -> String { "TX\(t.id) · \(model(t)) · \(value(t)) · \(status(t))" }
    func lastReading(_ date: Date) -> String {
        let local = date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated,
                                   time: .shortened)
        return self("上次成功读取电量：\(local)", "Last battery reading: \(local)")
    }
    func info(_ code:String) -> String {
        switch code {
        case "move":return self("请将应用移到「应用程序」后再试，或在系统设置里管理登录项。","Move MicPulsar to Applications or check Login Items in System Settings.")
        case "login":return self("请在系统设置的登录项中允许 MicPulsar。","Allow MicPulsar in System Settings → Login Items.")
        case "notify":
            let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MicPulsar"
            return self("请打开「系统设置 → 通知 → \(app)」。","Go to System Settings → Notifications → \(app).")
        case "delivery":return self("电量提醒发送失败。若仍符合提醒条件，应用会重试。","Battery alert failed. The app will retry if the reading still qualifies.")
        default:return ""
        }
    }
    func message(_ state:String) -> String {
        switch state {
        case "absent":return self("请插入 DJI USB 接收器","Plug in a DJI USB receiver.")
        case "unlinked":return self("接收器已连接，请打开发射器","Receiver connected. Turn on your transmitter.")
        case "busy":return self("请检查接收器是否被其他应用占用","Another app may be using the receiver.")
        case "timeout":return self("已识别接收器，但未收到电量数据。若刷新无效，请在录音或通话结束后重新插拔 USB 接收器。","Receiver detected, but no battery data arrived. If refreshing fails, reconnect the USB receiver after recording or calls.")
        case "legacy":return self("旧版接收器协议无法提供可靠的型号和电量。请在 DJI Mimo 检查固件。","This receiver uses an older protocol. Check for firmware updates in DJI Mimo.")
        case "unknown":return self("暂未读到支持的电量数据","Battery data unavailable.")
        case "start":return self("正在查找接收器…","Looking for a receiver…")
        default:return ""
        }
    }
}
