import SwiftUI

struct TVWindowView: View {
    @ObservedObject var session: TVWindowSession
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    @ObservedObject private var language = LanguageStore.shared
    @State private var statistics = false
    @ObservedObject var panels: PlaybackWindow

    var body: some View {
        VStack(spacing: 0) {
            if session.selection == nil {
                TVWindowChannels(session: session, monitor: monitor)
            } else {
                ZStack {
                    Color.black
                    LiveVideoSurface(playback: playback) { session.window?.toggleFullScreen(nil) }
                    if !monitor.connected {
                        message(L10n.text("managementDisconnected"))
                    } else if let failure = session.failure {
                        message(failure.localizedDescription)
                    } else if !playback.isPlaying && playback.timeshiftPausedAt == nil {
                        message(playback.status)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if statistics { StreamStatisticsOverlay(playback: playback) { statistics = false }.padding(8) }
                }
                .overlay(alignment: .topTrailing) { ChannelNumberBadge(entry: session.numbers) }
                .overlay(alignment: .bottom) {
                    if panels.fullScreen {
                        FullScreenPlaybackOverlay(visibility: panels.controls) {
                            fullScreenControls
                        }
                    } else if session.mini {
                        HStack {
                            control("list.bullet", "channelList") { session.choosing = true }
                                .popover(isPresented: $session.choosing) {
                                    TVWindowChannels(session: session, monitor: monitor).frame(width: 350, height: 410).modifier(WorkspacePopover())
                                }
                            control("chevron.up", "previousChannel") { session.step(-1) }
                            control("chevron.down", "nextChannel") { session.step(1) }
                            control(session.muted ? "speaker.slash" : "speaker.wave.2", session.muted ? "unmuteHelp" : "muteHelp") {
                                session.setMuted(!session.muted)
                            }
                            control("pip.exit", "miniToWindow") { session.toggleMini() }
                        }.buttonStyle(.plain).padding(5).background(.regularMaterial, in: Capsule()).padding(6)
                    }
                }
                .contextMenu {
                    Button(L10n.text(session.mini ? "miniToWindow" : "miniPlayerOpen")) { session.toggleMini() }
                    Button(L10n.text("chooseChannel")) { session.choosing = true }
                    Button(L10n.text("streamStatistics")) { statistics.toggle() }
                    Button(L10n.text("fullScreen")) { session.window?.toggleFullScreen(nil) }
                }
                if !session.mini && !panels.fullScreen {
                    VStack(spacing: 4) {
                        if monitor.liveTimeshiftMode != .off && monitor.connected {
                            HStack(spacing: 6) {
                                TimeshiftTimeline(playback: playback, schedule: session.schedule, startBuffer: session.refresh)
                                TimeshiftStatusButton(playback: playback, schedule: session.schedule)
                            }
                        }
                        GeometryReader { proxy in
                            controls(width: proxy.size.width)
                        }.frame(height: 32)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(white: 0.09))
                    .foregroundStyle(.white).environment(\.colorScheme, .dark)
                }
            }
        }
        .onChange(of: session.choosing || session.showGuide) { _, shown in
            if panels.fullScreen { panels.controls.interact(shown) }
        }
        .environmentObject(panels)
        .environment(\.locale, language.language.locale)
        .modifier(WindowAppearance())
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(10).background { VideoBackdrop().clipShape(RoundedRectangle(cornerRadius: 6)) }
            .padding().allowsHitTesting(false)
    }

    private var channel: Channel? {
        monitor.channels.first { $0.uuid == session.selection?.channelID }
    }

    @ViewBuilder private var fullScreenControls: some View {
        let hasTimeshift = monitor.liveTimeshiftMode != .off && monitor.connected
        if hasTimeshift {
            TimeshiftTimeline(playback: playback, schedule: session.schedule, startBuffer: session.refresh,
                              editing: panels.controls.interact)
        }
        FullScreenControlRow {
            FullScreenLiveInfo(monitor: monitor, playback: playback, channel: channel,
                               schedule: session.schedule, title: session.title,
                               encrypted: session.selection?.preview.encrypted == true, hasTimeshift: hasTimeshift)
        } playback: {
            if hasTimeshift { TimeshiftControls(playback: playback) }
        } tools: {
            HStack(spacing: 3) {
                channelSteps
                channelMenus
            }
            .padding(.trailing, 10)
            volumeControls(width: 84)
            PlaybackTrackMenu(playback: playback, live: true)
        }
    }

    @ViewBuilder private var channelMenus: some View {
        control("list.bullet", "channelList") { session.choosing.toggle() }
            .popover(isPresented: $session.choosing, arrowEdge: .top) {
                TVWindowChannels(session: session, monitor: monitor).frame(width: 350, height: 410).modifier(WorkspacePopover())
            }
        if let channel {
            PlayerGuideButton(monitor: monitor, channel: channel, player: playback, external: $session.showGuide)
        }
    }

    @ViewBuilder private var channelSteps: some View {
        control("chevron.up", "previousChannel") { session.step(-1) }
        control("chevron.down", "nextChannel") { session.step(1) }
    }

    @ViewBuilder private func volumeControls(width: CGFloat) -> some View {
        control(session.muted || session.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                session.muted ? "unmuteHelp" : "muteHelp") {
            session.setMuted(!session.muted)
        }
        Slider(value: Binding(get: { Double(session.volume) }, set: {
            session.setVolume(Int($0.rounded()))
            if session.muted && session.volume > 0 { session.setMuted(false) }
        }), in: 0...100, step: 1, onEditingChanged: { active in
            if panels.fullScreen { panels.controls.interact(active) }
        })
        .frame(width: width)
        .controlSize(.small)
        .accessibilityLabel(L10n.text("tvVolume"))
        .help(L10n.text("tvVolume") + " · \(session.volume)%")
    }

    private func controls(width: CGFloat) -> some View {
        let compact = width < 610
        return HStack(spacing: compact ? 2 : 6) {
            channelMenus
            channelSteps
            Spacer(minLength: 0)
            if monitor.liveTimeshiftMode != .off && monitor.connected {
                TimeshiftControls(playback: playback, compact: compact)
            }
            Spacer(minLength: 0)
            PlaybackTrackMenu(playback: playback, live: true)
            volumeControls(width: compact ? min(65, max(44, width - 372)) : 100)
            control("viewfinder", "fullScreen") { session.window?.toggleFullScreen(nil) }
        }.buttonStyle(LiveTransportButtonStyle())
    }

    private func control(_ icon: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
        }.help(L10n.text(key)).accessibilityLabel(L10n.text(key))
    }
}

