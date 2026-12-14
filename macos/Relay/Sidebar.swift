import SwiftUI
import RelayCore

struct Sidebar: View {
    let inbox: Inbox
    let returnToPhone: () -> Void
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(Color.accentInk)
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Relay")
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                Spacer()
                Text("Offline demo").font(.callout.weight(.medium))
                    .foregroundStyle(Color.accentInk).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.relay.opacity(0.11), in: Capsule())
            }
            .font(.title2)
            .padding(.horizontal, 18).padding(.top, 10)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter conversations", text: $query)
                    .textFieldStyle(.plain).focused($searching)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear filter")
                }
            }
            .padding(8).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 15).padding(.vertical, 16)
            .background {
                Button("Filter") { searching = true }.keyboardShortcut("f").hidden()
            }
            ScrollView {
                let filtered = inbox.threads.filter {
                    query.isEmpty || ([$0.title] + $0.members).joined(separator: " ").localizedCaseInsensitiveContains(query)
                }.sorted { inbox.latest($0).sentAtMs > inbox.latest($1).sentAtMs }
                VStack(spacing: 3) {
                    section("Inbox", filtered.filter { !$0.archived })
                    section("Archived", filtered.filter(\.archived))
                    if filtered.isEmpty && !query.isEmpty { Text("No matches").foregroundStyle(.secondary) }
                }.padding(.horizontal, 10)
            }
            Spacer(minLength: 0)
            Divider()
            Button("Back to Galaxy", action: returnToPhone).padding(.top, 12)
            status.padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }

    @ViewBuilder
    private func section(_ title: String, _ list: [Conversation]) -> some View {
        if !list.isEmpty {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9)
                .padding(.top, title == "Inbox" ? 0 : 13).padding(.bottom, 3)
            ForEach(list) { thread in
                let latest = inbox.latest(thread)
                let active = thread.id == inbox.selected
                Button { Task { await inbox.select(thread.id) } } label: {
                    HStack(spacing: 11) {
                        Avatar(name: thread.title, group: thread.members.count > 1)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(thread.title).font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Text(latest.date, format: .dateTime.month(.abbreviated).day())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text((latest.outgoing ? "You: " : "") + latest.text)
                                .font(.callout).foregroundStyle(.secondary)
                        }.lineLimit(1)
                    }
                    .padding(10)
                    .background(active ? Color.relay.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 11))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var status: some View {
        HStack {
            Circle().fill(inbox.state == .ready ? Color.accentInk : .orange).frame(width: 8, height: 8)
            switch inbox.state {
            case .ready: Text("Demo data only")
            case .connecting: Text("Connecting…")
            case .reconnecting: Text("Reconnecting…")
            case .paused: Text("Demo paused")
            case .failed(let message): Text(message).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            switch inbox.state {
            case .ready:
                Menu {
                    Button("Interrupt and Auto-Reconnect") { Task { await inbox.interrupt() } }
                    Button("Pause Helper") { Task { await inbox.pause() } }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Demo controls")
            case .paused, .failed:
                Button("Reconnect") { Task { await inbox.connect() } }
            default: ProgressView().controlSize(.small)
            }
        }.foregroundStyle(.secondary)
    }
}
