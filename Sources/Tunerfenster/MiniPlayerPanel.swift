import AppKit
import Combine
import SwiftUI

@MainActor
final class MiniPlayerPanel: NSPanel, NSWindowDelegate {
    private static let titlebarHeight: CGFloat = 36
    private static let cornerRadius: CGFloat = 4
    private static let minimumVideoWidth: CGFloat = 256
    private static let videoAspect: CGFloat = 16.0 / 9
    private static let frameName = "LiveMiniPlayer"

    let playback: Playback
    let monitor: Monitor
    private let tunerID: String
    private let returnToTV: () -> Void
    private let video: VideoHost
    private let chrome = NSView()
    private lazy var chromeHeight = chrome.heightAnchor.constraint(equalToConstant: Self.titlebarHeight)
    private let status = NSTextField(wrappingLabelWithString: "")
    private var changes: AnyCancellable?
    private var resizeStart: NSSize?
    private var videoFullScreen: (frame: NSRect, style: NSWindow.StyleMask, behavior: NSWindow.CollectionBehavior,
                                  presentation: NSApplication.PresentationOptions)?
    var isVideoFullScreen: Bool { videoFullScreen != nil }
    var windowedFrame: NSRect { videoFullScreen?.frame ?? frame }

    init(monitor: Monitor, tuner: Tuner, screen: NSScreen, numberEntry: ChannelNumberEntry, returnToTV: @escaping () -> Void,
         toggleFullScreen: @escaping () -> Void) {
        self.monitor = monitor
        tunerID = tuner.id
        let playback = monitor.player(for: tuner.id)
        self.playback = playback
        video = VideoHost(canvas: playback.canvas, inMiniPlayer: true)
        self.returnToTV = returnToTV
        super.init(contentRect: NSRect(origin: .zero, size: Self.panelSize(videoWidth: 384)),
                   styleMask: [.borderless, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        contentMinSize = Self.panelSize(videoWidth: Self.minimumVideoWidth)

        let content = NSView()
        content.wantsLayer = true
        content.layer?.cornerRadius = Self.cornerRadius
        content.layer?.masksToBounds = true
        contentView = content

        let titlebar = NSHostingView(rootView: MiniPlayerTitlebar(monitor: monitor, playback: playback, tunerID: tuner.id) { [weak self] in
            self?.performClose(nil)
        }.modifier(WindowAppearance()))
        titlebar.sizingOptions = []
        titlebar.translatesAutoresizingMaskIntoConstraints = false
        chrome.translatesAutoresizingMaskIntoConstraints = false
        video.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(video)
        content.addSubview(chrome)
        chrome.addSubview(titlebar)
        video.setDoubleClickAction(toggleFullScreen)

        if let close = NSWindow.standardWindowButton(.closeButton, for: [.titled, .closable]) {
            close.target = self
            close.action = #selector(performClose(_:))
            close.translatesAutoresizingMaskIntoConstraints = false
            chrome.addSubview(close)
            NSLayoutConstraint.activate([
                close.centerXAnchor.constraint(equalTo: chrome.leadingAnchor, constant: 20),
                close.centerYAnchor.constraint(equalTo: chrome.centerYAnchor)
            ])
        }

        status.alignment = .center
        status.textColor = .white
        status.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(status)
        let numberBadge = NSHostingView(rootView: ChannelNumberBadge(entry: numberEntry))
        numberBadge.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(numberBadge)
        NSLayoutConstraint.activate([
            numberBadge.topAnchor.constraint(equalTo: video.topAnchor),
            numberBadge.trailingAnchor.constraint(equalTo: video.trailingAnchor),
            numberBadge.widthAnchor.constraint(lessThanOrEqualTo: video.widthAnchor),
            chrome.topAnchor.constraint(equalTo: content.topAnchor),
            chrome.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            chromeHeight,
            titlebar.topAnchor.constraint(equalTo: chrome.topAnchor),
            titlebar.leadingAnchor.constraint(equalTo: chrome.leadingAnchor),
            titlebar.trailingAnchor.constraint(equalTo: chrome.trailingAnchor),
            titlebar.bottomAnchor.constraint(equalTo: chrome.bottomAnchor),
            video.topAnchor.constraint(equalTo: chrome.bottomAnchor),
            video.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            video.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            video.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            status.centerYAnchor.constraint(equalTo: video.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: video.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: video.trailingAnchor, constant: -12)
        ])

        setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - frame.width - 18, y: screen.visibleFrame.maxY - 18))
        if setFrameUsingName(Self.frameName) {
            // Keep the saved top edge and width when restoring a window with the former titlebar.
            let size = Self.panelSize(videoWidth: frame.width)
            setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: false)
        }
        setFrameAutosaveName(Self.frameName)
        delegate = self
        updateStatus()
        changes = Publishers.Merge3(monitor.objectWillChange, playback.objectWillChange, LanguageStore.shared.objectWillChange)
            .debounce(for: .milliseconds(16), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateStatus() }
    }

    override var canBecomeKey: Bool { true }

    func enterVideoFullScreen() {
        guard videoFullScreen == nil, let screen else { return }
        videoFullScreen = (frame, styleMask, collectionBehavior, NSApp.presentationOptions)
        // Save the compact frame and pause autosave while using the display frame.
        saveFrame(usingName: Self.frameName)
        setFrameAutosaveName("")
        chrome.isHidden = true
        chromeHeight.constant = 0
        contentView?.layer?.cornerRadius = 0
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        styleMask.remove(.resizable)
        isFloatingPanel = false
        level = .normal
        collectionBehavior = [.managed]
        NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        setFrame(screen.frame, display: true)
        makeFirstResponder(nil)
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    func leaveVideoFullScreen() {
        guard let previous = videoFullScreen else { return }
        videoFullScreen = nil
        NSApp.presentationOptions = previous.presentation
        styleMask = previous.style
        collectionBehavior = previous.behavior
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        contentView?.layer?.cornerRadius = Self.cornerRadius
        chromeHeight.constant = Self.titlebarHeight
        chrome.isHidden = false
        hasShadow = true
        setFrame(previous.frame, display: true)
        setFrameAutosaveName(Self.frameName)
    }

    private static func panelSize(videoWidth: CGFloat) -> NSSize {
        let width = max(minimumVideoWidth, videoWidth)
        return NSSize(width: width, height: titlebarHeight + width / videoAspect)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        // Use the size at mouse-down so the constrained height doesn't turn a width drag into a height drag.
        let start = resizeStart ?? frame.size
        let widthChange = abs(frameSize.width - start.width)
        let heightChange = abs(frameSize.height - start.height) * Self.videoAspect
        let width = widthChange >= heightChange ? frameSize.width : (frameSize.height - Self.titlebarHeight) * Self.videoAspect
        return Self.panelSize(videoWidth: width)
    }

    func windowWillStartLiveResize(_ notification: Notification) { resizeStart = frame.size }
    func windowDidEndLiveResize(_ notification: Notification) { resizeStart = nil }

    private func updateStatus() {
        let preview = monitor.miniPlayerPreview(tunerID: tunerID)
        title = preview?.title ?? L10n.text("miniPlayer")
        if !monitor.connected { status.stringValue = L10n.text("disconnected") }
        else if monitor.paused { status.stringValue = L10n.text("previewPaused") }
        else if preview == nil { status.stringValue = L10n.text("waitingChannel") }
        else { status.stringValue = playback.isPlaying || playback.timeshiftPausedAt != nil ? "" : playback.status }
        status.isHidden = status.stringValue.isEmpty
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if monitor.viewingMode == .tv, monitor.focusedID == tunerID, let direction = ChannelKeys.direction(event.keyCode) {
                if !event.isARepeat { monitor.switchFocusedChannel(direction: direction) }
                return
            }
            if event.charactersIgnoringModifiers == "0", monitor.previousChannel != nil {
                if !event.isARepeat { monitor.playPreviousChannel() }
                return
            }
            if event.keyCode == 53 {
                if !event.isARepeat {
                    if isVideoFullScreen { leaveVideoFullScreen() }
                    else { performClose(nil) }
                }
                return
            }
            if event.charactersIgnoringModifiers?.lowercased() == "m" {
                if !event.isARepeat, monitor.connected, !monitor.paused, monitor.miniPlayerPreview(tunerID: tunerID) != nil {
                    monitor.toggleAudio(tunerID)
                }
                return
            }
        }
        super.keyDown(with: event)
    }

    override func performClose(_ sender: Any?) { returnToTV() }

    override func close() {
        leaveVideoFullScreen()
        changes = nil
        playback.canvas.leaveMiniPlayer(video)
        super.close()
    }
}

