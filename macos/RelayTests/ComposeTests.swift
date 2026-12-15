import Foundation
import Testing
@testable import RelayCore

@MainActor struct ComposeTests {
    @Test func addresses() {
        #expect(phoneNumber("+1 (202) 555-0123") == "+12025550123")
        for value in ["+1;2", "911", "1+2025550123", "12345678,12345678", "name", "*12345678#", "12345678\n"] {
            #expect(phoneNumber(value) == nil)
        }
        let key = String(repeating: "ab", count: 32)
        #expect(ServerSettings.defaultEndpoint == "wss://messages.thecolony.cloud/relay")
        #expect(ServerSettings(address: ServerSettings.defaultEndpoint, secret: key).valid)
        #expect(ServerSettings(address: "wss://localhost:9443/relay", secret: key).valid)
        for url in ["ws://example.com/relay", "wss://host/other", "wss://user@host/relay",
                    "wss://host/relay?x=1", "wss://host:65536/relay"] {
            #expect(!ServerSettings(address: url, secret: key).valid)
        }
        #expect(ServerSettings(address: "relay.example.com:8443", secret: key).valid)
        #expect(!ServerSettings(address: "https://relay.example.com:8443", secret: key).valid)
        #expect(!ServerSettings(address: "test:99999", secret: key).valid)
        #expect(!ServerSettings(address: "test:8443", secret: "short").valid)
    }

    @Test func syntheticComposeAndArchive() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let helper = dir.appendingPathComponent("helper")
        let archive = dir.appendingPathComponent("saved.relay")
        let script = #"""
        #!/bin/sh
        [ "$1" = --server ] || exit 1
        read -r settings
        echo '{"kind":"invite","qr":"relay2|fake"}'
        echo '{"kind":"paired"}'
        echo '{"kind":"online","id":"channel"}'
        read -r draft
        id=$(echo "$draft" | /usr/bin/plutil -extract id raw -o - -)
        echo '{"kind":"result","id":"wrong","text":"accepted"}'
        echo "{\"kind\":\"result\",\"id\":\"$id\",\"text\":\"accepted\"}"
        echo '{"kind":"preview","title":"Test","sender":"You","thread":"a","text":"Hello","timestamp":1,"id":"b","token":"synthetic-token"}'
        read -r reply
        echo '{"kind":"offline"}'
        read -r stop

        """#
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let phone = PhoneSession(executable: helper)
        phone.start(server: ServerSettings(address: "test:8443", secret: String(repeating: "cd", count: 32)))
        defer { phone.disconnect() }
        let end = ContinuousClock.now + .seconds(4)
        while !phone.online && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        let number = "+12025550123"
        #expect(!phone.send(.sms, target: number, text: "Disabled"))
        #expect(!phone.send(.draft, target: "Alice", text: "Invalid"))
        #expect(phone.send(.draft, target: number, text: "Synthetic draft"))
        #expect(!phone.send(.draft, target: number, text: "Double tap"))
        while phone.replies.isEmpty && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.messages("to:" + number).first?.sender == "Draft only")
        #expect(!phone.send(.reply, target: "stale", text: "Fail", replyTo: "a"))
        #expect(phone.send(.reply, target: "synthetic-token", text: "Try", replyTo: "a"))
        while phone.online && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.status.contains("unknown"))
        #expect(!phone.sending && phone.previewCount == 2)
        let password = "example password only"
        try phone.saveArchive(archive, password: password)
        let bytes = try Data(contentsOf: archive)
        #expect(bytes.range(of: Data("Synthetic draft".utf8)) == nil)
        phone.disconnect()
        #expect(throws: (any Error).self) { try phone.openArchive(archive, password: "incorrect password") }
        try phone.openArchive(archive, password: password)
        #expect(phone.state == .archive && phone.previewCount == 2)
        #expect(phone.replies.isEmpty && !phone.online)
        #expect(phone.messages("to:" + number).first?.text == "Synthetic draft")
        #expect(!phone.send(.draft, target: number, text: "Archive"))
    }
}
