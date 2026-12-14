import SwiftUI
import RelayCore

@main
struct RelayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var phone = PhoneSession()
    @State private var demo = false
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
                    PhoneView(phone: phone, showDemo: { demo = true })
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
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
