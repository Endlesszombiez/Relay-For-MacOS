import Foundation
import Testing
@testable import RelayCore

@MainActor
struct PairingTrialTests {
    @Test func checkingNeverOpensBrowserAndClosingClearsConsent() async {
        let trial = PairingTrial { action in
            #expect(action == .check)
            return 0
        }
        await trial.open()
        #expect(trial.state == .idle)
        await trial.check()
        #expect(trial.state == .ready)
        trial.phoneReady = true
        await trial.open()
        #expect(trial.state == .ready)
        trial.understandsImpact = true
        #expect(trial.canOpen)
        trial.clearConsent()
        #expect(!trial.canOpen && !trial.phoneReady && !trial.understandsImpact)
        await trial.open()
    }

    @Test func unavailableNeverFallsBack() async {
        let trial = PairingTrial { action in
            #expect(action == .check)
            return 10
        }
        await trial.check()
        trial.phoneReady = true
        trial.understandsImpact = true
        await trial.open()
        #expect(trial.state == .unavailable)
    }

    @Test func browserExitCannotClaimPairingAndRequiresNewConsent() async {
        for (code, expected): (Int32, PairingTrial.State) in [
            (0, .ended), (10, .unavailable), (11, .failed), (12, .cleanupFailed), (-1, .failed)
        ] {
            let trial = PairingTrial { action in action == .check ? 0 : code }
            await trial.check()
            trial.phoneReady = true
            trial.understandsImpact = true
            await trial.open()
            #expect(trial.state == expected)
            #expect(!trial.canOpen)
            await trial.check()
            #expect(trial.state == .ready && !trial.canOpen)
        }
    }

    @Test func noConcurrentLaunch() async {
        let (started, signalStart) = AsyncStream<Void>.makeStream()
        let (finish, signalFinish) = AsyncStream<Void>.makeStream()
        let trial = PairingTrial { action in
            if action == .open {
                signalStart.finish()
                for await _ in finish {}
            }
            return 0
        }
        await trial.check()
        trial.phoneReady = true
        trial.understandsImpact = true
        let first = Task { await trial.open() }
        for await _ in started {}
        #expect(trial.state == .running)
        await trial.check()
        await trial.open()
        #expect(trial.state == .running && !trial.canOpen)
        signalFinish.finish()
        await first.value
        #expect(trial.state == .ended)
    }

    @Test func missingLauncherFailsClosed() async {
        let trial = PairingTrial(helper: URL(fileURLWithPath: "/nonexistent/relay-guest"))
        await trial.check()
        #expect(trial.state == .failed)
    }
}
