import Foundation
import Testing
@testable import RelayCore

@MainActor private final class TestPairing: PairingStore {
    var data: Data?
    func load() -> Data? { data }
    func save(_ data: Data) { self.data = data }
    func remove() { data = nil }
}

@MainActor struct WorkflowTests {
    private func wait(for condition: () -> Bool) async throws {
        let until = ContinuousClock.now + .seconds(6)
        while !condition() && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    @Test func rememberedPairingReconnectUnreadAndQuickReplies() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let helper = dir.appendingPathComponent("helper")
        let script = #"""
        #!/bin/sh
        if [ "$1" = --remember ]; then
            echo '{"kind":"invite","qr":"relay3|synthetic"}'
            echo '{"kind":"paired","pairing":"dGVzdA=="}'
            exit 0
        fi
        [ "$1" = --resume ] || exit 1
        read -r settings
        [ "$settings" = dGVzdA== ] || exit 1
        echo '{"kind":"resumed"}'
        echo '{"kind":"online","id":"new"}'
        read -r job
        [ "$(echo "$job" | /usr/bin/plutil -extract route raw -o - -)" = reply ] || exit 1
        id=$(echo "$job" | /usr/bin/plutil -extract id raw -o - -)
        echo "{\"kind\":\"result\",\"id\":\"$id\",\"text\":\"accepted\"}"
        read -r job
        id=$(echo "$job" | /usr/bin/plutil -extract id raw -o - -)
        echo "{\"kind\":\"result\",\"id\":\"$id\",\"text\":\"expired\"}"
        read -r stop

        """#
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let store = TestPairing()
        let phone = PhoneSession(executable: helper, store: store)
        defer { phone.disconnect() }
        var banners = [String]()
        phone.incoming = { message, _ in banners.append(message.id) }
        phone.start(remember: true)
        try await wait { phone.online }
        #expect(phone.remembered && !phone.sms && phone.invitation == nil)
        #expect(store.data == Data([0]) + Data("dGVzdA==".utf8))
        func preview(_ id: String, _ thread: String, _ token: String) {
            phone.apply(PhoneEvent(kind: "preview", id: id, thread: thread, title: "Team", sender: "Alex",
                                   text: "Hello", timestamp: 42, token: token, photo: Data([1,2,3])))
        }
        preview("1", "a", "first")
        preview("1", "a", "first")
        preview("2", "a", "second")
        #expect(phone.unreadCount == 2 && banners == ["1", "2"])
        #expect(phone.photos["a"] == Data([1,2,3]))
        phone.viewingInbox = true
        #expect(phone.unreadCount == 0)
        preview("3", "a", "third")
        preview("4", "b", "fourth")
        #expect(banners == ["1", "2", "4"] && phone.unread["b"] == 1)
        phone.drafts["a"] = "Other draft"
        phone.drafts["b"] = "Reply"
        #expect(!phone.reply("a", token: "first", text: "Old notification"))
        #expect(!phone.reply("b", token: "fourth", text: "   "))
        #expect(!phone.reply("b", token: "fourth", text: String(repeating: "🌍", count: 1025)))
        #expect(phone.reply("b", token: "fourth", text: "Reply"))
        #expect(!phone.reply("b", token: "fourth", text: "Double send"))
        try await wait { !phone.sending }
        #expect(phone.messages("b").last?.outgoing == true)
        #expect(phone.messages("b").last?.sender == "Reply" && phone.status.isEmpty)
        #expect(phone.unreadCount == 0 && phone.replies["b"] == nil && phone.drafts["b"] == nil)
        #expect(phone.selected == "a" && phone.drafts["a"] == "Other draft")
        #expect(phone.reply("a", token: "third", text: "Other draft"))
        try await wait { !phone.sending }
        #expect(phone.replyErrors["a"]?.contains("expired") == true)
        #expect(phone.drafts["a"] == "Other draft" && phone.replies["a"] == nil)
        let reopened = PhoneSession(executable: helper, store: store)
        defer { reopened.disconnect() }
        reopened.restore()
        try await wait { reopened.online }
        #expect(reopened.threads.isEmpty && reopened.drafts.isEmpty && reopened.replies.isEmpty)
        phone.disconnect()
        #expect(store.data == nil && phone.photos.isEmpty && phone.unreadCount == 0 && phone.drafts.isEmpty)
        #expect(!phone.reply("a", token: "third", text: "Disconnected"))
    }

    @Test func conversationRulesAcrossRestart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let script = #"""
        #!/bin/sh
        read -r settings
        echo '{"kind":"resumed"}'
        echo '{"kind":"filter","id":"51","thread":"probe","timestamp":1,"alias":"allowed"}'
        read -r verdict
        [ "$verdict" = filter:51:allow ] || exit 1
        echo '{"kind":"filter","id":"52","thread":"probe","timestamp":1,"alias":"hidden","contact":"id-hidden"}'
        read -r verdict
        [ "$verdict" = filter:52:deny ] || exit 1
        echo '{"kind":"online","id":"test"}'
        read -r stop

        """#
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let store = TestPairing()
        let filters = TestPairing()
        store.data = Data([0]) + Data("dGVzdA==".utf8)
        let phone = PhoneSession(executable: file, store: store)
        defer { phone.disconnect() }
        phone.loadRules(from: filters)
        phone.block(RelaySender(name: "Hidden", contact: "id-hidden"))
        phone.restore()
        try await wait { phone.online }
        var banners = [String]()
        phone.incoming = { message, _ in banners.append(message.id) }
        func preview(_ id: String, _ thread: String, _ name: String, _ identity: String?, time: Int64 = 1) -> PhoneEvent {
            PhoneEvent(kind: "preview", id: id, thread: thread, title: "Chat", sender: name,
                       text: "Synthetic", timestamp: time, token: id, photo: Data([1]), contact: identity)
        }
        let original = preview("1","a","Alex","id-a")
        phone.apply(original)
        phone.apply(preview("2","group","Alex","id-a"))
        phone.apply(preview("3","group","Other","id-b"))
        phone.toggleMute("group")
        phone.apply(preview("4","group","Other","id-b"))
        #expect(phone.messages("group").count == 3 && phone.unread["group"] == nil)
        #expect(banners == ["1","2","3"])
        phone.drafts["a"] = "Draft"
        let sender = try #require(phone.contacts("a").first)
        phone.block(sender)
        #expect(phone.threads.map(\.id) == ["group"])
        #expect(phone.messages("group").map(\.id) == ["3","4"])
        #expect(phone.replies.isEmpty && phone.drafts.isEmpty && phone.photos.isEmpty && phone.unreadCount == 0)
        #expect(!phone.allows(preview("5","new","Renamed","id-a")))
        #expect(phone.allows(preview("6","new","Alex","different")))
        #expect(!phone.allows(preview("7","new","ALEX",nil)))
        phone.block(name: "+1 (202) 555-0123")
        #expect(!phone.allows(preview("8","new","+12025550123",nil)))
        let old = preview("9","old","Other","id-b")
        phone.apply(old)
        phone.deleteConversation("old")
        phone.apply(old)
        #expect(phone.messages("old").isEmpty && phone.previewCount == 2)
        let reopened = PhoneSession(executable: file, store: store)
        defer { reopened.disconnect() }
        reopened.loadRules(from: filters)
        reopened.restore()
        try await wait { reopened.online }
        #expect(reopened.isMuted("group") && !reopened.allows(old) && !reopened.allows(original))
        reopened.apply(preview("10","old","Other","id-b",time: Int64(Date.now.timeIntervalSince1970 * 1000) + 10))
        #expect(reopened.messages("old").count == 1)
        reopened.unblock(sender)
        #expect(reopened.allows(original))
        reopened.toggleMute("old")
        reopened.toggleMute("old")
        #expect(!reopened.isMuted("old"))
        filters.data = Data("corrupt".utf8)
        reopened.loadRules(from: filters)
        #expect(reopened.filtersLocked && !reopened.allows(original))
    }
}
