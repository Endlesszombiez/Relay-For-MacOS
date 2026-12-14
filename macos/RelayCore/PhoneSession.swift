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
}

@MainActor @Observable
public final class PhoneSession {
    public enum State: Equatable {
        case idle, starting, inviting, paired, failed(String)
    }

    public private(set) var state = State.idle
    public private(set) var invitation: String?
    public private(set) var testCount = 0
    public private(set) var lastTestAt: Date?
    public var tested: Bool { lastTestAt != nil }
    public private(set) var threads = [Conversation]()
    public private(set) var selected: String?
    public private(set) var previewCount = 0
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

    public func start() {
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
                            if event.kind == "test", let id = event.id {
                                try control.fileHandleForWriting.write(contentsOf: Data((id + "\n").utf8))
                            }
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
        case "no_network":
            fail("Connect your Mac to a private Wi-Fi or Ethernet network and try again.")
        case "invite":
            guard state == .starting, let qr = event.qr, qr.hasPrefix("relay1|"), qr.count < 200 else { return }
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
            var history = histories[thread] ?? History()
            if history.messages.contains(where: { $0.id == id }) { return }
            guard previewCount < 5000 else {
                fail("Reached 5,000 previews. Start a new session to clear them and reconnect.")
                return
            }
            let message = Message(id: id, thread: thread, sender: sender, text: text,
                                  sentAtMs: time, order: previewCount, media: nil, outgoing: false)
            history.merge([message])
            histories[thread] = history
            previewCount += 1
            let latest = history.messages.last ?? message
            threads.removeAll { $0.id == thread }
            threads.append(Conversation(id: thread, title: title, route: "Preview",
                                        members: [], archived: false, latest: latest))
            threads.sort { $0.latest.sentAtMs > $1.latest.sentAtMs }
            if selected == nil { selected = thread }
        default: break
        }
    }
}
