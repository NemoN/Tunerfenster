import AppKit

struct RecordingPreviewSource {
    let id: UUID
    var timeshiftStart: Date? = nil
    var timeshiftEnd: Date? = nil
    typealias Frame = @MainActor (_ seconds: Double, _ duration: Double) async -> CGImage?
    let open: @MainActor () async -> Frame?
}

/// Track with NSSliderCell's native geometry, delivering mouse events individually
/// so AppKit can present decoded frames while the mouse is held down.
final class RecordingScrubSlider: RecordingTimeline.Control {
    var onScrub: ((Double) -> Void)?
    var source: RecordingPreviewSource? {
        didSet {
            if source?.id != oldValue?.id { cancelScrub() }
            if let end = source?.timeshiftEnd { preview?.updateLiveEdge(end) }
            if source?.timeshiftStart != nil, hoverArea == nil {
                let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
                                          .mouseMoved, .mouseEnteredAndExited], owner: self)
                addTrackingArea(area)
                hoverArea = area
            } else if source?.timeshiftStart == nil, let hoverArea {
                removeTrackingArea(hoverArea)
                self.hoverArea = nil
            }
        }
    }
    private var hoverArea: NSTrackingArea?
    private var lastPoint: NSPoint?
    private var preview: RecordingScrubPreview?
    private var resignObserver: NSObjectProtocol?
    var isScrubbing: Bool { lastPoint != nil }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        showHover(at: event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        showHover(at: event)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if !isScrubbing { dismissPreview() }
    }

    private func showHover(at event: NSEvent) {
        guard !isScrubbing, isEnabled, let source, let start = source.timeshiftStart,
              let cell = cell as? RecordingTimeline.Cell, let window, let container = window.contentView else { return }
        let track = cell.fineTrack(flipped: isFlipped)
        guard track.width > 0 else { return }
        let x = min(track.maxX, max(track.minX, convert(event.locationInWindow, from: nil).x))
        let fraction = (x - track.minX) / track.width
        let bubble = preview ?? presentPreview(source: source, in: window, container: container)
        let anchor = NSRect(x: x, y: track.midY - 6, width: 0, height: 12)
        // The decoder keeps the original buffer origin while the live window advances.
        let offset = start.timeIntervalSince(bubble.source.timeshiftStart ?? start)
        bubble.move(to: fraction * maxValue + offset, above: convert(anchor, to: container), in: container)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let source, let cell = cell as? NSSliderCell, let window,
              let container = window.contentView else { super.mouseDown(with: event); return }
        cancelScrub()
        let point = convert(event.locationInWindow, from: nil)
        lastPoint = point
        guard cell.startTracking(at: point, in: self) else { lastPoint = nil; return }
        onEditingChanged?(true)
        _ = presentPreview(source: source, in: window, container: container)
        updatePreview()
    }

    private func presentPreview(source: RecordingPreviewSource, in window: NSWindow, container: NSView) -> RecordingScrubPreview {
        let bubble = RecordingScrubPreview(source: source, duration: maxValue)
        preview = bubble
        (cell as? RecordingTimeline.Cell)?.highlightingTrack = true
        needsDisplay = true
        container.addSubview(bubble, positioned: .above, relativeTo: nil)
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.cancelScrub() } }
        return bubble
    }

    override func mouseDragged(with event: NSEvent) {
        guard let lastPoint, let cell = cell as? NSSliderCell else { super.mouseDragged(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        _ = cell.continueTracking(last: lastPoint, current: point, in: self)
        self.lastPoint = point
        updatePreview()
    }

    private func updatePreview() {
        needsDisplay = true
        onScrub?(doubleValue)
        guard let preview, let container = preview.superview, let cell = cell as? NSSliderCell else { return }
        let knob = convert(cell.knobRect(flipped: isFlipped), to: container)
        preview.move(to: doubleValue, above: knob, in: container)
    }

    override func mouseUp(with event: NSEvent) {
        guard let lastPoint, let cell = cell as? NSSliderCell else { super.mouseUp(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        _ = cell.continueTracking(last: lastPoint, current: point, in: self)
        cell.stopTracking(last: lastPoint, current: point, in: self, mouseIsUp: true)
        finishTracking()
        sendAction(action, to: target)
        onEditingEnded?()
        onEditingChanged?(false)
    }

    func cancelScrub() {
        guard let lastPoint else { dismissPreview(); return }
        cell?.stopTracking(last: lastPoint, current: lastPoint, in: self, mouseIsUp: false)
        finishTracking()
        onEditingChanged?(false)
    }

    private func finishTracking() {
        lastPoint = nil
        dismissPreview()
    }

    private func dismissPreview() {
        guard let preview else { return }
        (cell as? RecordingTimeline.Cell)?.highlightingTrack = false
        needsDisplay = true
        preview.dismiss()
        self.preview = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancelScrub() }
        super.viewWillMove(toWindow: newWindow)
    }
}

private final class RecordingScrubPreview: NSView {
    let source: RecordingPreviewSource
    private let duration: Double
    private let picture = NSImageView()
    private let time = NSTextField(labelWithString: "")
    private let lag = NSTextField(labelWithString: "")
    private var liveEdge: Date?
    private var previewDate: Date?
    private var second: Double?
    private var loadFrame: RecordingPreviewSource.Frame?
    private var samples = [(second: Double, image: NSImage)]()
    private var anchor = NSRect.zero
    private var task: Task<Void, Never>?

    init(source: RecordingPreviewSource, duration: Double) {
        self.source = source
        self.duration = duration
        liveEdge = source.timeshiftEnd ?? source.timeshiftStart?.addingTimeInterval(duration)
        super.init(frame: .zero)
        if source.timeshiftStart != nil { appearance = NSAppearance(named: .darkAqua) }
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.setAccessibilityLabel(L10n.text(source.timeshiftStart == nil ? "recordingScrubPreview" : "timeshiftScrubPreview"))
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        time.alignment = .center
        addSubview(picture)
        addSubview(time)
        if source.timeshiftStart != nil {
            time.alignment = .left
            lag.font = time.font
            lag.textColor = .secondaryLabelColor
            lag.alignment = .right
            addSubview(lag)
        }
        picture.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func updateLiveEdge(_ edge: Date) {
        liveEdge = edge
        guard let previewDate else { return }
        let delay = TimeshiftDelay(edge: edge.timeIntervalSince1970, position: previewDate.timeIntervalSince1970)
        lag.stringValue = delay.seconds == 0 ? "LIVE" : delay.text
        lag.setAccessibilityLabel(delay.seconds == 0 ? "LIVE" : delay.description)
    }

    func move(to value: Double, above knob: NSRect, in container: NSView) {
        anchor = knob
        previewDate = source.timeshiftStart?.addingTimeInterval(value)
        if let previewDate, let liveEdge {
            time.stringValue = L10n.time(previewDate)
            updateLiveEdge(liveEdge)
        } else {
            time.stringValue = RecordingTransportView.time(value)
        }
        let target = (value * 4).rounded(.down) / 4
        guard second != target else { position(in: container); return }
        second = target
        showNearestFrame(to: target)
        position(in: container)
        guard !samples.contains(where: { $0.second == target }) else { return }
        // At most one decode in flight. Intermediate mouse positions need no work.
        guard task == nil else { return }
        task = Task { [weak self] in await self?.loadFrames() }
    }

    private func position(in container: NSView) {
        let bounds = container.bounds.insetBy(dx: 6, dy: 6)
        let labelWidth: CGFloat = source.timeshiftStart == nil ? 60 : 150
        let width = min(picture.image == nil ? labelWidth : 170, max(0, bounds.width))
        let height = min(picture.image == nil ? 20 : 116, max(0, bounds.height))
        let x = min(max(bounds.minX, anchor.midX - width / 2), bounds.maxX - width)
        let preferredY = container.isFlipped ? anchor.minY - height - 6 : anchor.maxY + 6
        frame = NSRect(x: x, y: min(max(bounds.minY, preferredY), bounds.maxY - height), width: width, height: height)
        if source.timeshiftStart != nil {
            time.frame = NSRect(x: 7, y: 2, width: max(0, width - 68), height: 15)
            lag.frame = NSRect(x: width - 60, y: 2, width: 53, height: 15)
        } else {
            time.frame = NSRect(x: 3, y: 2, width: max(0, width - 6), height: 15)
        }
        picture.frame = NSRect(x: 3, y: 19, width: max(0, width - 6), height: max(0, height - 22))
    }

    private func loadFrames() async {
        defer { task = nil }
        if loadFrame == nil {
            // A click without a drag can go straight to playback.
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            loadFrame = await source.open()
        }
        guard let loadFrame else { return }
        while let target = second, !Task.isCancelled {
            if samples.contains(where: { $0.second == target }) { return }
            let frame = await loadFrame(target, duration)
            guard !Task.isCancelled, let current = second else { return }
            if let frame {
                let image = NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
                samples.append((target, image))
                if samples.count > 16, let oldest = samples.firstIndex(where: { $0.second != current }) {
                    samples.remove(at: oldest)
                }
                showNearestFrame(to: current)
            } else if current == target {
                picture.image = nil
                picture.isHidden = true
            }
            if let container = superview { position(in: container) }
            if current == target { return }
        }
    }

    private func showNearestFrame(to target: Double) {
        var nearest = samples.min { abs($0.second - target) < abs($1.second - target) }
        if source.timeshiftStart != nil, let sample = nearest, abs(sample.second - target) > 1 { nearest = nil }
        if picture.image !== nearest?.image { picture.image = nearest?.image }
        picture.isHidden = nearest == nil
    }

    func dismiss() {
        task?.cancel()
        removeFromSuperview()
    }
}
