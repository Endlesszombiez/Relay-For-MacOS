import Foundation
import CryptoKit
import CommonCrypto

// A manually saved session has no credentials or live reply actions.
struct PhoneArchive: Codable {
    let threads: [Conversation]
    let messages: [String: [Message]]

    private static func key(_ password: String, _ salt: Data) throws -> SymmetricKey {
        var bytes = [UInt8](repeating: 0, count: 32)
        defer { bytes.resetBytes(in: bytes.indices) }
        let result = password.withCString { ptr in
            salt.withUnsafeBytes { raw in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), ptr, password.utf8.count,
                    raw.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
            }
        }
        guard result == kCCSuccess else { throw BridgeError.malformed }
        return SymmetricKey(data: bytes)
    }

    func save(_ url: URL, password: String) throws {
        guard password.count >= 12 else { throw BridgeError.malformed }
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let payload = try JSONEncoder().encode(self)
        guard let box = try AES.GCM.seal(payload, using: Self.key(password, salt)).combined else {
            throw BridgeError.malformed
        }
        try (salt + box).write(to: url, options: .atomic)
    }

    static func open(_ url: URL, password: String) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.seekToEnd() <= 256 * 1024 * 1024 else { throw BridgeError.malformed }
        try file.seek(toOffset: 0)
        guard let data = try file.readToEnd(), data.count > 44 else { throw BridgeError.malformed }
        let payload = try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(16)),
                                       using: key(password, data.prefix(16)))
        let archive = try JSONDecoder().decode(Self.self, from: payload)
        guard !archive.threads.isEmpty, archive.threads.count <= 5000,
              Set(archive.threads.map(\.id)).count == archive.threads.count,
              archive.messages.values.reduce(0, { $0 + $1.count }) <= 5000,
              archive.threads.allSatisfy({ archive.messages[$0.id]?.last == $0.latest })
        else { throw BridgeError.malformed }
        return archive
    }
}
