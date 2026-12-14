import Foundation

public struct Message: Codable, Identifiable, Equatable, Sendable {
    public let id, thread, sender, text: String
    public let sentAtMs: Int64
    public let order: Int
    public let media: String?

    public var date: Date { Date(timeIntervalSince1970: Double(sentAtMs) / 1000) }
    public let outgoing: Bool
}

public struct Conversation: Codable, Identifiable, Sendable {
    public let id, title, route: String
    public let members: [String]
    public let archived: Bool
    public let latest: Message
}

public struct History {
    public enum Coverage { case pending, more, exhausted, partial }

    public private(set) var messages: [Message] = []
    public private(set) var coverage = Coverage.pending
    private(set) var cursor: String?
    private var visited = Set<String>()

    mutating func merge(_ items: [Message]) {
        var ids = Set(messages.map(\.id))
        messages.append(contentsOf: items.filter { ids.insert($0.id).inserted })
        messages.sort { ($0.sentAtMs, $0.order) < ($1.sentAtMs, $1.order) }
    }

    mutating func commit(_ items: [Message], next: String?, refreshing: Bool) {
        merge(items)
        // Refresh the newest window without resetting a deeper checkpoint.
        if refreshing && coverage != .pending { return }
        cursor = next
        if let next {
            coverage = items.isEmpty || next.isEmpty || !visited.insert(next).inserted ? .partial : .more
        } else {
            coverage = .exhausted
        }
    }
}
