import CryptoKit
import Foundation

public struct RelaySender: Codable, Identifiable, Equatable, Sendable {
    public let name: String
    public let contact: String?
    let alias: String
    public var id: String { contact ?? alias }

    init(name: String, contact: String? = nil, alias: String? = nil) {
        self.name = name
        self.contact = contact
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
        self.alias = alias ?? SHA256.hash(data: Data((phoneNumber(value) ?? value).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func matches(contact: String?, alias: String) -> Bool {
        if let contact, let known = self.contact { return contact == known }
        return self.alias == alias || self.alias == contact || self.contact == alias
    }
}

struct ConversationRules: Codable {
    var blocked = [RelaySender]()
    var muted = Set<String>()
    var deletedThrough = [String: Int64]()

    static func key(_ thread: String) -> String {
        SHA256.hash(data: Data(thread.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func allows(thread: String, time: Int64, contact: String?, alias: String) -> Bool {
        time > deletedThrough[Self.key(thread), default: 0] &&
        !blocked.contains { $0.matches(contact: contact, alias: alias) }
    }
}
