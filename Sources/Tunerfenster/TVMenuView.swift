import SwiftUI

struct TVMenuView: View {
    @ObservedObject var fleet: ServerFleet
    @ObservedObject var tvWindows: TVWindows
    let dismiss: () -> Void
    let watch: (String, String, Bool) -> Bool
    @ObservedObject private var language = LanguageStore.shared
    @State private var search = ""
    @State private var failedChannel: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.text("openTVWindows")).font(.headline)
                    Spacer()
                    Button {
                        dismiss()
                        tvWindows.newWindow()
                    } label: { Label(L10n.text("newTVWindow"), systemImage: "plus") }
                }
                if let mini = tvWindows.mainPlayer?.miniPlayer {
                    Button {
                        dismiss()
                        NSApp.activate()
                        mini.makeKeyAndOrderFront(nil)
                    } label: {
                        Label(L10n.text("miniPlayer") + " · " + mini.title, systemImage: "pip")
                    }.buttonStyle(.plain)
                } else if fleet.active.viewingMode == .tv, let id = fleet.active.focusedID,
                          let tuner = fleet.active.tuners.first(where: { $0.id == id }),
                          let preview = fleet.active.preview(for: tuner) {
                    Button {
                        dismiss()
                        NSApp.activate()
                        tvWindows.mainPlayer?.revealMainWindow()
                    } label: {
                        Label(L10n.text("tvMode") + " · " + preview.title, systemImage: "tv")
                    }.buttonStyle(.plain)
                }
                ForEach(tvWindows.sessions) { session in
                    Button {
                        dismiss()
                        tvWindows.reveal(session)
                    } label: {
                        Label(tvWindows.title(for: session), systemImage: "macwindow")
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Divider()
                Text(L10n.text("tvMenuRecordings")).font(.headline)
                servers { node, api in
                    if api.connection.isRemote {
                        note("tvMenuRemoteDVR")
                    } else {
                        TVMenuRecordings(api: api, monitor: node.monitor)
                    }
                }
                Divider()
                HStack {
                    Text(L10n.text("guideNow")).font(.headline)
                    Spacer()
                    TextField(L10n.text("tvChannelListSearch"), text: $search)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 190)
                }
                if let failedChannel {
                    Label(L10n.text("tvMenuCannotPlay", failedChannel), systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
                servers { node, api in
                    TVMenuChannels(monitor: node.monitor, api: api, language: language.language,
                                   query: search.trimmingCharacters(in: .whitespacesAndNewlines)) { row, miniPlayer in
                        failedChannel = watch(row.id, node.id, miniPlayer) ? nil : row.channel.name
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 384, height: 432)
        .environment(\.locale, language.language.locale)
        .modifier(WindowAppearance())
    }

    @ViewBuilder private func servers<Content: View>(
        @ViewBuilder content: @escaping (ServerFleet.Node, API) -> Content
    ) -> some View {
        if fleet.ready {
            ForEach(fleet.nodes) { node in
                VStack(alignment: .leading, spacing: 4) {
                    if fleet.hasMultipleServers {
                        Text(node.profile.label).font(.subheadline.weight(.semibold))
                    }
                    if node.monitor.connected, let api = node.monitor.programmeAPI {
                        content(node, api).id(ObjectIdentifier(api))
                    } else {
                        note("managementDisconnected")
                    }
                }
            }
        } else {
            note("serversLoading")
        }
    }

    private func note(_ key: String) -> some View {
        Text(L10n.text(key)).font(.callout).foregroundStyle(.secondary)
    }
}

private struct TVMenuRecordings: View {
    let api: API
    let monitor: Monitor
    @State private var entries: [SavedRecording]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let entries, !entries.isEmpty {
                ForEach(entries) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: "record.circle.fill").foregroundStyle(ThemeColors.recording).accessibilityHidden(true)
                        Text(item.programmeTitle).lineLimit(1).help(item.name)
                        Spacer(minLength: 4)
                        Text(item.channelname ?? monitor.recordingChannel(for: item)?.name ?? L10n.text("managementUnknownChannel"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } else {
                Text(L10n.text(failed ? "tvMenuDVRUnavailable" : entries == nil ? "loadingRecordings" : "tvMenuNoRecordings"))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .task {
            while !Task.isCancelled {
                do {
                    let recordings = try await api.plannedRecordings()
                    try Task.checkCancellation()
                    entries = recordings.filter(\.isRunning)
                    failed = false
                } catch {
                    guard !Task.isCancelled else { return }
                    entries = nil
                    failed = true
                }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }
}

private struct TVMenuChannels: View {
    @ObservedObject var monitor: Monitor
    let api: API
    let language: AppLanguage
    let query: String
    let watch: (TVChannelRow, Bool) -> Void
    @State private var rows = [TVChannelRow]()
    @State private var events: [String: Programme]?
    @State private var failed = false

    private struct Catalog: Equatable {
        let revision: Int
        let tuners: [String]
        let order: TVChannelOrder
    }

    var body: some View {
        let matches = TVChannelRow.matching(query, in: rows, locale: language.locale)
        TimelineView(.everyMinute) { _ in
            let now = Date()
            LazyVStack(alignment: .leading, spacing: 2) {
                if failed {
                    Text(L10n.text("tvMenuGuideUnavailable")).font(.callout).foregroundStyle(.secondary)
                }
                if matches.isEmpty {
                    Text(L10n.text("noMatchingChannels")).font(.callout).foregroundStyle(.secondary)
                }
                TVChannelSections(monitor: monitor, rows: matches, searching: !query.isEmpty) { row in
                    let event = events?[row.id]
                    let current = event.flatMap { $0.isCurrent(at: now) ? $0 : nil }
                    TVMenuChannelButton(title: row.title(locale: language.locale), event: current,
                                        date: now, loading: events == nil && !failed) { watch(row, $0) }
                        .contextMenu { NewTVWindowButton(monitor: monitor, channel: row.channel) }
                }
            }
        }
        .onChange(of: Catalog(revision: monitor.channelIconRevision, tuners: monitor.tuners.map(\.id),
                              order: monitor.tvChannelOrder), initial: true) { _, catalog in
            rows = catalog.order.sorted(monitor.tvChannelRows(group: ""))
        }
        .task(id: language) {
            events = nil
            failed = false
            while !Task.isCancelled {
                var interval: TimeInterval = 60
                do {
                    let guide = try await api.guideEvents(query: GuideQuery(day: Date(), nowOnly: true), language: language)
                    try Task.checkCancellation()
                    let now = Date()
                    let current = Programme.currentByChannel(guide, at: now)
                    events = current
                    failed = false
                    if let end = current.values.map(\.stop).min() {
                        interval = min(interval, max(1, end - now.timeIntervalSince1970))
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    events = nil
                    failed = true
                }
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
        }
    }
}

private struct TVMenuChannelButton: View {
    let title: String
    let event: Programme?
    let date: Date
    let loading: Bool
    let watch: (Bool) -> Void
    @State private var hovered = false

    var body: some View {
        Button {
            watch((NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.option))
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(event?.title ?? L10n.text(event != nil ? "programmeUntitled" : loading ? "loadingEPG" : "tvMenuNoGuide"))
                        .font(.callout).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 4)
                if let event {
                    Text(L10n.text("minutesRemaining", String(event.remainingMinutes(at: date))))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Image(systemName: "play.fill").font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 4))
        .onHover { hovered = $0 }
        .help([title, event?.title, L10n.text("tvMenuMiniPlayerHint")].compactMap { $0 }.joined(separator: " · "))
        .accessibilityHint(L10n.text("watchLive"))
        .accessibilityAction(named: Text(L10n.text("miniPlayerOpen"))) { watch(true) }
    }
}
