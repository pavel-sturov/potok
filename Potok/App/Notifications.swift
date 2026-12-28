import AppKit
import UserNotifications

enum Notifications {
    private static let delegate = Delegate()
    private nonisolated static let pathKey = "path"

    static func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "finished", actions: [
                UNNotificationAction(identifier: "reveal", title: AppLanguage.shared.string("Show in Finder")),
            ], intentIdentifiers: []),
        ])
    }

    static func finished(_ t: Torrent) {
        guard Pref.store.bool(forKey: Pref.notify) else { return }
        let content = UNMutableNotificationContent()
        content.title = AppLanguage.shared.string("Download complete")
        content.body = t.displayName
        content.sound = .default
        content.categoryIdentifier = "finished"
        content.userInfo = [pathKey: t.contentURL.path]
        let request = UNNotificationRequest(identifier: t.id, content: content, trigger: nil)
        Task {
            // Asked here, on the first finished download, when the reason is obvious.
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            try? await center.add(request)
        }
    }

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            guard let path = response.notification.request.content.userInfo[pathKey] as? String else { return }
            await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
        }

        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
            [.banner, .sound]
        }
    }
}
