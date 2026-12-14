import Foundation
import UserNotifications

/// Isolated tests: do not prompt for permission or post a real notification.
@main struct NotificationCases {
    @MainActor static func main() async {
        let suite = "test.safarier.notify.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests = 0, delivered = 0, grant = false
        var permission = UNAuthorizationStatus.denied
        let service = ManagerNotifications(defaults: defaults, request: { requests += 1; return grant }, permission: { permission }, deliver: { _, _ in delivered += 1 })
        func check(_ value: String, _ expected: String) { precondition(value == expected) }
        check(await service.send(title: "任务", body: "完成"), "NOTIFICATIONS_DISABLED")
        precondition(requests == 0)
        await service.setEnabled(true); precondition(!service.enabled && requests == 1)
        grant = true; permission = .authorized; await service.setEnabled(true)
        check(await service.send(title: "", body: "test"), "INVALID_REQUEST")
        await service.testDelivery(); precondition(delivered == 1)
        permission = .denied
        check(await service.send(title: "标题", body: "正文"), "PERMISSION_DENIED")
        permission = .authorized
        for _ in 0..<4 { check(await service.send(title: "标题", body: "正文"), "ACCEPTED") }
        check(await service.send(title: "标题", body: "正文"), "RATE_LIMITED")
        await service.setEnabled(false)
        check(await service.send(title: "标题", body: "正文"), "NOTIFICATIONS_DISABLED")
        precondition(requests == 2 && delivered == 5)
        print("PASS: permission, settings, test notification, validation, and rate limit")
    }
}
