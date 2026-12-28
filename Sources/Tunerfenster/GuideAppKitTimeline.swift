import AppKit
import SwiftUI

struct GuideTimelineZoom {
    static let levels: [Double] = [0.5, 0.75, 1, 1.5, 2, 3]

    static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return levels.min(by: { abs($0 - value) < abs($1 - value) }) ?? 1
    }

    static func step(_ value: Double, by direction: Int) -> Double {
        let index = levels.firstIndex(of: normalized(value)) ?? 0
        return levels[min(levels.count - 1, max(0, index + direction))]
    }

    static func offset(keeping time: Date, timelineStart: Date, scale: CGFloat, anchorX: CGFloat) -> CGFloat {
        CGFloat(time.timeIntervalSince(timelineStart)) * scale - anchorX
    }

    static func nowOffset(now: Date, start: Date, end: Date, scale: CGFloat, viewportWidth: CGFloat) -> CGFloat? {
        guard now >= start, now < end, scale > 0, viewportWidth > 0 else { return nil }
        let marker = CGFloat(now.timeIntervalSince(start)) * scale
        return max(0, marker - viewportWidth * 0.1)
    }
}

// AppKit owns scrolling and paints only the exposed part of the guide. The
// data model and selection remain shared with the rest of the SwiftUI screen.
struct GuideAppKitTimelineView: NSViewRepresentable {
    let timeline: GuideTimeline
    @ObservedObject var monitor: Monitor
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @AppStorage(ChannelDisplayPreferences.guideLogosOnly) private var logosOnly = false
    @ObservedObject private var language = LanguageStore.shared
    @Binding var selectedID: Int?
    var dataReady: Bool
    var navigation: GuideNavigation
    var hasLiveStream: Bool
    var recordingIndex: GuideRecordingIndex?
    var zoomScale: Double
    var playChannel: (Channel) -> Void
    var compactRows: Bool
    var preview: (Programme) -> Void

    func makeNSView(context: Context) -> GuideNativeTimeline {
        GuideNativeTimeline()
    }

    func updateNSView(_ view: GuideNativeTimeline, context: Context) {
        view.accent = context.environment.workspaceAccent
        view.update(timeline: timeline, monitor: monitor, selectedID: selectedID,
                    dataReady: dataReady, navigation: navigation, hasLiveStream: hasLiveStream,
                    recordingIndex: recordingIndex, zoomScale: zoomScale, logosOnly: logosOnly,
                    clockFormat: clockFormat, language: language.language,
                    select: { selectedID = $0 }, playChannel: playChannel, compactRows: compactRows, preview: preview)
    }
}

@MainActor
final class GuideNativeTimeline: NSView {
    static let channelWidth: CGFloat = 201
    static let channelLogoWidth: CGFloat = 51
    static let headerHeight: CGFloat = 30
    private(set) var compactRows = false
    var rowHeight: CGFloat { compactRows ? 32 : 49 }
    private var preview: (Programme) -> Void = { _ in }
    static let basePointsPerSecond: CGFloat = 166 / 3600
    private let scroll = NSScrollView()
    var accent = AppAccent.blue { didSet { if oldValue != accent { canvas.needsDisplay = true } } }
    private let canvas = GuideNativeCanvas()
    private let headers = GuideNativeHeaders()
    private let clock = GuideNativeClock()
    private var boundsObserver: NSObjectProtocol?
    private var scrollObserver: NSObjectProtocol?
    private var timer: Timer?
    private var completedNavigation: UUID?
    private var pendingNavigation: GuideNavigation?
    private var dataReady = false
    private var applyingTimeline = false
    private var restorePosition = true
    private var followsNow = false
    private var lastScrollX: CGFloat = 0
    private var didChangeHorizontalOffset = false
    private var signature = 0
    private var logoGeneration = ""
    private var logos = [String: NSImage]()
    private var loadingLogos = Set<String>()
    private var failedLogos = Set<String>()
    private var clockFormat = ClockFormat.twentyFourHour
    private var language = AppLanguage.german
    private var select: (Int?) -> Void = { _ in }
    private var playChannel: (Channel) -> Void = { _ in }
    private(set) var timeline = GuideTimeline(day: Date(), events: [], channels: [])
    private(set) var now = Date()
    private(set) var selectedID: Int?
    private(set) var recordingIndex: GuideRecordingIndex?
    private(set) var hasLiveStream = false
    private(set) var numberColumnWidth: CGFloat = 20
    private(set) var logosOnly = false
    private(set) var zoomScale: Double = 1
    var pointsPerSecond: CGFloat { Self.basePointsPerSecond * CGFloat(zoomScale) }
    var tickInterval: TimeInterval { zoomScale < 1 ? 3600 : zoomScale <= 2 ? 1800 : 900 }

