import SwiftUI

struct ServerConnectionTools: View {
    @Binding var draft: Connection
    @State private var browsing = false
    @State private var request: UUID?
    @State private var success = false
    @State private var error: AppError?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if !draft.isRemote {
                    Button(L10n.text("findTVHeadend")) { browsing = true }
                        .sheet(isPresented: $browsing) {
                            ServerDiscoverySheet { address in
                                draft.address = address
                                browsing = false
                            }
                        }
                }
                Button(L10n.text("testServerConnection")) { request = UUID() }
                    .disabled(!draft.isValid || request != nil)
                if request != nil { ProgressView().controlSize(.small) }
            }
            if success { Label(L10n.text("serverTestSuccess"), systemImage: "checkmark.circle") }
            if let error { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
        }
        .onChange(of: draft) { _, _ in request = nil; success = false; error = nil }
        .task(id: request) {
            guard let id = request else { return }
            success = false; error = nil
            let connection = draft
            let api = API(connection: connection)
            defer { api.close() }
            do {
                try await api.testChannelAccess()
                guard !Task.isCancelled, request == id, connection == draft else { return }
                success = true
            } catch {
                guard !Task.isCancelled, request == id, connection == draft else { return }
                self.error = AppError.wrapping(error)
            }
            request = nil
        }
    }
}

extension API {
    func testChannelAccess() async throws {
        do {
            let _: GridResponse<Channel> = try await read("channel/grid", query: [.init(name: "limit", value: "1")], timeout: 5)
        } catch let error as URLError where [.userAuthenticationRequired, .userCancelledAuthentication].contains(error.code) {
            throw AppError.message("missingPermissions")
        }
    }
}

private struct ServerDiscoverySheet: View {
    let select: (String) -> Void
    @StateObject private var discovery = ServerDiscovery()
    @State private var searching = true
    @State private var attempt = UUID()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("bonjourTitle")).font(.headline)
            if let error = discovery.error { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
            if discovery.results.isEmpty {
                if searching && discovery.error == nil { ProgressView(L10n.text("bonjourSearching")).controlSize(.small) }
                else if discovery.error == nil { Text(L10n.text("bonjourNoServers")).foregroundStyle(.secondary) }
                Spacer()
            } else {
                List(discovery.results) { result in
                    Button { select(result.address) } label: {
                        VStack(alignment: .leading) {
                            Text(result.name)
                            Text(result.address).font(.caption).foregroundStyle(.secondary)
                            if result.assumedPort { Text(L10n.text("bonjourAssumedPort")).font(.caption) }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Button(L10n.text("bonjourSearchAgain")) { attempt = UUID() }
                Spacer()
                Button(L10n.text("close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18).frame(width: 440, height: 265)
        .task(id: attempt) {
            discovery.start(); searching = true
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            discovery.stop(); searching = false
        }
        .onDisappear { discovery.stop() }
    }
}
