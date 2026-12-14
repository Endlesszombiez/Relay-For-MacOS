import Foundation
import Observation

/// Process lifetime is the only signal from Chrome. It cannot attest pairing or revocation.
@MainActor @Observable
public final class PairingTrial {
    public enum State: Equatable {
        case idle, checking, ready, running, ended, unavailable, failed, cleanupFailed
    }

    public private(set) var state = State.idle
    public var phoneReady = false
    public var understandsImpact = false
    public var canOpen: Bool { state == .ready && phoneReady && understandsImpact }

    enum Action: String, Sendable { case check = "--check", open = "--open" }
    private let run: @Sendable (Action) async -> Int32

    public convenience init(helper: URL) {
        self.init { action in
            await Task.detached {
                let process = Process()
                process.executableURL = helper
                process.arguments = [action.rawValue]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return Int32(-1) }
                process.waitUntilExit()
                return process.terminationReason == .exit ? process.terminationStatus : -1
            }.value
        }
    }

    init(run: @escaping @Sendable (Action) async -> Int32) { self.run = run }

    public func check() async {
        guard state != .checking && state != .running else { return }
        state = .checking
        clearConsent()
        switch await run(.check) {
        case 0: state = .ready
        case 10: state = .unavailable
        default: state = .failed
        }
    }

    public func open() async {
        guard canOpen else { return }
        state = .running
        clearConsent()
        switch await run(.open) {
        case 0: state = .ended
        case 10: state = .unavailable
        case 12: state = .cleanupFailed
        default: state = .failed
        }
    }

    public func clearConsent() {
        phoneReady = false
        understandsImpact = false
    }
}
