import AppKit
import SwiftUI

@MainActor
final class TVWindows: NSObject, ObservableObject, NSWindowDelegate {
    private weak var fleet: ServerFleet?
    weak var mainPlayer: PlaybackWindow?
    private let defaults: UserDefaults
    private var windows = [TVPlayerWindow]()
    @Published private(set) var sessions = [TVWindowSession]()
    @Published private(set) var focused: TVWindowSession? {
        didSet { updateMediaKeys() }
    }

    private func updateMediaKeys() {
        mainPlayer?.mediaControls.focusTVWindow(focused.flatMap { session in
            guard session.selection != nil else { return nil }
            return .init(target: .timeshift(session.player), title: session.title)
        })
    }

    @Published var exclusiveAudio: Bool {
        didSet {
            defaults.set(exclusiveAudio, forKey: "exclusiveTVAudio")
            guard exclusiveAudio else { return }
            if let source = sessions.last(where: { !$0.muted }) { takeAudio(source) }
        }
    }

    init(fleet: ServerFleet, defaults: UserDefaults = .standard) {
        self.fleet = fleet
        self.defaults = defaults
        exclusiveAudio = defaults.object(forKey: "exclusiveTVAudio") as? Bool ?? true
    }

    struct Saved: Codable {
        let server: String
        let group: String
        let channel: String
        let frame: CGRect
        var mini: Bool? = nil
    }

    private var restoreTask: Task<Void, Never>?

    func saveLayout() {
        restoreTask?.cancel()
        guard defaults.bool(forKey: "restoreTVWindows") else {
            defaults.removeObject(forKey: "tvWindowLayout")
            return
        }
        let saved = sessions.compactMap { session -> Saved? in
            guard let channel = session.selection?.channelID, let window = session.window else { return nil }
            return Saved(server: session.monitor.profileID, group: session.group, channel: channel, frame: window.frame, mini: session.mini)
        }
        defaults.set(try? JSONEncoder().encode(saved), forKey: "tvWindowLayout")
    }

    func restoreLayout() {
        guard defaults.bool(forKey: "restoreTVWindows"),
              let data = defaults.data(forKey: "tvWindowLayout"),
              var pending = try? JSONDecoder().decode([Saved].self, from: data) else { return }
        restoreTask = Task { [weak self] in
            for _ in 0..<45 {
                guard let self, let fleet, !Task.isCancelled, !pending.isEmpty else { return }
                pending.removeAll { item in
                    guard let node = fleet.nodes.first(where: { $0.id == item.server }),
                          node.monitor.connected,
                          let channel = node.monitor.channels.first(where: { $0.uuid == item.channel }),
                          let selection = TVWindowSession.Selection.resolve(channel, on: node.monitor) else { return false }
                    self.open(node.monitor, selection: selection, layout: item)
                    return true
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    func newWindow() {
        guard let monitor = focused?.monitor ?? fleet?.active else { return }
        let current = focused?.selection ?? monitor.programmeChannel.flatMap { TVWindowSession.Selection.resolve($0, on: monitor) }
        open(monitor, selection: current, group: focused?.group)
    }

    func open(_ monitor: Monitor, channel: Channel) {
        guard let selection = TVWindowSession.Selection.resolve(channel, on: monitor) else { return }
        open(monitor, selection: selection)
    }

    func open(_ monitor: Monitor, preview: Preview, tileID: String? = nil) {
        if let tileID, let existing = sessions.first(where: { $0.monitor === monitor && $0.tileID == tileID }) {
            if existing.selection?.preview.path == preview.path {
                reveal(existing)
                return
            }
            existing.releaseTile()
        }
        let channel = ProgrammeSchedule.channel(for: preview, channels: monitor.channels)
        open(monitor, selection: .init(preview, channel: channel), tileID: tileID)
    }

    private func open(_ monitor: Monitor, selection: TVWindowSession.Selection?, tileID: String? = nil, group: String? = nil, layout: Saved? = nil) {
        let session = TVWindowSession(monitor: monitor, selection: selection, tileID: tileID)
        session.group = layout?.group ?? group ?? monitor.tvGroup
        let window = TVPlayerWindow(session: session)
        session.window = window
        window.delegate = self
        window.title = title(for: session)
        if layout?.mini == true { session.toggleMini() }
        if let layout, let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(layout.frame) }) {
            window.setFrame(window.constrainFrameRect(layout.frame, to: screen), display: false)
        } else if let last = windows.last {
            window.cascadeTopLeft(from: NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
        } else { window.center() }
        windows.append(window)
        sessions.append(session)
        session.start()
        reveal(session)
    }

    func title(for session: TVWindowSession) -> String {
        guard let fleet, fleet.hasMultipleServers,
              let node = fleet.nodes.first(where: { $0.monitor === session.monitor }) else { return session.title }
        return session.title + " · " + node.profile.label
    }

    func selectionChanged(_ session: TVWindowSession) {
        session.window?.title = title(for: session)
        if focused === session { updateMediaKeys() }
        objectWillChange.send()
    }

    func reveal(_ session: TVWindowSession) {
        NSApp.activate()
        session.window?.deminiaturize(nil)
        session.window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        focused = (notification.object as? TVPlayerWindow)?.session
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? TVPlayerWindow else { return }
        window.session.numbers.cancel()
        if focused === window.session { focused = nil }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? TVPlayerWindow else { return }
        window.panels.detach()
        window.session.close()
        if focused === window.session { focused = nil }
        sessions.removeAll { $0 === window.session }
        windows.removeAll { $0 === window }
    }

    func close(for monitor: Monitor) {
        for window in windows where window.session.monitor === monitor { window.close() }
    }

    func takeAudio(_ session: TVWindowSession?) {
        guard exclusiveAudio else { return }
        for other in sessions where other !== session && !other.muted { other.setMuted(true) }
        if session != nil, let fleet {
            for node in fleet.nodes {
                if node.monitor.audioID != nil { node.monitor.muteLiveAudio() }
                node.monitor.recordings.silenceForTVWindow()
            }
        }
    }
}

private final class TVPlayerWindow: NSWindow {
    let session: TVWindowSession
    let panels = PlaybackWindow()

    init(session: TVWindowSession) {
        self.session = session
        super.init(contentRect: NSRect(x: 0, y: 0, width: 800, height: 550),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        collectionBehavior = [.fullScreenPrimary]
        contentMinSize = NSSize(width: 440, height: 300)
        // Share full-screen visibility and popovers, while the independent session owns its keys.
        panels.attach(self, handlesKeys: false)
        let host = NSHostingView(rootView: TVWindowView(session: session, monitor: session.monitor,
                                                      playback: session.player, panels: panels))
        host.sizingOptions = []
        contentView = host
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 48, panels.fullScreen { panels.controls.useKeyboard() }
        if event.type == .keyDown, isKeyWindow, attachedSheet == nil,
           (firstResponder as? NSTextView)?.isEditable != true, session.handle(event) { return }
        super.sendEvent(event)
    }
}

struct NewTVWindowButton: View {
    let monitor: Monitor
    let channel: Channel

    var body: some View {
        Button(L10n.text("openInTVWindow")) { monitor.tvWindows?.open(monitor, channel: channel) }
    }
}
