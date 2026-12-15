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
    private var pending: Outgoing?
    public var sending: Bool { pending != nil }
    private var histories = [String: History]()
    private var receiver: Process?
    private var input: Pipe?
    private let executable: URL

    public init(executable: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/relay-phone")) {
        self.executable = executable
    }

    public func select(_ id: String) {
        if histories[id] != nil { selected = id }
    }

    public func messages(_ id: String) -> [Message] { histories[id]?.messages ?? [] }

    public func saveArchive(_ url: URL, password: String) throws {
        try PhoneArchive(threads: threads, messages: histories.mapValues(\.messages)).save(url, password: password)
    }

    public func openArchive(_ url: URL, password: String) throws {
        guard receiver == nil && threads.isEmpty else { throw BridgeError.malformed }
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

    public func start(server: ServerSettings? = nil) {
        guard receiver == nil else { return }
        clear()
        state = .starting
        let child = Process()
        let output = Pipe()
        let control = Pipe()
        receiver = child
        input = control
        _ = fcntl(control.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        child.executableURL = executable
        remote = server != nil
        if let server {
            guard server.valid, var config = try? JSONEncoder().encode(server) else {
                fail("Check the server address and 64-digit hexadecimal key.")
                return
            }
            child.arguments = ["--server"]
            config.append(10)
            do { try control.fileHandleForWriting.write(contentsOf: config) }
            catch { fail("Couldn’t configure the helper."); return }
        }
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
        case .paired: message = "Your session ended. Pair again for new previews."
        default: message = "Couldn’t start the receiver. Check your network and rebuild Relay."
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
    }

    private func clear() {
        status = ""
        histories.removeAll()
        threads.removeAll()
        selected = nil
        previewCount = 0
    }

    public func disconnect() {
        retire()
        clear()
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
        case "invite":
            guard state == .starting, let qr = event.qr, qr.hasPrefix(remote ? "relay2|" : "relay1|"), qr.count < 512 else { return }
            invitation = qr
            state = .inviting
        case "paired":
            guard state == .inviting else { return }
            invitation = nil
            state = .paired
        case "test" where state == .paired:
            testCount += 1
            lastTestAt = Date()
        case "preview" where state == .paired:
            guard let id = event.id, let thread = event.thread, let title = event.title,
                  let sender = event.sender, let text = event.text, let time = event.timestamp,
                  !text.isEmpty, !thread.isEmpty, !id.isEmpty, !title.isEmpty else { return }
            replies[thread] = event.token
            append(id: id, thread: thread, title: title, sender: sender, text: text, time: time, outgoing: false)
        default: break
        }
    }

    private func append(id: String, thread: String, title: String, sender: String, text: String,
                        time: Int64, outgoing: Bool) {
        var history = histories[thread] ?? History()
        if history.messages.contains(where: { $0.id == id }) { return }
        guard previewCount < 5000 else {
            fail("Reached 5,000 messages. Save the session before reconnecting.")
            return
        }
        let message = Message(id: id, thread: thread, sender: sender, text: text,
                              sentAtMs: time, order: previewCount, media: nil, outgoing: outgoing)
        history.merge([message])
        histories[thread] = history
        previewCount += 1
        threads.removeAll { $0.id == thread }
        threads.append(Conversation(id: thread, title: title, route: thread.hasPrefix("to:") ? "Number" : "Preview",
                                    members: [], archived: false, latest: history.messages.last ?? message))
        threads.sort { $0.latest.sentAtMs > $1.latest.sentAtMs }
        if selected == nil || outgoing { selected = thread }
    }

    @discardableResult
    public func send(_ route: Route, target: String, text: String, replyTo: String? = nil) -> Bool {
        guard state == .paired, let channel, pending == nil, let input, previewCount < 5000,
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
            let label: String
            switch job.route {
            case .sms: label = "SMS submitted"
            case .reply: label = "Reply submitted"
            case .draft: label = "Draft only"
            }
            status = job.route == .draft ? "Open Relay Companion within 5 minutes to review and send." :
                label + " to Android. Delivery unconfirmed."
            append(id: job.id, thread: job.thread, title: job.title, sender: label, text: job.text,
                   time: Int64(Date.now.timeIntervalSince1970 * 1000), outgoing: true)
        case "offline": status = "Messaging disconnected. Reconnect before trying again."
        case "busy": status = "Review or discard the previous draft on your Galaxy first."
        case "expired": status = "Request or reply action expired. Check Google Messages."
        case "rejected": status = "Phone declined. Check permissions, SIM and message length."
        default: status = "Outcome unknown. Check your phone before trying again."
        }
    }
}
