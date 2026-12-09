import AppKit

struct RecordingPreviewSource {
    let id: UUID
    typealias Frame = @MainActor (_ seconds: Double, _ duration: Double) async -> CGImage?
    let open: @MainActor () async -> Frame?
}

/// Track with NSSliderCell's native geometry, delivering mouse events individually
/// so AppKit can present decoded frames while the mouse is held down.
final class RecordingScrubSlider: RecordingTimeline.Control {
    var source: RecordingPreviewSource? {
        didSet { if source?.id != oldValue?.id { cancelScrub() } }
    }
    private var lastPoint: NSPoint?
    private var preview: RecordingScrubPreview?
    private var resignObserver: NSObjectProtocol?
    var isScrubbing: Bool { lastPoint != nil }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let source, let cell = cell as? NSSliderCell, let window,
              let container = window.contentView else { super.mouseDown(with: event); return }
        cancelScrub()
        let point = convert(event.locationInWindow, from: nil)
        lastPoint = point
        guard cell.startTracking(at: point, in: self) else { lastPoint = nil; return }
        onEditingChanged?(true)
        let bubble = RecordingScrubPreview(source: source, duration: maxValue)
        preview = bubble
        container.addSubview(bubble, positioned: .above, relativeTo: nil)
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.cancelScrub() } }
        updatePreview()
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
        guard let lastPoint else { return }
        cell?.stopTracking(last: lastPoint, current: lastPoint, in: self, mouseIsUp: false)
        finishTracking()
        onEditingChanged?(false)
    }

    private func finishTracking() {
        lastPoint = nil
        preview?.dismiss()
        preview = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancelScrub() }
        super.viewWillMove(toWindow: newWindow)
    }
}

private final class RecordingScrubPreview: NSView {
    private let source: RecordingPreviewSource
    private let duration: Double
    private let picture = NSImageView()
    private let time = NSTextField(labelWithString: "")
    private var second: Double?
    private var loadFrame: RecordingPreviewSource.Frame?
    private var samples = [(second: Double, image: NSImage)]()
    private var anchor = NSRect.zero
    private var task: Task<Void, Never>?

    init(source: RecordingPreviewSource, duration: Double) {
        self.source = source
        self.duration = duration
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.setAccessibilityLabel(L10n.text("recordingScrubPreview"))
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        time.alignment = .center
        addSubview(picture)
        addSubview(time)
        picture.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func move(to value: Double, above knob: NSRect, in container: NSView) {
        anchor = knob
        time.stringValue = RecordingTransportView.time(value)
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
        let width = min(picture.image == nil ? 60 : 170, max(0, bounds.width))
        let height = min(picture.image == nil ? 20 : 116, max(0, bounds.height))
        let x = min(max(bounds.minX, anchor.midX - width / 2), bounds.maxX - width)
        let preferredY = container.isFlipped ? anchor.minY - height - 6 : anchor.maxY + 6
        frame = NSRect(x: x, y: min(max(bounds.minY, preferredY), bounds.maxY - height), width: width, height: height)
        time.frame = NSRect(x: 3, y: 2, width: max(0, width - 6), height: 15)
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
        let nearest = samples.min { abs($0.second - target) < abs($1.second - target) }
        if picture.image !== nearest?.image { picture.image = nearest?.image }
        picture.isHidden = nearest == nil
    }

    func dismiss() {
        task?.cancel()
        removeFromSuperview()
    }
}
