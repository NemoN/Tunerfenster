import SwiftUI

struct TunerStatusSummary: View {
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var monitor: Monitor
    @ObservedObject var fleet: ServerFleet
    var perServer = false
    var compact = false
    @StateObject private var popover = TunerUsagePopover()

    var body: some View {
        let monitors = perServer ? [monitor] : fleet.nodes.map(\.monitor)
        let tunerCount = monitors.reduce(0) { $0 + $1.tuners.count }
        let busyCount = monitors.reduce(0) { $0 + $1.busyTunerCount }
        let liveCount = monitors.reduce(0) { $0 + $1.liveCount }
        let epgCount = monitors.reduce(0) { $0 + $1.epgCount }
        HStack(spacing: 4) {
            Text(L10n.text(tunerCount == 1 ? "tunerCountOne" : "tunerCountMany", String(tunerCount)))
            Text("·").accessibilityHidden(true)
            Button {
                popover.toggle(fleet: fleet, monitor: perServer ? monitor : nil)
            } label: {
                HStack(spacing: 3) {
                    Text(L10n.text("busyTunerCount", String(busyCount)))
                    Image(systemName: "chevron.up").font(.system(size: 8, weight: .semibold))
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.text("showTunerUsage", String(busyCount)))
            .help(L10n.text("showTunerUsageHelp"))
            .background(WindowAnchor { popover.anchor = $0 })
            .onDisappear { popover.close() }
            Text("·").accessibilityHidden(true)
            Text(L10n.text(liveCount == 1 ? "previewCountOne" : "previewCountMany", String(liveCount)))
            if epgCount > 0 && !compact {
                Text("·").accessibilityHidden(true)
                Text(L10n.text(epgCount == 1 ? "epgScanCountOne" : "epgScanCountMany", String(epgCount)))
            }
        }
        .font(.system(size: 13)).foregroundStyle(.primary)
    }
}

/// AppKit keeps the bottom edge attached when the content changes during a server poll.
@MainActor
private final class TunerUsagePopover: NSObject, ObservableObject, NSPopoverDelegate {
    weak var anchor: NSView?
    @Published private(set) var available: CGSize = .zero
    private let popover = NSPopover()

    func toggle(fleet: ServerFleet, monitor: Monitor?) {
        if popover.isShown { close(); return }
        guard let anchor, let window = anchor.window, window.screen != nil else { return }
        updateAvailableSpace(nil)
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        let host = NSHostingController(rootView: TunerUsageView(fleet: fleet, monitor: monitor, presentation: self))
        host.sizingOptions = []
        popover.contentViewController = host
        popover.contentSize = host.sizeThatFits(in: available)
        position()
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateAvailableSpace(_:)), name: name, object: window)
        }
    }

    @objc private func updateAvailableSpace(_ notification: Notification?) {
        guard let anchor, let window = anchor.window, let screen = window.screen else { return }
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        // Reserve room for the arrow and the native popover's margins.
        let size = CGSize(width: min(700, screen.visibleFrame.width - 44),
                          height: max(80, screen.visibleFrame.maxY - rect.maxY - 28))
        if size != available { available = size }
    }

    func resize(to size: CGSize) {
        guard popover.isShown, popover.contentSize != size else { return }
        popover.contentSize = size
        position()
    }

    private func position() {
        guard let anchor, anchor.window != nil else { return }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: anchor.isFlipped ? .minY : .maxY)
    }

    func close() { popover.close() }

    func popoverDidClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        popover.contentViewController = nil
    }
}

private struct TunerUsageView: View {
    @Environment(\.workspaceAccent) private var accent
    @ObservedObject var fleet: ServerFleet
    let monitor: Monitor?
    @ObservedObject private var language = LanguageStore.shared
    @ObservedObject var presentation: TunerUsagePopover
    @State private var measuredTableSize: CGSize?
    private let titleHeight: CGFloat = 36

