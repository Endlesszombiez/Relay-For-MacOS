import SwiftUI
import RelayCore

struct InboxView: View {
    let inbox: Inbox
    var returnToPhone: () -> Void = {}

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(inbox: inbox, returnToPhone: returnToPhone).frame(width: 292)
            Divider()
            if let conversation = inbox.threads.first(where: { $0.id == inbox.selected }) {
                Transcript(inbox: inbox, thread: conversation).id(conversation.id)
            } else {
                ContentUnavailableView("Offline demo", systemImage: "bubble.left.and.bubble.right",
                                       description: Text("Connect the local helper to load sample conversations."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 820, minHeight: 610)
        .tint(.relay)
    }
}

extension Color {
    static let relay = Color(red: 0.02, green: 0.47, blue: 0.43)
    static let accentInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(red: 0.32, green: 0.86, blue: 0.78, alpha: 1)
            : NSColor(red: 0.01, green: 0.39, blue: 0.36, alpha: 1)
    })
}

struct Avatar: View {
    let name: String
    var group = false
    var size: CGFloat = 42
    var photo: Data?

    var body: some View {
        let colors: [Color] = [.indigo, .relay, .orange, .purple, .blue, .pink]
        let color = colors[name.utf8.reduce(0) { $0 + Int($1) } % colors.count]
        Circle().fill(color.gradient)
            .overlay {
                if let photo, let image = NSImage(data: photo) {
                    Image(nsImage: image).resizable().scaledToFill().clipShape(Circle())
                } else if group {
                    Image(systemName: "person.2.fill").font(.system(size: size * 0.42))
                } else {
                    Text(name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined().uppercased())
                        .font(.system(size: size * 0.37, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
