import SwiftUI

struct TVWorkspace: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var channelSearch: TVChannelSearch
    let tuner: Tuner
    let serverID: String
    let contentInset: CGFloat
    let externalChannels: Bool
    @Binding var choosingChannel: Bool
    let togglePause: () -> Void
    @EnvironmentObject private var window: PlaybackWindow
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage("tvInlineChannelsVisible") private var listVisible = true
    @AppStorage("focusedDetailsVisible") private var detailsVisible = true
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var logosOnly = false
    @AppStorage(TVChannelDrawer.preferredSideKey) private var listSide = TVChannelDrawerPlacement.Side.left
    @State private var fallbackSide: TVChannelDrawerPlacement.Side?
    @State private var group = ""
    @State private var tags = [GuideTag]()
    @State private var rows = [TVChannelRow]()
    @State private var currentEvents = [String: Programme]()
    @State private var failedLogos = Set<String>()
    @State private var groupError = false
    @State private var reload = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inlineDetailsAvailable: Bool?
    @State private var compactDetails = false

    private var groupBinding: Binding<String> {
        Binding(get: { group }, set: { group = $0; GuideGroupPreferences.save($0, serverID: serverID) })
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * contentInset
            let listWidth = logosOnly ? 92 : min(242, max(200, width * 0.18))
            let gap = 10 + 4 * layoutProgress(width, from: 900, to: 1120)
            let canShowInlineDetails = inlineDetailsAvailable ?? (width >= 930)
            let inlineDetails = canShowInlineDetails && detailsVisible
            let compactControls = width < 820
            let narrowControls = width < 620
            VStack(spacing: 0) {
                WorkspaceHeaderRow(spacing: narrowControls ? 5 : compactControls ? 7 : 10) {
                    WorkspaceSearch(title: L10n.text("tvChannelListSearch"), text: $channelSearch.query,
                                    focusRequest: channelSearch.focusRequest)
                    if !externalChannels {
                        ChannelGroupFilters(tags: tags, group: groupBinding, maximumWidth: 200,
                                            compact: compactControls, groupIconOnly: narrowControls)
                            .onChange(of: group) { _, _ in listVisible = true }
                    }
                    Spacer(minLength: 0)
                    Button { monitor.switchFocusedChannel(direction: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(!monitor.canSwitchFocusedChannel).accessibilityLabel(L10n.text("previousChannel"))
                    Button { monitor.switchFocusedChannel(direction: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(!monitor.canSwitchFocusedChannel).accessibilityLabel(L10n.text("nextChannel"))
                    ChannelSelectionButton(monitor: monitor, tuner: tuner, presented: $choosingChannel,
                                           title: L10n.text("channelList"), iconOnly: compactControls)
                    if !monitor.connection.isRemote { ManualRecordingButton(monitor: monitor, iconOnly: true) }
                    HStack(spacing: 4) {
                        sideButton(.left)
                        sideButton(.right)
                    }
                    Button {
                        if !canShowInlineDetails { compactDetails.toggle() } else { detailsVisible.toggle() }
                    } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel(L10n.text("programmeGuide"))
                    .popover(isPresented: $compactDetails) { inspector.frame(width: 310, height: 480).padding(8) }
                }
                HStack(spacing: gap) {
                    listPane(on: .left, width: listWidth)
                    TVPlayer(monitor: monitor, tuner: tuner, playback: monitor.player(for: tuner.id),
                             chooseChannel: { choosingChannel = true }, togglePause: togglePause)
                        .recordingPanel()
                        .overlay(alignment: .topTrailing) { ChannelNumberBadge(entry: window.channelNumberEntry) }
                        .overlay(alignment: listSide == .left ? .leading : .trailing) {
                            if !externalChannels && listVisible {
                                Button { listVisible = false } label: {
                                    Image(systemName: listSide == .left ? "chevron.left" : "chevron.right").font(.system(size: 9, weight: .semibold))
                                        .frame(width: 14, height: 27)
                                        .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                                        .overlay { Capsule().strokeBorder(.primary.opacity(0.16)) }
                                }.buttonStyle(.plain).offset(x: listSide == .left ? -12 : 12).accessibilityLabel(L10n.text("hideChannelList"))
                            }
                        }
                    listPane(on: .right, width: listWidth)
                    if inlineDetails {
                        inspector.frame(width: min(330, width * 0.245)).transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: inlineDetails)
                .padding(.top, 8)
                .padding(.horizontal, contentInset)
                .overlay(alignment: .leading) {
                    if externalChannels { sideButton(.left, edgeWidth: contentInset) }
                }
                .overlay(alignment: .trailing) {
                    if externalChannels { sideButton(.right, edgeWidth: contentInset) }
                }

            }
            .onChange(of: width, initial: true) { oldWidth, newWidth in
                if oldWidth == newWidth || newWidth < 918 || newWidth > 942 {
                    inlineDetailsAvailable = newWidth >= 930
                    if newWidth >= 930 { compactDetails = false }
                }
            }
        }
        .onChange(of: channelSearch.term) { _, term in
            if !term.isEmpty { showSearchResults() }
        }
        .task(id: "\(serverID)|\(monitor.connected)|\(monitor.channelIconRevision)|\(externalChannels)|\(reload)") {
            guard !externalChannels, monitor.connected, let api = monitor.programmeAPI else { return }
            do {
                let loaded = try await api.guideTags()
                try Task.checkCancellation()
                tags = loaded; group = GuideGroupPreferences.selected(serverID: serverID, tags: loaded)
                groupError = false
            } catch { if !Task.isCancelled { groupError = true } }
        }
        .onChange(of: externalChannels) { _, _ in fallbackSide = nil }
        .onReceive(window.channelDrawer.$side) { side in
            if side != nil { fallbackSide = nil }
        }
        .onChange(of: monitor.channelIconRevision) { _, _ in failedLogos.removeAll() }
        .task(id: "\(group)|\(monitor.channelIconRevision)|\(monitor.tuners.map(\.id))|\(externalChannels)") {
            guard !externalChannels else { return }
            rows = monitor.tvChannelRows(group: group)
        }
        .task(id: "\(monitor.connected)|\(serverID)|\(language.language.rawValue)|\(externalChannels)|\(listVisible)") {
            guard monitor.connected, !externalChannels, listVisible, let api = monitor.programmeAPI else { return }
            while !Task.isCancelled {
                if let events = try? await api.guideEvents(query: GuideQuery(day: Date(), nowOnly: true), language: language.language) {
                    guard !Task.isCancelled else { return }
                    currentEvents = Programme.currentByChannel(events, at: Date())
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    private func sideButton(_ side: TVChannelDrawerPlacement.Side, edgeWidth: CGFloat? = nil) -> some View {
        TVChannelSideButton(side: side, drawer: window.channelDrawer,
                            inlineSide: externalChannels ? fallbackSide : (listVisible ? listSide : nil),
                            edgeWidth: edgeWidth, toggle: toggleList)
    }

    private func toggleList(on side: TVChannelDrawerPlacement.Side, currentlyVisible: Bool) {
        listSide = side
        if externalChannels {
            window.channelDrawer.dismiss()
            fallbackSide = nil
            if !currentlyVisible, !window.openChannelDrawer(on: side) { fallbackSide = side }
        } else {
            listVisible = !currentlyVisible
        }
    }

    private func showSearchResults() {
        guard externalChannels else {
            listVisible = true
            return
        }
        guard !window.channelDrawer.isOpen, fallbackSide == nil else { return }
        if !window.openChannelDrawer(on: listSide, takeFocus: false) { fallbackSide = listSide }
    }

    @ViewBuilder private func listPane(on side: TVChannelDrawerPlacement.Side, width: CGFloat) -> some View {
        if !externalChannels && listVisible && listSide == side {
            channelList(width: width).frame(width: width).recordingPanel()
        } else if externalChannels && fallbackSide == side {
            TVChannelGroupView(monitor: monitor, channelSearch: channelSearch,
                               serverID: serverID, logosOnly: logosOnly) { fallbackSide = nil }
                .frame(width: width).recordingPanel()
        }
    }

    private func channelList(width: CGFloat) -> some View {
        let active = monitor.channel(for: tuner)?.uuid
        let visible = TVChannelRow.matching(channelSearch.term, in: rows, locale: language.language.locale).filter {
            !logosOnly || $0.channel.hasLogoReference && !failedLogos.contains($0.id)
        }
        return VStack(spacing: 0) {
            if groupError {
                Button(L10n.text("tvChannelGroupsRetry")) { reload = UUID() }.help(L10n.text("tvFilterUnavailable")).padding(6)
            }
            if visible.isEmpty {
                Text(L10n.text("noMatchingChannels")).font(.callout).foregroundStyle(.secondary).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: Binding<String?>(get: { active }, set: { id in
                        guard let id, id != active, let row = visible.first(where: { $0.id == id }) else { return }
                        monitor.playTVChannel(row.channel)
                    })) {
                        TVChannelSections(rows: visible, history: channelSearch.term.isEmpty ? monitor.watchedChannels : [],
                                          frequent: channelSearch.term.isEmpty ? monitor.frequentChannels : [],
                                          compact: logosOnly) { row in
                            ChannelQualityContent(channel: row.channel, api: monitor.programmeAPI, revision: monitor.channelIconRevision) { quality in
                                channelRow(row, selected: row.id == active, width: width, quality: quality)
                            }
                                .tag(row.id)
                                .listRowInsets(EdgeInsets())
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel(L10n.text("channelList"))
                    .onChange(of: active, initial: true) { _, id in if let id { proxy.scrollTo(id) } }
                    .onChange(of: rows.map(\.id)) { _, _ in if let active { proxy.scrollTo(active) } }
                }
            }
        }.disabled(!monitor.connected || monitor.paused)
    }

    private func channelRow(_ row: TVChannelRow, selected: Bool, width: CGFloat, quality: ChannelPictureQuality?) -> some View {
        let channelTitle = row.title(locale: language.language.locale)
        let event = currentEvents[row.id]
        let title = event?.isCurrent(at: Date()) == true ? event?.title : nil
        let expansion = layoutProgress(width, from: 200, to: 242)
        return HStack(spacing: 6 + 4 * expansion) {
            WorkspaceChannelLogo(monitor: monitor, channel: row.channel,
                                 unavailable: { failedLogos.insert(row.id) })
                .frame(width: logosOnly ? 70 : 42 + 21 * expansion, height: 34)
                .overlay(alignment: .bottomTrailing) { if let quality { ChannelQualityBadge(quality: quality) } }
            if !logosOnly {
                VStack(alignment: .leading, spacing: 2) {
                    Text(channelTitle).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    if let title {
                        Text(title).font(.system(size: 12)).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                            .lineLimit(2)
                    }
                }.lineLimit(1)
            }
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: logosOnly ? 46 : 50)
        .help([channelTitle, title].compactMap { $0 }.joined(separator: " · "))
        .contentShape(Rectangle())
        .listRowBackground(Group {
            if selected {
                RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: WorkspacePalette.selection))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: WorkspacePalette.selectionBorder), lineWidth: 1.25) }
            } else {
                Color(nsColor: WorkspacePalette.panel).overlay(alignment: .bottom) { Divider() }
            }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(channelTitle)
        .accessibilityValue([quality?.rawValue, title].compactMap { $0 }.joined(separator: " · "))
    }

    private var inspector: some View {
        VStack(spacing: 9) {
            ProgrammeView(monitor: monitor, tuner: tuner)
            if !monitor.connection.isRemote { ReceptionInspector(monitor: monitor, tuner: tuner) }
        }
    }
}

private struct TVChannelSideButton: View {
    let side: TVChannelDrawerPlacement.Side
    @ObservedObject var drawer: TVChannelDrawer
    let inlineSide: TVChannelDrawerPlacement.Side?
    let edgeWidth: CGFloat?
    let toggle: (TVChannelDrawerPlacement.Side, Bool) -> Void
    @State private var hovered = false

    var body: some View {
        let visible = (drawer.side ?? inlineSide) == side
        let left = side == .left
        let title = left ? L10n.text(visible ? "hideLeftChannelList" : "showLeftChannelList")
                         : L10n.text(visible ? "hideRightChannelList" : "showRightChannelList")
        Group {
            if let edgeWidth {
                Button { toggle(side, visible) } label: {
                    Circle()
                        .fill(visible || hovered ? Color.accentColor : Color(nsColor: .secondaryLabelColor))
                        .frame(width: 6, height: 6)
                        .frame(width: edgeWidth, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .accessibilityIdentifier(left ? "tvChannelEdgeLeft" : "tvChannelEdgeRight")
            } else {
                Button { toggle(side, visible) } label: {
                    Image(systemName: left ? "sidebar.left" : "sidebar.right")
                }
                .buttonStyle(WorkspaceButtonStyle(selected: visible))
                .accessibilityIdentifier(left ? "tvChannelGroupLeft" : "tvChannelGroupRight")
            }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(visible ? .isSelected : [])
    }
}

struct WorkspaceChannelLogo: View {
    @ObservedObject var monitor: Monitor
    let channel: Channel
    var nameFallback = false
    var fallbackSymbol: String?
    var unavailable: () -> Void = {}
    @State private var logo: (key: String, image: NSImage)?
    private var key: String {
        [monitor.connection.address, monitor.connection.username, channel.uuid, channel.icon_public_url ?? "",
         String(monitor.connected), String(monitor.channelIconRevision)].joined(separator: "|")
    }
    var body: some View {
        ZStack {
            if let logo, logo.key == key { ChannelLogoArtwork(image: logo.image) }
            else if nameFallback { Text(channel.name).font(.headline).lineLimit(2) }
            else if let fallbackSymbol { Image(systemName: fallbackSymbol).foregroundStyle(.secondary) }
        }
        .accessibilityLabel(L10n.text("channelLogo", channel.name))
        .task(id: key) {
            let request = key
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            logo = image.map { (request, $0) }
            if image == nil && monitor.connected { unavailable() }
        }
    }
}

private struct TVPlayer: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @EnvironmentObject private var window: PlaybackWindow
    @ObservedObject var monitor: Monitor
    let tuner: Tuner
    @ObservedObject var playback: Playback
    let chooseChannel: () -> Void
    let togglePause: () -> Void
    @State private var statistics = false
    var body: some View {
        let preview = monitor.preview(for: tuner)
        ZStack {
            Color.black
            if monitor.connected, !monitor.paused, preview != nil {
                LiveVideoSurface(playback: playback, onDoubleClick: window.toggleFullScreen).id(ObjectIdentifier(playback))
                if !playback.isPlaying && playback.timeshiftPausedAt == nil { Text(playback.status).font(.caption).padding(8).background(.black.opacity(0.7)) }
            } else {
                Button(monitor.paused ? L10n.text("resume") : L10n.text("chooseChannel"),
                       action: monitor.paused ? togglePause : chooseChannel).disabled(!monitor.connected)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            VStack(spacing: 3) {
                if monitor.timeshiftMode != .off, monitor.connected, !monitor.paused, preview != nil {
                    TimeshiftTimeline(playback: playback, monitor: monitor)
                }
                GeometryReader { geometry in
                    transport(preview: preview, width: geometry.size.width)
                }.frame(height: 32)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(reduceTransparency || contrast == .increased ? 1 : 0.9))
        }
        .overlay(alignment: .topLeading) {
            if statistics { StreamStatisticsOverlay(playback: playback) { statistics = false }.padding(10) }
        }
        .contextMenu { Button(L10n.text("chooseChannel"), action: chooseChannel) }
        .environment(\.colorScheme, .dark).foregroundStyle(.white)
    }

    private func transport(preview: Preview?, width: CGFloat) -> some View {
        let centered = width >= 600
        let physicalTuner = monitor.headerTuner(for: tuner)
        return HStack(spacing: width < 500 ? 4 : 9) {
            HStack(spacing: 6) {
                Text(preview?.title ?? physicalTuner.input.shortName)
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if preview?.encrypted == true {
                    Image(systemName: "key.horizontal.fill").accessibilityLabel(L10n.text("encryptedStream"))
                }
                if monitor.recordingInputIDs.contains(physicalTuner.id) {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red).accessibilityLabel(L10n.text("recordingActive"))
                }
                if playback.isPlaying && playback.watchingLive && !monitor.paused { LiveIndicator(onVideo: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if monitor.paused {
                Button(action: togglePause) { controlIcon("play.fill") }
                    .buttonStyle(LiveTransportButtonStyle(prominent: true)).accessibilityLabel(L10n.text("resume"))
            } else if monitor.timeshiftMode != .off {
                TimeshiftControls(playback: playback, compact: width < 440)
            }
            if !centered && (monitor.paused || monitor.timeshiftMode != .off) {
                Rectangle().fill(.primary.opacity(0.22)).frame(width: 1, height: 17)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 2) {
                Button { monitor.toggleAudio(tuner.id) } label: {
                    controlIcon(monitor.audioID == tuner.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }.help(L10n.text(monitor.audioID == tuner.id ? "muteHelp" : "unmuteHelp"))
                    .accessibilityLabel(L10n.text(monitor.audioID == tuner.id ? "muteHelp" : "unmuteHelp"))
                PlaybackTrackMenu(playback: playback, live: true)
                Button { statistics.toggle() } label: { controlIcon("chart.bar.xaxis") }
                    .help(L10n.text(statistics ? "hideStreamStatistics" : "showStreamStatistics"))
                    .accessibilityLabel(L10n.text(statistics ? "hideStreamStatistics" : "showStreamStatistics"))
                Button { window.openMiniPlayer(monitor: monitor, tuner: tuner) } label: { controlIcon("pip.enter") }
                    .disabled(!monitor.connected || monitor.paused || preview == nil)
                    .help(L10n.text("miniPlayerOpen")).accessibilityLabel(L10n.text("miniPlayerOpen"))
                Button(action: window.toggleFullScreen) { controlIcon("viewfinder") }
                    .help(L10n.text("fullScreen")).accessibilityLabel(L10n.text("fullScreen"))
            }
            .fixedSize().frame(maxWidth: centered ? .infinity : nil, alignment: .trailing)
        }
        .buttonStyle(LiveTransportButtonStyle())
        .frame(maxHeight: .infinity)
    }

    private func controlIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
    }

}