    var body: some View {
        let nodes = fleet.nodes.filter { monitor == nil || $0.monitor === monitor }
        let rows = nodes.flatMap { $0.monitor.tunerUsage }
        let busy = rows.count
        let total = nodes.reduce(0) { $0 + $1.monitor.tuners.count }
        let available = presentation.available
        let headingsHeight = CGFloat((busy > 0 ? 22 : 0) + (nodes.count > 1 ? nodes.count * 26 : 0))
        let showsTotals = busy > 0 || nodes.contains { $0.monitor.lastUpdate != nil }
        let footerHeight: CGFloat = showsTotals ? 25 : 0
        let chromeHeight = titleHeight + 1 + footerHeight
        let roomForRows = available.height - chromeHeight - headingsHeight
        let rowHeight = min(23, max(17, floor(roomForRows / CGFloat(max(1, busy))) - 1))
        let contentHeight = measuredTableSize?.height ?? max(24, CGFloat(busy) * (rowHeight + 1) + headingsHeight)
        let size = CGSize(width: available.width, height: min(available.height, chromeHeight + contentHeight))
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(Color(nsColor: accent.workspace.link)).accessibilityHidden(true)
                Text(L10n.text("tunerUsageTitle")).font(.system(size: 15, weight: .bold))
                Text(L10n.text("usageSummary", String(busy), String(total)))
                    .font(.callout).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                    .help(L10n.text("serverTunerUsageHelp"))
                Spacer()
                if nodes.count == 1, let time = nodes.first?.monitor.lastUpdate {
                    UsageUpdateTime(time: time)
                }
                Button(action: presentation.close) { Image(systemName: "xmark").frame(width: 24, height: 24) }
                    .buttonStyle(.borderless).accessibilityLabel(L10n.text("closeUsage"))
            }
            .padding(.horizontal, 10).frame(height: titleHeight).background(WorkspacePalette.chrome)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(nodes) { node in
                                ServerUsageRows(monitor: node.monitor, name: nodes.count > 1 ? node.profile.label : nil, rowHeight: rowHeight)
                            }
                        }
                    } header: {
                        if busy > 0 { UsageTableLine.headings }
                    }
                }
                .onGeometryChange(for: CGSize.self) {
                    CGSize(width: $0.size.width, height: ceil($0.size.height))
                } action: { measuredTableSize = $0 }
            }
            .background(Color(nsColor: WorkspacePalette.panel))
            if showsTotals {
                UsageTableFooter(totals: TunerUsageTotals(rows: rows))
                    .frame(width: measuredTableSize?.width ?? available.width)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: footerHeight)
                    .background(WorkspacePalette.chrome)
                    .overlay(alignment: .top) { Divider() }
            }
        }
        .frame(width: size.width, height: size.height).lineLimit(nil)
        .environment(\.locale, language.language.locale)
        .onChange(of: size, initial: true) { _, size in presentation.resize(to: size) }
        .foregroundStyle(Color(nsColor: WorkspacePalette.ink)).background(Color(nsColor: WorkspacePalette.canvas))
    }
}

private struct ServerUsageRows: View {
    @ObservedObject var monitor: Monitor
    let name: String?
    let rowHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let name {
                HStack {
                    Label(name, systemImage: "server.rack").font(.headline)
                    Spacer()
                    if let time = monitor.lastUpdate { UsageUpdateTime(time: time) }
                }.padding(.horizontal, 10).padding(.vertical, 5)
            }
            if !monitor.connected {
                notice("usageOffline", symbol: "wifi.slash").foregroundStyle(ThemeColors.warning)
            } else if monitor.paused {
                notice("usagePaused", symbol: "pause.circle")
            }
            let usage = monitor.tunerUsage
            if usage.isEmpty && (monitor.connected || monitor.lastUpdate != nil) {
                notice("noTunersInUse", symbol: "checkmark.circle")
            }
            ForEach(usage) { item in
                TunerUsageRow(monitor: monitor, item: item, rowHeight: rowHeight)
                Divider()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func notice(_ key: String, symbol: String) -> some View {
        Label(L10n.text(key), systemImage: symbol).font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 5)
    }
}

private struct UsageUpdateTime: View {
    let time: Date
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour

    var body: some View {
        Text(L10n.text("usageUpdated", L10n.time(time, format: clockFormat)))
            .font(.caption).monospacedDigit().foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
    }
}

private enum UsageColumns {
    static let rate: CGFloat = 80
    static let errors: CGFloat = 46
    static let spacing: CGFloat = 6
    static let inset: CGFloat = 10
}

private struct UsageTableFooter: View {
    let totals: TunerUsageTotals

    var body: some View {
        let rate = totals.bitsPerSecond.map { L10n.text("bitrate", L10n.decimal($0 / 1_000_000)) } ?? "–"
        let errors = totals.continuityErrors.map { NSDecimalNumber(decimal: $0).stringValue } ?? "–"
        HStack(spacing: UsageColumns.spacing) {
            Text(L10n.text("usageTotal"))
            if totals.partialRate || totals.partialErrors {
                Text(L10n.text("usageReportedValues")).font(.caption).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            }
            Spacer(minLength: 4)
            Text(rate + (totals.partialRate ? "*" : ""))
                .frame(minWidth: UsageColumns.rate, alignment: .trailing)
                .accessibilityLabel(L10n.text("dataRate") + " " + rate)
            Text(errors + (totals.partialErrors ? "*" : ""))
                .frame(minWidth: UsageColumns.errors, alignment: .trailing)
                .accessibilityLabel(L10n.text("continuityErrors") + " " + errors)
        }
        .font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1)
        .padding(.horizontal, UsageColumns.inset)
        .accessibilityElement(children: .combine)
    }
}

