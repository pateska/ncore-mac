import AppKit
import UserNotifications

/// A macOS-értesítések. Csomagolatlan futtatásnál a rendszer nem engedi, ott semmit nem csinál.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    enum Permission { case unknown, notAsked, allowed, denied }

    static let shared = Notifier()
    @Published private(set) var permission = Permission.unknown
    /// A rákattintott film; az app indulásakor is itt várja meg a főablakot.
    @Published var clicked: String?
    private let center = Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil

    /// Még az indulás befejezése előtt kell, különben az appot elindító kattintás elveszne.
    func activate() { center?.delegate = self }

    func refresh() async {
        guard let center else { return }
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: permission = .notAsked
        case .denied: permission = .denied
        default: permission = .allowed
        }
    }

    func askIfNeeded() async {
        await refresh()
        guard let center, permission == .notAsked else { return }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        permission = granted ? .allowed : .denied
    }

    func post(id: String, title: String) {
        let content = UNMutableNotificationContent()
        content.title = "Fent van az nCore-on"
        content.body = title
        content.sound = .default
        content.userInfo = ["film": id]
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["film"] as? String
        await MainActor.run { clicked = id }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}