    override var isFlipped: Bool { true }
    var offset: NSPoint { scroll.contentView.bounds.origin }
    var viewport: NSSize { scroll.contentView.bounds.size }
    var contentWidth: CGFloat { CGFloat(timeline.end.timeIntervalSince(timeline.start)) * pointsPerSecond }
    var contentHeight: CGFloat { CGFloat(timeline.rows.count) * rowHeight }
    private var headerExpansion: CGFloat { layoutProgress(bounds.width, from: 525, to: 700) }
    private var numberAlignment: CGFloat { compactRows ? 1 : layoutProgress(headerExpansion, from: 0.65, to: 1) }
    private var logoWidth: CGFloat {
        let narrow = max(32, numberColumnWidth)
        return logosOnly ? Self.channelLogoWidth : narrow + (Self.channelLogoWidth - narrow) * headerExpansion
    }
    var logoRect: NSRect {
        let fullHeight = rowHeight - 10
        return NSRect(x: 8, y: 5, width: logoWidth, height: logosOnly ? fullHeight : 22 + (fullHeight - 22) * numberAlignment)
    }
    var numberRect: NSRect {
        // Move the number clear of the logo before bringing it up beside the name.
        let belowX = logoRect.midX - numberColumnWidth / 2
        let besideX = logoRect.maxX + 6
        let x = compactRows ? besideX : belowX + (besideX - belowX) * layoutProgress(headerExpansion, from: 0, to: 0.65)
        let y = 28 + ((rowHeight - 16) / 2 - 28) * numberAlignment
        return NSRect(x: x, y: y, width: numberColumnWidth, height: 16)
    }
    var channelNameX: CGFloat { max(logoRect.maxX, numberRect.maxX) + 6 }
    var channelColumnWidth: CGFloat {
        if logosOnly { return logoWidth + 16 }
        return max(146 + (Self.channelWidth - 146) * headerExpansion, channelNameX + 80)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .legacy
        scroll.drawsBackground = false
        scroll.documentView = canvas
        canvas.clipsToBounds = true
        headers.clipsToBounds = true
        clock.clipsToBounds = true
        canvas.owner = self
        headers.owner = self
        clock.owner = self
        addSubview(scroll)
        addSubview(headers)
        addSubview(clock)
        scroll.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
            object: scroll.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrolled() }
            }
        scrollObserver = NotificationCenter.default.addObserver(forName: NSScrollView.didLiveScrollNotification,
            object: scroll, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.userScrolled() }
            }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(at: Date()) }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    required init?(coder: NSCoder) { nil }
    deinit {
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        timer?.invalidate()
    }

    override func layout() {
        super.layout()
        now = Date()
        let w = channelColumnWidth, h = Self.headerHeight
        scroll.frame = NSRect(x: w, y: h, width: max(0, bounds.width - w), height: max(0, bounds.height - h))
        sizeCanvas()
        headers.frame = NSRect(x: 0, y: h, width: w, height: scroll.contentView.bounds.height)
        clock.frame = NSRect(x: 0, y: 0, width: max(0, bounds.width), height: h)
        positionTimeline()
    }

    func update(timeline source: GuideTimeline, monitor: Monitor, selectedID: Int?, dataReady: Bool,
                navigation: GuideNavigation, hasLiveStream: Bool, recordingIndex: GuideRecordingIndex?, zoomScale: Double = 1,
                logosOnly: Bool = false, clockFormat: ClockFormat, language: AppLanguage, now: Date = Date(),
                select: @escaping (Int?) -> Void, playChannel: @escaping (Channel) -> Void,
                compactRows: Bool = false, preview: @escaping (Programme) -> Void = { _ in }) {
        applyingTimeline = true
        let previousSignature = signature
        let contentChanged = timeline.start != source.start || timeline.day != source.day
        let becameReady = dataReady && !self.dataReady
        self.preview = preview
        let densityChanged = compactRows != self.compactRows
        let topRow = offset.y / rowHeight
        self.compactRows = compactRows
        let newGeneration = "\(monitor.connection.baseURL?.absoluteString ?? "")|\(monitor.connection.username)|\(monitor.channelIconRevision)|\(monitor.connected)"
        let logoSourceChanged = logoGeneration != newGeneration
        if logoSourceChanged {
            logos.removeAll(); failedLogos.removeAll(); loadingLogos.removeAll(); logoGeneration = newGeneration
        }
        let timeline = logosOnly ? source.logosOnly(excluding: failedLogos) : source
        var hasher = Hasher()
        hasher.combine(timeline.start); hasher.combine(timeline.end)
        for row in timeline.rows {
            hasher.combine(row.id); hasher.combine(row.name); hasher.combine(row.channel?.number)
            hasher.combine(row.channel?.icon_public_url)
            for event in row.events {
                hasher.combine(event.id); hasher.combine(event.start); hasher.combine(event.stop)
                hasher.combine(event.title); hasher.combine(event.subtitle)
                hasher.combine(event.dvrUuid); hasher.combine(event.dvrState)
            }
        }
        let newSignature = hasher.finalize()
        let newZoom = GuideTimelineZoom.normalized(zoomScale)
        let zoomChanged = newZoom != self.zoomScale
        let anchor = zoomChanged && !followsNow ? zoomAnchor(now: now) : nil
        if newSignature != signature {
            let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            let newWidth = max(20, timeline.rows.compactMap { $0.channel?.number }.filter { $0 > 0 }.map {
                ceil(($0.formatted(.number.grouping(.never)) as NSString).size(withAttributes: [.font: font]).width)
            }.max() ?? 0)
            if newWidth != numberColumnWidth { numberColumnWidth = newWidth; needsLayout = true }
        }
        let changed = newSignature != signature || self.selectedID != selectedID || self.recordingIndex != recordingIndex ||
            self.clockFormat != clockFormat || self.language != language || logoSourceChanged || zoomChanged || densityChanged
        if self.logosOnly != logosOnly || densityChanged {
            self.logosOnly = logosOnly
            needsLayout = true
            headers.needsDisplay = true
            clock.needsDisplay = true
        }
        signature = newSignature
        self.timeline = timeline
        self.monitor = monitor
        self.selectedID = selectedID
        self.recordingIndex = recordingIndex
        self.zoomScale = newZoom
        self.clockFormat = clockFormat
        self.language = language
        self.dataReady = dataReady
        self.hasLiveStream = hasLiveStream
        self.select = select
        self.playChannel = playChannel
        self.now = now
        pendingNavigation = navigation
        if changed {
            sizeCanvas()
            if densityChanged {
                canvas.clearHover()
                scrollTo(x: offset.x, y: topRow * rowHeight)
            }
            if let anchor {
                let x = GuideTimelineZoom.offset(keeping: anchor.time, timelineStart: timeline.start,
                                                  scale: pointsPerSecond, anchorX: anchor.x)
                scrollTo(x: x, y: offset.y)
            }
            canvas.needsDisplay = true; headers.needsDisplay = true; clock.needsDisplay = true
            loadVisibleLogos()
        }
        if becameReady || contentChanged || newSignature != previousSignature { restorePosition = true }
        applyingTimeline = false
        positionTimeline()
    }

    private weak var monitor: Monitor?
    private func zoomAnchor(now: Date) -> (time: Date, x: CGFloat) {
        let left = offset.x, right = left + viewport.width
        if let selectedID {
            for (index, row) in timeline.rows.enumerated() {
                if let event = row.events.first(where: { $0.id == selectedID }),
                   let rect = eventRect(event, row: index), rect.maxX > left, rect.minX < right {
                    let point = (max(left, rect.minX) + min(right, rect.maxX)) / 2
                    return (timeline.start.addingTimeInterval(Double(point / pointsPerSecond)), point - left)
                }
            }
        }
        let nowX = CGFloat(now.timeIntervalSince(timeline.start)) * pointsPerSecond
        if now >= timeline.start && now < timeline.end && nowX >= left && nowX <= right {
            return (now, nowX - left)
        }
        return (timeline.start.addingTimeInterval(Double((left + viewport.width / 2) / pointsPerSecond)), viewport.width / 2)
    }
    private func sizeCanvas() {
        // Keep enough room after the marker even when today's schedule ends at midnight.
        let width = max(contentWidth, ceil((nowScrollOffset ?? 0) + viewport.width))
        let size = NSSize(width: width, height: max(viewport.height, contentHeight))
        if canvas.frame.size != size { canvas.setFrameSize(size) }
    }
    private func scrolled() {
        didChangeHorizontalOffset = offset.x != lastScrollX
        lastScrollX = offset.x
        headers.needsDisplay = true
        clock.needsDisplay = true
        canvas.clearHover()
        // Cards whose titles begin outside the viewport retain a visible title.
        canvas.needsDisplay = true
        loadVisibleLogos()
        rememberPosition()
    }

    private func rememberPosition(manual: Bool = false) {
        guard dataReady || manual, !applyingTimeline, !restorePosition, viewport.width > 0,
              let navigation = pendingNavigation, navigation.id == completedNavigation,
              let session = monitor?.guideSession else { return }
        let location = max(0, offset.y / rowHeight)
        let index = Int(location)
        guard timeline.rows.indices.contains(index) else { return }
        session.position = GuideSession.Position(navigationID: navigation.id,
            time: timeline.start.addingTimeInterval(offset.x / pointsPerSecond),
            followsNow: followsNow, channel: timeline.rows[index].id, row: index, fraction: location - CGFloat(index))
    }

    private func userScrolled() {
        if didChangeHorizontalOffset { followsNow = false }
        didChangeHorizontalOffset = false
        rememberPosition(manual: true)
    }

    private var nowScrollOffset: CGFloat? {
        guard Calendar.current.isDate(timeline.day, inSameDayAs: now) else { return nil }
        return GuideTimelineZoom.nowOffset(now: now, start: timeline.start, end: timeline.end,
                                          scale: pointsPerSecond, viewportWidth: viewport.width)
    }

    private func positionTimeline() {
        guard viewport.width > 0, let navigation = pendingNavigation else { return }
        let newNavigation = completedNavigation != navigation.id
        if newNavigation {
            followsNow = navigation.isToday
            // A date or evening jump needs the loaded grid's time range.
            guard followsNow || dataReady else { return }
            completedNavigation = navigation.id
        }
        var restoredTime = false
        if restorePosition, dataReady, !timeline.rows.isEmpty {
            if let saved = monitor?.guideSession.position {
                let row = timeline.rows.firstIndex { $0.id == saved.channel } ?? saved.row
                let y = (CGFloat(row) + saved.fraction) * rowHeight
                let sameTarget = saved.navigationID == navigation.id
                if sameTarget { followsNow = saved.followsNow; restoredTime = true }
                let x = sameTarget && !followsNow ? saved.time.timeIntervalSince(timeline.start) * pointsPerSecond : offset.x
                scrollTo(x: x, y: y)
            }
            restorePosition = false
        }
        if followsNow, let x = nowScrollOffset {
            if x + viewport.width > canvas.frame.width { sizeCanvas() }
            if abs(x - offset.x) >= 0.5 { scrollTo(x: x, y: offset.y) }
        } else if newNavigation, !followsNow, !restoredTime {
            let x = CGFloat(navigation.target.timeIntervalSince(timeline.start)) * pointsPerSecond
            scrollTo(x: x, y: offset.y)
        }
        rememberPosition()
    }
    private func scrollTo(x: CGFloat, y: CGFloat) {
        let point = NSPoint(x: min(max(0, canvas.frame.width - viewport.width), max(0, x)),
                            y: min(max(0, contentHeight - viewport.height), max(0, y)))
        scroll.contentView.scroll(to: point)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    func tick(at now: Date) {
        self.now = now
        canvas.needsDisplay = true; clock.needsDisplay = true
        positionTimeline()
    }
    func visibleRows(in rect: NSRect) -> Range<Int> {
        let count = timeline.rows.count
        let first = min(count, max(0, Int(floor(rect.minY / rowHeight))))
        let last = min(count, max(first, Int(ceil(rect.maxY / rowHeight))))
        return first..<last
    }
    func eventRect(_ event: Programme, row: Int) -> NSRect? {
        guard let bounds = timeline.bounds(for: event) else { return nil }
        return NSRect(x: CGFloat(bounds.offset) * pointsPerSecond + 1,
                      y: CGFloat(row) * rowHeight + 2,
                      width: max(0, CGFloat(bounds.duration) * pointsPerSecond - 2),
                      height: rowHeight - 4)
    }
    func event(at point: NSPoint) -> (Programme, Channel?)? {
        let index = Int(floor(point.y / rowHeight))
        guard index >= 0, index < timeline.rows.count else { return nil }
        let row = timeline.rows[index]
        guard let event = row.events.first(where: { eventRect($0, row: index)?.contains(point) == true }) else { return nil }
        return (event, row.channel)
    }
    func selectEvent(_ event: Programme, channel: Channel?, double: Bool) {
        select(event.id)
        if double, let channel = GuideProgrammePlayback.channel(for: event, channel: channel, now: Date()) { playChannel(channel) }
    }
    func moveSelection(keyCode: UInt16) -> Bool {
        guard [123, 124, 125, 126].contains(keyCode), !timeline.rows.isEmpty else { return false }
        var rowIndex = timeline.rows.firstIndex { row in row.events.contains { $0.id == selectedID } }
            ?? visibleRows(in: NSRect(origin: offset, size: viewport)).first ?? 0
        var row = timeline.rows[rowIndex]
        guard !row.events.isEmpty else { return false }
        var eventIndex = row.events.firstIndex { $0.id == selectedID }
            ?? row.events.firstIndex { $0.isCurrent(at: Date()) } ?? 0
        if keyCode == 123 || keyCode == 124 {
            eventIndex = min(row.events.count - 1, max(0, eventIndex + (keyCode == 123 ? -1 : 1)))
        } else {
            let time = (row.events[eventIndex].start + row.events[eventIndex].stop) / 2
            rowIndex = min(timeline.rows.count - 1, max(0, rowIndex + (keyCode == 126 ? -1 : 1)))
            row = timeline.rows[rowIndex]
            guard !row.events.isEmpty else { return false }
            eventIndex = row.events.firstIndex { $0.start <= time && $0.stop > time }
                ?? row.events.indices.min(by: { abs(row.events[$0].start - time) < abs(row.events[$1].start - time) }) ?? 0
        }
        let event = row.events[eventIndex]
        selectEvent(event, channel: row.channel, double: false)
        if let rect = eventRect(event, row: rowIndex) {
            var x = offset.x, y = offset.y
            if rect.minX < x { x = rect.minX }
            else if rect.maxX > x + viewport.width { x = rect.maxX - viewport.width }
            if rect.minY < y { y = rect.minY }
            else if rect.maxY > y + viewport.height { y = rect.maxY - viewport.height }
            let previousX = offset.x
            scrollTo(x: x, y: y)
            if offset.x != previousX { followsNow = false; rememberPosition(manual: true) }
        }
        return true
    }
    func previewSelection() -> Bool {
        guard let id = selectedID else { return false }
        for row in timeline.rows {
            if let event = row.events.first(where: { $0.id == id }) {
                preview(event)
                return true
            }
        }
        return false
    }

    func playSelection() -> Bool {
        guard let id = selectedID else { return false }
        for row in timeline.rows {
            if let event = row.events.first(where: { $0.id == id }),
               let channel = GuideProgrammePlayback.channel(for: event, channel: row.channel, now: Date()) {
                playChannel(channel)
                return true
            }
        }
        return false
    }
    func clickChannel(_ index: Int, double: Bool) {
        guard index >= 0, index < timeline.rows.count, hasLiveStream || double,
              let channel = timeline.rows[index].channel else { return }
        playChannel(channel)
    }
    func forwardScroll(_ event: NSEvent) { scroll.scrollWheel(with: event) }
    func timeLabel(_ date: Date) -> String { L10n.time(date, seconds: false, format: clockFormat) }
    func logo(for id: String) -> NSImage? { logos[id] }
    private func loadVisibleLogos() {
        guard let monitor, monitor.connected else { return }
        let generation = logoGeneration
        let rect = NSRect(origin: offset, size: viewport)
        for index in visibleRows(in: rect) {
            guard let channel = timeline.rows[index].channel, channel.hasLogoReference,
                  logos[channel.uuid] == nil, !loadingLogos.contains(channel.uuid), !failedLogos.contains(channel.uuid) else { continue }
            loadingLogos.insert(channel.uuid)
            Task { [weak self, weak monitor] in
                guard let monitor else { return }
                let image = await monitor.channelIcon(for: channel)
                guard let self, self.logoGeneration == generation else { return }
                self.loadingLogos.remove(channel.uuid)
                if let image {
                    self.logos[channel.uuid] = image
                } else {
                    self.failedLogos.insert(channel.uuid)
                    if self.logosOnly, self.timeline.rows.contains(where: { $0.id == channel.uuid }) {
                        self.timeline = self.timeline.logosOnly(excluding: self.failedLogos)
                        self.sizeCanvas()
                        self.canvas.needsDisplay = true
                        self.loadVisibleLogos()
                    }
                }
                self.headers.needsDisplay = true
            }
        }
    }
}

