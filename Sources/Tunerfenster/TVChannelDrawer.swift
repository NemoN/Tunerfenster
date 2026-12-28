import AppKit
import SwiftUI

@MainActor
final class TVChannelSearch: ObservableObject {
    @Published var query = ""
    @Published private(set) var focusRequest = UUID()

    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func requestFocus() { focusRequest = UUID() }
}

struct TVChannelRow: Identifiable {
    let channel: Channel
    var id: String { channel.uuid }

    func title(locale: Locale) -> String {
        guard let number = GlobalSearch.channelNumber(channel, locale: locale) else { return channel.name }
        return "\(number) · \(channel.name)"
    }

    static func logoHelp(_ title: String, quality: ChannelPictureQuality?) -> String {
        guard let quality else { return title }
        let words = title.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.uppercased() == quality.rawValue }) { return title }
        return "\(title) · \(quality.rawValue)"
    }

    static func matching(_ term: String, in rows: [Self], locale: Locale = L10n.language.locale) -> [Self] {
        guard !term.isEmpty else { return rows }
        return rows.filter { GlobalSearch.matches($0.channel, term: term, locale: locale) }
    }

    private var sortNumber: Double {
        guard let number = channel.number, number.isFinite, number > 0 else { return .infinity }
        return number
    }

    static func byNumber(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.sortNumber != rhs.sortNumber { return lhs.sortNumber < rhs.sortNumber }
        return byName(lhs, rhs)
    }

    static func byName(_ lhs: Self, _ rhs: Self) -> Bool {
        let comparison = lhs.channel.name.localizedStandardCompare(rhs.channel.name)
        if comparison != .orderedSame { return comparison == .orderedAscending }
        if lhs.sortNumber != rhs.sortNumber { return lhs.sortNumber < rhs.sortNumber }
        return lhs.id < rhs.id
    }

    static func rows(channels: [Channel], choices: [StreamChoice], group: String, tuners: [Tuner]) -> [Self] {
        let playableServices = Set(choices.lazy.filter { choice in
            choice.mapped && choice.channelID == nil && tuners.contains { choice.matches(input: $0.input) }
        }.map(\.id))
        let playableChannels = Set(choices.lazy.filter { choice in tuners.contains { choice.matches(input: $0.input) } }.compactMap(\.channelID))
        return channels.compactMap { channel -> Self? in
            guard channel.enabled != false, group.isEmpty || channel.tags?.contains(group) == true,
                  playableChannels.contains(channel.uuid) || channel.services?.contains(where: playableServices.contains) == true else { return nil }
            return Self(channel: channel)
        }.sorted(by: byNumber)
    }
}

struct TVChannelDrawerPlacement: Equatable {
    enum Side: String { case left, right }

    static let idealWidth: CGFloat = 248
    static let logoWidth: CGFloat = 76
    static let listInset: CGFloat = 8
    static let logoListInset: CGFloat = 6
    static let logosOnlyWidth = logoWidth + 2 * listInset
    private static let minimumWidth: CGFloat = 200
    private static let screenInset: CGFloat = 8
    private static let verticalInset: CGFloat = 68
    let side: Side
    let frame: NSRect

    static func fitting(parent: NSRect, visible: NSRect, side: Side, logosOnly: Bool = false) -> Self? {
        let available = side == .left ? parent.minX - visible.minX : visible.maxX - parent.maxX
        let width = floor(min(logosOnly ? logosOnlyWidth : idealWidth, available - screenInset))
        let bottom = max(parent.minY + verticalInset, visible.minY + screenInset)
        let top = min(parent.maxY - verticalInset, visible.maxY - screenInset)
        let height = top - bottom
        guard width >= (logosOnly ? logosOnlyWidth : minimumWidth), height >= 190 else { return nil }
        let x = side == .left ? parent.minX - width : parent.maxX
        return Self(side: side, frame: NSRect(x: x, y: bottom, width: width, height: height))
    }

