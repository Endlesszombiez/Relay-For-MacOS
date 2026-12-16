import Foundation
import Observation

struct PhoneEvent: Codable, Sendable {
    let kind: String
    var qr: String?
    var id: String?
    var thread: String?
    var title: String?
    var sender: String?
    var text: String?
    var timestamp: Int64?
    var sms: Bool?
    var token: String?
    var pairing: String?
    var photo: Data?
    var contact: String?
    var alias: String?
}

@MainActor @Observable
public final class PhoneSession {
    public enum State: Equatable {
        case idle, starting, inviting, paired, archive, failed(String)
    }

    public private(set) var state = State.idle
    public private(set) var invitation: String?
    public private(set) var testCount = 0
    public private(set) var lastTestAt: Date?
    public var tested: Bool { lastTestAt != nil }
    public private(set) var threads = [Conversation]()
    public private(set) var selected: String?
    public private(set) var previewCount = 0
    private var channel: String?
    public var online: Bool { channel != nil }
    public private(set) var sms = false
    public private(set) var replies = [String: String]()
    public private(set) var status = ""
    public private(set) var remote = false
    public private(set) var remembered = false
    public private(set) var unread = [String: Int]()
    public var unreadCount: Int { unread.values.reduce(0,+) }
    public private(set) var photos = [String: Data]()
    public var drafts = [String: String]()
    public private(set) var replyErrors = [String: String]()
    public var pendingThread: String? { pending?.thread }
    public var viewingInbox = false {
        didSet { if viewingInbox, let selected { markRead(selected) } }
    }
    @ObservationIgnored public var incoming: ((Message, String) -> Void)?
    @ObservationIgnored public var clearAlerts: ((String?) -> Void)?
    @ObservationIgnored public var replyFailed: ((String, String) -> Void)?
    @ObservationIgnored private var retry: Task<Void, Never>?
    private var delay = 1
    private var remember = false
    private var saved: Data?
    private var store: any PairingStore = KeychainPairing()
    private var rules = ConversationRules()
    private var ruleStore: (any PairingStore)?
    private var senders = [String: RelaySender]()
    public var ruleError: String?
    public var blocked: [RelaySender] { rules.blocked }
    private var pending: Outgoing?
    public var sending: Bool { pending != nil }
    private var histories = [String: History]()
    private var receiver: Process?
    private var input: Pipe?
    private let executable: URL

    public init(executable: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/relay-phone")) {
        self.executable = executable
    }

    convenience init(executable: URL, store: any PairingStore) {
        self.init(executable: executable)
        self.store = store
    }

    public func loadRules() {
        loadRules(from: KeychainPairing(purpose: "rules"))
    }

    func loadRules(from storage: any PairingStore) {
        ruleStore = storage
        do {
            if let data = try storage.load() {
                rules = try JSONDecoder().decode(ConversationRules.self, from: data)
            }
            ruleError = nil
            filtersLocked = false
        } catch {
            filtersLocked = true
            ruleError = "Couldn’t load blocked contacts. New previews are paused until you unlock Keychain and retry."
        }
    }

    public private(set) var filtersLocked = false

    private func updateRules(_ change: (inout ConversationRules) -> Void) -> Bool {
        guard !filtersLocked else { return false }
        var updated = rules
        change(&updated)
        do {
            try ruleStore?.save(JSONEncoder().encode(updated))
            rules = updated
            ruleError = nil
            return true
        } catch {
            ruleError = "Couldn’t save this change in Keychain. Unlock it and try again."
            return false
        }
    }

    public func isMuted(_ thread: String) -> Bool { rules.muted.contains(ConversationRules.key(thread)) }

    public func toggleMute(_ thread: String) {
        guard state != .archive, histories[thread] != nil else { return }
        let key = ConversationRules.key(thread)
        if updateRules({ if $0.muted.remove(key) == nil { $0.muted.insert(key) } }), isMuted(thread) {
            markRead(thread)
        }
    }

    public func contacts(_ thread: String) -> [RelaySender] {
        var seen = Set<String>()
        return messages(thread).reversed().compactMap { senders[$0.id] }.filter { seen.insert($0.id).inserted }
    }

