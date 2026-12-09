import SwiftUI
import AppKit

private enum TrackMenuKind {
    case audio, subtitles

    // A menu command outside the range of VLC track identifiers.
    private static let settingsID = Int32.min

    @MainActor func options(_ playback: Playback) -> [PlaybackTrack] {
        if self == .audio { return playback.audioTracks }
        return playback.subtitleTracks + [PlaybackTrack(id: Self.settingsID, name: L10n.text("useSubtitleSettings"))]
    }

    @MainActor func choose(_ track: PlaybackTrack, in playback: Playback) {
        if self == .subtitles && track.id == Self.settingsID { playback.useSubtitleSettings() }
        else { playback.chooseTrack(track, subtitles: self == .subtitles) }
    }
}

private struct TrackRowFrames: PreferenceKey {
    static var defaultValue: [Int32: CGRect] = [:]
    static func reduce(value: inout [Int32: CGRect], nextValue: () -> [Int32: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private final class TrackMenuBackdrop: NSView {
    var dismiss: () -> Void = {}
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { dismiss() }
    override func rightMouseDown(with event: NSEvent) { dismiss() }
}

@MainActor
private final class TrackMenuPresenter: ObservableObject {
    weak var audioAnchor: NSView?
    weak var subtitleAnchor: NSView?
    @Published var highlightedID: Int32?
    var rowFrames: [Int32: CGRect] = [:]
    private var pressedID: Int32?
    private var backdrop: TrackMenuBackdrop?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var observers = [NSObjectProtocol]()
    private weak var controller: PlaybackWindow?

    func show(_ kind: TrackMenuKind, playback: Playback, controller: PlaybackWindow, colorScheme: ColorScheme) {
        if backdrop != nil { close(); return }
        guard let anchor = kind == .audio ? audioAnchor : subtitleAnchor,
              let window = anchor.window, let content = window.contentView else { return }
        let tracks = kind.options(playback)
        guard !tracks.isEmpty else { return }

        let backdrop = TrackMenuBackdrop(frame: content.bounds)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.dismiss = { [weak self] in self?.close() }
        content.addSubview(backdrop, positioned: .above, relativeTo: nil)
        let anchorFrame = backdrop.convert(anchor.bounds, from: anchor)
        let inset: CGFloat = 8
        let font = NSFont.systemFont(ofSize: 12, weight: .regular)
        let titles = PlaybackTrackLabels.titles(tracks, subtitles: kind == .subtitles, language: L10n.language)
        let textWidth = tracks.map { track in
            let title = titles[track.id] ?? track.name
            return (title as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        let width = min(ceil(textWidth * 1.15) + 44, max(1, backdrop.bounds.width - 2 * inset))
        let availableHeight = max(1, anchorFrame.minY - 2 * inset)
        let height = min(CGFloat(tracks.count) * 28 + 8, 280, availableHeight)
        let x = min(max(inset, anchorFrame.maxX - width), max(inset, backdrop.bounds.width - width - inset))
        let y = max(inset, anchorFrame.minY - height - 4)
        let selected = kind == .audio ? playback.selectedAudioTrack : playback.selectedSubtitleTrack
        highlightedID = tracks.contains(where: { $0.id == selected }) ? selected : tracks.first?.id
        let list = TrackMenuList(playback: playback, presenter: self, kind: kind, colorScheme: colorScheme) { [weak self] in self?.close() }
        let host = NSHostingView(rootView: list)
        host.frame = NSRect(x: x, y: y, width: width, height: height)
        host.autoresizingMask = []
        backdrop.addSubview(host)
        self.backdrop = backdrop
        self.controller = controller
        controller.panelOpened()
        if controller.fullScreen { controller.controls.interact(true) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window, weak playback] event in
            guard event.window === window, let self, let playback,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
            return MainActor.assumeIsolated {
                let currentTracks = kind.options(playback)
                switch event.keyCode {
                case 53:
                    self.close(); return nil
                case 125, 126:
                    guard !currentTracks.isEmpty else { return nil }
                    let current = currentTracks.firstIndex(where: { $0.id == self.highlightedID }) ?? 0
                    let next = max(0, min(currentTracks.count - 1, current + (event.keyCode == 125 ? 1 : -1)))
                    self.highlightedID = currentTracks[next].id
                    return nil
                case 36, 76, 49:
                    if let track = currentTracks.first(where: { $0.id == self.highlightedID }) {
                        kind.choose(track, in: playback)
                        self.close()
                    }
                    return nil
                default: return event
                }
            }
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self, weak window, weak backdrop, weak host, weak playback] event in
            guard let window, event.window === window, let self, let backdrop, let host, let playback else { return event }
            let point = backdrop.convert(event.locationInWindow, from: nil)
            let handled = MainActor.assumeIsolated {
                guard host.frame.contains(point) else {
                    guard event.type != .leftMouseUp else { return false }
                    let clickedTrackButton = event.type == .leftMouseDown &&
                        [self.audioAnchor, self.subtitleAnchor].contains { anchor in
                            guard let anchor, anchor.window === window else { return false }
                            return backdrop.convert(anchor.bounds, from: anchor).contains(point)
                        }
                    self.close()
                    return clickedTrackButton
                }
                guard event.type != .rightMouseDown else { return false }
                let local = CGPoint(x: point.x - host.frame.minX, y: point.y - host.frame.minY)
                let hit = self.rowFrames.first(where: { $0.value.contains(local) })?.key
                if event.type == .leftMouseDown {
                    self.pressedID = hit
                } else {
                    if let hit, hit == self.pressedID {
                        let currentTracks = kind.options(playback)
                        if let track = currentTracks.first(where: { $0.id == hit }) {
                            kind.choose(track, in: playback)
                            self.close()
                        }
                    }
                    self.pressedID = nil
                }
                return true
            }
            return handled ? nil : event
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    func close() {
        guard backdrop != nil else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        backdrop?.removeFromSuperview()
        backdrop = nil
        rowFrames = [:]
        pressedID = nil
        highlightedID = nil
        if let controller {
            controller.panelClosed()
            if controller.fullScreen { controller.controls.interact(false) }
        }
        controller = nil
    }
}

private struct TrackMenuList: View {
    @ObservedObject var playback: Playback
    @ObservedObject var presenter: TrackMenuPresenter
    let kind: TrackMenuKind
    let colorScheme: ColorScheme
    let dismiss: () -> Void
    private var tracks: [PlaybackTrack] { kind.options(playback) }
    private var selected: Int32 { kind == .audio ? playback.selectedAudioTrack : playback.selectedSubtitleTrack }
    private var titles: [Int32: String] { PlaybackTrackLabels.titles(tracks, subtitles: kind == .subtitles, language: L10n.language) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(tracks) { track in
                        TrackMenuRow(title: titles[track.id] ?? track.name, selected: selected == track.id,
                                     highlighted: presenter.highlightedID == track.id) {
                            kind.choose(track, in: playback)
                            dismiss()
                        }
                        .background(GeometryReader { geometry in
                            Color.clear.preference(key: TrackRowFrames.self, value: [track.id: geometry.frame(in: .named("trackMenu"))])
                        })
                        .id(track.id)
                    }
                }.padding(.vertical, 4)
            }
            .onChange(of: presenter.highlightedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .coordinateSpace(name: "trackMenu")
        .onPreferenceChange(TrackRowFrames.self) { presenter.rowFrames = $0 }
        .background(Color.black)
        .foregroundStyle(Color.white)
        .environment(\.colorScheme, colorScheme)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text(kind == .audio ? "audioTracks" : "subtitleTracks"))
    }
}

private struct TrackMenuRow: View {
    let title: String
    let selected: Bool
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").opacity(selected ? 1 : 0).frame(width: 14)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: .regular))
            .padding(.horizontal, 10).frame(height: 28)
            .contentShape(Rectangle())
            .background(hovering || highlighted ? Color.accentColor.opacity(0.25) : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PlaybackTrackMenu: View {
    @ObservedObject var playback: Playback
    @ObservedObject private var language = LanguageStore.shared
    @EnvironmentObject private var window: PlaybackWindow
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var presenter = TrackMenuPresenter()
    var compact = false
    var live = false
    private var controlHeight: CGFloat { compact ? 18 : 28 }

    var body: some View {
        HStack(spacing: 4) {
            Button { presenter.show(.audio, playback: playback, controller: window, colorScheme: colorScheme) } label: {
                Image(systemName: "waveform")
                    .foregroundStyle(playback.usesAlternateAudioTrack ? ThemeColors.active : Color.primary)
                    .frame(width: 24, height: controlHeight)
            }
            .frame(width: 28, height: controlHeight)
            .background(WindowAnchor { presenter.audioAnchor = $0 })
            .help(L10n.text("audioTracks"))
            .accessibilityLabel(L10n.text("audioTracks"))
            .accessibilityValue(PlaybackTrackLabels.titles(playback.audioTracks, subtitles: false, language: language.language)[playback.selectedAudioTrack] ?? "")
            .disabled(playback.audioTracks.isEmpty)

            Button { presenter.show(.subtitles, playback: playback, controller: window, colorScheme: colorScheme) } label: {
                Image(systemName: "captions.bubble")
                    .foregroundStyle(playback.selectedSubtitleTrack >= 0 ? ThemeColors.active : Color.primary)
                    .frame(width: 24, height: controlHeight)
            }
            .frame(width: 28, height: controlHeight)
            .background(WindowAnchor { presenter.subtitleAnchor = $0 })
            .help(L10n.text("subtitleTracks"))
            .accessibilityLabel(L10n.text("subtitleTracks"))
            .accessibilityValue(PlaybackTrackLabels.titles(playback.subtitleTracks, subtitles: true, language: language.language)[playback.selectedSubtitleTrack] ?? "")
            .disabled(playback.subtitleTracks.isEmpty || playback.teletext != nil)

            if live && playback.hasTeletext {
                Button {
                    if playback.teletext == nil { window.focusVideoInput() }
                    playback.toggleTeletext()
                } label: {
                    Text(verbatim: "TXT").font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(playback.teletext != nil ? ThemeColors.active : Color.primary)
                        .frame(width: 28, height: controlHeight)
                }
                .help(L10n.text("trackTeletext"))
                .accessibilityLabel(L10n.text("trackTeletext"))
                .accessibilityAddTraits(playback.teletext != nil ? .isSelected : [])
            }
        }
        .fixedSize()
        .task(id: playback.streamRevision) {
            presenter.close()
            while !Task.isCancelled {
                if !playback.pollsTracks { await playback.updateTracks(live: live) }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
        .onDisappear { presenter.close() }
    }
}
