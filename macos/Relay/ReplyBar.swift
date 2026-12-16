import SwiftUI
import RelayCore

struct ReplyBar: View {
    let phone: PhoneSession
    let thread: Conversation

    private var draft: String { phone.drafts[thread.id, default: ""] }
    private var enabled: Bool { phone.canReply(thread.id, text: draft) }

    private func submit() {
        guard let token = phone.replies[thread.id], enabled else { return }
        phone.reply(thread.id, token: token, text: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Reply to \(thread.title)", text: Binding(
                    get: { draft }, set: { phone.drafts[thread.id] = $0 }), axis: .vertical)
                    .lineLimit(1...5).textFieldStyle(.plain).font(.system(size: 15))
                    .padding(.vertical, 6)
                    .onKeyPress(keys: [.return], phases: .down) { event in
                        guard !event.modifiers.contains(.shift) else { return .ignored }
                        submit()
                        return .handled
                    }
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28)).foregroundStyle(enabled ? Color.accentInk : .secondary.opacity(0.45))
                }
                .buttonStyle(.plain).disabled(!enabled).accessibilityLabel("Send reply")
                .help("Send reply (Return)")
            }
            .padding(.leading, 15).padding(.trailing, 8).padding(.vertical, 7)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(.primary.opacity(0.14)))
            Group {
                if draft.utf8.count > 4096 {
                    Text("Shorten your reply to 4,096 bytes.").foregroundStyle(.orange)
                } else if let error = phone.replyErrors[thread.id] {
                    Text(error).foregroundStyle(.orange)
                } else if phone.pendingThread == thread.id {
                    Text("Submitting to your Galaxy…")
                } else if !phone.online {
                    Label("Allow Mac messaging on your Galaxy to reply.", systemImage: "iphone")
                } else if phone.replies[thread.id] == nil {
                    Label("Waiting for a new replyable Google Messages alert.", systemImage: "bell")
                } else {
                    Text("Replies to the whole conversation. Google Messages chooses RCS or SMS/MMS.")
                }
            }.font(.callout).foregroundStyle(.secondary).padding(.leading, 5)
        }.padding(.horizontal, 20).padding(.vertical, 14)
    }
}
