import Foundation
import Testing
@testable import RelayCore

@MainActor
struct PhoneTests {
    private func preview(_ id: String, time: Int64 = 1, thread: String = "trail") -> PhoneEvent {
        PhoneEvent(kind: "preview", id: id, thread: thread, title: "Trail crew", sender: "You",
                   text: "Yes!", timestamp: time)
    }

    @Test func noPreviewsBeforePairing() {
        let session = PhoneSession()
        session.apply(PhoneEvent(kind: "paired"))
        session.apply(PhoneEvent(kind: "test"))
        session.apply(preview("a"))
        #expect(session.state == .idle && session.threads.isEmpty && !session.tested)
    }

    @Test func syntheticPipeToInbox() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let events = [PhoneEvent(kind: "invite", qr: "relay1|fake"),
                      PhoneEvent(kind: "paired"), PhoneEvent(kind: "test", id: "1"),
                      preview("a"), preview("a"), preview("b"), preview("c", time: 3, thread: "other"),
                      preview("d", time: 2), PhoneEvent(kind: "test", id: "2")]
        let lines = try events.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let script = """
        #!/bin/sh
        cat <<'EVENTS'
        \(lines.joined(separator: "\n"))
        EVENTS
        read -r a && read -r b && [ "$a,$b" = 1,2 ] || exit 1
        echo '{"kind":"test","id":"3"}'
        read -r c
        read -r stop

        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let phone = PhoneSession(executable: url)
        phone.start()
        defer { phone.disconnect() }
        let end = ContinuousClock.now + .seconds(3)
        while phone.testCount < 3 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.invitation == nil && phone.state == .paired && phone.tested)
        #expect(phone.testCount == 3 && phone.lastTestAt != nil)
        #expect(phone.previewCount == 4 && phone.selected == "trail")
        #expect(phone.threads.map(\.id) == ["other", "trail"])
        #expect(phone.messages("trail").map(\.id) == ["a", "b", "d"])
        #expect(phone.messages("trail").allSatisfy { !$0.outgoing })
        phone.select("other")
        #expect(phone.selected == "other")
        phone.disconnect()
        phone.apply(preview("late"))
        #expect(phone.threads.isEmpty && phone.messages("trail").isEmpty && phone.previewCount == 0)
        #expect(phone.state == .idle && phone.selected == nil && !phone.tested && phone.testCount == 0)
    }

    @Test func serverFailureStages() {
        for (event, hint) in [("server_dns", "DNS"), ("server_unreachable", "firewall"),
                              ("server_upgrade", "HTTP 101"), ("server_certificate", "certificate"),
                              ("server_greeting", "raw TCP"), ("server_auth", "auth_failed")] {
            let session = PhoneSession()
            session.apply(PhoneEvent(kind: event))
            guard case .failed(let message) = session.state else {
                Issue.record("Missing server error for \(event)")
                continue
            }
            #expect(message.contains(hint))
            #expect(session.invitation == nil)
        }
    }

    @Test func brokenReceiver() async throws {
        let phone = PhoneSession(executable: URL(fileURLWithPath: "/nonexistent/relay-phone"))
        phone.start()
        let end = ContinuousClock.now + .seconds(2)
        while phone.state == .starting && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        guard case .failed = phone.state else { Issue.record("missing receiver should fail"); return }
        #expect(phone.invitation == nil && phone.threads.isEmpty)
    }
}