    static func opening(parent: NSRect, visible: NSRect, side: Side, logosOnly: Bool = false)
        -> (parentFrame: NSRect, placement: Self)? {
        if let placement = fitting(parent: parent, visible: visible, side: side, logosOnly: logosOnly) {
            return (parent, placement)
        }
        let clearance = (logosOnly ? logosOnlyWidth : minimumWidth) + screenInset
        var shifted = parent
        shifted.origin.x = side == .left ? visible.minX + clearance : visible.maxX - clearance - parent.width
        guard shifted.minX >= visible.minX, shifted.maxX <= visible.maxX,
              let placement = fitting(parent: shifted, visible: visible, side: side, logosOnly: logosOnly) else { return nil }
        return (shifted, placement)
    }
}

@MainActor
final class TVChannelDrawer: ObservableObject {
    let channelSearch = TVChannelSearch()
    @Published private(set) var side: TVChannelDrawerPlacement.Side?
    var isOpen: Bool { panel != nil }
    var savedSide: TVChannelDrawerPlacement.Side? {
        defaults.string(forKey: Self.sideKey).flatMap(TVChannelDrawerPlacement.Side.init(rawValue:))
    }
    static let preferredSideKey = "tvChannelListPreferredSide"
    private static let sideKey = "tvChannelDrawerSide"
    private let defaults: UserDefaults
    private var panel: DrawerPanel?
    private var logosOnly = false
    private var automaticShift: (originalOrigin: NSPoint, shiftedFrame: NSRect)?
    private var observers = [NSObjectProtocol]()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func localize() { panel?.title = L10n.text("tvChannelGroup") }

    func owns(_ window: NSWindow?) -> Bool { panel != nil && panel === window }

    func open(attachedTo parent: NSWindow, on requestedSide: TVChannelDrawerPlacement.Side, playbackWindow: PlaybackWindow,
              monitor: Monitor, serverID: String, logosOnly: Bool = false, takeFocus: Bool = true) -> Bool {
        guard panel == nil, let screen = parent.screen,
              let opening = TVChannelDrawerPlacement.opening(parent: parent.frame, visible: screen.visibleFrame,
                                                              side: requestedSide, logosOnly: logosOnly) else { return false }
        let placement = opening.placement
        let originalOrigin = parent.frame.origin
        if originalOrigin != opening.parentFrame.origin {
            parent.setFrameOrigin(opening.parentFrame.origin)
            automaticShift = (originalOrigin, parent.frame)
        }

        let panel = DrawerPanel(contentRect: placement.frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isExcludedFromWindowsMenu = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.title = L10n.text("tvChannelGroup")

        let host = NSHostingView(rootView: TVChannelGroupView(monitor: monitor, channelSearch: channelSearch,
                                                            serverID: serverID, side: placement.side,
                                                            logosOnly: logosOnly) { [weak self] in
            self?.dismiss()
        }.environmentObject(playbackWindow).modifier(WindowAppearance()))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        self.logosOnly = logosOnly
        side = placement.side

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let offset = placement.side == .left ? placement.frame.width : -placement.frame.width
        panel.setFrame(reduceMotion ? placement.frame : placement.frame.offsetBy(dx: offset, dy: 0), display: true)
        parent.addChildWindow(panel, ordered: .below)
        if takeFocus { panel.makeKey() }
        if !reduceMotion { panel.setFrame(placement.frame, display: true, animate: true) }

        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self, weak parent] _ in
                MainActor.assumeIsolated {
                    if let parent { self?.reposition(at: parent) }
                }
            })
        }
        for name in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(restoreFocus: false) }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self, weak parent] _ in
            MainActor.assumeIsolated {
                if let parent { self?.reposition(at: parent) }
            }
        })
        defaults.set(requestedSide.rawValue, forKey: Self.preferredSideKey)
        defaults.set(requestedSide.rawValue, forKey: Self.sideKey)
        return true
    }

    func dismiss() {
        defaults.removeObject(forKey: Self.sideKey)
        close()
    }

    func close(restoreFocus: Bool = true) {
        guard let panel else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        let parent = panel.parent
        let restoreFocus = restoreFocus && panel.isKeyWindow && NSApp.isActive
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
        if let parent, let shift = automaticShift, parent.frame == shift.shiftedFrame {
            parent.setFrameOrigin(shift.originalOrigin)
        }
        automaticShift = nil
        side = nil
        if restoreFocus, parent?.isVisible == true { parent?.makeKey() }
    }

    private func reposition(at parent: NSWindow) {
        guard let panel, let side else { return }
        guard let screen = parent.screen,
              let placement = TVChannelDrawerPlacement.fitting(parent: parent.frame, visible: screen.visibleFrame, side: side,
                                                               logosOnly: logosOnly) else {
            close()
            return
        }
        if panel.frame != placement.frame { panel.setFrame(placement.frame, display: true) }
    }

    private final class DrawerPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.18 }
    }
}

