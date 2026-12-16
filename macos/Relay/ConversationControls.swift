import SwiftUI
import RelayCore

enum ConversationAction: Identifiable {
    case delete(Conversation)
    case block(RelaySender)

    var id: String {
        switch self {
        case .delete(let thread): "delete:" + thread.id
        case .block(let sender): "block:" + sender.id
        }
    }

    @MainActor func confirmation(_ phone: PhoneSession) -> Alert {
        switch self {
        case .delete(let thread):
            Alert(title: Text("Delete “\(thread.title)” from Relay?"),
                  message: Text("Removes the conversation and draft from this Mac. New messages can start it again. Google Messages and saved copies stay unchanged."),
                  primaryButton: .destructive(Text("Delete")) { phone.deleteConversation(thread.id) },
                  secondaryButton: .cancel())
        case .block(let sender):
            Alert(title: Text("Block \(sender.name) in Relay?"),
                  message: Text("Removes this sender’s messages from the live inbox and filters future previews across chats. Other group members can still see your group replies. If Android provides only a name, everyone with that name matches."),
                  primaryButton: .destructive(Text("Block")) { phone.block(sender) },
                  secondaryButton: .cancel())
        }
    }
}

struct ConversationControls: View {
    let thread: Conversation
    let phone: PhoneSession
    @Binding var action: ConversationAction?

    var body: some View {
        if thread.route != "Number" {
            let muted = phone.isMuted(thread.id)
            Button { phone.toggleMute(thread.id) } label: {
                Label(muted ? "Unmute Conversation" : "Mute Conversation", systemImage: muted ? "bell" : "bell.slash")
            }
            let senders = phone.contacts(thread.id)
            if senders.count == 1, let sender = senders.first {
                Button { action = .block(sender) } label: {
                    Label("Block \(sender.name)…", systemImage: "person.crop.circle.badge.minus")
                }.disabled(phone.sending)
            } else if !senders.isEmpty {
                Menu("Block Sender") {
                    ForEach(senders) { sender in
                        Button("\(sender.name)…") { action = .block(sender) }
                    }
                }.disabled(phone.sending)
            }
            Divider()
        }
        Button(role: .destructive) { action = .delete(thread) } label: {
            Label("Delete Conversation…", systemImage: "trash")
        }.disabled(phone.pendingThread == thread.id)
    }
}

struct BlockedContacts: View {
    let phone: PhoneSession
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Blocked contacts").font(.title2.bold())
            Text("Filter incoming previews in Relay only. Block a sender from a conversation for a more precise match, or enter the exact display name or phone number shown by Google Messages.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            HStack {
                TextField("Name or phone number", text: $name)
                Button("Block…") { confirm = true }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.utf8.count > 512 || phone.sending || phone.filtersLocked)
            }
            List(phone.blocked) { sender in
                HStack {
                    Avatar(name: sender.name, size: 26)
                    Text(sender.name).lineLimit(1)
                    Spacer()
                    Button("Unblock") { phone.unblock(sender) }.disabled(phone.filtersLocked)
                }.padding(.vertical, 3)
            }.overlay {
                if phone.blocked.isEmpty { Text("No blocked contacts").foregroundStyle(.secondary) }
            }
            if let error = phone.ruleError { Text(error).foregroundStyle(.orange) }
            HStack {
                if phone.filtersLocked { Button("Retry Keychain") { phone.loadRules() } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 460, height: 400)
        .alert("Block \(name) in Relay?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Block", role: .destructive) { phone.block(name: name); name = "" }
        } message: {
            Text("This removes matching previews and filters future ones, including in groups. Names can match more than one person. A number works only when Android exposes it.")
        }
    }
}
