import SwiftUI

struct ChannelSelectionButton: View {
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    @Binding var presented: Bool
    let title: String
    var iconOnly = false

    var body: some View {
        Button { presented.toggle() } label: {
            if iconOnly { Image(systemName: "list.bullet") }
            else { Label(title, systemImage: "list.bullet") }
        }
        .help(title)
        .accessibilityLabel(title)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            ChannelSelectionView(monitor: monitor, tuner: tuner) { presented = false }
        }
    }
}

struct ChannelSelectionView: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    let close: () -> Void
    @State private var search = ""
    @State private var allServices = false
    @State private var selectedID: String?
    @State private var revealID: String?
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0

    private var items: [StreamChoice] {
        monitor.choices.filter {
            (allServices || $0.mapped) && $0.matches(input: tuner.input) &&
            (search.isEmpty || "\($0.name) \($0.service.network ?? "") \($0.service.multiplex ?? "")".localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let currentID = monitor.currentChoice(for: tuner)?.id
        VStack(alignment: .leading, spacing: 12) {
            Text(monitor.connection.isRemote ? L10n.text("chooseChannel") :
                    L10n.text("chooseChannelFor", monitor.headerTuner(for: tuner).input.shortName)).font(.headline)
            if !monitor.connection.isRemote || currentID != nil {
                Button {
                    monitor.choose(nil, for: tuner); close()
                } label: {
                    if monitor.connection.isRemote {
                        Label(L10n.text("guideStopStream"), systemImage: "stop.fill")
                    } else {
                        Label(L10n.text("automaticFollow"), systemImage: monitor.savedManual[tuner.id] == nil ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                    }
                }.buttonStyle(WorkspaceButtonStyle())
            }
            if !monitor.connection.isRemote {
                Text(L10n.text("manualRoutingNote")).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            TextField(L10n.text(monitor.connection.isRemote ? "tvChannelSearch" : "searchChannels"), text: $search)
                .textFieldStyle(.roundedBorder)
                .onChange(of: search) { _, _ in selectedID = items.count == 1 ? items.first?.id : nil }
                .onChange(of: allServices) { _, _ in
                    if !items.contains(where: { $0.id == selectedID }) { selectedID = nil }
                }
            if !monitor.connection.isRemote {
                Picker(L10n.text("channelCatalog"), selection: $allServices) {
                    Text(L10n.text("mappedChannels")).tag(false)
                    Text(L10n.text("allServices")).tag(true)
                }.pickerStyle(.segmented)
            }
            if items.isEmpty {
                VStack(spacing: 8) {
                    Text(L10n.text("noMatchingChannels")).font(.headline)
                    Text(L10n.text("noMatchingChannelsHelp")).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ChannelChoiceList(items: items, selectedID: $selectedID, currentID: currentID,
                                  revealID: revealID, switchMHz: switchMHz, activate: switchChannel,
                                  openWindow: { item in
                                      close()
                                      monitor.tvWindows?.open(monitor, preview: item.preview)
                                  })
            }
            HStack {
                Spacer()
                Button(L10n.text("switchChannel")) {
                    guard let item = items.first(where: { $0.id == selectedID }) else { return }
                    switchChannel(item)
                }.keyboardShortcut(.defaultAction)
                    .buttonStyle(WorkspaceButtonStyle(prominent: true))
                    .disabled(!items.contains { $0.id == selectedID })
            }
            Text(L10n.text("manualSessionNote")).font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 440, height: 510)
            .background(Color(nsColor: WorkspacePalette.panel))
            .playbackPanel()
            .onAppear { restoreCurrentChannel() }
            .onChange(of: monitor.choices.map(\.id)) { _, _ in
                if selectedID == nil && search.isEmpty { restoreCurrentChannel() }
            }
    }

    private func restoreCurrentChannel() {
        guard let current = monitor.currentChoice(for: tuner) else { return }
        allServices = !current.mapped
        selectedID = current.id
        revealID = current.id
    }

    private func switchChannel(_ item: StreamChoice) {
        monitor.choose(item, for: tuner)
        close()
    }
}

struct ReceptionDetailsView: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0

    var body: some View {
        let physical = monitor.headerTuner(for: tuner)
        let input = physical.input
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("receptionDetails")).font(.headline)
            Text(input.shortName).font(.callout).textSelection(.enabled)
            if input.shortName != input.input {
                Text(input.input).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let choice = monitor.manual[tuner.id] {
                Divider()
                Text(L10n.text("manualPreviewName", choice.name)).font(.subheadline.weight(.semibold))
                if monitor.showsRoutingNote(for: tuner) {
                    Text(L10n.text("previewVia", sourceNames)).font(.callout).foregroundStyle(.secondary)
                }
                muxRows(choice.multiplex)
                Text(L10n.text("manualRoutingNote")).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Text(L10n.text("physicalReception")).font(.subheadline.weight(.semibold))
            muxRows(monitor.physicalMultiplex(for: physical))
            if let stream = input.stream {
                if monitor.physicalMultiplex(for: physical) == nil { Text(stream).font(.callout).textSelection(.enabled) }
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    row("signal", input.signalLabel)
                    if let snr = input.snrLabel { row("snr", snr) }
                    row("dataRate", L10n.text("bitrate", L10n.decimal((input.bps ?? 0) / 1_000_000)))
                    row("continuityErrors", input.cc.map(String.init) ?? "–", alert: (input.cc ?? 0) > 0)
                    if let count = input.subs { row("receptionSubscriptions", String(count)) }
                }.font(.callout).monospacedDigit()
            }
            Text(L10n.text("bandCalculation", Multiplex.number(switchMHz))).font(.caption).foregroundStyle(.secondary)
            if let warning = monitor.receptionWarning { Text(warning.localizedDescription).font(.caption).foregroundStyle(ThemeColors.warning) }
        }.padding(18).frame(width: 380)
            .background(Color(nsColor: WorkspacePalette.panel))
            .playbackPanel()
    }

    private var sourceNames: String {
        let sources = monitor.sources(for: tuner)
        return sources.isEmpty ? L10n.text("tunerPending") : sources.map(\.shortName).joined(separator: ", ")
    }

    @ViewBuilder private func muxRows(_ mux: Multiplex?) -> some View {
        if let mux {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                if let value = mux.network { row("network", value) }
                if let value = mux.name { row("multiplex", value) }
                if let value = mux.frequencyLabel { row("frequency", value) }
                if mux.isSatellite, let value = mux.polarisation { row("polarisation", value) }
                if let value = mux.band(switchMHz: switchMHz) { row("band", value) }
                if let value = mux.delsys { row("deliverySystem", value) }
                if let value = mux.modulation { row("modulation", value) }
                if let value = mux.symbolrate, value > 0 { row("symbolRate", "\(Multiplex.number(value / 1000)) kSym/s") }
                if let value = mux.fec { row("fec", value) }
                if let value = mux.orbital { row("orbitalPosition", value) }
            }.font(.callout).monospacedDigit().textSelection(.enabled)
        } else {
            Text(L10n.text("noReceptionData")).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func row(_ key: String, _ value: String, alert: Bool = false) -> some View {
        GridRow {
            Text(L10n.text(key)).foregroundStyle(.secondary)
            Text(value).foregroundStyle(alert ? Color.red : Color.primary)
                .fontWeight(alert ? .bold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ReceptionInspector: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    var scrolls = false
    @State private var expanded = true
    @State private var showingDetails = false

    var body: some View {
        Group {
            if scrolls {
                ScrollView { cardContent.background(AutomaticScrollIndicators()) }
            } else {
                cardContent
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .recordingPanel(fill: WorkspacePalette.detailPanelFill)
    }

    private var cardContent: some View {
        DisclosureGroup(isExpanded: $expanded) {
            table.padding(.top, 5)
        } label: {
            Text(L10n.text("receptionDetails")).font(.system(size: 15, weight: .bold))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var table: some View {
        let physical = monitor.headerTuner(for: tuner)
        let sources = monitor.sources(for: tuner)
        let mux = monitor.displayedMultiplex(for: tuner)
        return VStack(alignment: .leading, spacing: 5) {
            Button { showingDetails = true } label: {
                Label(physical.input.shortName, systemImage: "info.circle")
                    .foregroundStyle(ThemeColors.detailSecondary).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help(L10n.text("receptionFor", physical.input.shortName))
            .popover(isPresented: $showingDetails, arrowEdge: .bottom) {
                ReceptionDetailsView(monitor: monitor, tuner: tuner)
            }
            if monitor.showsRoutingNote(for: tuner) {
                let names = sources.isEmpty ? L10n.text("tunerPending") : sources.map(\.shortName).joined(separator: ", ")
                Text(L10n.text("previewVia", names))
                    .foregroundStyle(ThemeColors.detailSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let frequency = mux?.frequencyLabel { row("frequency", frequency) }
            if sources.count == 1, let input = sources.first, input.stream != nil {
                row("signal", input.compactSignal)
                if let snr = input.compactSNR { row("snr", snr) }
                row("dataRate", L10n.text("bitrate", L10n.decimal((input.bps ?? 0) / 1_000_000)))
                row("continuityErrors", input.cc.map(String.init) ?? "–", alert: (input.cc ?? 0) > 0)
            } else {
                Text(L10n.text("noReceptionData")).foregroundStyle(ThemeColors.detailSecondary)
            }
        }
        .font(.system(size: 13))
    }

    private func row(_ key: String, _ value: String, alert: Bool = false) -> some View {
        VStack(spacing: 3) {
            Divider()
            HStack {
                Text(L10n.text(key))
                Spacer(minLength: 4)
                Text(value).monospacedDigit()
                    .foregroundStyle(alert ? Color.red : Color.primary)
                    .fontWeight(alert ? .semibold : .regular)
            }
        }
    }
}
