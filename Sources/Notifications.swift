import AppKit
import UserNotifications

enum NoticeRoute:Equatable {case allow, ask, settings}
enum NoticeAccess {
    static func route(_ status:UNAuthorizationStatus, requested:Bool) -> NoticeRoute {
        switch status {
        case .authorized,.provisional: return .allow
        case .notDetermined where !requested: return .ask
        default:return .settings
        }
    }
    static let pane = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    static var target:URL {
        var c=URLComponents(string:pane)!
        c.queryItems=[URLQueryItem(name:"id",value:Bundle.main.bundleIdentifier ?? "local.micbar.djiusb")]
        return c.url!
    }
    @MainActor static func open() -> Bool {
        // macOS can choose to show only the Notifications list on some releases.
        NSWorkspace.shared.open(target) || NSWorkspace.shared.open(URL(string:pane)!)
    }
}