    public func deleteConversation(_ thread: String) {
        guard state != .archive, pendingThread != thread, let history = histories[thread] else { return }
        let cutoff = max(Int64(Date.now.timeIntervalSince1970 * 1000), history.messages.last?.sentAtMs ?? 0)
        guard updateRules({ $0.deletedThrough[ConversationRules.key(thread)] = cutoff }) else { return }
        removeThread(thread)
    }

    private func removeThread(_ id: String) {
        guard let history = histories.removeValue(forKey: id) else { return }
        for message in history.messages { senders[message.id] = nil }
        previewCount -= history.messages.count
        threads.removeAll { $0.id == id }
        markRead(id)
        drafts[id] = nil
        replies[id] = nil
        replyErrors[id] = nil
        photos[id] = nil
        if selected == id {
            selected = threads.first?.id
            if viewingInbox, let selected { markRead(selected) }
        }
    }

    public func block(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 512 else { return }
        block(RelaySender(name: name))
    }

    public func block(_ sender: RelaySender) {
        guard state != .archive, !sending, !blocked.contains(where: { $0.id == sender.id }),
              updateRules({ $0.blocked.append(sender) }) else { return }
        for thread in threads {
            let id = thread.id
            let keep = messages(id).filter { message in
                guard let author = senders[message.id],
                      sender.matches(contact: author.contact, alias: author.alias) else { return true }
                senders[message.id] = nil
                return false
            }
            guard keep.count != messages(id).count else { continue }
            if !keep.contains(where: { !$0.outgoing }) {
                removeThread(id)
                continue
            }
            // Keep other participants' messages. Discard the shared reply action
            // because it might have represented the removed sender's alert.
            previewCount -= messages(id).count - keep.count
            markRead(id)
            replies[id] = nil
            photos[id] = nil
            var history = History()
            history.merge(keep)
            histories[id] = history
            if let latest = history.messages.last, let index = threads.firstIndex(where: { $0.id == id }) {
                threads[index] = Conversation(id: id, title: thread.title, route: thread.route,
                    members: thread.members, archived: false, latest: latest)
            }
        }
        threads.sort { $0.latest.sentAtMs > $1.latest.sentAtMs }
    }

    public func unblock(_ sender: RelaySender) {
        _ = updateRules { $0.blocked.removeAll { $0.id == sender.id } }
    }

    func allows(_ event: PhoneEvent) -> Bool {
        guard state == .paired, !filtersLocked, let thread = event.thread, let time = event.timestamp,
              let alias = event.alias ?? event.sender.map({ RelaySender(name: $0).alias }) else { return false }
        return rules.allows(thread: thread, time: time, contact: event.contact, alias: alias)
    }

    public func markRead(_ id: String) {
        unread[id] = nil
        clearAlerts?(id)
    }

    public func select(_ id: String) {
        if histories[id] != nil {
            selected = id
            if viewingInbox { markRead(id) }
        }
    }

    public func messages(_ id: String) -> [Message] { histories[id]?.messages ?? [] }

    public func saveArchive(_ url: URL, password: String) throws {
        try PhoneArchive(threads: threads, messages: histories.mapValues(\.messages)).save(url, password: password)
    }

    public func openArchive(_ url: URL, password: String) throws {
        guard receiver == nil && !remembered && threads.isEmpty else { throw BridgeError.malformed }
        let saved = try PhoneArchive.open(url, password: password)
        clear()
        threads = saved.threads
        for thread in threads {
            var history = History()
            history.merge(saved.messages[thread.id] ?? [])
            histories[thread.id] = history
            previewCount += history.messages.count
        }
        selected = threads.first?.id
        state = .archive
    }

    public func restore() {
        guard receiver == nil, threads.isEmpty else { return }
        do {
            guard let record = try store.load() else { state = .idle; remembered = false; return }
            guard record.count > 1, record.count <= 4097, let mode = record.first, mode <= 1,
                  Data(base64Encoded: record.dropFirst()) != nil else { throw BridgeError.malformed }
            remote = mode == 1
            saved = Data(record.dropFirst())
            remembered = true
            reconnect()
        } catch {
            remembered = true
            state = .failed("Couldn’t open the saved pairing. Unlock Keychain and retry, or forget this Galaxy.")
        }
    }