struct TVChannelGroupButton: View {
    @ObservedObject private var language = LanguageStore.shared
    @AppStorage(ChannelDisplayPreferences.tvDrawerLogosOnly) private var logosOnly = false
    @ObservedObject var monitor: Monitor
    let serverID: String
    let playbackWindow: PlaybackWindow
    @State private var showingPopover = false

    var body: some View {
        Button { showingPopover.toggle() } label: {
            Image(systemName: "line.3.horizontal.decrease").frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help(L10n.text("tvChannelGroup"))
        .accessibilityLabel(L10n.text("tvChannelGroup"))
        .accessibilityIdentifier("tvChannelGroupButton")
        .accessibilityAddTraits(showingPopover ? .isSelected : [])
        .popover(isPresented: $showingPopover, arrowEdge: .top) {
            TVChannelGroupView(monitor: monitor, serverID: serverID, logosOnly: logosOnly) { showingPopover = false }
                .frame(width: logosOnly ? TVChannelDrawerPlacement.logosOnlyWidth : TVChannelDrawerPlacement.idealWidth, height: 320)
                .environmentObject(playbackWindow)
                .playbackPanel()
        }
        .onChange(of: showingPopover) { _, shown in playbackWindow.controls.interact(shown) }
        .onChange(of: serverID) { _, _ in showingPopover = false }
        .onDisappear { if showingPopover { playbackWindow.controls.interact(false) } }
    }
}

struct TVChannelGroupView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject private var channelSearch: TVChannelSearch
    @ObservedObject private var language = LanguageStore.shared
    @State private var failedLogos = Set<String>()
    let serverID: String
    let side: TVChannelDrawerPlacement.Side?
    let logosOnly: Bool
    let close: () -> Void
    @State private var tags: [GuideTag]?
    private var group: String {
        get { monitor.tvGroup }
        nonmutating set { monitor.tvGroup = newValue }
    }
    @AppStorage(BrowserListStyle.key) private var listStyle = BrowserListStyle.automatic
    @State private var listSize = CGSize.zero
    @State private var currentEvents = [String: Programme]()
    private var compactRows: Bool { listStyle.compact(width: listSize.width, height: listSize.height, minimumWidth: 230) }
    @State private var loadFailed = false
    @State private var reload = UUID()

    init(monitor: Monitor, channelSearch: TVChannelSearch? = nil, serverID: String, side: TVChannelDrawerPlacement.Side? = nil,
         logosOnly: Bool, close: @escaping () -> Void) {
        self.monitor = monitor
        self.channelSearch = channelSearch ?? TVChannelSearch()
        self.serverID = serverID
        self.side = side
        self.logosOnly = logosOnly
        self.close = close
    }

    private var shape: UnevenRoundedRectangle {
        let left: CGFloat = side == .left ? 14 : 0
        let right: CGFloat = side == .right ? 14 : 0
        return UnevenRoundedRectangle(topLeadingRadius: left, bottomLeadingRadius: left,
                                     bottomTrailingRadius: right, topTrailingRadius: right)
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, logosOnly ? 8 : 12).padding(.vertical, 10)
            Divider()
            if loadFailed, tags == nil {
                VStack(spacing: 8) {
                    Text(L10n.text("tvChannelGroupsUnavailable"))
                        .font(.callout).multilineTextAlignment(.center)
                    Button { reload = UUID() } label: {
                        if logosOnly { Image(systemName: "arrow.clockwise") }
                        else { Text(L10n.text("tvChannelGroupsRetry")) }
                    }
                    .help(L10n.text("tvChannelGroupsRetry"))
                    .accessibilityLabel(L10n.text("tvChannelGroupsRetry"))
                }
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tags == nil {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let tuner = monitor.tuners.first(where: { $0.id == monitor.focusedID }) {
                channelList(for: tuner)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { listSize = $0 }
            }
        }
        .background(side == nil ? Color.clear : Color(nsColor: WorkspacePalette.panel))
        .clipShape(shape)
        .liveListings(api: !compactRows && !logosOnly && monitor.connected ? monitor.programmeAPI : nil,
                      language: L10n.language, events: $currentEvents)
        .task(id: Request(connected: monitor.connected, catalogRevision: monitor.channelIconRevision, reload: reload)) {
            await loadGroups()
        }
    }

