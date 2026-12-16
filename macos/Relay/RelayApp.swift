import SwiftUI
import RelayCore
import UserNotifications

@main
struct RelayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var phone = PhoneSession()
    @State private var alerts = MessageAlerts()
    @Environment(\.openWindow) private var openWindow
    @State private var demo = false
    @AppStorage("hidePreviews") private var hidden = false
    @State private var trial = PairingTrial(helper: Bundle.main.bundleURL
        .appendingPathComponent("Contents/Helpers/relay-guest"))
    @State private var showingTrial = false
    @State private var inbox = Inbox(executable: Bundle.main.bundleURL
        .appendingPathComponent("Contents/Helpers/relay-bridge"))

    var body: some Scene {
        Window(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Relay", id: "inbox") {
            Group {
                if demo {
                    InboxView(inbox: inbox, returnToPhone: { demo = false })
                        .task { await inbox.connect() }
                } else {
                    PhoneView(phone: phone, alerts: alerts, showDemo: { demo = true })
                }
            }
            .onAppear {
                alerts.showInbox = {
                    openWindow(id: "inbox")
                    NSApp.activate(ignoringOtherApps: true)
                }
                alerts.install(phone)
            }
            .task(id: phone.state) {
                if phone.state == .paired && !UserDefaults.standard.bool(forKey: "muteAlerts") {
                    await alerts.authorize()
                }
            }
            .sheet(isPresented: $showingTrial) { PairingView(trial: trial) }
        }
        .defaultSize(width: 1010, height: 740)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandMenu("Demo") {
                Button("Google Messages Web Test…") { showingTrial = true }.disabled(!demo)
                Divider()
                Button("Interrupt Helper") { Task { await inbox.interrupt() } }
                    .disabled(!demo || inbox.state != .ready)
                Button("Pause Helper") { Task { await inbox.pause() } }
                    .disabled(!demo || inbox.state == .paused)
                Button("Reconnect") { Task { await inbox.connect() } }
                    .disabled(!demo || inbox.state == .ready || inbox.state == .connecting)
            }
        }
        MenuBarExtra {
            Text(phone.online ? "Galaxy connected" : phone.state == .paired ? "Waiting for Mac messaging" : "Relay")
            Button("Open Relay") { alerts.showInbox?() }
            if phone.unreadCount > 0 {
                Divider()
                if !hidden {
                    ForEach(phone.threads.filter { phone.unread[$0.id] != nil }.prefix(8)) { thread in
                        Button("\(thread.title) (\(phone.unread[thread.id, default: 0]))") {
                            phone.select(thread.id)
                            alerts.showInbox?()
                        }
                    }
                }
                Button("Mark All Read on Mac") { for id in Array(phone.unread.keys) { phone.markRead(id) } }
            }
            Divider()
            Button("Quit Relay") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            HStack {
                Image(systemName: phone.unreadCount > 0 ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                if phone.unreadCount > 0 { Text("\(phone.unreadCount)") }
            }
            .onChange(of: phone.unreadCount, initial: true) { _, count in
                NSApp.dockTile.badgeLabel = count == 0 ? nil : String(count)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