    public func reconnect() {
        guard receiver == nil, remembered else { return }
        retry?.cancel()
        if let saved { launch(resume: saved) } else { restore() }
    }

    public func start(server: ServerSettings? = nil, remember: Bool = false) {
        guard receiver == nil, !remembered else { return }
        clear()
        self.remember = remember
        remote = server != nil
        launch(server: server)
    }

    private func launch(server: ServerSettings? = nil, resume: Data? = nil) {
        state = .starting
        let child = Process()
        let output = Pipe()
        let control = Pipe()
        receiver = child
        input = control
        _ = fcntl(control.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        child.executableURL = executable
        if var data = resume {
            child.arguments = ["--resume"]
            data.append(10)
            do { try control.fileHandleForWriting.write(contentsOf: data) }
            catch { fail("Couldn’t restore the receiver."); return }
        } else if let server {
            guard server.valid, var config = try? JSONEncoder().encode(server) else {
                fail("Check the server address and 64-digit hexadecimal key.")
                return
            }
            child.arguments = [remember ? "--remember-server" : "--server"]
            config.append(10)
            do { try control.fileHandleForWriting.write(contentsOf: config) }
            catch { fail("Couldn’t configure the helper."); return }
        } else if remember { child.arguments = ["--remember"] }
        child.standardInput = control
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        child.environment = [:]
        Task.detached { [weak self] in
            do {
                try child.run()
                var line = Data()
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    for byte in data {
                        if byte == 10 {
                            let event = try JSONDecoder().decode(PhoneEvent.self, from: line)
                            guard await self?.receive(event, from: child) == true else { return }
                            line.removeAll(keepingCapacity: true)
                        } else {
                            guard line.count < 65536 else { throw BridgeError.malformed }
                            line.append(byte)
                        }
                    }
                }
            } catch { /* Only a local, redacted status reaches the UI. */ }
            await self?.ended(child)
        }
    }

    private func receive(_ event: PhoneEvent, from child: Process) -> Bool {
        guard receiver === child else { return false }
        if event.kind == "filter" {
            guard let id = event.id, UInt64(id) != nil else { return false }
            let verdict = allows(event) ? "allow" : "deny"
            do { try input?.fileHandleForWriting.write(contentsOf: Data("filter:\(id):\(verdict)\n".utf8)) }
            catch { fail("Couldn’t check the contact filter."); return false }
            return true
        }
        if event.kind == "test" && (state != .paired || event.id.flatMap(UInt64.init) == nil) {
            fail("Invalid connection test. Rebuild Relay and pair again.")
            return false
        }
        if event.kind == "test", let id = event.id {
            do { try input?.fileHandleForWriting.write(contentsOf: Data((id + "\n").utf8)) }
            catch { fail("Test acknowledgement failed."); return false }
        }
        apply(event)
        return receiver === child
    }

    private func ended(_ child: Process) {
        guard receiver === child else { return }
        let message: String
        switch state {
        case .inviting: message = "The pairing code expired. Generate a new one."
        case .paired: message = remembered ? "Connection interrupted. Reconnecting…" : "Your session ended. Pair again for new previews."
        default: message = remembered ? (remote ? "Reconnecting to your server…" : "Waiting for your original Wi-Fi address. If it changed, pair again.") : "Couldn’t start the receiver. Check your network and rebuild Relay."
        }
        fail(message)
    }

    private func retire() {
        offline()
        replies.removeAll()
        let old = receiver
        receiver = nil
        try? input?.fileHandleForWriting.close()
        input = nil
        if old?.isRunning == true { old?.terminate() }
        invitation = nil
        testCount = 0
        lastTestAt = nil
    }

