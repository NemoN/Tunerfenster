import SwiftUI
import AppKit
import Combine

/// Observes the SwiftUI-owned window without replacing its delegate.
@MainActor
final class PlaybackWindow: ObservableObject {
    private struct MiniPlayerSession: Codable {
        let serverScope: String
        let tunerID: String
    }

    private static let miniPlayerSessionKey = "liveMiniPlayerSession"
    struct LiveContext: Equatable {
        let playback: Playback?
        let mode: ViewingMode

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.playback === rhs.playback && lhs.mode == rhs.mode
        }
    }

    struct ChannelDrawerContext: Equatable {
        let monitor: Monitor
        let serverID: String
        let logosOnly: Bool

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.monitor === rhs.monitor && lhs.serverID == rhs.serverID && lhs.logosOnly == rhs.logosOnly
        }
    }

    @Published private(set) var fullScreen = false
    @Published private(set) var miniPlayer: MiniPlayerPanel?
    let controls = PlaybackControlsVisibility()
    let mediaControls = MediaPlaybackControls()
    let channelNumberEntry = ChannelNumberEntry()
    weak var numberMonitor: Monitor?
    var keyboardTarget: PlayerTransportTarget?
    let channelDrawer: TVChannelDrawer
    private let defaults: UserDefaults
    private var pendingMiniPlayerSession: MiniPlayerSession?
    private var afterFullScreenExit: (() -> Void)?
    private weak var miniPlayerRestoreFleet: ServerFleet?
    private var miniPlayerRestoreObserver: AnyCancellable?
    private var channelDrawerContext: ChannelDrawerContext?
    private var waitingForVisibleWindow = false
    private weak var window: NSWindow?
    private var notifications = [NSObjectProtocol]()
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var acceptedMouseMovement = false
    private var transitioning = false
    // A nested SwiftUI popover can leave the player as the key window.
    // In that case Escape still belongs to the frontmost panel.
    private var panels: [(id: UUID?, presentation: Binding<Bool>?)] = []
    private var openPanels: Int { panels.count }
    private var trackingMenus = 0
    private var windowAppearance: (color: NSColor, opaque: Bool, transparentTitle: Bool, title: NSWindow.TitleVisibility)?
    private var videoFullScreen: (frame: NSRect, style: NSWindow.StyleMask, shadow: Bool,
                                  presentation: NSApplication.PresentationOptions, toolbar: NSToolbar?)?
    var focused = false
    var videoAvailable = false
    var blocked = false
    var leaveZoom: () -> Void = {}
    var previousChannel: () -> Bool = { false }
    var switchChannel: (Int) -> Void = { _ in }
    var toggleMute: () -> Void = {}
    private weak var livePlayback: (any LiveTeletextTarget)?
    private var viewingMode: ViewingMode = .mosaic

    func setLiveContext(_ context: LiveContext, keepingMiniPlayer: Bool = false) {
        let previousMode = viewingMode
        if context.mode != previousMode || context.playback !== livePlayback { channelNumberEntry.cancel() }
        viewingMode = context.mode
        if !keepingMiniPlayer, previousMode != viewingMode, let miniPlayer, miniPlayer.playback === context.playback {
            if viewingMode == .epg { revealMainWindow() }
            else if previousMode == .epg { returnFromMiniPlayer() }
        }
        setLivePlayback(context.playback)
    }

    func setLivePlayback(_ playback: (any LiveTeletextTarget)?) {
        guard livePlayback !== playback else { return }
        livePlayback?.closeTeletext()
        livePlayback = playback
        if let miniPlayer, miniPlayer.playback !== playback {
            let monitor = miniPlayer.monitor, frame = miniPlayer.windowedFrame
            endMiniPlayer()
            if let id = monitor.focusedID, let tuner = monitor.tuners.first(where: { $0.id == id }),
               monitor.player(for: id) === playback {
                openMiniPlayer(monitor: monitor, tuner: tuner)
                self.miniPlayer?.setFrame(frame, display: true)
                if self.miniPlayer != nil { return }
            }
            if NSApp.isActive { window?.deminiaturize(nil) }
        }
    }

    func openMiniPlayer(monitor: Monitor, tuner: Tuner) {
        guard monitor.viewingMode == .tv, monitor.focusedID == tuner.id else { return }
        showMiniPlayer(monitor: monitor, tuner: tuner, minimizeMainWindow: true)
    }

    var canOpenMenuMiniPlayer: Bool {
        guard let window else { return false }
        return canChangeFullScreen(in: window) && window.screen != nil
    }

    func closeMenuMiniPlayer() {
        afterFullScreenExit = nil
        forgetMiniPlayerSession()
        endMiniPlayer()
    }

    func openMenuMiniPlayer(on monitor: Monitor) -> Bool {
        guard canOpenMenuMiniPlayer, let window, monitor.viewingMode == .tv, monitor.connected, !monitor.paused,
              let id = monitor.focusedID, let tuner = monitor.tuners.first(where: { $0.id == id }),
              let path = monitor.preview(for: tuner)?.path else { return false }
        let player = monitor.player(for: id)
        if miniPlayer?.playback !== player { endMiniPlayer() }
        setLiveContext(.init(playback: player, mode: .tv), keepingMiniPlayer: true)
        if let miniPlayer {
            miniPlayer.leaveVideoFullScreen()
            miniPlayer.orderFront(nil)
            if !window.isMiniaturized { window.miniaturize(nil) }
            return true
        }
        if videoFullScreen != nil { restoreVideoFullScreen() }
        if window.styleMask.contains(.fullScreen) {
            afterFullScreenExit = { [weak self, weak monitor] in
                guard let self, let monitor, monitor.focusedID == id, monitor.preview(for: tuner)?.path == path,
                      self.livePlayback === player else { return }
                self.openMiniPlayer(monitor: monitor, tuner: tuner)
            }
            window.toggleFullScreen(nil)
            return true
        }
        openMiniPlayer(monitor: monitor, tuner: tuner)
        return miniPlayer != nil
    }

    private func showMiniPlayer(monitor: Monitor, tuner: Tuner, minimizeMainWindow: Bool) {
        guard miniPlayer == nil, !fullScreen, let window, canChangeFullScreen(in: window), let screen = window.screen,
              monitor.connected, !monitor.paused, monitor.preview(for: tuner) != nil else { return }
        channelDrawer.close(restoreFocus: false)
        monitor.player(for: tuner.id).closeTeletext()
        let panel = MiniPlayerPanel(monitor: monitor, tuner: tuner, screen: screen, numberEntry: channelNumberEntry, returnToTV: { [weak self] in
            self?.returnFromMiniPlayer()
        }, toggleFullScreen: { [weak self] in
            self?.toggleMiniPlayerFullScreen()
        })
        miniPlayer = panel
        stopRestoringMiniPlayer()
        if let scope = SelectionStore.scope(for: monitor.connection),
           let data = try? JSONEncoder().encode(MiniPlayerSession(serverScope: scope, tunerID: tuner.id)) {
            defaults.set(data, forKey: Self.miniPlayerSessionKey)
        }
        panel.orderFront(nil)
        if minimizeMainWindow { window.miniaturize(nil) }
    }

    func restoreMiniPlayer(using fleet: ServerFleet) {
        guard pendingMiniPlayerSession != nil, miniPlayerRestoreObserver == nil else { return }
        miniPlayerRestoreFleet = fleet
        miniPlayerRestoreObserver = fleet.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.restoreMiniPlayerIfReady() }
        restoreMiniPlayerIfReady()
    }

    private func restoreMiniPlayerIfReady() {
        guard let session = pendingMiniPlayerSession, let fleet = miniPlayerRestoreFleet, fleet.ready,
              let window, window.isVisible || window.isMiniaturized,
              canChangeFullScreen(in: window), !fullScreen else { return }
        let mode = fleet.active.viewingMode
        guard mode == .tv || mode == .epg,
              let node = fleet.nodes.first(where: { node in
                  let profile = node.profile
                  let connection = Connection(address: profile.address, username: profile.username, password: "", auth: profile.auth)
                  return SelectionStore.scope(for: connection) == session.serverScope
              }), mode != .tv || node.id == fleet.activeID else {
            forgetMiniPlayerSession()
            return
        }
        let monitor = node.monitor
        guard monitor.connected, !monitor.paused,
              let tuner = monitor.tuners.first(where: { $0.id == session.tunerID }),
              monitor.preview(for: tuner) != nil else { return }
        if mode == .tv {
            guard monitor.focusedID == tuner.id else { return }
        } else if let guide = fleet.guideTile {
            guard guide.server.id == node.id, guide.tuner.id == tuner.id else {
                forgetMiniPlayerSession()
                return
            }
        } else {
            monitor.setGuidePreview(tuner.id)
        }
        setLiveContext(.init(playback: monitor.player(for: tuner.id), mode: mode))
        showMiniPlayer(monitor: monitor, tuner: tuner, minimizeMainWindow: mode == .tv)
    }

    private func stopRestoringMiniPlayer() {
        pendingMiniPlayerSession = nil
        miniPlayerRestoreObserver?.cancel()
        miniPlayerRestoreObserver = nil
    }

    private func forgetMiniPlayerSession() {
        stopRestoringMiniPlayer()
        defaults.removeObject(forKey: Self.miniPlayerSessionKey)
    }

    private func returnFromMiniPlayer() {
        endMiniPlayer()
        revealMainWindow()
        restoreChannelDrawer()
    }

    private func toggleMiniPlayerFullScreen() {
        guard let miniPlayer else { return }
        if miniPlayer.isVideoFullScreen {
            miniPlayer.leaveVideoFullScreen()
        } else if let window, canChangeFullScreen(in: window), !fullScreen {
            miniPlayer.enterVideoFullScreen()
        }
    }

    func revealMainWindow() {
        NSApp.activate()
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func endMiniPlayer(preserveSession: Bool = false) {
        guard let miniPlayer else { return }
        if !preserveSession { forgetMiniPlayerSession() }
        miniPlayer.close()
        self.miniPlayer = nil
    }

    func focusVideoInput() { window?.makeFirstResponder(nil) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        channelDrawer = TVChannelDrawer(defaults: defaults)
        pendingMiniPlayerSession = defaults.data(forKey: Self.miniPlayerSessionKey)
            .flatMap { try? JSONDecoder().decode(MiniPlayerSession.self, from: $0) }
    }

    func panelOpened(id: UUID? = nil, presentation: Binding<Bool>? = nil) {
        channelNumberEntry.cancel()
        if let id { panels.removeAll { $0.id == id } }
        panels.append((id, presentation))
    }
    func panelClosed(id: UUID? = nil) {
        if let index = panels.lastIndex(where: { $0.id == id }) { panels.remove(at: index) }
        restoreMiniPlayerIfReady()
    }

    func attach(_ window: NSWindow?, handlesKeys: Bool = true) {
        guard self.window !== window else { return }
        detach()
        guard let window else { return }
        self.window = window
        acceptedMouseMovement = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        fullScreen = window.styleMask.contains(.fullScreen)
        controls.setActive(fullScreen)
        let center = NotificationCenter.default
        for name in [NSApplication.willTerminateNotification, NSWindow.willCloseNotification] {
            notifications.append(center.addObserver(forName: name, object: name == NSWindow.willCloseNotification ? window : nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.mediaControls.follow(nil)
                    self?.endMiniPlayer(preserveSession: true)
                    if name == NSWindow.willCloseNotification { self?.setLivePlayback(nil) }
                    self?.channelDrawer.close(restoreFocus: false)
                    self?.restoreVideoFullScreen()
                }
            })
        }
        notifications.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreMiniPlayerIfReady()
                if self?.waitingForVisibleWindow == true { self?.restoreChannelDrawer() }
            }
        })
        notifications.append(center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.viewingMode != .epg { self.endMiniPlayer() }
                self.restoreChannelDrawer()
            }
        })
        notifications.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.channelNumberEntry.cancel()
                self?.trackingMenus += 1
            }
        })
        notifications.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.channelNumberEntry.cancel() }
        })
        notifications.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.trackingMenus = max(0, self.trackingMenus - 1) } }
        })
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
            notifications.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.transitioning = true
                    let entering = notification.name == NSWindow.willEnterFullScreenNotification
                    if entering {
                        self?.miniPlayer?.leaveVideoFullScreen()
                        self?.channelDrawer.close()
                        self?.prepareFullScreenAppearance()
                    }
                    // Settle the toolbar and video hierarchy before AppKit animates
                    // the window, avoiding a second replacement after the transition.
                    self?.fullScreen = entering
                    self?.controls.setActive(entering)
                }
            })
        }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            notifications.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    self?.transitioning = false
                    self?.fullScreen = window?.styleMask.contains(.fullScreen) == true
                    self?.controls.setActive(self?.fullScreen == true)
                    if self?.fullScreen == false {
                        self?.restoreWindowAppearance()
                        self?.afterFullScreenExit?()
                        self?.afterFullScreenExit = nil
                        self?.restoreMiniPlayerIfReady()
                        self?.restoreChannelDrawer()
                    }
                }
            })
        }
        if handlesKeys {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handle(event, keyWindow: NSApp.keyWindow) == nil
                }
                return handled ? nil : event
            }
        }
        // Pointer activity also arrives from VLC's embedded child views.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.handlePointer(event) }
            return event
        }
        restoreMiniPlayerIfReady()
        restoreChannelDrawer()
    }

    func detach() {
        afterFullScreenExit = nil
        channelNumberEntry.cancel()
        endMiniPlayer(preserveSession: true)
        waitingForVisibleWindow = false
        channelDrawer.close(restoreFocus: false)
        restoreVideoFullScreen()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications = []
        trackingMenus = 0
        window?.acceptsMouseMovedEvents = acceptedMouseMovement
        controls.setActive(false)
        restoreWindowAppearance()
        window = nil
    }

    private func prepareFullScreenAppearance() {
        guard let window, windowAppearance == nil else { return }
        windowAppearance = (window.backgroundColor, window.isOpaque, window.titlebarAppearsTransparent, window.titleVisibility)
        window.backgroundColor = .black
        window.isOpaque = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
    }

    private func restoreWindowAppearance() {
        guard let window, let appearance = windowAppearance else { return }
        window.backgroundColor = appearance.color
        window.isOpaque = appearance.opaque
        window.titlebarAppearsTransparent = appearance.transparentTitle
        window.titleVisibility = appearance.title
        windowAppearance = nil
    }

    func toggleFullScreen() {
        guard let window, canChangeFullScreen(in: window) else { return }
        miniPlayer?.leaveVideoFullScreen()
        if videoFullScreen != nil {
            restoreVideoFullScreen()
            restoreChannelDrawer()
            return
        }
        channelDrawer.close()
        // Keep the video in the same window during channel changes. Moving the
        // embedded drawable into a native fullscreen Space can leave a stale edge.
        if videoAvailable, !window.styleMask.contains(.fullScreen), let screen = window.screen {
            videoFullScreen = (window.frame, window.styleMask, window.hasShadow, NSApp.presentationOptions, window.toolbar)
            prepareFullScreenAppearance()
            fullScreen = true
            controls.setActive(true)
            NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
            window.styleMask = [.borderless, .resizable]
            window.hasShadow = false
            window.setFrame(screen.frame, display: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        window.toggleFullScreen(nil)
    }

    private func canChangeFullScreen(in window: NSWindow) -> Bool {
        !transitioning && window.attachedSheet == nil && !blocked && openPanels == 0 && trackingMenus == 0
    }

    func setChannelDrawerContext(_ context: ChannelDrawerContext?) {
        guard channelDrawerContext != context else { return }
        channelDrawerContext = context
        channelDrawer.close(restoreFocus: context != nil)
        restoreChannelDrawer()
    }

    func openChannelDrawer(on side: TVChannelDrawerPlacement.Side, takeFocus: Bool = true) -> Bool {
        guard let window, let context = channelDrawerContext, miniPlayer == nil, !fullScreen, !transitioning else { return false }
        return channelDrawer.open(attachedTo: window, on: side, playbackWindow: self, monitor: context.monitor, serverID: context.serverID,
                                  logosOnly: context.logosOnly, takeFocus: takeFocus)
    }

    private func restoreChannelDrawer() {
        waitingForVisibleWindow = false
        guard let window, channelDrawerContext != nil, let side = channelDrawer.savedSide,
              !channelDrawer.isOpen, miniPlayer == nil, !fullScreen, !transitioning, !window.isMiniaturized else { return }
        guard window.isVisible else {
            waitingForVisibleWindow = true
            return
        }
        _ = openChannelDrawer(on: side, takeFocus: false)
    }

    private func restoreVideoFullScreen() {
        guard let window, let previous = videoFullScreen else { return }
        videoFullScreen = nil
        fullScreen = false
        controls.setActive(false)
        NSApp.presentationOptions = previous.presentation
        window.styleMask = previous.style
        if window.toolbar == nil { window.toolbar = previous.toolbar }
        window.hasShadow = previous.shadow
        window.setFrame(previous.frame, display: true)
        restoreWindowAppearance()
        window.toolbar?.isVisible = true
    }

    private func handlePointer(_ event: NSEvent) {
        if event.type == .leftMouseDown { channelNumberEntry.cancel() }
        guard let window, event.window === window else { return }
        if fullScreen, !blocked, openPanels == 0, trackingMenus == 0 {
            controls.activity(pointerMoved: true)
        }
    }

    private func acceptsChannelNumber(in target: NSWindow) -> Bool {
        guard let numberMonitor, numberMonitor.viewingMode == .tv, numberMonitor.connected, !numberMonitor.paused,
              target === window || (target === miniPlayer && miniPlayer?.monitor === numberMonitor),
              window?.attachedSheet == nil, target.attachedSheet == nil, !blocked, !transitioning,
              openPanels == 0, trackingMenus == 0, livePlayback?.teletext == nil,
              (target.firstResponder as? NSTextView)?.isEditable != true else { return false }
        return true
    }

    private func keyboardTarget(in target: NSWindow) -> PlayerTransportTarget? {
        guard !transitioning, !blocked, openPanels == 0, trackingMenus == 0,
              target.attachedSheet == nil, window?.attachedSheet == nil,
              (target.firstResponder as? NSTextView)?.isEditable != true else { return nil }
        // Keep native button activation, outline navigation and other controls' own shortcuts.
        // The player timeline itself uses the same ten-second steps as the video.
        if let control = target.firstResponder as? NSControl, !(control is RecordingTimeline.Control) { return nil }
        if let miniPlayer, target === miniPlayer {
            guard miniPlayer.monitor.connected, !miniPlayer.monitor.paused, miniPlayer.monitor.timeshiftMode != .off else { return nil }
            return .timeshift(miniPlayer.playback)
        }
        return target === window ? keyboardTarget : nil
    }

    func focusPlayerAfterOpeningRecording() {
        if window?.firstResponder is NSTableView { focusVideoInput() }
    }

    func handle(_ event: NSEvent, keyWindow: NSWindow?) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53, modifiers.isEmpty, trackingMenus == 0,
           let window, window.attachedSheet == nil, event.window?.attachedSheet == nil,
           event.window === window || channelDrawer.owns(event.window),
           let presentation = panels.last?.presentation {
            if !event.isARepeat { presentation.wrappedValue = false }
            return nil
        }
        let acceptsPlaybackKeys = window != nil && event.window === window && keyWindow === window &&
            window?.attachedSheet == nil && !blocked && openPanels == 0 && trackingMenus == 0
        if let window, channelDrawer.owns(event.window), event.window === keyWindow,
           window.attachedSheet == nil, !blocked, trackingMenus == 0,
           modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            if !event.isARepeat {
                window.makeKey()
                channelDrawer.channelSearch.requestFocus()
            }
            return nil
        }
        if let window, acceptsPlaybackKeys, !transitioning, modifiers.isEmpty,
           (window.firstResponder as? NSTextView)?.isEditable != true,
           let livePlayback, livePlayback.teletext != nil,
           let input = TeletextInput(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) {
            channelNumberEntry.cancel()
            if !event.isARepeat {
                switch input {
                case .close: livePlayback.closeTeletext()
                case .digit(let digit): livePlayback.teletextDigit(digit)
                }
            }
            return nil
        }
        if let target = keyWindow, event.window === target, modifiers.isEmpty, acceptsChannelNumber(in: target),
           let monitor = numberMonitor {
            if channelNumberEntry.handleChannel(event, select: { [weak self, weak monitor, weak target] number in
                guard let self, let target, NSApp.keyWindow === target, self.numberMonitor === monitor,
                      self.acceptsChannelNumber(in: target) else { return nil }
                return monitor?.playChannel(number: number)
            }) { return nil }
        } else {
            channelNumberEntry.cancel()
        }
        if let keyWindow, event.window === keyWindow, let key = PlayerCommand(event),
           let target = keyboardTarget(in: keyWindow), target.handle(key, repeated: event.isARepeat) {
            if fullScreen, keyWindow === window { controls.activity() }
            return nil
        }
        if channelDrawer.isOpen, openPanels == 0, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           !blocked, trackingMenus == 0, event.window === window || channelDrawer.owns(event.window) {
            channelDrawer.dismiss()
            return nil
        }
        guard let window, acceptsPlaybackKeys else { return event }
        if fullScreen {
            controls.activity()
            if event.keyCode == 48 { controls.useKeyboard() }
        }
        if event.keyCode == 3, modifiers == [.command, .control] {
            if !event.isARepeat { toggleFullScreen() }
            return nil
        }
        guard (window.firstResponder as? NSTextView)?.isEditable != true,
              modifiers.isEmpty else { return event }
        if focused, !transitioning, event.charactersIgnoringModifiers == "0" {
            if !event.isARepeat, previousChannel() { return nil }
            return event
        }
        if event.charactersIgnoringModifiers?.lowercased() == "m" {
            if !event.isARepeat { toggleMute() }
            return nil
        }
        if event.keyCode == 53 {
            if transitioning || event.isARepeat { return nil }
            if fullScreen || window.styleMask.contains(.fullScreen) {
                toggleFullScreen()
                return nil
            }
            if focused { leaveZoom(); return nil }
        }
        if focused, !transitioning, let direction = ChannelKeys.direction(event.keyCode, defaults: defaults) {
            // A focused channel list navigates the visible (possibly filtered) rows itself.
            if let view = window.firstResponder as? NSView,
               view is NSTableView || view.enclosingScrollView?.documentView is NSTableView { return event }
            switchChannel(direction)
            return nil
        }
        return event
    }
}

