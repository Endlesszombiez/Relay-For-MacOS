import SwiftUI
import UserNotifications
import RelayCore

@MainActor @Observable
final class MessageAlerts: NSObject, UNUserNotificationCenterDelegate {
    private struct Target {
        let thread: String
        let token: String?
    }
    private var targets = [String: Target]()
    private weak var phone: PhoneSession?
    private let center = UNUserNotificationCenter.current()
    var showInbox: (() -> Void)?
    var denied = false
    var unavailable = false
    private var dismissTest: Task<Void, Never>?
    var testStatus = "" {
        didSet { dismissTest?.cancel() }
    }
    private var testID: String?

    func install(_ session: PhoneSession) {
        guard phone == nil else { return }
        phone = session
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply",
            options: [.authenticationRequired], textInputButtonTitle: "Send", textInputPlaceholder: "Reply via Google Messages")
        let read = UNNotificationAction(identifier: "read", title: "Mark Read on Mac", options: [.authenticationRequired])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "message", actions: [read], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "replyable", actions: [reply, read], intentIdentifiers: [], options: [])
        ])
        clear(nil)
        session.incoming = { [weak self] in self?.post($0, title: $1) }
        session.clearAlerts = { [weak self] in self?.clear($0) }
        session.replyFailed = { [weak self, weak session] thread, reason in
            guard let session else { return }
            if !session.viewingInbox || session.selected != thread { self?.failure(thread, reason) }
        }
        session.loadRules()
        session.restore()
    }

    func authorize() async {
        do {
            let allowed = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            denied = !allowed
            unavailable = false
        } catch { unavailable = true }
    }

    func sendTest() async {
        await authorize()
        guard !denied, !unavailable else { return }
        if let testID { center.removeDeliveredNotifications(withIdentifiers: [testID]) }
        let id = UUID().uuidString
        testID = id
        let content = UNMutableNotificationContent()
        content.title = "Relay notification test"
        content.body = "Try Reply. Your text stays on this Mac and is discarded."
        content.categoryIdentifier = "replyable"
        if !UserDefaults.standard.bool(forKey: "muteSounds") { content.sound = .default }
        testStatus = "Waiting for a test reply…"
        do { try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) }
        catch { testStatus = "Test notification unavailable."; testID = nil }
    }

    func refresh() async {
        denied = await center.notificationSettings().authorizationStatus == .denied
    }

    func clear(_ thread: String?) {
        guard let thread else {
            testID = nil
            testStatus = ""
            targets.removeAll()
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
            return
        }
        let ids = targets.compactMap { $0.value.thread == thread ? $0.key : nil }
        for id in ids { targets[id] = nil }
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private func post(_ message: Message, title: String) {
        guard let phone, !UserDefaults.standard.bool(forKey: "muteAlerts") else { return }
        let content = UNMutableNotificationContent()
        let hidden = UserDefaults.standard.bool(forKey: "hidePreviews")
        content.title = hidden ? "Relay" : title
        content.body = hidden ? "New message on your Galaxy" :
            (title == message.sender ? "" : message.sender + ": ") + String(message.text.prefix(320))
        let token = phone.online && !hidden ? phone.replies[message.thread] : nil
        content.categoryIdentifier = token == nil ? "message" : "replyable"
        if !UserDefaults.standard.bool(forKey: "muteSounds") { content.sound = .default }
        deliver(content, thread: message.thread, token: token)
    }

    private func failure(_ thread: String, _ reason: String) {
        let content = UNMutableNotificationContent()
        content.title = "Check your reply"
        content.body = reason
        deliver(content, thread: thread, token: nil)
    }

    private func deliver(_ content: UNMutableNotificationContent, thread: String, token: String?) {
        clear(thread)
        let id = UUID().uuidString
        targets[id] = Target(thread: thread, token: token)
        // A random notification ID is the only handle outside this process.
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { [weak self] error in
            let failed = error != nil
            Task { @MainActor in
                guard let self else { return }
                if failed { self.unavailable = true; self.targets[id] = nil }
                if self.targets[id] == nil { self.center.removeDeliveredNotifications(withIdentifiers: [id]) }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        let text = (response as? UNTextInputNotificationResponse)?.userText
        await handle(id, action: action, text: text)
    }

    private func handle(_ id: String, action: String, text: String?) {
        if id == testID {
            testID = nil
            testStatus = action == "reply" ? "Test reply received on this Mac." : "Test opened. Try Reply to test typing."
            if action == "reply" {
                dismissTest = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    self?.testStatus = ""
                }
            }
            if action == UNNotificationDefaultActionIdentifier { showInbox?() }
            return
        }
        guard let phone, let target = targets.removeValue(forKey: id) else {
            if action == "reply" {
                let content = UNMutableNotificationContent()
                content.title = "Reply not sent"
                content.body = "The alert changed or expired. Open Relay to review the conversation."
                center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
            if action == UNNotificationDefaultActionIdentifier { showInbox?() }
            return
        }
        switch action {
        case "reply":
            guard let token = target.token, let text else { return }
            if !phone.reply(target.thread, token: token, text: text) {
                if phone.drafts[target.thread, default: ""].isEmpty { phone.drafts[target.thread] = text }
                failure(target.thread, "Reply not submitted. Open Relay to check your connection and the latest alert.")
            }
        case "read": phone.markRead(target.thread)
        case UNNotificationDefaultActionIdentifier:
            phone.select(target.thread)
            showInbox?()
        default: break
        }
    }
}
