import SwiftUI
import Contacts
import ContactsUI
import RelayCore

struct ComposeTarget: Identifiable {
    let id = UUID()
    var number = ""
    var reply: Conversation?
    var token: String?
}

struct ComposeView: View {
    let phone: PhoneSession
    let target: ComposeTarget
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    @State private var text = ""
    @State private var route = Route.draft
    @State private var review = false
    @State private var failed = false

    private var recipient: String? { target.reply?.title ?? phoneNumber(number) }
    private var allowed: Bool {
        guard phone.online, !phone.sending, recipient != nil, phone.previewCount < 5000,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 4096 else { return false }
        if let reply = target.reply {
            return target.token != nil && target.token == phone.replies[reply.id]
        }
        return route == .draft || (route == .sms && phone.sms)
    }

    private var action: String {
        switch route {
        case .draft: "Transfer draft"
        case .sms: "Send SMS"
        case .reply: "Submit reply"
        }
    }
    private var explanation: String {
        switch route {
        case .draft: "Open Relay Companion and review the draft in Google Messages. Check RCS or SMS on your Galaxy before tapping Send."
        case .sms: "Sends immediately from the default SMS SIM. Carrier charges may apply, including multiple segments. No RCS."
        case .reply: "Submits to the active Google Messages reply action. This may include a group. Google Messages determines the route."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(target.reply == nil ? "New message" : "Reply").font(.title2.bold())
            if let reply = target.reply {
                Label(reply.title, systemImage: "bubble.left.and.bubble.right")
                Text(reply.latest.text).lineLimit(2).foregroundStyle(.secondary)
            } else {
                HStack {
                    TextField("Phone number with country code", text: $number)
                    ContactButton(number: $number).fixedSize()
                }
                Picker("Send using", selection: $route) {
                    Text("Google Messages draft").tag(Route.draft)
                    Text("Direct SMS").tag(Route.sms).disabled(!phone.sms)
                }.pickerStyle(.segmented)
            }
            TextEditor(text: $text).font(.body).padding(6)
                .frame(height: 116).overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.35)))
            Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !phone.online {
                Text("Tap Allow Mac messaging in Relay Companion to continue.").foregroundStyle(.orange)
            } else if let reply = target.reply, target.token != phone.replies[reply.id] {
                Text("This alert changed. Reopen the reply to review the latest message.").foregroundStyle(.orange)
            } else if text.utf8.count > 4096 {
                Text("Shorten your message to 4,096 UTF-8 bytes.").foregroundStyle(.orange)
            } else if failed {
                Text("Couldn’t submit. Check your connection and the phone before trying again.").foregroundStyle(.orange)
            } else if target.reply == nil && !phone.sms {
                Text("Enable direct SMS separately on the phone if available.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Review…") { review = true }.buttonStyle(.borderedProminent).disabled(!allowed)
            }
        }
        .frame(width: 450).padding(24)
        .onAppear { number = target.number; if target.reply != nil { route = .reply } }
        .alert("\(action) to \(recipient ?? "")?", isPresented: $review) {
            Button("Cancel", role: .cancel) {}
            Button(action) {
                if allowed, let address = target.token ?? phoneNumber(number),
                   phone.send(route, target: address, text: text, replyTo: target.reply?.id) { dismiss() }
                else { failed = true }
            }
        } message: { Text(explanation) }
    }
}

private struct ContactButton: NSViewRepresentable {
    @Binding var number: String

    func makeCoordinator() -> Coordinator { Coordinator($number) }
    func makeNSView(context: Context) -> NSButton {
        NSButton(title: "Contacts…", target: context.coordinator, action: #selector(Coordinator.open(_:)))
    }
    func updateNSView(_ view: NSButton, context: Context) {}

    @MainActor final class Coordinator: NSObject, @preconcurrency CNContactPickerDelegate {
        let picker = CNContactPicker()
        let number: Binding<String>
        init(_ number: Binding<String>) { self.number = number }

        @objc func open(_ view: NSButton) {
            picker.delegate = self
            picker.displayedKeys = [CNContactPhoneNumbersKey]
            picker.showRelative(to: view.bounds, of: view, preferredEdge: .maxY)
        }
        func contactPicker(_ picker: CNContactPicker, didSelect contactProperty: CNContactProperty) {
            if let phone = contactProperty.value as? CNPhoneNumber { number.wrappedValue = phone.stringValue }
        }
    }
}