    private func fail(_ reason: String) {
        retire()
        state = .failed(reason)
        guard saved != nil else { return }
        let wait = delay
        delay = min(30, delay * 2)
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            self?.reconnect()
        }
    }

    private func clear() {
        status = ""
        clearAlerts?(nil)
        unread.removeAll()
        drafts.removeAll()
        photos.removeAll()
        replyErrors.removeAll()
        senders.removeAll()
        histories.removeAll()
        threads.removeAll()
        selected = nil
        previewCount = 0
    }

    public func disconnect() {
        retry?.cancel()
        saved = nil
        retire()
        clear()
        if remembered {
            do { try store.remove() }
            catch {
                state = .failed("Couldn’t delete the pairing from Keychain. Unlock it and choose Forget again.")
                return
            }
        }
        remember = false
        remembered = false
        state = .idle
    }

    func apply(_ event: PhoneEvent) {
        switch event.kind {
        case "server_dns":
            fail("Couldn’t resolve the server name. Check the hostname and DNS settings.")
        case "server_unreachable", "server_error":
            fail("Couldn’t connect to the server. Check the TCP port, Docker binding and firewall.")
        case "server_certificate":
            fail("Couldn’t verify the WebSocket server certificate. Check the hostname and certificate chain.")
        case "server_upgrade":
            fail("WebSocket upgrade failed. Check that /relay routes to Relay’s HTTP listener and supports HTTP 101.")
        case "server_greeting":
            fail("Connected, but the Relay greeting never arrived. Check the WebSocket route or raw TCP port.")
        case "server_auth":
            fail("The server didn’t confirm authentication. Check RELAY_KEY and look for auth_failed in the container logs.")
        case "online" where state == .paired:
            channel = event.id
            sms = event.sms == true
        case "offline": offline()
        case "result" where state == .paired:
            if let job = pending, job.id == event.id { finish(job, event.text ?? "unknown") }
        case "no_network":
            fail("Connect your Mac to a private Wi-Fi or Ethernet network and try again.")
        case "resumed" where state == .starting && saved != nil:
            delay = 1
            state = .paired
        case "invite":
            let prefix = remember ? (remote ? "relay4|" : "relay3|") : (remote ? "relay2|" : "relay1|")
            guard state == .starting, let qr = event.qr, qr.hasPrefix(prefix), qr.count < 512 else { return }
            invitation = qr
            state = .inviting
        case "paired":
            guard state == .inviting else { return }
            if remember {
                guard let data = event.pairing?.data(using: .utf8), data.count <= 4096,
                      Data(base64Encoded: data) != nil else { fail("Invalid pairing. Disconnect on your Galaxy and retry."); return }
                do { try store.save(Data([remote ? 1 : 0]) + data) }
                catch { fail("Keychain couldn’t save the pairing. Disconnect on your Galaxy and retry."); return }
                remembered = true
                saved = data
            }
            delay = 1
            invitation = nil
            state = .paired
        case "test" where state == .paired:
            testCount += 1
            lastTestAt = Date()
        case "preview" where state == .paired:
            guard allows(event), let id = event.id, let thread = event.thread, let title = event.title,
                  let sender = event.sender, let text = event.text, let time = event.timestamp,
                  !text.isEmpty, !thread.isEmpty, !id.isEmpty, !title.isEmpty else { return }
            senders[id] = RelaySender(name: sender, contact: event.contact, alias: event.alias)
            append(id: id, thread: thread, title: title, sender: sender, text: text, time: time, outgoing: false,
                   token: event.token, photo: event.photo)
        default: break
        }
    }

    private func append(id: String, thread: String, title: String, sender: String, text: String,
                        time: Int64, outgoing: Bool, token: String? = nil, photo: Data? = nil) {
        let duplicate = messages(thread).contains { $0.id == id }
        if !duplicate && previewCount >= 5000 { evictOldest() }
        if !outgoing {
            replies[thread] = token
            if let photo, photo.count <= 12288 { photos[thread] = photo }
        }
        guard !duplicate else { return }
        var history = histories[thread] ?? History()
        let message = Message(id: id, thread: thread, sender: sender, text: text,
                              sentAtMs: time, order: previewCount, media: nil, outgoing: outgoing)
        history.merge([message])
        histories[thread] = history
        previewCount += 1
        threads.removeAll { $0.id == thread }
        threads.append(Conversation(id: thread, title: title, route: thread.hasPrefix("to:") ? "Number" : "Preview",
                                    members: [], archived: false, latest: history.messages.last ?? message))
        threads.sort { $0.latest.sentAtMs > $1.latest.sentAtMs }
        if selected == nil || (outgoing && thread.hasPrefix("to:")) { selected = thread }
        if !outgoing && !isMuted(thread) && !(viewingInbox && selected == thread) {
            unread[thread, default: 0] += 1
            incoming?(message, title)
        }
    }

    private func evictOldest() {
        guard let oldest = histories.values.compactMap({ $0.messages.first }).min(by: { $0.sentAtMs < $1.sentAtMs }) else { return }
        senders[oldest.id] = nil
        let id = oldest.thread
        var history = History()
        history.merge(Array(messages(id).dropFirst()))
        if history.messages.isEmpty {
            histories[id] = nil
            threads.removeAll { $0.id == id }
            markRead(id)
            photos[id] = nil
            replies[id] = nil
            replyErrors[id] = nil
            drafts[id] = nil
            if selected == id { selected = nil }
        } else {
            histories[id] = history
            if let count = unread[id] { unread[id] = min(count, history.messages.count) }
        }
        previewCount -= 1
    }

    public func canReply(_ thread: String, text: String) -> Bool {
        state == .paired && online && !sending && replies[thread] != nil &&
        text.utf8.count <= 4096 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // Banner actions always refer to the exact capability visible when posted.
    @discardableResult public func reply(_ thread: String, token: String, text: String) -> Bool {
        guard canReply(thread, text: text), replies[thread] == token else { return false }
        replyErrors[thread] = nil
        return send(.reply, target: token, text: text, replyTo: thread)
    }

    @discardableResult
    public func send(_ route: Route, target: String, text: String, replyTo: String? = nil) -> Bool {
        guard state == .paired, let channel, pending == nil, let input,
              text.utf8.count <= 4096, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        let thread, title: String
        if route == .reply {
            guard let replyTo, replies[replyTo] == target,
                  let conversation = threads.first(where: { $0.id == replyTo }) else { return false }
            thread = replyTo
            title = conversation.title
        } else {
            guard phoneNumber(target) == target, route != .sms || sms else { return false }
            thread = "to:" + target
            title = target
        }
        let job = Outgoing(channel: channel, route: route, target: target, text: text, thread: thread, title: title)
        pending = job
        status = "Waiting for your Galaxy…"
        do {
            var data = try JSONEncoder().encode(job)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
        } catch { finish(job, "unknown"); return false }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(22))
            if self?.pending?.id == job.id { self?.finish(job, "unknown") }
        }
        return true
    }

    private func offline() {
        channel = nil
        sms = false
        if let pending { finish(pending, "unknown") }
    }

    private func finish(_ job: Outgoing, _ response: String) {
        pending = nil
        if job.route == .reply && replies[job.thread] == job.target { replies[job.thread] = nil }
        switch response {
        case "accepted":
            if job.route == .reply {
                if drafts[job.thread] == job.text { drafts[job.thread] = nil }
                if replies[job.thread] == nil { markRead(job.thread) }
            }
            let label: String
            switch job.route {
            case .sms: label = "SMS submitted"
            case .reply: label = "Reply"
            case .draft: label = "Draft only"
            }
            switch job.route {
            case .draft: status = "Open Relay Companion within 5 minutes to review and send."
            case .sms: status = "SMS submitted to Android. Delivery unconfirmed."
            case .reply: status = ""
            }
            append(id: job.id, thread: job.thread, title: job.title, sender: label, text: job.text,
                   time: Int64(Date.now.timeIntervalSince1970 * 1000), outgoing: true)
        case "offline": status = "Messaging disconnected. Reconnect before trying again."
        case "busy": status = "Review or discard the previous draft on your Galaxy first."
        case "expired": status = "Request or reply action expired. Check Google Messages."
        case "rejected": status = "Phone declined. Check permissions, SIM and message length."
        default: status = "Outcome unknown. Check your phone before trying again."
        }
        if job.route == .reply && response != "accepted" {
            if drafts[job.thread, default: ""].isEmpty { drafts[job.thread] = job.text }
            replyErrors[job.thread] = status
            replyFailed?(job.thread, status)
        }
    }
}