private func guideText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor,
                       alignment: NSTextAlignment = .left) {
    guard rect.width > 1, rect.height > 1 else { return }
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    style.alignment = alignment
    (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
}

@MainActor
private final class GuideNativeCanvas: NSView {
    weak var owner: GuideNativeTimeline?
    private var pointerTracking: NSTrackingArea?
    private var hoveredEventID: Int?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerTracking = area
    }
    override func mouseMoved(with event: NSEvent) {
        guard let owner, let (programme, _) = owner.event(at: convert(event.locationInWindow, from: nil)) else {
            clearHover()
            return
        }
        guard hoveredEventID != programme.id else { return }
        hoveredEventID = programme.id
        let title = programme.title ?? "–"
        let subtitle = programme.subtitle.flatMap { !$0.isEmpty && $0 != title ? $0 : nil }
        toolTip = [title, subtitle].compactMap { $0 }.joined(separator: "\n")
    }
    override func mouseExited(with event: NSEvent) { clearHover() }
    func clearHover() {
        guard hoveredEventID != nil else { return }
        hoveredEventID = nil
        toolTip = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        WorkspacePalette.panel.setFill(); dirtyRect.fill()
        let visible = visibleRect.intersection(bounds)
        let paint = dirtyRect.intersection(visible)
        guard !paint.isEmpty else { return }
        let now = owner.now
        let lineColor = WorkspacePalette.border
        for index in owner.visibleRows(in: paint) {
            let row = owner.timeline.rows[index]
            let y = CGFloat(index) * owner.rowHeight
            lineColor.setStroke()
            let separator = NSBezierPath(); separator.move(to: NSPoint(x: paint.minX, y: y + owner.rowHeight - 0.5))
            separator.line(to: NSPoint(x: paint.maxX, y: y + owner.rowHeight - 0.5)); separator.lineWidth = 0.5; separator.stroke()
            for event in row.events {
                guard let rect = owner.eventRect(event, row: index), rect.intersects(paint) else { continue }
                let status = GuideRecordingIndex.status(for: event, index: owner.recordingIndex)
                let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                WorkspacePalette.panel.setFill(); path.fill()
                let fill: NSColor = status == .scheduled ? .systemRed.withAlphaComponent(0.14) :
                    owner.selectedID == event.id ? owner.accent.workspace.selection :
                    event.isCurrent(at: now) ? WorkspacePalette.onAir : WorkspacePalette.upcoming
                fill.setFill(); path.fill()
                if owner.selectedID == event.id {
                    owner.accent.workspace.outline.setStroke(); path.lineWidth = 1.5; path.stroke()
                }
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                let visibleEvent = rect.intersection(visible)
                var textX = visibleEvent.minX + 10
                if status == .recording {
                    NSColor.systemRed.setFill()
                    NSBezierPath(ovalIn: NSRect(x: textX, y: rect.minY + 10, width: 7, height: 7)).fill()
                    textX += 11
                }
                let textWidth = max(0, visibleEvent.maxX - textX - 6)
                let subtitle = owner.compactRows ? nil : event.subtitle.flatMap { !$0.isEmpty && $0 != event.title ? $0 : nil }
                let top = subtitle == nil ? rect.midY - 9 : rect.minY + 5
                guideText(event.title ?? "–", in: NSRect(x: textX, y: top, width: textWidth, height: 18),
                          font: .systemFont(ofSize: owner.compactRows ? 14 : 15, weight: .semibold), color: WorkspacePalette.ink)
                if let subtitle {
                    guideText(subtitle, in: NSRect(x: textX, y: rect.minY + 24, width: textWidth, height: 16),
                              font: .systemFont(ofSize: 13), color: WorkspacePalette.secondary)
                }
                if visibleEvent.minX > rect.minX + 1 {
                    let fade = NSRect(x: visibleEvent.minX, y: rect.minY, width: 8, height: rect.height)
                    NSGradient(starting: NSColor.black.withAlphaComponent(0.18), ending: .clear)?.draw(in: fade, angle: 0)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        let nowX = CGFloat(now.timeIntervalSince(owner.timeline.start)) * owner.pointsPerSecond
        if now >= owner.timeline.start && now < owner.timeline.end && nowX >= paint.minX && nowX <= paint.maxX {
            WorkspacePalette.live.setFill(); NSRect(x: nowX - 0.75, y: paint.minY, width: 1.5, height: paint.height).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner, let (programme, channel) = owner.event(at: convert(event.locationInWindow, from: nil)) else { return }
        window?.makeFirstResponder(self)
        owner.selectEvent(programme, channel: channel, double: event.clickCount >= 2)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if event.isARepeat || owner?.previewSelection() == true { return }
        }
        if owner?.moveSelection(keyCode: event.keyCode) == true { return }
        if (event.keyCode == 36 || event.keyCode == 76), owner?.playSelection() == true { return }
        super.keyDown(with: event)
    }

}

@MainActor
private final class GuideNativeHeaders: NSView, NSViewToolTipOwner {
    weak var owner: GuideNativeTimeline?
    private var toolTipBounds = NSRect.zero
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard bounds != toolTipBounds else { return }
        toolTipBounds = bounds
        removeAllToolTips()
        if !bounds.isEmpty { addToolTip(bounds, owner: self, userData: nil) }
    }
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard let owner, let row = channelIndex(at: point), owner.timeline.rows.indices.contains(row) else { return "" }
        return owner.timeline.rows[row].name
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        WorkspacePalette.panel.setFill(); dirtyRect.fill()
        let visible = NSRect(x: 0, y: owner.offset.y, width: bounds.width, height: bounds.height)
        for index in owner.visibleRows(in: visible) {
            let row = owner.timeline.rows[index]
            let y = CGFloat(index) * owner.rowHeight - owner.offset.y
            let logo = owner.logo(for: row.id)
            if let image = logo {
                let box = owner.logoRect.offsetBy(dx: 0, dy: y)
                let scale = min(box.width / image.size.width, box.height / image.size.height)
                let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                let imageRect = NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                                       width: size.width, height: size.height)
                let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
                if let backing = ChannelLogoContrast.backdrop(for: image, on: scheme) {
                    backing.setFill()
                    let background = ChannelLogoContrast.backdropRect(for: image, in: imageRect.size)
                        .offsetBy(dx: imageRect.minX, dy: imageRect.minY).intersection(box)
                    NSBezierPath(roundedRect: background, xRadius: 2, yRadius: 2).fill()
                }
                image.draw(in: imageRect,
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            if !owner.logosOnly, let number = row.channel?.number, number > 0 {
                let numberRect = owner.numberRect.offsetBy(dx: 0, dy: y)
                guideText(number.formatted(.number.grouping(.never)), in: numberRect,
                          font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
                          color: WorkspacePalette.secondary, alignment: .center)
            }
            if !owner.logosOnly {
                let nameX = owner.channelNameX
                guideText(row.name, in: NSRect(x: nameX, y: y + (owner.rowHeight - 19) / 2, width: max(0, bounds.width - 8 - nameX), height: 19),
                          font: .systemFont(ofSize: 14), color: WorkspacePalette.ink)
            }
            WorkspacePalette.border.setFill()
            NSRect(x: 0, y: y + owner.rowHeight - 0.5, width: bounds.width, height: 0.5).fill()
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard let row = channelIndex(at: convert(event.locationInWindow, from: nil)) else { return }
        owner?.clickChannel(row, double: event.clickCount >= 2)
    }
    override func scrollWheel(with event: NSEvent) { owner?.forwardScroll(event) }

    private func channelIndex(at point: NSPoint) -> Int? {
        guard let owner else { return nil }
        return Int(floor((point.y + owner.offset.y) / owner.rowHeight))
    }
}

@MainActor
private final class GuideNativeClock: NSView {
    weak var owner: GuideNativeTimeline?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func scrollWheel(with event: NSEvent) { owner?.forwardScroll(event) }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        WorkspacePalette.chromeBottom.setFill(); dirtyRect.fill()
        let headingFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let count = String(owner.timeline.rows.count)
        let countWidth = ceil((count as NSString).size(withAttributes: [.font: headingFont]).width) + 2
        let countX = owner.logosOnly ? (owner.channelColumnWidth - countWidth) / 2 : owner.channelColumnWidth - countWidth - 8
        if !owner.logosOnly {
            guideText(L10n.text("guideChannel"), in: NSRect(x: 8, y: 7, width: countX - 14, height: 17),
                      font: headingFont, color: WorkspacePalette.secondary)
        }
        guideText(count, in: NSRect(x: countX, y: 7, width: countWidth, height: 17),
                  font: headingFont, color: WorkspacePalette.secondary, alignment: .center)
        NSGraphicsContext.saveGraphicsState()
        let visibleTimes = NSRect(x: owner.channelColumnWidth, y: 0, width: owner.viewport.width, height: bounds.height)
        visibleTimes.clip()
        let now = owner.now
        let nowX = owner.channelColumnWidth + CGFloat(now.timeIntervalSince(owner.timeline.start)) * owner.pointsPerSecond - owner.offset.x
        let showsNow = now >= owner.timeline.start && now < owner.timeline.end && (visibleTimes.minX...visibleTimes.maxX).contains(nowX)
        let label = owner.timeLabel(now) as NSString
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                                                        .foregroundColor: NSColor.white]
        let size = label.size(withAttributes: style)
        let badgeWidth = min(visibleTimes.width, ceil(size.width) + 16)
        let showBadge = showsNow && badgeWidth >= ceil(size.width) + 4
        let badgeX = max(visibleTimes.minX, min(nowX - badgeWidth / 2, visibleTimes.maxX - badgeWidth))
        let badge = NSRect(x: badgeX, y: 4, width: badgeWidth, height: 20)
        let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let tickWidth = CGFloat(owner.tickInterval) * owner.pointsPerSecond
        let first = max(0, Int(floor(owner.offset.x / tickWidth)))
        let last = max(first, Int(ceil((owner.offset.x + owner.viewport.width) / tickWidth)))
        for tick in first...last {
            let x = owner.channelColumnWidth + CGFloat(tick) * tickWidth - owner.offset.x
            let date = owner.timeline.start.addingTimeInterval(Double(tick) * owner.tickInterval)
            WorkspacePalette.border.setFill()
            NSRect(x: x, y: 5, width: 1, height: bounds.height - 10).fill()
            let time = owner.timeLabel(date)
            let textWidth = ceil((time as NSString).size(withAttributes: [.font: tickFont]).width)
            let labelRect = NSRect(x: x + 5, y: 7, width: textWidth + 1, height: 17)
            if visibleTimes.contains(labelRect) && (!showBadge || !labelRect.intersects(badge.insetBy(dx: -3, dy: 0))) {
                guideText(time, in: labelRect, font: tickFont, color: WorkspacePalette.secondary)
            }
        }
        if showBadge {
            WorkspacePalette.timeBadge.setFill()
            NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
            WorkspacePalette.live.setFill()
            NSRect(x: nowX - 0.75, y: badge.maxY, width: 1.5, height: bounds.height - badge.maxY).fill()
            label.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2), withAttributes: style)
        }
        NSGraphicsContext.restoreGraphicsState()
        WorkspacePalette.border.setFill()
        NSRect(x: 0, y: bounds.height - 0.5, width: bounds.width, height: 0.5).fill()
    }
}
