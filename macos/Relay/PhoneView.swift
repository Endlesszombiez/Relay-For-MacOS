import SwiftUI
import CoreImage.CIFilterBuiltins
import RelayCore

struct PhoneView: View {
    let phone: PhoneSession
    let showDemo: () -> Void
    @State private var query = ""
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(Color.accentInk)
                    Text("Relay").font(.system(size: 23, weight: .bold, design: .rounded))
                    Spacer()
                    Text("Galaxy").font(.callout.bold()).foregroundStyle(Color.accentInk)
                }.font(.title2)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search previews", text: $query).textFieldStyle(.plain)
                }.padding(9).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                Text("Notifications").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                if phone.threads.isEmpty {
                    Text("New conversations appear here when your phone shares a preview.")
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
                if phone.state == .paired || !phone.threads.isEmpty {
                    Label(phone.state == .paired ? "Phone paired" : "Session ended", systemImage: "iphone")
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
                    Text(phone.previewCount == 1 ? "1 preview in memory" : "\(phone.previewCount) previews in memory")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Disconnect and clear…") { confirm = true }
                } else {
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
        .alert("Disconnect and clear previews?", isPresented: $confirm) {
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
            case .idle, .failed:
                Image(systemName: "iphone.gen3.radiowaves.left.and.right").font(.system(size: 44))
                    .foregroundStyle(Color.accentInk)
                Text("Connect your Galaxy").font(.largeTitle.bold())
                Text("See new Google Messages notifications on your Mac. Previews are read-only and stay in memory until you clear them or quit.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 15) {
                    Label("Install Relay Companion on your phone.", systemImage: "1.circle")
                    Label("Connect both devices to the same trusted Wi-Fi.", systemImage: "2.circle")
                    Label("Scan the code with Relay Companion.", systemImage: "3.circle")
                }.padding(.vertical, 6)
                if case .failed(let reason) = phone.state {
                    Text(reason).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Button("Create pairing code") { phone.start() }.buttonStyle(.borderedProminent).controlSize(.large)
                Text("No Google sign-in. Earlier conversations won’t transfer.").font(.callout).foregroundStyle(.secondary)
            case .starting:
                ProgressView("Starting local receiver…")
                Button("Cancel") { phone.disconnect() }
            case .inviting:
                Text("Scan with Relay Companion").font(.title.bold())
                if let code = phone.invitation, let image = qrImage(code) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: CGFloat(image.width), height: CGFloat(image.height))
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
                    Text("Google Messages · Notification previews").foregroundStyle(.secondary)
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
            Label("Read-only previews · Reply in Google Messages on your phone", systemImage: "iphone")
                .font(.callout).foregroundStyle(.secondary).padding(16)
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
