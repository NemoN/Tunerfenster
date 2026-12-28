import SwiftUI

struct ServerConnectionTools: View {
    @Binding var draft: Connection
    @State private var browsing = false
    @State private var request: UUID?
    @State private var checks = [ServiceCheck: Bool]()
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
            ForEach(ServiceCheck.allCases, id: \.self) { check in
                if let ok = checks[check] {
                    Label(L10n.text("check_" + check.rawValue),
                          systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .foregroundStyle(ok ? Color.primary : ThemeColors.warning)
                }
            }
            if !draft.isRemote, let endpoint = try? CommercialPreferences.shared.endpoint(for: draft) {
                Text(L10n.text("checkHTSPEndpoint", endpoint.host, String(endpoint.port)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error.localizedDescription).foregroundStyle(ThemeColors.warning) }
        }
        .onChange(of: draft) { _, _ in request = nil; checks = [:]; error = nil }
        .task(id: request) {
            guard let id = request else { return }
            checks = [:]
            error = nil
            let connection = draft
            let api = API(connection: connection)
            defer { api.close() }
            for check in ServiceCheck.available(for: connection) {
                guard !Task.isCancelled, request == id, connection == draft else { return }
                do {
                    try await check.run(api)
                    guard request == id else { return }
                    checks[check] = true
                } catch {
                    guard request == id else { return }
                    checks[check] = false
                    if self.error == nil { self.error = AppError.wrapping(error) }
                }
            }
            if request == id { request = nil }
        }
    }
}

enum ServiceCheck: String, CaseIterable {
    case http, guide, htsp, dvr

    static func available(for connection: Connection) -> [Self] {
        connection.isRemote ? [.http, .guide] : allCases
    }

    @MainActor func run(_ api: API) async throws {
        switch self {
        case .http: try await api.testChannelAccess()
        case .guide:
            let _: GridResponse<Programme> = try await api.read("epg/events/grid",
                query: [.init(name: "limit", value: "1"), .init(name: "mode", value: "now")], timeout: 5)
        case .htsp:
            let endpoint = try CommercialPreferences.shared.endpoint(for: api.connection)
            let socket = HTSPSocket(endpoint: endpoint, streaming: true)
            let timeout = DispatchWorkItem { socket.cancel() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
            defer { timeout.cancel(); socket.cancel() }
            socket.start()
            try await withTaskCancellationHandler {
                try await socket.authenticate(api.connection, recorder: false)
            } onCancel: { socket.cancel() }
        case .dvr:
            guard try await api.recordingProfiles().contains(where: \.usable) else {
                throw AppError.message("checkNoProfile")
            }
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

struct ServerDiscoverySheet: View {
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
            }.buttonStyle(WorkspaceButtonStyle(compact: true))
        }
        .padding(18).frame(width: 440, height: 265)
        .background(Color(nsColor: WorkspacePalette.panel))
        .task(id: attempt) {
            discovery.start(); searching = true
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            discovery.stop(); searching = false
        }
        .onDisappear { discovery.stop() }
    }
}
