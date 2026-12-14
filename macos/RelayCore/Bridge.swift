import Foundation

enum BridgeError: Error, Equatable {
    case closed, timeout, malformed, incompatible, rejected, launch
}

struct Request: Encodable, Sendable {
    let v = 1
    let id = UUID().uuidString
    let op: String
    var generation: Int?
    var thread: String?
    var cursor: String?
    var text: String?
}

struct Frame: Decodable, Sendable {
    let v: Int
    let id, error, event: String?
    let ok: Bool?
    let capabilities: [String]?
    let threads: [Conversation]?
    let items: [Message]?
    let next: String?
    let message: Message?
    let generation, seq: Int?
}

// One instance per process. Both blocking readers and all writes run off the main actor.
actor Bridge {
    static let maxFrame = 65_536
    private let child = Process()
    private let input = Pipe()
    private let writes = DispatchQueue(label: "Relay.helper.stdin")
    private var pending: [String: CheckedContinuation<Frame, Error>] = [:]
    private var stopped = false
    private var sequence = 0
    let generation: Int
    nonisolated let events: AsyncThrowingStream<Message, Error>
    private let emitter: AsyncThrowingStream<Message, Error>.Continuation

    init(generation: Int) {
        self.generation = generation
        (events, emitter) = AsyncThrowingStream.makeStream()
    }

    func launch(_ executable: URL) async throws {
        guard !stopped else { throw BridgeError.closed }
        let output = Pipe(), diagnostics = Pipe()
        child.executableURL = executable
        child.standardInput = input
        child.standardOutput = output
        child.standardError = diagnostics
        child.environment = [:]
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try child.run() } catch { throw BridgeError.launch }
        DispatchQueue.global().async {
            while !diagnostics.fileHandleForReading.availableData.isEmpty {} // Never forward raw logs.
        }
        let (chunks, sink) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(64))
        DispatchQueue.global().async {
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                if case .dropped = sink.yield(chunk) {
                    Task { await self.stop(.malformed) }
                    break
                }
            }
            sink.finish()
        }
        Task { await read(chunks) }
        let hello = try await call(Request(op: "handshake", generation: generation))
        let required: Set<String> = ["synthetic", "threads.list", "history.page", "reply.simulate"]
        guard required.isSubset(of: hello.capabilities ?? []) else {
            stop(.incompatible)
            throw BridgeError.incompatible
        }
    }

    private func read(_ chunks: AsyncStream<Data>) async {
        var line = Data()
        for await chunk in chunks {
            guard !stopped else { return }
            for byte in chunk {
                if byte == 10 {
                    do { try receive(JSONDecoder().decode(Frame.self, from: line)) }
                    catch { stop(error as? BridgeError ?? .malformed); return }
                    line.removeAll(keepingCapacity: true)
                } else {
                    guard line.count < Self.maxFrame else { stop(.malformed); return }
                    line.append(byte)
                }
            }
        }
        stop(line.isEmpty ? .closed : .malformed)
    }

    private func receive(_ frame: Frame) throws {
        guard frame.v == 1, frame.error != "incompatible_version" else { throw BridgeError.incompatible }
        if let event = frame.event {
            guard frame.id == nil, frame.ok == nil, frame.error == nil, event == "message", let message = frame.message,
                  let generation = frame.generation, let seq = frame.seq else { throw BridgeError.malformed }
            guard generation == self.generation, seq > sequence else { return }
            guard seq == sequence + 1 else { throw BridgeError.malformed }
            sequence = seq
            emitter.yield(message)
        } else {
            guard let id = frame.id, let ok = frame.ok, ok == (frame.error == nil),
                  let waiter = pending.removeValue(forKey: id) else { throw BridgeError.malformed }
            if ok { waiter.resume(returning: frame) }
            else { waiter.resume(throwing: BridgeError.rejected) }
        }
    }

    func call(_ request: Request, timeout: Duration = .seconds(4)) async throws -> Frame {
        try Task.checkCancellation()
        guard !stopped, child.isRunning else { throw BridgeError.closed }
        var data = try JSONEncoder().encode(request)
        guard data.count <= Self.maxFrame else { throw BridgeError.rejected }
        data.append(10)
        let bytes = data
        let deadline = Task {
            try await Task.sleep(for: timeout)
            expire(request.id, .timeout)
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[request.id] = continuation
                writes.async { [input] in
                    do { try input.fileHandleForWriting.write(contentsOf: bytes) }
                    catch { Task { await self.stop(.closed) } }
                }
            }
        } onCancel: {
            Task { await self.expire(request.id, .closed) }
        }
    }

    private func expire(_ id: String, _ error: BridgeError) {
        if pending[id] != nil { stop(error) }
    }

    func interrupt() {
        if child.isRunning { child.terminate() }
    }

    func stop(_ reason: BridgeError = .closed) {
        guard !stopped else { return }
        stopped = true
        interrupt()
        writes.async { [input] in try? input.fileHandleForWriting.close() }
        for waiter in pending.values { waiter.resume(throwing: reason) }
        pending.removeAll()
        emitter.finish(throwing: reason)
    }
}
