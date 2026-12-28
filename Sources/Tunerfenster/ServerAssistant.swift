import SwiftUI

struct ServerAssistant: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: Connection
    let apply: (Connection) -> Void
    @State private var step = 0
    @State private var browsing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("setupAssistant")).font(.title2.bold())
            ProgressView(value: Double(step + 1), total: 3)
            Text(L10n.text(["setupAddress", "setupAccount", "setupVerify"][step])).font(.headline)
            switch step {
            case 0:
                TextField(L10n.text("serverAddress"), text: $draft.address)
                if !draft.isRemote {
                    Button(L10n.text("findTVHeadend")) { browsing = true }.sheet(isPresented: $browsing) {
                        ServerDiscoverySheet { address in draft.address = address; browsing = false }
                    }
                }
            case 1:
                Form {
                    Picker(L10n.text("authentication"), selection: $draft.auth) {
                        Text("Digest").tag("digest")
                        Text("Basic").tag("basic")
                        if !draft.isRemote { Text(L10n.text("noAuthentication")).tag("none") }
                    }
                    if draft.auth != "none" {
                        TextField(L10n.text("username"), text: $draft.username)
                        SecureField(L10n.text("password"), text: $draft.password)
                    }
                }
            default:
                Text(draft.address).lineLimit(1)
                ServerConnectionTools(draft: $draft)
                Text(L10n.text("checkNote")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Button(L10n.text("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if step > 0 { Button(L10n.text("setupBack")) { step -= 1 } }
                Button(L10n.text(step == 2 ? "setupApply" : "setupNext")) {
                    if step == 2 { apply(draft); dismiss() } else { step += 1 }
                }.buttonStyle(WorkspaceButtonStyle(prominent: true)).keyboardShortcut(.defaultAction).disabled(step == 0 ? draft.baseURL == nil : !draft.isValid)
            }.buttonStyle(WorkspaceButtonStyle())
        }.textFieldStyle(.roundedBorder).padding(22).frame(width: 490, height: 425)
            .background(Color(nsColor: WorkspacePalette.panel))
    }
}
