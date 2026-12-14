import Foundation

public enum Route: String, Codable, Sendable {
    case draft, sms, reply
}

struct Outgoing: Encodable {
    let id = UUID().uuidString
    let channel: String
    let route: Route
    let target, text: String
    let expires = Int64(Date.now.timeIntervalSince1970 * 1000) + 20_000
    let thread, title: String

    enum CodingKeys: String, CodingKey { case id, channel, route, target, text, expires }
}

public struct ServerSettings: Encodable, Sendable {
    let address, secret: String

    public init(address: String, secret: String) {
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        self.secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var valid: Bool {
        address.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9.-]{0,150}:[1-9][0-9]{0,4}/) != nil &&
        UInt16(address.split(separator: ":").last ?? "") != nil &&
        secret.wholeMatch(of: /[a-fA-F0-9]{64}/) != nil
    }
}

public func phoneNumber(_ input: String) -> String? {
    let value = input.filter { !" ().-\u{a0}\u{202f}".contains($0) }
    return value.wholeMatch(of: /[+]?[0-9]{7,15}/) == nil ? nil : value
}
