import SwiftUI
import RelayCore

struct ArchiveView: View {
    let phone: PhoneSession
    let saving: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(saving ? "Save encrypted copy" : "Open saved session").font(.title2.bold())
            Text(saving ? "Choose a private location and a unique password of at least 12 characters. Lost passwords can’t be recovered." : "Saved sessions open for reading and searching only.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Password", text: $password)
            if saving { SecureField("Confirm password", text: $confirmation) }
            if failed { Text("Check the password, file and permissions.").foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(saving ? "Save As…" : "Choose File…") {
                    do {
                        if saving {
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = "Relay session.relay"
                            guard panel.runModal() == .OK, let url = panel.url else { return }
                            try phone.saveArchive(url, password: password)
                        } else {
                            let panel = NSOpenPanel()
                            guard panel.runModal() == .OK, let url = panel.url else { return }
                            try phone.openArchive(url, password: password)
                        }
                        dismiss()
                    } catch { failed = true }
                }.disabled(password.count < 12 || (saving && password != confirmation))
            }
        }.frame(width: 360).padding(22)
    }
}
