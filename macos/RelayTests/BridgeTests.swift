import Foundation
import Testing
@testable import RelayCore

struct BridgeTests {
    // These scripts only stand in for broken children. The success path uses the bundled Go executable.
    private func stub(_ body: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ("#!/bin/sh\nread -r request\n" + body + "\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file
    }

    @Test func badFramesFailClosed() async throws {
        for (body, failure) in [
            ("echo 'not a response'", BridgeError.malformed),
            ("echo '{\"v\":2}'", .incompatible),
            ("printf '%070000d' 0", .malformed),
            ("printf '%0150000d' 0 >&2; echo '{}'", .malformed),
            ("printf '{'", .malformed),
            ("read -r unused", .timeout)
        ] {
            let url = try stub(body)
            defer { try? FileManager.default.removeItem(at: url) }
            let bridge = Bridge(generation: 1)
            await #expect(throws: failure) { try await bridge.launch(url) }
            await bridge.stop()
        }
    }

    @Test func cancelPendingHandshake() async throws {
        let url = try stub("read -r unused")
        defer { try? FileManager.default.removeItem(at: url) }
        let bridge = Bridge(generation: 1)
        let task = Task { try await bridge.launch(url) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            try await task.value
            Issue.record("Cancelled handshake succeeded")
        } catch {
            #expect(error is CancellationError || error as? BridgeError == .closed)
        }
        await bridge.stop()
    }
}