    private var header: some View {
        HStack(spacing: logosOnly ? 0 : 8) {
            if let tags, !tags.isEmpty {
                if logosOnly {
                    let groupName = tags.first(where: { $0.key == group })?.displayName ?? L10n.text("guideAllChannels")
                    Menu {
                        groupPicker(tags).pickerStyle(.inline)
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease").frame(width: 22, height: 22)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help(groupName)
                    .accessibilityLabel(L10n.text("tvChannelGroup"))
                    .accessibilityValue(groupName)
                } else {
                    groupPicker(tags).labelsHidden()
                }
            } else if logosOnly {
                Color.clear.frame(width: 22, height: 22)
            } else {
                Text(L10n.text(tags == nil ? "tvChannelGroup" : "guideAllChannels")).font(.headline)
            }
            Spacer(minLength: 0)
            if logosOnly {
                TVChannelOrderMenu(monitor: monitor) {
                    Image(systemName: monitor.tvChannelOrder.symbol).frame(width: 22, height: 22)
                }
                .menuIndicator(.hidden)
                .disabled(!monitor.connected || monitor.paused)
                Spacer(minLength: 0)
            }
            Button(action: close) { Image(systemName: "xmark").frame(width: 22, height: 22) }
                .buttonStyle(.borderless)
                .help(L10n.text("close")).accessibilityLabel(L10n.text("close"))
        }
    }

    private func groupPicker(_ tags: [GuideTag]) -> some View {
        Picker(L10n.text("tvChannelGroup"), selection: Binding(get: { group }, set: { value in
            group = value
            GuideGroupPreferences.save(value, serverID: serverID)
        })) {
            ForEach(tags.filter(\.isFavorites)) { Text($0.displayName).tag($0.key) }
            Text(L10n.text("guideAllChannels")).tag("")
            ForEach(tags.filter { !$0.isFavorites }) { Text($0.displayName).tag($0.key) }
        }
    }

    private func channelList(for tuner: Tuner) -> some View {
        let locale = language.language.locale
        let catalogRows = TVChannelRow.matching(channelSearch.term, in: monitor.tvListRows, locale: locale)
        let rows = logosOnly ? catalogRows.filter { row in
            row.channel.hasLogoReference && !failedLogos.contains(logoRequest(for: row.channel))
        } : catalogRows
        let current = monitor.channel(for: tuner)?.uuid
        return Group {
            if rows.isEmpty {
                Text(L10n.text("noMatchingChannels")).font(.callout).foregroundStyle(.secondary)
                    .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            TVChannelSections(monitor: monitor, rows: rows, searching: !channelSearch.term.isEmpty,
                                              compact: logosOnly, showsOrderMenu: !logosOnly) { row in
                                let active = current == row.id
                                ChannelQualityContent(channel: row.channel, api: monitor.programmeAPI, revision: monitor.channelIconRevision) { quality in
                                    TVChannelRowButton(compact: compactRows, event: currentEvents[row.id], quality: quality, monitor: monitor, channel: row.channel, title: row.title(locale: locale),
                                                       active: active, logosOnly: logosOnly,
                                                       logoRequest: logoRequest(for: row.channel), missingLogo: { failedLogos.insert($0) }) {
                                        if !active { monitor.playTVChannel(row.channel) }
                                    }
                                    .channelActions(monitor: monitor, channel: row.channel)
                                }
                            }
                        }
                        .padding(.horizontal, logosOnly ? TVChannelDrawerPlacement.logoListInset : TVChannelDrawerPlacement.listInset)
                        .padding(.vertical, 6)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: catalogRows.map(\.id), initial: true) { _, _ in
                        let ids = rows.map(\.id)
                        if let current, ids.contains(current) { scroll.scrollTo(current, anchor: .center) }
                        else if let first = ids.first { scroll.scrollTo(first, anchor: .top) }
                    }
                }
                .id(logosOnly)
                .disabled(!monitor.connected || monitor.paused)
            }
        }
    }

    private func logoRequest(for channel: Channel) -> String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username,
         channel.uuid, channel.icon_public_url ?? "", String(monitor.channelIconRevision),
         monitor.connected ? "online" : "offline"].joined(separator: "\n")
    }

    private func loadGroups() async {
        loadFailed = false
        guard monitor.connected, let api = monitor.programmeAPI else {
            loadFailed = true
            return
        }
        do {
            let loaded = monitor.channelLibrary.tags + (try await api.guideTags())
            guard !Task.isCancelled else { return }
            group = GuideGroupPreferences.selected(serverID: serverID, tags: loaded)
            tags = loaded
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private struct Request: Equatable {
        let connected: Bool
        let catalogRevision: Int
        let reload: UUID
    }
}

private struct TVChannelRowButton: View {
    @Environment(\.workspaceAccent) private var accent
    let compact: Bool
    let event: Programme?
    let quality: ChannelPictureQuality?
    let monitor: Monitor
    let channel: Channel
    let title: String
    let active: Bool
    let logosOnly: Bool
    let logoRequest: String
    let missingLogo: (String) -> Void
    let action: () -> Void
    @State private var logo: (key: String, image: NSImage)?

    var body: some View {
        let image = logo?.key == logoRequest ? logo?.image : nil
        Group {
            if logosOnly && image == nil {
                Color.clear.frame(height: compact ? 32 : 50).accessibilityHidden(true)
            } else {
                Button(action: action) {
                    label(image)
                        .padding(.horizontal, logosOnly ? 0 : 7).padding(.vertical, logosOnly ? 0 : 3)
                        .background(active && !logosOnly ? Color(nsColor: accent.workspace.selection) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(quality?.rawValue ?? "")
                .accessibilityAddTraits(active ? .isSelected : [])
                .help(logosOnly ? TVChannelRow.logoHelp(title, quality: quality) : title)
            }
        }
        .task(id: logoRequest) {
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            if let image { logo = (logoRequest, image) }
            else if channel.hasLogoReference { missingLogo(logoRequest) }
        }
    }

    private func label(_ image: NSImage?) -> some View {
        Group {
            if logosOnly, let image {
                TVChannelLogo(image: image, active: active, compact: compact)
            } else {
                HStack(spacing: 8) {
                    ZStack {
                        if let image { artwork(image) }
                    }
                    .frame(width: TVChannelDrawerPlacement.logoWidth, height: compact ? 26 : 44)
                    .overlay(alignment: .bottomTrailing) { if let quality { ChannelQualityBadge(quality: quality) } }
                    VStack(alignment: .leading, spacing: 3) {
                        if !compact, let event, event.isCurrent(at: Date()), !event.imageReferences.isEmpty {
                            ProgrammeThumbnail(api: monitor.programmeAPI, references: event.imageReferences, width: 70)
                        }
                        name
                        if !compact, let event, event.isCurrent(at: Date()), let title = event.title {
                            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    if active {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold)).foregroundStyle(Color(nsColor: accent.workspace.link))
                            .frame(width: 14).accessibilityHidden(true)
                    }
                }
            }
        }
        .frame(minHeight: compact ? 26 : 44)
    }

    private var name: some View {
        Text(title).font(.callout.weight(active ? .semibold : .regular)).lineLimit(compact ? 1 : 2)
    }

    private func artwork(_ image: NSImage) -> some View {
        ChannelLogoArtwork(image: image).frame(width: TVChannelDrawerPlacement.logoWidth, height: compact ? 26 : 44).accessibilityHidden(true)
    }
}

extension Array where Element == TVChannelRow {
    func adjacentChannel(_ id: String?, _ direction: Int) -> Channel? {
        guard !isEmpty, direction != 0 else { return nil }
        guard let index = firstIndex(where: { $0.id == id }) else {
            return (direction > 0 ? first : last)?.channel
        }
        guard count > 1 else { return nil }
        return self[(index + (direction > 0 ? 1 : -1) + count) % count].channel
    }
}