private struct MiniPlayerTitlebar: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    let tunerID: String
    let returnToTV: () -> Void
    @ObservedObject private var language = LanguageStore.shared
    @State private var showsHistory = false

    private var timeshiftEnabled: Bool { monitor.timeshiftMode != .off }

    private var returnLabel: String {
        switch monitor.viewingMode {
        case .tv: L10n.text("miniPlayerReturnToTV")
        case .epg: L10n.text("miniPlayerReturnToGuide")
        default: L10n.text("miniPlayerReturn")
        }
    }

    var body: some View {
        let preview = monitor.miniPlayerPreview(tunerID: tunerID)
        let canControl = monitor.connected && !monitor.paused
        let paused = playback.timeshiftPausedAt != nil
        let audible = monitor.audioID == tunerID
        let historyLabel = L10n.text(timeshiftEnabled ? "timeshift" : "lastWatchedChannel")
        GeometryReader { geometry in
            HStack(spacing: 2) {
                Text(preview?.title ?? L10n.text("miniPlayer"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background { MiniPlayerDragRegion().accessibilityHidden(true) }

                if timeshiftEnabled {
                    control(paused ? "play.fill" : "pause.fill", L10n.text(paused ? "resume" : "pause")) {
                        playback.toggleTimeshiftPause()
                    }
                    .disabled(!playback.canPauseTimeshift || playback.seekingTimeshift)
                }

                control(timeshiftEnabled ? "gobackward" : "arrow.uturn.backward", historyLabel,
                        help: timeshiftEnabled ? playback.timeshiftSourceHelp : nil) {
                    if timeshiftEnabled { showsHistory.toggle() }
                    else { monitor.playPreviousChannel() }
                }
                .disabled(!canControl || (timeshiftEnabled ? preview == nil : monitor.previousChannel == nil))
                .playerDialog(isPresented: $showsHistory, width: 330) {
                    VStack(spacing: 8) {
                        TimeshiftBufferDetails(playback: playback, schedule: monitor.programme, mini: true) { showsHistory = false }
                        TimeshiftTimeline(playback: playback, monitor: monitor)
                        TimeshiftControls(playback: playback)
                        Divider()
                        PreviousChannelButton(monitor: monitor)
                    }
                    .padding(14)
                }

                control(audible ? "speaker.wave.2.fill" : "speaker.slash.fill", L10n.text(audible ? "muteHelp" : "unmuteHelp")) {
                    monitor.toggleAudio(tunerID)
                }
                .disabled(!canControl || preview == nil)

                control("pip.exit", returnLabel, showsLabel: geometry.size.width >= 376, action: returnToTV)
                    .padding(.leading, 4)
            }
            .padding(.leading, 39)
            .padding(.trailing, 8)
        }
        .background(WorkspacePalette.chrome)
        .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
        .onChange(of: timeshiftEnabled) { _, enabled in
            if !enabled { showsHistory = false }
        }
    }

    private func control(_ symbol: String, _ label: String, help: String? = nil, showsLabel: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).frame(width: 16)
                if showsLabel { Text(label).lineLimit(1).fixedSize() }
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 7)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiveTransportButtonStyle())
        .accessibilityLabel(label)
        .help(help ?? label)
    }
}

private struct MiniPlayerDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

private extension Monitor {
    func miniPlayerPreview(tunerID: String) -> Preview? {
        tuners.first { $0.id == tunerID }.flatMap { preview(for: $0) }
    }
}

private struct PreviousChannelButton: View {
    @ObservedObject var monitor: Monitor
    var body: some View {
        Button(L10n.text("lastWatchedChannel"), action: monitor.playPreviousChannel)
            .disabled(monitor.previousChannel == nil)
    }
}
