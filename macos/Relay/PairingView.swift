import SwiftUI
import RelayCore

struct PairingView: View {
    @Bindable var trial: PairingTrial
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 14) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 28)).foregroundStyle(Color.accentInk)
                    .frame(width: 52, height: 52)
                    .background(Color.relay.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Google Messages").font(.title.bold())
                    Text("Browser pairing trial").font(.headline).foregroundStyle(.secondary)
                }
            }

            Text("This pairs your phone with Google Messages for web. Relay’s inbox stays in demo mode. Relay can’t see your sign-in, messages or pairing status.")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            switch trial.state {
            case .idle, .checking:
                ProgressView("Checking Google Chrome…").controlSize(.small)
            case .ready:
                instructions
            case .running:
                active
            case .ended:
                step("checkmark.circle", "The test browser exited", "Relay can’t confirm whether you paired. Check Device pairing on your phone and remove just the test entry if it’s still there.")
            case .cleanupFailed:
                step("exclamationmark.triangle", "Temporary files may remain", "Chrome exited, but cleanup failed. Check your phone for the test pairing and remove it before trying again.")
            case .unavailable:
                step("exclamationmark.triangle", "Chrome couldn’t be verified", "This trial needs the official Google Chrome app in Applications. Relay won’t open your default browser.")
            case .failed:
                step("exclamationmark.triangle", "The trial stopped unexpectedly", "Check that Relay and Chrome are installed correctly. If you approved a pairing, check Device pairing on your phone before retrying.")
            }
            Divider()
            HStack {
                Button(trial.state == .running ? "Hide instructions" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                switch trial.state {
                case .ready:
                    Button { Task { await trial.open() } } label: {
                        Label("Open Chrome Guest", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!trial.canOpen)
                case .unavailable, .failed, .ended, .cleanupFailed:
                    Button("Check again") { Task { await trial.check() } }
                default: EmptyView()
                }
            }
        }
        .font(.body)
        .padding(26)
        .frame(width: 520, alignment: .leading)
        .tint(.relay)
        .task { if trial.state == .idle { await trial.check() } }
        .onDisappear { trial.clearConsent() }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 16) {
            step("person.crop.circle", "Use a separate Guest window",
                 "Check for Guest and messages.google.com before signing in. Use the same Google account as on your Galaxy S24 FE. Approve only a matching emoji.")
            step("eye", "Look for one familiar conversation",
                 "Google’s web inbox is live and can send texts. Check the list only. Opening a thread may mark it read.")
            step("rectangle.portrait.and.arrow.right", "Remove the test pairing",
                 "On your phone, open Google Messages → account menu → Device pairing. Unpair only the test entry, then quit the test copy of Chrome.")
            Toggle("Google Messages is my default SMS app and RCS is connected.", isOn: $trial.phoneReady)
            Toggle("I understand this may pause my existing web session.", isOn: $trial.understandsImpact)
        }
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: 16) {
            step("safari", "Check the new Chrome window",
                 "Continue only in Guest at messages.google.com. Sign in with the same account as your phone and select the matching emoji on your phone. Cancel if anything looks unfamiliar.")
            step("eye", "Check one thread in the list",
                 "Keep your messages private. Don’t open a thread or send a text. Note whether the familiar thread appears and whether your previous web session paused.")
            step("iphone", "Finish on your Galaxy",
                 "Open Google Messages → account menu → Device pairing. Remove only the test browser. Quit the test copy of Chrome with ⌘Q so its temporary profile can be removed.")
            Text("Closing Relay leaves Chrome running. Closing Chrome alone may leave the phone paired.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(Color.accentInk).frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