private struct TVWindowChannels: View {
    @Environment(\.workspaceAccent) private var accent
    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @State private var currentEvents = [String: Programme]()
    @ObservedObject var session: TVWindowSession
    @ObservedObject var monitor: Monitor
    @State private var query = ""
    @State private var tags = [GuideTag]()
    @FocusState private var searching: Bool

    var body: some View {
        let rows = TVChannelRow.matching(query.trimmingCharacters(in: .whitespacesAndNewlines), in: session.rows)
        VStack(spacing: 10) {
            Picker(L10n.text("tvChannelGroup"), selection: $session.group) {
                Text(L10n.text("guideAllChannels")).tag("")
                if !session.group.isEmpty && !tags.contains(where: { $0.key == session.group }) {
                    Text(L10n.text("tvChannelGroup")).tag(session.group)
                }
                ForEach(tags) { Text($0.displayName).tag($0.key) }
            }
            .task(id: "\(monitor.connected)|\(monitor.channelIconRevision)") {
                guard let loaded = try? await monitor.programmeAPI?.guideTags(), !Task.isCancelled else { return }
                tags = monitor.channelLibrary.tags + loaded
                if !tags.contains(where: { $0.key == session.group }) { session.group = "" }
            }
            TextField(L10n.text("tvChannelListSearch"), text: $query)
                .textFieldStyle(.roundedBorder).focused($searching)
                .onSubmit { if let first = rows.first { session.select(first.channel) } }
            if !monitor.connected || rows.isEmpty {
                Text(L10n.text(monitor.connected ? "noMatchingChannels" : "managementDisconnected"))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(rows) { row in
                        Button { session.select(row.channel) } label: {
                            HStack(spacing: 10) {
                                WorkspaceChannelLogo(monitor: monitor, channel: row.channel, fallbackSymbol: "tv")
                                    .frame(width: 50, height: listStyle == .detailed ? 40 : 25)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.title(locale: L10n.language.locale)).lineLimit(1)
                                    if let event = currentEvents[row.id], event.isCurrent(at: Date()), let title = event.title {
                                        Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                                if let event = currentEvents[row.id], event.isCurrent(at: Date()), !event.imageReferences.isEmpty {
                                    ProgrammeThumbnail(api: monitor.programmeAPI, references: event.imageReferences)
                                }
                                Spacer()
                                if row.id == session.selection?.channelID {
                                    Image(systemName: "checkmark").foregroundStyle(Color(nsColor: accent.workspace.link))
                                }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .channelActions(monitor: monitor, channel: row.channel)
                    }
                    .listStyle(.inset).scrollContentBackground(.hidden)
                    .onAppear { if let id = session.selection?.channelID { proxy.scrollTo(id, anchor: .center) } }
                    .onChange(of: query) { _, _ in if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) } }
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: WorkspacePalette.panel))
        .liveListings(api: monitor.connected && listStyle == .detailed ? monitor.programmeAPI : nil,
                      language: L10n.language, events: $currentEvents)
        .onAppear { searching = true }
    }
}
