import SwiftUI
import RelayCore

struct Transcript: View {
    let inbox: Inbox
    let thread: Conversation
    private var history: History { inbox.history(thread.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Avatar(name: thread.title, group: thread.members.count > 1, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(thread.title).font(.system(size: 17, weight: .semibold))
                    Text(thread.members.count > 1 ? (thread.members + ["You"]).joined(separator: ", ") : "Direct conversation")
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Label(thread.route, systemImage: "text.bubble")
                    .font(.callout.bold()).foregroundStyle(Color.accentInk)
            }.padding(.horizontal, 24).padding(.vertical, 12)
            Divider()
            if inbox.state != .ready {
                Label("Offline · Your draft will stay here until you reconnect.", systemImage: "bolt.slash")
                    .padding(8).frame(maxWidth: .infinity).background(.orange.opacity(0.1))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        paging.padding(.vertical, 16)
                        ForEach(Array(history.messages.enumerated()), id: \.element.id) { index, message in
                            if index == 0 || !Calendar.current.isDate(history.messages[index - 1].date, inSameDayAs: message.date) {
                                Text(message.date, format: .dateTime.weekday(.wide).month(.wide).day())
                                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                                    .padding(.bottom, 15)
                            }
                            Bubble(message: message, group: thread.members.count > 1)
                                .padding(.bottom, 14).id(message.id)
                        }
                    }.padding(.horizontal, 26)
                }
                .onChange(of: history.messages.last?.id, initial: true) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            composer
        }
        .background(Color(nsColor: .textBackgroundColor).ignoresSafeArea())
    }

    @ViewBuilder private var paging: some View {
        if inbox.loading.contains(thread.id) {
            ProgressView().controlSize(.small)
        } else {
            switch history.coverage {
            case .pending:
                Text("Waiting for history").foregroundStyle(.secondary)
            case .more:
                Button { Task { await inbox.older(thread.id) } } label: {
                    Label("Load earlier messages", systemImage: "arrow.up.circle")
                }.buttonStyle(.plain).foregroundStyle(Color.accentInk).disabled(inbox.state != .ready)
            case .partial:
                Label("Partial history · The source repeated a page.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            case .exhausted:
                Text("Start of sample history").foregroundStyle(.secondary)
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                TextField("Simulate a reply…", text: Binding(
                    get: { inbox.drafts[thread.id, default: ""] },
                    set: { inbox.drafts[thread.id] = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 15))
                    .onSubmit { send() }
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 28))
                        .foregroundStyle(inbox.canReply(thread.id) ? Color.accentInk : .secondary.opacity(0.5))
                }
                .buttonStyle(.plain).disabled(!inbox.canReply(thread.id))
                .accessibilityLabel("Simulate reply")
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
            .background(.primary.opacity(0.04), in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.13)))
            if inbox.drafts[thread.id, default: ""].utf8.count > 4096 {
                Text("Shorten your reply to 4,096 bytes or less.").foregroundStyle(.orange)
            } else {
                Label("Simulated replies stay on this Mac", systemImage: "desktopcomputer")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 15)
    }

    private func send() { Task { await inbox.reply(thread.id) } }
}

struct Bubble: View {
    let message: Message
    let group: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if message.outgoing { Spacer(minLength: 68) }
            else if group { Avatar(name: message.sender, size: 30) }
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 5) {
                HStack(spacing: 7) {
                    if group || message.outgoing {
                        let legacyReply = message.outgoing && message.sender.lowercased() == "reply submitted"
                        Text(legacyReply ? "Reply" : message.sender).fontWeight(.medium)
                    }
                    Text(message.date, style: .time)
                }
                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 4)
                VStack(alignment: .leading, spacing: 8) {
                    if message.media == "unavailable" {
                        Label("Photo unavailable", systemImage: "photo.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                    }
                    Text(message.text).font(.system(size: 15)).textSelection(.enabled)
                }
                .padding(.horizontal, 15).padding(.vertical, 10)
                .foregroundStyle(message.outgoing ? Color.white : .primary)
                .background(message.outgoing ? Color.relay : Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 17))
            }
            if !message.outgoing { Spacer(minLength: 68) }
        }
        .accessibilityElement(children: .combine)
    }
}
