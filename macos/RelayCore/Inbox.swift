import Foundation
import Observation

@MainActor @Observable
public final class Inbox {
    public enum State: Equatable {
        case connecting, ready, paused, reconnecting, failed(String)
    }

    public private(set) var state = State.paused
    public private(set) var threads: [Conversation] = []
    public private(set) var selected: String?
    public var drafts: [String: String] = [:]
    public private(set) var loading = Set<String>()
    public private(set) var sending = Set<String>()
    private var histories: [String: History] = [:]
    private let executable: URL
    private var bridge: Bridge?
    private(set) var generation = 0
    private var attempts = 0
    private var connectedAt: ContinuousClock.Instant?

    public init(executable: URL) { self.executable = executable }

    public func history(_ id: String) -> History { histories[id] ?? History() }

    public func latest(_ thread: Conversation) -> Message {
        guard let m = histories[thread.id]?.messages.last, m.sentAtMs >= thread.latest.sentAtMs
        else { return thread.latest }
        return m
    }

    public func connect() async {
        guard bridge == nil else { return }
        attempts = 0
        await start()
    }

    private func start() async {
        generation += 1
        let worker = Bridge(generation: generation)
        bridge = worker
        state = .connecting
        do {
            try await worker.launch(executable)
            let frame = try await worker.call(Request(op: "threads.list"))
            guard worker === bridge else { return }
            guard let list = frame.threads, Set(list.map(\.id)).count == list.count,
                  list.allSatisfy({ $0.latest.thread == $0.id }) else { throw BridgeError.malformed }
            threads = list
            if !list.contains(where: { $0.id == selected }) { selected = list.first?.id }
            connectedAt = .now
            state = .ready
            Task { await observe(worker) }
            if let selected { await fetch(selected, refreshing: true) }
        } catch { await lost(worker, error) }
    }

    private func observe(_ worker: Bridge) async {
        do {
            for try await message in worker.events {
                guard worker === bridge else { return }
                guard threads.contains(where: { $0.id == message.thread }) else { throw BridgeError.malformed }
                histories[message.thread, default: History()].merge([message])
            }
        } catch { await lost(worker, error) }
    }

    private func retire() -> Bridge? {
        let old = bridge
        bridge = nil
        loading.removeAll()
        sending.removeAll()
        generation += 1
        return old
    }

    private func lost(_ worker: Bridge, _ error: Error) async {
        guard worker === bridge else { return }
        _ = retire()
        if let connectedAt, connectedAt.duration(to: .now) > .seconds(30) { attempts = 0 }
        connectedAt = nil
        let ticket = generation
        let failure: String?
        switch error as? BridgeError {
        case .incompatible: failure = "Incompatible helper. Rebuild Relay and reopen it."
        case .launch: failure = "Helper missing or blocked. Rebuild the app bundle."
        case .malformed, .rejected: failure = "Invalid helper response. Rebuild the app bundle."
        default: failure = attempts >= 3 ? "Helper stopped repeatedly. Try reconnecting." : nil
        }
        state = failure.map(State.failed) ?? .reconnecting
        await worker.stop()
        guard failure == nil, ticket == generation else { return }
        let delay = (650 << attempts) + Int.random(in: 0...200)
        attempts += 1
        try? await Task.sleep(for: .milliseconds(delay))
        guard ticket == generation else { return }
        await start()
    }

    public func pause() async {
        state = .paused
        await retire()?.stop()
    }

    public func interrupt() async { await bridge?.interrupt() }

    public func select(_ id: String) async {
        guard threads.contains(where: { $0.id == id }) else { return }
        selected = id
        if history(id).coverage == .pending { await fetch(id, refreshing: false) }
    }

    public func older(_ id: String) async {
        guard history(id).coverage == .more else { return }
        await fetch(id, refreshing: false)
    }

    private func fetch(_ id: String, refreshing: Bool) async {
        guard let worker = bridge, state == .ready, loading.insert(id).inserted else { return }
        let cursor = refreshing ? nil : history(id).cursor
        do {
            let frame = try await worker.call(Request(op: "history.page", thread: id, cursor: cursor))
            guard worker === bridge else { return }
            guard let items = frame.items, items.allSatisfy({ $0.thread == id }) else {
                throw BridgeError.malformed
            }
            histories[id, default: History()].commit(items, next: frame.next, refreshing: refreshing)
            loading.remove(id)
        } catch { await lost(worker, error) }
    }

    public func canReply(_ id: String) -> Bool {
        let text = drafts[id, default: ""]
        return selected == id && state == .ready && !sending.contains(id)
            && text.utf8.count <= 4096 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func reply(_ id: String) async {
        guard let worker = bridge, canReply(id), let text = drafts[id] else { return }
        sending.insert(id)
        do {
            let request = Request(op: "reply.simulate", thread: id, text: text)
            let result = try await worker.call(request)
            guard worker === bridge else { return }
            guard let m = result.message, m.thread == id, m.id == "local-" + request.id, m.outgoing
            else { throw BridgeError.malformed }
            histories[id, default: History()].merge([m])
            if drafts[id] == text { drafts[id] = "" }
            sending.remove(id)
        } catch { await lost(worker, error) }
    }
}
