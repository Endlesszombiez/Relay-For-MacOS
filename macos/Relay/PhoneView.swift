import SwiftUI
import CoreImage.CIFilterBuiltins
import RelayCore

struct PhoneView: View {
    let phone: PhoneSession
    let alerts: MessageAlerts
    @Environment(\.appearsActive) private var active
    @AppStorage("muteAlerts") private var muted = false
    @AppStorage("muteSounds") private var silent = false
    @AppStorage("hidePreviews") private var hidden = false
    @State private var remember = true
    let showDemo: () -> Void
    @State private var query = ""
    @State private var confirm = false
    @State private var showBlocked = false
    @State private var action: ConversationAction?
    @State private var expanded = true
    @State private var compose: ComposeTarget?
    @State private var archive = false
    @State private var remote = false
    @State private var address = ServerSettings.defaultEndpoint
    @State private var secret = ""
    private var server: ServerSettings { ServerSettings(address: address, secret: secret) }

    private var paired: Bool { phone.state == .paired || phone.remembered }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(Color.accentInk)
                    Text("Relay").font(.system(size: 23, weight: .bold, design: .rounded))
                    Spacer()
                    Menu {
                        Toggle("Show notifications", isOn: Binding(get: { !muted }, set: { value in
                            muted = !value
                            if value { Task { await alerts.authorize() } } else { alerts.clear(nil) }
                        }))
                        Toggle("Play sounds", isOn: Binding(get: { !silent }, set: { silent = !$0 })).disabled(muted)
                        Toggle("Hide names, text and replies", isOn: $hidden).disabled(muted)
                        Divider()
                        Button("Mark All Read on Mac") { for id in Array(phone.unread.keys) { phone.markRead(id) } }
                            .disabled(phone.unreadCount == 0)
                        Button("Blocked Contacts…") { showBlocked = true }.disabled(phone.state == .archive)
                        Button("Test Notification…") { Task { await alerts.sendTest() } }
                        Button("Notification Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } label: { Image(systemName: muted || alerts.denied ? "bell.slash" : "bell") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Notifications")
                    Button { compose = ComposeTarget() } label: {
                        Image(systemName: "square.and.pencil")
                    }.buttonStyle(.plain).help("New message (⌘N)").accessibilityLabel("New message")
                        .keyboardShortcut("n").disabled(phone.state != .paired || phone.sending)
                }.font(.title2)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search messages", text: $query).textFieldStyle(.plain)
                }.padding(9).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                if !alerts.testStatus.isEmpty {
                    HStack {
                        Text(alerts.testStatus).font(.callout)
                        Spacer()
                        Button { alerts.testStatus = "" } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss test status")
                    }
                }
                if !muted && (alerts.denied || alerts.unavailable) {
                    Text("Alerts unavailable. Check Notifications in System Settings.").font(.callout).foregroundStyle(.orange)
                }
                if let error = phone.ruleError {
                    Text(error).font(.callout).foregroundStyle(.orange)
                    if phone.filtersLocked { Button("Retry Keychain") { phone.loadRules() } }
                }
                HStack {
                    Text("Conversations").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if phone.unreadCount > 0 { Text("\(phone.unreadCount) unread").font(.caption).foregroundStyle(Color.accentInk) }
                }
                if phone.threads.isEmpty {
                    Text("New conversations appear here when you compose or share a preview.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(phone.threads.filter(matches)) { thread in
                            Button { phone.select(thread.id) } label: {
                                HStack(spacing: 9) {
                                    Avatar(name: thread.title, size: 36, photo: phone.photos[thread.id])
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(thread.title).font(.headline)
                                            Spacer()
                                            if phone.state != .archive && phone.isMuted(thread.id) {
                                                Image(systemName: "bell.slash.fill").font(.caption).foregroundStyle(.secondary)
                                                    .accessibilityLabel("Muted")
                                            }
                                            Text(thread.latest.date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                                        }
                                        HStack {
                                            Text(thread.latest.text).foregroundStyle(.secondary)
                                            Spacer()
                                            if let count = phone.unread[thread.id] {
                                                Text("\(count)").font(.caption.bold()).foregroundStyle(.white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color.relay, in: Capsule())
                                            }
                                        }
                                    }.lineLimit(1)
                                    Spacer()
                                }
                                .padding(9)
                                .background(phone.selected == thread.id ? Color.relay.opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .contextMenu {
                                if phone.state != .archive {
                                    ConversationControls(thread: thread, phone: phone, action: $action)
                                }
                            }
                        }
                    }
                }
                if !phone.status.isEmpty {
                    Text(phone.status).font(.callout.bold()).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                if phone.state == .archive {
                    connectionDetails
                } else {
                    DisclosureGroup(isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 10) { connectionDetails }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    } label: {
                        Label(connectionTitle, systemImage: "iphone")
                            .font(.headline).foregroundStyle(Color.accentInk)
                    }
                    .onChange(of: paired, initial: true) { _, paired in expanded = !paired }
                    .task(id: expanded && paired) {
                        guard expanded && paired else { return }
                        do { try await Task.sleep(for: .seconds(45)) } catch { return }
                        withAnimation { expanded = false }
                    }
                }
            }
            .alert(item: $action) { $0.confirmation(phone) }
            .padding(17).frame(width: 288)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
            Divider()
            VStack {
                if let thread = phone.threads.first(where: { $0.id == phone.selected }) {
                    preview(thread)
                } else {
                    setup
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor).ignoresSafeArea())
        }
        .sheet(isPresented: $showBlocked) { BlockedContacts(phone: phone) }
        .sheet(item: $compose) { ComposeView(phone: phone, target: $0) }
        .sheet(isPresented: $archive) { ArchiveView(phone: phone, saving: !phone.threads.isEmpty) }
        .alert(phone.remembered ? "Forget Galaxy and clear messages?" : "Disconnect and clear messages?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Mac session", role: .destructive) { phone.disconnect(); query = "" }
        } message: { Text("This removes the Mac pairing, drafts, alerts and in-memory inbox. Disconnect in Relay Companion to forget this Mac there too. Google Messages stays unchanged.") }
        .frame(minWidth: 820, minHeight: 610)
        .tint(.relay)
        .onChange(of: active, initial: true) { _, active in
            phone.viewingInbox = active && NSApp.isActive && !NSApp.isHidden
            if active { Task { await alerts.refresh() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in phone.viewingInbox = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in phone.viewingInbox = active }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in phone.viewingInbox = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in phone.viewingInbox = false }
        .onDisappear { phone.viewingInbox = false }
        .onChange(of: hidden) { alerts.clear(nil) }
    }

    private var connectionTitle: String {
        switch phone.state {
        case .paired: phone.remote ? "Paired via server" : "Paired locally"
        case .starting: "Connecting…"
        case .inviting: "Waiting for Galaxy"
        default: phone.remembered ? "Remembered Galaxy" : "Not paired"
        }
    }

    @ViewBuilder private var connectionDetails: some View {
        if phone.state == .archive {
            Label("Saved session · Read only", systemImage: "lock")
            Button("Close saved session") { phone.disconnect(); query = "" }
        } else if phone.state == .paired || phone.remembered || !phone.threads.isEmpty {
            if phone.state == .paired {
                Text(phone.online ? (phone.sms ? "Messaging on · SMS enabled" : "Messaging on · Drafts and replies") : "Allow Mac messaging on your phone to compose.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let received = phone.lastTestAt {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Test received · #\(phone.testCount)").fontWeight(.medium)
                        Text(received, format: .dateTime.hour().minute().second())
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentInk)
                }
                .accessibilityElement(children: .combine)
            }
            Text(phone.previewCount == 1 ? "1 message in memory" : "\(phone.previewCount) messages in memory")
                .font(.callout).foregroundStyle(.secondary)
            if !phone.threads.isEmpty { Button("Save encrypted copy…") { archive = true } }
            Button(phone.remembered ? "Forget Galaxy and clear…" : "Disconnect and clear…") { confirm = true }
        } else {
            if phone.state != .starting && phone.state != .inviting {
                Button("Open saved session…") { archive = true }
            }
            Button("Explore sample inbox", action: showDemo)
                .buttonStyle(.plain).foregroundStyle(Color.accentInk)
                .disabled(phone.state == .inviting || phone.state == .starting)
        }
    }

    private func matches(_ thread: Conversation) -> Bool {
        query.isEmpty || thread.title.localizedCaseInsensitiveContains(query) ||
            phone.messages(thread.id).contains { $0.text.localizedCaseInsensitiveContains(query) || $0.sender.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private var setup: some View {
        VStack(spacing: 18) {
            switch phone.state {
            case .archive: EmptyView()
            case .failed(let reason) where phone.remembered:
                Image(systemName: "iphone.slash").font(.largeTitle)
                Text(reason).multilineTextAlignment(.center)
                Button("Retry connection") { phone.reconnect() }
            case .idle, .failed:
                Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.system(size: 44))
                    .foregroundStyle(Color.accentInk)
                Text("Connect your Galaxy").font(.largeTitle.bold())
                Text("Compose on your Mac and see new Google Messages alerts. Messages stay in memory unless you save an encrypted copy.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Picker("Connection", selection: $remote) {
                    Text("Local Wi-Fi").tag(false)
                    Text("Server · 5G").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                if remote {
                    TextField("wss://host/relay or host:port", text: $address)
                    SecureField("64-digit hexadecimal server key", text: $secret)
                    Text(address.hasPrefix("wss://") ? "Secure WebSocket · Verify the host before entering your server key." : "Direct TCP · Use a trusted network or VPN. Enter host:port.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    Text("Connect both devices to the same trusted Wi-Fi. Scan the code with Relay Companion.")
                        .multilineTextAlignment(.center)
                }
                if case .failed(let reason) = phone.state {
                    Text(reason).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Toggle("Remember this Galaxy", isOn: $remember)
                Text(remember ? "Save pairing credentials in Keychain and on your Galaxy to reconnect after restarts." : "Temporary pairing ends after eight hours or when you quit.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Create pairing code") {
                    phone.start(server: remote ? server : nil, remember: remember)
                    secret = ""
                }.disabled(remote && !server.valid).buttonStyle(.borderedProminent).controlSize(.large)
                Text("No Google sign-in. Earlier conversations won’t transfer.").font(.callout).foregroundStyle(.secondary)
            case .starting:
                ProgressView("Connecting…")
                if !phone.remembered { Button("Cancel") { phone.disconnect() } }
            case .inviting:
                Text("Scan with Relay Companion").font(.title.bold())
                if let code = phone.invitation, let image = qrImage(code) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: min(350, CGFloat(image.width)), height: min(350, CGFloat(image.height)))
                        .padding(22).background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityLabel("Private one-time pairing code")
                }
                Text("Choose Scan Mac code on your phone. This code expires in five minutes. Keep it private.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Cancel pairing") { phone.disconnect() }
            case .paired:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 42)).foregroundStyle(Color.accentInk)
                Text(phone.tested ? "Test received" : phone.online ? "Galaxy connected" : "Phone paired").font(.title.bold())
                Text(phone.tested || phone.online ? "In Relay Companion, turn on preview sharing and allow Mac messaging. Your next Google Messages alert will appear here." : "In Relay Companion, tap Send a test to the Mac. No notification access is needed for this test.")
                    .multilineTextAlignment(.center)
                Button("New message  ⌘N") { compose = ComposeTarget() }.buttonStyle(.borderedProminent)
                Text(phone.remembered ? "Relay reconnects automatically. Close this window to keep receiving notifications from the menu bar." : "This temporary pairing lasts up to eight hours.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }.frame(maxWidth: 400).padding(22)
    }

    private func preview(_ thread: Conversation) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Avatar(name: thread.title, size: 38, photo: phone.photos[thread.id])
                VStack(alignment: .leading, spacing: 3) {
                    Text(thread.title).font(.title3.bold()).lineLimit(1)
                    Text(thread.route == "Number" ? "Phone number · Outgoing only" : "Google Messages · Notification previews").foregroundStyle(.secondary)
                }
                Spacer()
                if phone.state != .archive {
                    if phone.isMuted(thread.id) { Image(systemName: "bell.slash.fill").foregroundStyle(.secondary) }
                    Menu {
                        ConversationControls(thread: thread, phone: phone, action: $action)
                        Divider()
                        Button("Blocked Contacts…") { showBlocked = true }
                    } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Conversation options")
                }
            }.padding(18)
            Divider()
            if case .failed(let reason) = phone.state { Text(reason).foregroundStyle(.orange).padding(8) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(phone.messages(thread.id)) { message in
                            Bubble(message: message, group: true).id(message.id)
                        }
                    }.padding(20)
                }
                .onChange(of: thread.latest.id, initial: true) { _, id in proxy.scrollTo(id, anchor: .bottom) }
            }
            Divider()
            if phone.state == .paired {
                if thread.route == "Number" {
                    Button("Compose to this number") { compose = ComposeTarget(number: thread.title) }
                        .padding(16).disabled(phone.sending)
                } else {
                    ReplyBar(phone: phone, thread: thread)
                }
            }
        }.id(thread.id)
    }
}

private func qrImage(_ payload: String) -> CGImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(payload.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let image = output.transformed(by: CGAffineTransform(scaleX: 5, y: 5))
    return CIContext().createCGImage(image, from: image.extent)
}