private struct PlaybackPanel: ViewModifier {
    @EnvironmentObject private var window: PlaybackWindow
    @State private var id = UUID()
    let presentation: Binding<Bool>?

    func body(content: Content) -> some View {
        content.onAppear { window.panelOpened(id: id, presentation: presentation) }
            .onDisappear { window.panelClosed(id: id) }
    }
}

extension View {
    func playbackPanel(presentation: Binding<Bool>? = nil) -> some View {
        modifier(PlaybackPanel(presentation: presentation))
    }
}

struct PlaybackWindowBridge: NSViewRepresentable {
    let controller: PlaybackWindow
    let numberMonitor: Monitor?
    let keyboardTarget: PlayerTransportTarget?
    let focused: Bool
    let videoAvailable: Bool
    let blocked: Bool
    let leaveZoom: () -> Void
    var previousChannel: () -> Bool = { false }
    let switchChannel: (Int) -> Void
    let toggleMute: () -> Void

    final class WindowProbe: NSView {
        weak var controller: PlaybackWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Window notifications can publish SwiftUI state, so attach after this update.
            DispatchQueue.main.async { [weak self] in
                self?.window?.titleVisibility = .hidden
                self?.controller?.attach(self?.window)
            }
        }
    }

    func makeNSView(context: Context) -> WindowProbe {
        let view = WindowProbe()
        view.controller = controller
        return view
    }

    func updateNSView(_ nsView: WindowProbe, context: Context) {
        controller.numberMonitor = numberMonitor
        controller.keyboardTarget = keyboardTarget
        controller.focused = focused
        controller.videoAvailable = videoAvailable
        controller.blocked = blocked
        controller.leaveZoom = leaveZoom
        controller.previousChannel = previousChannel
        controller.switchChannel = switchChannel
        controller.toggleMute = toggleMute
    }

    static func dismantleNSView(_ nsView: WindowProbe, coordinator: ()) { nsView.controller?.detach() }
}
