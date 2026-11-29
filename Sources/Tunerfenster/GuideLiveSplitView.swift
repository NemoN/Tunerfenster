import AppKit
import SwiftUI

/// Resize the three existing hosts without rebuilding the guide on every mouse event.
struct GuideLiveSplitView<Timeline: View, Details: View>: NSViewRepresentable {
    @ViewBuilder let timeline: () -> Timeline
    @ViewBuilder let details: () -> Details
    let video: AnyView?

    func makeNSView(context: Context) -> GuideLiveSplitContainer {
        GuideLiveSplitContainer(timeline: AnyView(timeline().environment(\.self, context.environment)),
                                details: AnyView(details().environment(\.self, context.environment)),
                                video: video.map { AnyView($0.environment(\.self, context.environment)) })
    }

    func updateNSView(_ view: GuideLiveSplitContainer, context: Context) {
        view.update(timeline: AnyView(timeline().environment(\.self, context.environment)),
                    details: AnyView(details().environment(\.self, context.environment)),
                    video: video.map { AnyView($0.environment(\.self, context.environment)) })
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GuideLiveSplitContainer, context: Context) -> CGSize? {
        // This workspace fills its parent's proposal; its children cannot set the window's minimum size.
        CGSize(width: proposal.width ?? 700, height: proposal.height ?? 460)
    }
}

final class GuideLiveSplitContainer: NSView {
    private static let widthKey = "guideSidebarWidthV1"
    private let timeline: NSHostingView<AnyView>
    private let details: NSHostingView<AnyView>
    private let video: NSHostingView<AnyView>
    private let horizontalHandle = GuideLiveHandle(vertical: true)
    private let verticalHandle = GuideLiveHandle(vertical: false)
    private let defaults: UserDefaults
    private var preferredWidth: CGFloat
    private var showsVideo: Bool

    override var isFlipped: Bool { true }

    init(timeline: AnyView, details: AnyView, video: AnyView?, defaults: UserDefaults = .standard) {
        self.timeline = NSHostingView(rootView: timeline)
        self.details = NSHostingView(rootView: details)
        self.video = NSHostingView(rootView: video ?? AnyView(EmptyView()))
        self.defaults = defaults
        showsVideo = video != nil
        // Frames are owned by layout(). Letting the hosts also infer min/max sizes
        // repeatedly measures the entire EPG during constraint updates and resizing.
        self.timeline.sizingOptions = []
        self.details.sizingOptions = []
        self.video.sizingOptions = []
        let saved = defaults.object(forKey: Self.widthKey) as? Double ?? 310
        preferredWidth = saved.isFinite ? saved : 310
        super.init(frame: .zero)
        self.video.isHidden = !showsVideo
        horizontalHandle.isHidden = !showsVideo
        for view in [self.timeline, self.details, self.video, horizontalHandle, verticalHandle] { addSubview(view) }
        for handle in [horizontalHandle, verticalHandle] {
            handle.startWidth = { [weak self] in self?.currentLayout.sidebarWidth ?? 360 }
            handle.resize = { [weak self] width in self?.resize(width) }
            handle.finish = { [weak self] in self?.saveWidth() }
        }
    }
    required init?(coder: NSCoder) { nil }

    func update(timeline: AnyView, details: AnyView, video: AnyView?) {
        self.timeline.rootView = timeline
        self.details.rootView = details
        self.video.rootView = video ?? AnyView(EmptyView())
        let visible = video != nil
        if visible != showsVideo { showsVideo = visible; needsLayout = true }
        self.video.isHidden = !visible
        horizontalHandle.isHidden = !visible
        horizontalHandle.setAccessibilityLabel(L10n.text("guideResizeLiveVideo"))
        verticalHandle.setAccessibilityLabel(L10n.text("guideResizeSidebar"))
    }

    private var currentLayout: GuideLiveLayout {
        GuideLiveLayout(size: bounds.size, preferredWidth: preferredWidth, showsVideo: showsVideo)
    }

