import SwiftUI
import UserNotifications

/// Only an explicit Settings action may request OS authorization. A DSH request never prompts.
@MainActor
final class ManagerNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared: ManagerNotifications = {
        let center = UNUserNotificationCenter.current()
        let service = ManagerNotifications(defaults: .standard, request: {
            try await center.requestAuthorization(options: [.alert, .sound])
        }, permission: { await center.notificationSettings().authorizationStatus }, deliver: { title, body in
            let content = UNMutableNotificationContent(); content.title = title; content.body = body; content.sound = .default
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        })
        center.delegate = service
        return service
    }()
    private static let preference = "SafarierManagerLocalNotificationsEnabled"
    @Published private(set) var enabled: Bool
    @Published private(set) var requesting = false
    @Published private(set) var detail = ""
    private var recent: [TimeInterval] = []
    private let defaults: UserDefaults
    private let request: () async throws -> Bool
    private let permission: () async -> UNAuthorizationStatus
    private let deliver: (String, String) async throws -> Void
    init(defaults: UserDefaults, request: @escaping () async throws -> Bool,
         permission: @escaping () async -> UNAuthorizationStatus, deliver: @escaping (String, String) async throws -> Void) {
        self.defaults = defaults; self.request = request; self.permission = permission; self.deliver = deliver
        self.enabled = defaults.bool(forKey: Self.preference)
        super.init()
    }

    func setEnabled(_ value: Bool) async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        var allowed = false
        if value {
            do { allowed = try await request() }
            catch { detail = "请求通知权限失败：\(error.localizedDescription)"; return }
        }
        enabled = allowed
        defaults.set(allowed, forKey: Self.preference)
        detail = value && !allowed ? "macOS 未允许通知。请在系统设置 → 通知 → Safarier AI 中开启。" : ""
    }

    func send(title: String, body: String) async -> String {
        guard enabled else { return "NOTIFICATIONS_DISABLED" }
        func valid(_ text: String, _ maxBytes: Int) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= maxBytes &&
                text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }
        guard valid(title, 128), valid(body, 1024) else { return "INVALID_REQUEST" }
        let status = await permission()
        guard enabled else { return "NOTIFICATIONS_DISABLED" }
        guard status == .authorized || status == .provisional else { return "PERMISSION_DENIED" }
        let now = ProcessInfo.processInfo.systemUptime
        recent.removeAll { now - $0 >= 60 }
        guard recent.count < 5 else { return "RATE_LIMITED" }
        recent.append(now)
        do {
            try await deliver(title, body)
            return "ACCEPTED"
        } catch { return "DELIVERY_FAILED" }
    }

    func testDelivery() async {
        switch await send(title: "Safarier AI", body: "这是一条测试通知。") {
        case "ACCEPTED": detail = "已提交通知；显示方式取决于系统通知和专注模式设置。"
        case "PERMISSION_DENIED": detail = "请在系统设置 → 通知 → Safarier AI 中允许通知。"
        case "RATE_LIMITED": detail = "通知过于频繁，请稍后再试。"
        default: detail = "无法提交通知，请检查通知开关和系统权限。"
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .list, .sound])
    }
}

struct NotificationSettingsView: View {
    @ObservedObject private var notifications = ManagerNotifications.shared
    var body: some View {
        Form {
            Section("系统通知") {
                Toggle("允许 Safarier AI 发送通知", isOn: Binding(get: { notifications.enabled }, set: { value in
                    Task { await notifications.setEnabled(value) }
                })).disabled(notifications.requesting)
                Text("已启用 notify 工具的本机 DSH 可以主动发送提醒。关闭此项后不再接收这类提醒。")
                    .foregroundStyle(.secondary)
                Button("发送测试通知") { Task { await notifications.testDelivery() } }
                    .disabled(!notifications.enabled || notifications.requesting)
                if !notifications.detail.isEmpty { Text(notifications.detail) }
            }
        }.formStyle(.grouped)
    }
}