/// The numeric columns align across the table, including the totals below the scroll view.
private struct UsageTableLine<TunerCell: View, ChannelCell: View>: View {
    let frequency: String
    let signal: String
    let snr: String
    let rate: String
    let errors: String
    @ViewBuilder let tuner: () -> TunerCell
    @ViewBuilder let channel: () -> ChannelCell

    var body: some View {
        HStack(spacing: UsageColumns.spacing) {
            tuner().frame(maxWidth: .infinity, alignment: .leading)
            channel().frame(maxWidth: .infinity, alignment: .leading)
            Text(frequency)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(width: 96, alignment: .trailing)
            Text(signal).frame(width: 65, alignment: .trailing)
            Text(snr).frame(width: 56, alignment: .trailing)
            Text(rate).frame(width: UsageColumns.rate, alignment: .trailing)
            Text(errors).frame(width: UsageColumns.errors, alignment: .trailing).help(L10n.text("continuityErrors"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, UsageColumns.inset)
    }
}

private extension UsageTableLine where TunerCell == Text, ChannelCell == Text {
    static var headings: some View {
        UsageTableLine(frequency: L10n.text("frequency"), signal: L10n.text("signal"), snr: L10n.text("snr"),
                       rate: L10n.text("dataRate"), errors: "CC",
                       tuner: { Text(L10n.text("tvTuner")) }, channel: { Text(L10n.text("guideChannel")) })
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
            .frame(maxWidth: .infinity, minHeight: 22).background(WorkspacePalette.chrome)
            .overlay(alignment: .bottom) { Divider() }
    }
}

private struct TunerUsageRow: View {
    let monitor: Monitor
    let item: TunerUsage
    let rowHeight: CGFloat
    @State private var expanded = false
    @AppStorage("lnbSwitchMHz") private var switchMHz = 11700.0
    private var input: Input { item.tuner.input }

    var body: some View {
        let mux = monitor.physicalMultiplex(for: item.tuner)
        let signal = input.signal == nil ? "–" : input.compactSignal
        let snr = input.snr == nil ? "–" : input.compactSNR ?? "–"
        let rate = item.bitrate.map { L10n.text("bitrate", L10n.decimal($0 / 1_000_000)) } ?? "–"
        VStack(spacing: 0) {
            Button { expanded.toggle() } label: {
                UsageTableLine(frequency: mux?.frequencyLabel ?? "–", signal: signal, snr: snr,
                               rate: rate, errors: item.continuityErrors.map(String.init) ?? "–") {
                    HStack(spacing: 5) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold)).frame(width: 9).foregroundStyle(.secondary)
                        Text(input.shortName).fontWeight(.medium)
                            .lineLimit(1).truncationMode(.middle)
                            .help(input.input).accessibilityLabel(input.shortName)
                    }
                } channel: {
                    if let first = item.subscriptions.first {
                        HStack(spacing: 4) {
                            station(first)
                            Image(systemName: first.usageKind.symbol).font(.system(size: 10))
                                .foregroundStyle(.secondary).accessibilityLabel(first.usageKind.title)
                            let additional = item.subscriptions.count - 1 + item.unassignedCount
                            if additional > 0 {
                                Text("+\(additional)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text(L10n.text("usageChannelUnknown")).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12)).monospacedDigit().padding(.vertical, 1)
                .frame(minHeight: rowHeight)
                .background {
                    if expanded { WorkspaceSelectionBackground() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.text(expanded ? "usageCollapse" : "usageExpand"))
            .accessibilityHint(L10n.text(expanded ? "usageCollapse" : "usageExpand"))
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    let tuning = [mux?.delsys, mux?.summary(switchMHz: switchMHz), mux?.modulation]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    Text(input.input).fontWeight(.semibold)
                    if !tuning.isEmpty { Text(tuning) }
                    else if let stream = input.stream, !stream.isEmpty { Text(stream) }
                    ForEach(item.subscriptions) { subscription in
                        HStack(spacing: 7) {
                            station(subscription)
                            Text([subscription.usageKind.title, subscription.usageDetail].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                        }
                    }
                    if item.unassignedCount > 0 {
                        Text(L10n.text("usageUnassigned", String(item.unassignedCount)))
                    }
                }
                .font(.callout).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 24).padding(.trailing, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: WorkspacePalette.upcoming)).textSelection(.enabled)
            }
        }
    }

    private func station(_ subscription: Subscription) -> some View {
        let channel = monitor.channel(for: subscription, on: input)
        return HStack(spacing: 5) {
            Group {
                if let channel, channel.hasLogoReference {
                    WorkspaceChannelLogo(monitor: monitor, channel: channel, fallbackSymbol: subscription.usageKind.symbol)
                } else {
                    Image(systemName: subscription.usageKind.symbol).foregroundStyle(.secondary)
                }
            }.frame(width: 27, height: 15).accessibilityHidden(true)
            Text(channel?.name ?? subscription.usageName(for: input))
        }
    }
}