    override func layout() {
        super.layout()
        let layout = currentLayout
        let sidebarX = layout.timelineWidth + layout.columnGap
        setFrame(timeline, NSRect(x: 0, y: 0, width: layout.timelineWidth, height: bounds.height))
        setFrame(verticalHandle, NSRect(x: layout.timelineWidth, y: 0, width: layout.columnGap, height: bounds.height))
        setFrame(details, NSRect(x: sidebarX, y: 0, width: layout.sidebarWidth, height: layout.detailsHeight))
        setFrame(horizontalHandle, NSRect(x: sidebarX, y: layout.detailsHeight, width: layout.sidebarWidth, height: layout.rowGap))
        setFrame(video, NSRect(x: sidebarX, y: layout.detailsHeight + layout.rowGap, width: layout.sidebarWidth, height: layout.videoHeight))
    }

    private func setFrame(_ view: NSView, _ frame: NSRect) {
        if view.frame != frame { view.frame = frame }
    }

    private func resize(_ width: CGFloat) {
        preferredWidth = currentLayout.clampedWidth(width)
        needsLayout = true
    }

    private func saveWidth() { defaults.set(Double(preferredWidth), forKey: Self.widthKey) }
}

private final class GuideLiveHandle: NSView {
    let vertical: Bool
    var startWidth: (() -> CGFloat)?
    var resize: ((CGFloat) -> Void)?
    var finish: (() -> Void)?
    private var mouseStart = NSPoint.zero
    private var widthStart: CGFloat = 0

    init(vertical: Bool) {
        self.vertical = vertical
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - 3, y: bounds.midY - 3, width: 6, height: 6)).fill()
    }

    private var resizeCursor: NSCursor {
        if #available(macOS 15, *) { return vertical ? .rowResize : .columnResize }
        return vertical ? .resizeUpDown : .resizeLeftRight
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: resizeCursor) }
    override func mouseDown(with event: NSEvent) {
        mouseStart = event.locationInWindow
        widthStart = startWidth?() ?? 360
    }
    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        let delta = vertical ? (point.y - mouseStart.y) * GuideLiveLayout.aspect : mouseStart.x - point.x
        resize?(widthStart + delta)
    }
    override func mouseUp(with event: NSEvent) { finish?() }

    override func accessibilityPerformIncrement() -> Bool {
        resize?((startWidth?() ?? 360) + 20); finish?(); return true
    }
    override func accessibilityPerformDecrement() -> Bool {
        resize?((startWidth?() ?? 360) - 20); finish?(); return true
    }
}

struct GuideLivePreview: View {
    let tuner: Tuner
    @ObservedObject var monitor: Monitor
    @ObservedObject var playback: Playback
    let stop: () -> Void
    let openTV: () -> Void
    @State private var choosingChannel = false
    @State private var reception = false
    var body: some View {
        ZStack {
            Color.black
            if monitor.connected && !monitor.paused {
                VideoSurface(playback: playback, onDoubleClick: openTV)
                if !playback.isPlaying { Text(playback.status).font(.caption).padding(8) }
            } else { Text(L10n.text(monitor.paused ? "paused" : "disconnected")) }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                Text(monitor.preview(for: tuner)?.title ?? tuner.input.shortName).font(.headline).lineLimit(1)
                Spacer()
                Button { monitor.toggleAudio(tuner.id) } label: {
                    Image(systemName: monitor.audioID == tuner.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }.accessibilityLabel(L10n.text(monitor.audioID == tuner.id ? "muteHelp" : "unmuteHelp"))
                Button(action: openTV) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .accessibilityLabel(L10n.text("tvMode"))
            }.buttonStyle(.plain).padding(9).background { VideoControlsBackground(edge: .bottom) }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: stop) { Image(systemName: "xmark").padding(5).background(.black.opacity(0.6), in: Circle()) }
                .buttonStyle(.plain).padding(6).accessibilityLabel(L10n.text("guideStopStream"))
        }
        .contextMenu {
            Button(L10n.text("chooseChannel")) { choosingChannel = true }
            Button(L10n.text("receptionDetails")) { reception = true }
        }
        .popover(isPresented: $choosingChannel) { ChannelSelectionView(monitor: monitor, tuner: tuner) { choosingChannel = false } }
        .popover(isPresented: $reception) { ReceptionDetailsView(monitor: monitor, tuner: tuner) }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
