import Foundation
import Testing
@testable import RelayCore

@MainActor
struct InboxTests {
    private func openInbox() async throws -> Inbox {
        let path = ProcessInfo.processInfo.environment["RELAY_TEST_HELPER"]
            ?? ".build/Relay.app/Contents/Helpers/relay-bridge"
        let inbox = Inbox(executable: URL(fileURLWithPath: path))
        await inbox.connect()
        try #require(inbox.state == .ready, "Build the bundle first with ./scripts/relay build")
        return inbox
    }

    @Test func historyAndReconnect() async throws {
        let inbox = try await openInbox()
        let id = try #require(inbox.selected)
        #expect(inbox.threads.count == 6)
        #expect(inbox.history(id).messages.count == 5)
        #expect(inbox.history(id).coverage == .more)
        await inbox.older(id)
        let history = inbox.history(id)
        #expect(history.coverage == .exhausted)
        #expect(history.messages.map(\.order) == Array(0..<10))
        #expect(history.messages.filter { $0.text == "Yes!" }.count == 2)
        inbox.drafts[id] = "Synthetic reply 🥾"
        await inbox.reply(id)
        let expected = inbox.history(id).messages
        #expect(expected.count == 11)
        #expect(expected.last?.text == "Synthetic reply 🥾")
        #expect(inbox.drafts[id] == "")
        inbox.drafts[id] = "Unsent"
        for _ in 0..<2 {
            let prior = inbox.generation
            await inbox.interrupt()
            let deadline = ContinuousClock.now + .seconds(6)
            while ContinuousClock.now < deadline {
                if inbox.generation > prior && inbox.state == .ready && inbox.loading.isEmpty { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            try #require(inbox.generation > prior && inbox.state == .ready && inbox.loading.isEmpty)
            #expect(inbox.history(id).messages == expected)
            #expect(inbox.history(id).coverage == .exhausted)
            #expect(inbox.drafts[id] == "Unsent")
        }
        await inbox.pause()
        #expect(!inbox.canReply(id))
        await inbox.reply(id)
        await inbox.connect()
        #expect(inbox.drafts[id] == "Unsent")
        #expect(inbox.history(id).messages == expected)
        await inbox.pause()
    }

    @Test func mediaArchiveAndReplyScope() async throws {
        let inbox = try await openInbox()
        let photo = try #require(inbox.threads.first { $0.route == "MMS" })
        let archive = try #require(inbox.threads.first { $0.archived })
        await inbox.select(photo.id)
        #expect(inbox.history(photo.id).messages.last?.media == "unavailable")
        inbox.drafts[photo.id] = "Stay in this thread"
        await inbox.select(archive.id)
        await inbox.reply(photo.id)
        #expect(inbox.drafts[photo.id] == "Stay in this thread")
        inbox.drafts[archive.id] = String(repeating: "é", count: 2049)
        #expect(!inbox.canReply(archive.id))
        await inbox.older(archive.id)
        #expect(inbox.history(archive.id).coverage == .partial)
        #expect(inbox.history(archive.id).messages.count == 2)
        await inbox.pause()
    }

    @Test func emptyContinuationStops() {
        var history = History()
        history.commit([], next: "empty", refreshing: false)
        #expect(history.coverage == .partial)
    }
}
