import SwiftUI
import CoreImage.CIFilterBuiltins
import RelayCore

struct PhoneView: View {
    let phone: PhoneSession
    let showDemo: () -> Void
    @State private var query = ""
    @State private var confirm = false
    @State private var compose: ComposeTarget?
    @State private var archive = false
    @State private var remote = false
    @State private var address = ServerSettings.defaultEndpoint
    @State private var secret = ""
    private var server: ServerSettings { ServerSettings(address: address, secret: secret) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(Color.accentInk)
                    Text("Relay").font(.system(size: 23, weight: .bold, design: .rounded))
                    Spacer()
                    Button { compose = ComposeTarget() } label: {
                        Image(systemName: "square.and.pencil")
                    }.buttonStyle(.plain).help("New message (⌘N)").accessibilityLabel("New message")
                        .keyboardShortcut("n").disabled(phone.state != .paired || phone.sending)
                }.font(.title2)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search messages", text: $query).textFieldStyle(.plain)
                }.padding(9).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                Text("Conversations").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                if phone.threads.isEmpty {
                    Text("New conversations appear here when you compose or share a preview.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(phone.threads.filter(matches)) { thread in
                            Button { phone.select(thread.id) } label: {
                                HStack(spacing: 9) {
                                    Avatar(name: thread.title, size: 36)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(thread.title).font(.headline)
                                        Text(thread.latest.text).foregroundStyle(.secondary)
                                    }.lineLimit(1)
                                    Spacer()
                                }
                                .padding(9)
                                .background(phone.selected == thread.id ? Color.relay.opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Divider()
                if phone.state == .archive {
                    Label("Saved session · Read only", systemImage: "lock")
                    Button("Close saved session") { phone.disconnect(); query = "" }
                } else if phone.state == .paired || !phone.threads.isEmpty {
                    if !phone.status.isEmpty {
                        Text(phone.status).font(.callout.bold()).fixedSize(horizontal: false, vertical: true)
                    }
                    if phone.state == .paired {
                        Text(phone.online ? (phone.sms ? "Messaging on · SMS enabled" : "Messaging on · Drafts and replies") : "Allow Mac messaging on your phone to compose.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Label(phone.state == .paired ? (phone.remote ? "Paired via server" : "Paired locally") : "Session ended", systemImage: "iphone")
                        .foregroundStyle(Color.accentInk)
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
                    Button("Disconnect and clear…") { confirm = true }
                } else {
                    if phone.state != .starting && phone.state != .inviting {
                        Button("Open saved session…") { archive = true }
                    }
                    Button("Explore sample inbox", action: showDemo)
                        .buttonStyle(.plain).foregroundStyle(Color.accentInk)
                        .disabled(phone.state == .inviting || phone.state == .starting)
                }
            }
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
        .sheet(item: $compose) { ComposeView(phone: phone, target: $0) }
        .sheet(isPresented: $archive) { ArchiveView(phone: phone, saving: !phone.threads.isEmpty) }
        .alert("Disconnect and clear messages?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Mac session", role: .destructive) { phone.disconnect(); query = "" }
        } message: { Text("This clears the in-memory inbox on this Mac. Your phone’s conversations stay unchanged.") }
        .frame(minWidth: 820, minHeight: 610)
        .tint(.relay)
    }

    private func matches(_ thread: Conversation) -> Bool {
        query.isEmpty || thread.title.localizedCaseInsensitiveContains(query) ||
            phone.messages(thread.id).contains { $0.text.localizedCaseInsensitiveContains(query) || $0.sender.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private var setup: some View {
        VStack(spacing: 18) {
            switch phone.state {
            case .archive: EmptyView()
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
                Button("Create pairing code") {
                    phone.start(server: remote ? server : nil)
                    secret = ""
                }.disabled(remote && !server.valid).buttonStyle(.borderedProminent).controlSize(.large)
                Text("No Google sign-in. Earlier conversations won’t transfer.").font(.callout).foregroundStyle(.secondary)
            case .starting:
                ProgressView("Connecting…")
                Button("Cancel") { phone.disconnect() }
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
                Text(phone.tested ? "Test received" : "Phone paired").font(.title.bold())
                Text(phone.tested ? "On your phone, allow notification access and tap Start sharing previews. New Google Messages alerts will appear here." : "In Relay Companion, tap Send a test to the Mac. No notification access is needed for this test.")
                    .multilineTextAlignment(.center)
                Button("New message  ⌘N") { compose = ComposeTarget() }.buttonStyle(.borderedProminent)
                Text("Sessions last up to eight hours. You may need to pair again after an app restart or network change.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }.frame(maxWidth: 400).padding(22)
    }

    private func preview(_ thread: Conversation) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Avatar(name: thread.title, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(thread.title).font(.title3.bold()).lineLimit(1)
                    Text(thread.route == "Number" ? "Phone number · Outgoing only" : "Google Messages · Notification previews").foregroundStyle(.secondary)
                }
                Spacer()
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
                HStack {
                    if thread.route == "Number" {
                        Button("Compose to this number") { compose = ComposeTarget(number: thread.title) }
                    } else if let token = phone.replies[thread.id] {
                        Button("Reply via notification…") { compose = ComposeTarget(reply: thread, token: token) }
                        Text("Requires an active alert").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("No reply action available.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("New message") { compose = ComposeTarget() }
                }.padding(16).disabled(phone.sending)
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
