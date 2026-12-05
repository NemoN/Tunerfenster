import SwiftUI

struct ServerTimeshiftSettings: View {
    let serverName: String
    let connection: Connection

    @State private var status: ServerTimeshiftStatus?
    @State private var expanded = false
    @State private var refreshID = UUID()

    private struct Request: Equatable {
        let connection: Connection
        let refreshID: UUID
    }

    var body: some View {
        let request = Request(connection: connection, refreshID: refreshID)
        HStack(alignment: .top, spacing: 8) {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 4) {
                    switch status {
                    case .configured(let configuration):
                        details(configuration)
                    case .capability(_, let requiresAdmin):
                        Text(L10n.text(requiresAdmin ? "timeshiftServerAdminRequired" : "timeshiftServerConfigUnavailable"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case nil:
                        EmptyView()
                    }
                }
                .padding(.top, 5)
            } label: {
                HStack {
                    Text(L10n.text("timeshiftServerHeading", serverName))
                    Spacer(minLength: 4)
                    Text(L10n.text(statusKey)).foregroundStyle(.secondary)
                }
            }
            Button { refreshID = UUID() } label: { Image(systemName: "arrow.clockwise") }
                .help(L10n.text("timeshiftServerRefresh"))
                .accessibilityLabel(L10n.text("timeshiftServerRefresh"))
                .disabled(status == nil || connection.baseURL == nil)
        }
        .font(.callout)
        .task(id: request) {
            status = nil
            guard request.connection.baseURL != nil else {
                status = .capability(advertised: nil, requiresAdmin: false)
                return
            }
            let api = API(connection: request.connection)
            defer { api.close() }
            let result = try? await api.serverTimeshiftStatus()
            guard !Task.isCancelled else { return }
            status = result
        }
    }

    private var statusKey: String {
        switch status {
        case .configured(let configuration): return configuration.enabled ? "timeshiftServerEnabled" : "timeshiftServerDisabled"
        case .capability(true, _): return "timeshiftServerAdvertised"
        case .capability(false, _): return "timeshiftServerNotAdvertised"
        case .capability(nil, _): return "timeshiftServerUnknown"
        case nil: return "timeshiftServerChecking"
        }
    }

    @ViewBuilder private func details(_ configuration: ServerTimeshiftConfiguration) -> some View {
        if let onDemand = configuration.onDemand {
            LabeledContent(L10n.text("timeshiftServerStart"),
                           value: L10n.text(onDemand ? "timeshiftServerOnDemand" : "timeshiftServerImmediate"))
        }
        if let duration = limit(configuration.durationMinutes, unlimited: configuration.unlimitedDuration, key: "minutesDuration") {
            LabeledContent(L10n.text("timeshiftServerDuration"), value: duration)
        }
        if configuration.ramOnly == true {
            LabeledContent(L10n.text("timeshiftServerStorage"), value: L10n.text("timeshiftServerRAMOnly"))
        } else if let size = limit(configuration.storageMiB, unlimited: configuration.unlimitedStorage, key: "timeshiftServerMiB") {
            LabeledContent(L10n.text("timeshiftServerTotalSize"), value: size)
        }
        if let ram = configuration.ramMiB {
            LabeledContent(L10n.text("timeshiftServerRAM"), value: L10n.text("timeshiftServerMiB", number(ram)))
        }
    }

    private func limit(_ amount: UInt64?, unlimited: Bool?, key: String) -> String? {
        if unlimited == true { return L10n.text("timeshiftServerUnlimited") }
        return amount.map { L10n.text(key, number($0)) }
    }

    private func number(_ value: UInt64) -> String {
        value.formatted(.number.locale(L10n.language.locale))
    }
}
