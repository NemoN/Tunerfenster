import SwiftUI

struct GuideNavigation: Equatable {
    let id = UUID()
    let target: Date
    let isToday: Bool
}

struct GuideVisibleRows {
    static func range(count: Int, offset: CGFloat, height: CGFloat, rowHeight: CGFloat, headerHeight: CGFloat) -> Range<Int> {
        let first = min(count, max(0, Int(max(0, offset - headerHeight) / rowHeight) - 2))
        let last = min(count, Int((offset + (height > 0 ? height : 800)) / rowHeight) + 3)
        return first..<max(first, last)
    }
}

private final class GuideVerticalPosition {
    var offset: CGFloat = 0
}

private final class GuideEventTimeCache {
    private let values: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 4096
        return cache
    }()

    func label(for event: Programme, format: ClockFormat, language: AppLanguage) -> String {
        let key = "\(event.start)|\(event.stop)|\(format.rawValue)|\(language.rawValue)|\(TimeZone.current.identifier)" as NSString
        if let value = values.object(forKey: key) { return value as String }
        let value = L10n.time(event.startDate, seconds: false, format: format) + " – " +
            L10n.time(event.stopDate, seconds: false, format: format)
        values.setObject(value as NSString, forKey: key)
        return value
    }
}

struct GuideNowFollow {
    static func target(nowX: CGFloat, offset: CGFloat, viewport: CGFloat, contentWidth: CGFloat) -> CGFloat? {
        guard viewport > 0, nowX >= offset, nowX <= offset + viewport,
              nowX >= offset + viewport * 0.8 else { return nil }
        let maximum = max(0, contentWidth - viewport)
        let target = min(maximum, max(0, nowX - viewport * 0.4))
        return target > offset + 1 ? target : nil
    }
}

struct GuideTimelineView: View {
    let timeline: GuideTimeline
    @ObservedObject var monitor: Monitor
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @ObservedObject private var language = LanguageStore.shared
    @Binding var selectedID: Int?
    var dataReady: Bool
    var navigation: GuideNavigation
    var hasLiveStream: Bool
    var recordingIndex: GuideRecordingIndex?
    var playChannel: (Channel) -> Void
    @State private var horizontalOffset: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var verticalPosition = GuideVerticalPosition()
    @State private var timeLabels = GuideEventTimeCache()
    @State private var visibleRowRange: Range<Int> = 0..<0
    @State private var viewportHeight: CGFloat = 0
    @State private var completedNavigation: UUID?
    @StateObject private var horizontalScroller = GuideHorizontalScrollerController()

    private let channelWidth: CGFloat = 207
    private let headerHeight: CGFloat = 30
    private let rowHeight: CGFloat = 56
    private let pointsPerSecond: CGFloat = 180 / 3600
    private let tickInterval: TimeInterval = 1800

    private var tickCount: Int { Int(ceil(timeline.end.timeIntervalSince(timeline.start) / tickInterval)) }
    private var timelineWidth: CGFloat { CGFloat(timeline.end.timeIntervalSince(timeline.start)) * pointsPerSecond }
    private var rowsHeight: CGFloat { CGFloat(timeline.rows.count) * rowHeight }
    private var visibleRows: Range<Int> {
        let count = timeline.rows.count
        return min(count, visibleRowRange.lowerBound)..<min(count, visibleRowRange.upperBound)
    }

    var body: some View {
        VStack(spacing: 0) {
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.text("guideChannel"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: headerHeight).padding(.horizontal, 8)
                        .hidden().accessibilityHidden(true)
                    ZStack(alignment: .topLeading) {
                        ForEach(visibleRows, id: \.self) { index in
                            let row = timeline.rows[index]
                            GuideChannelHeader(row: row, monitor: monitor)
                                .frame(width: channelWidth - 16, height: rowHeight, alignment: .leading)
                                .padding(.horizontal, 8)
                                .background(Color(nsColor: .controlBackgroundColor))
                                .overlay(alignment: .bottom) { Divider() }
                                .help(row.name)
                                .contentShape(Rectangle())
                                .onTapGesture(count: hasLiveStream ? 1 : 2) {
                                    if let channel = row.channel { playChannel(channel) }
                                }
                                .offset(y: CGFloat(index) * rowHeight)
                        }
                    }
                    .frame(width: channelWidth, height: rowsHeight, alignment: .topLeading)
                }
                .frame(width: channelWidth)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(0..<tickCount, id: \.self) { tick in
                                    Color.clear
                                        .frame(width: tickWidth(tick), height: headerHeight, alignment: .leading)
                                        .id(tick)
                                }
                            }
                            .hidden().accessibilityHidden(true)
                            ZStack(alignment: .topLeading) {
                                ForEach(visibleRows, id: \.self) { index in
                                    timelineRow(timeline.rows[index])
                                        .offset(y: CGFloat(index) * rowHeight)
                                }
                            }
                            .frame(width: timelineWidth, height: rowsHeight, alignment: .topLeading)
                        }
                        .frame(width: timelineWidth, alignment: .leading)
                        .background {
                            if #unavailable(macOS 15.0) {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: GuideHorizontalOffsetKey.self,
                                                           value: geometry.frame(in: .named("guideTimelineScroll")).minX)
                                }
                            }
                        }
                        .background(GuideHorizontalScrollProbe(controller: horizontalScroller))
                    }
                    .scrollIndicators(.hidden)
                    .coordinateSpace(name: "guideTimelineScroll")
                    .onPreferenceChange(GuideHorizontalOffsetKey.self) { updateOffset(max(0, -$0)) }
                    .modifier(GuideScrollTracking { updateOffset($0) })
                    .background {
                        GeometryReader { geometry in
                            Color.clear.onAppear { viewportWidth = geometry.size.width }
                                .onChange(of: geometry.size.width) { _, width in viewportWidth = width }
                        }
                    }
                    .onAppear { navigateIfReady(proxy) }
                    .onChange(of: dataReady) { _, ready in
                        if ready { navigateIfReady(proxy) }
                    }
                    .onChange(of: navigation) { _, _ in navigateIfReady(proxy) }
                }
            }
            .background {
                if #unavailable(macOS 15.0) {
                    GeometryReader { geometry in
                        Color.clear.preference(key: GuideVerticalOffsetKey.self,
                                               value: geometry.frame(in: .named("guideVerticalScroll")).minY)
                    }
                }
            }
            .background {
                if #unavailable(macOS 15.0) {
                    GuideLegacyVerticalObserver { updateVisibleRows(offset: $0) }
                }
            }
        }
        .coordinateSpace(name: "guideVerticalScroll")
        .onPreferenceChange(GuideVerticalOffsetKey.self) { updateVisibleRows(offset: max(0, -$0)) }
        .modifier(GuideVerticalScrollTracking { updateVisibleRows(offset: $0) })
        .background {
            GeometryReader { geometry in
                Color.clear.onAppear {
                    viewportHeight = geometry.size.height
                    updateVisibleRows(height: geometry.size.height)
                }
                .onChange(of: geometry.size.height) { _, height in
                    viewportHeight = height
                    updateVisibleRows(height: height)
                }
            }
        }
        .onChange(of: timeline.rows.count) { _, _ in updateVisibleRows() }
        .overlay(alignment: .top) { pinnedTimeHeader }
        .overlay(alignment: .topLeading) { currentTimeMarker }
        .background(Color(nsColor: .windowBackgroundColor))
            HStack(spacing: 0) {
                Color.clear.frame(width: channelWidth)
                GuidePinnedHorizontalScroller(controller: horizontalScroller)
                    .frame(maxWidth: .infinity).frame(height: 14)
            }
            .frame(height: 14)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var currentTimeMarker: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            GeometryReader { geometry in
                let x = channelWidth + CGFloat(context.date.timeIntervalSince(timeline.start)) * pointsPerSecond - horizontalOffset
                if context.date >= timeline.start && context.date < timeline.end && x >= channelWidth && x < geometry.size.width {
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .fill(Color(nsColor: .systemRed))
                            .frame(width: 1.5, height: max(0, geometry.size.height - headerHeight))
                            .offset(x: x - 0.75, y: headerHeight)
                        GuideNowPointer()
                            .fill(Color(nsColor: .systemRed))
                            .frame(width: 8, height: 5)
                            .offset(x: x - 4, y: headerHeight - 2)
                    }
                }
            }
            .onChange(of: context.date) { _, now in advanceToKeepNowVisible(now) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var pinnedTimeHeader: some View {
        HStack(spacing: 0) {
            Text(L10n.text("guideChannel"))
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .frame(width: channelWidth - 16, alignment: .leading).padding(.horizontal, 8)
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    ForEach(visibleTicks(width: geometry.size.width), id: \.self) { tick in
                        let time = timeline.start.addingTimeInterval(Double(tick) * tickInterval)
                        Text(L10n.time(time, seconds: false, format: clockFormat))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: tickWidth(tick), height: headerHeight, alignment: .leading)
                            .offset(x: CGFloat(tick) * CGFloat(tickInterval) * pointsPerSecond - horizontalOffset)
                    }
                }
                .frame(width: geometry.size.width, height: headerHeight, alignment: .leading)
                .clipped()
            }.frame(height: headerHeight)
        }
        .frame(maxWidth: .infinity).frame(height: headerHeight)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
        .allowsHitTesting(false)
    }

    private func tickWidth(_ tick: Int) -> CGFloat {
        min(CGFloat(tickInterval) * pointsPerSecond,
            max(0, timelineWidth - CGFloat(tick) * CGFloat(tickInterval) * pointsPerSecond))
    }

    private func visibleTicks(width: CGFloat) -> Range<Int> {
        let interval = CGFloat(tickInterval) * pointsPerSecond
        let first = max(0, Int(horizontalOffset / interval) - 1)
        let last = min(tickCount, Int((horizontalOffset + width) / interval) + 2)
        return first..<max(first, last)
    }

    private func navigateIfReady(_ proxy: ScrollViewProxy) {
        guard dataReady, completedNavigation != navigation.id else { return }
        let duration = viewportWidth > 0 ? Double(viewportWidth / pointsPerSecond) : 4 * 3600
        let target = navigation.isToday ? timeline.initialTime(now: Date(), visibleDuration: duration) : navigation.target
        completedNavigation = navigation.id
        scroll(to: target, proxy: proxy)
    }

    private func scroll(to target: Date, proxy: ScrollViewProxy) {
        let tick = min(max(0, Int(target.timeIntervalSince(timeline.start) / tickInterval)), max(0, tickCount - 1))
        DispatchQueue.main.async { proxy.scrollTo(tick, anchor: .leading) }
    }

    private func updateOffset(_ offset: CGFloat) {
        horizontalOffset = offset
    }

    private func updateVisibleRows(offset: CGFloat? = nil, height: CGFloat? = nil) {
        if let offset { verticalPosition.offset = offset }
        let next = GuideVisibleRows.range(count: timeline.rows.count, offset: verticalPosition.offset,
                                          height: height ?? viewportHeight, rowHeight: rowHeight,
                                          headerHeight: headerHeight)
        if next != visibleRowRange { visibleRowRange = next }
    }

    private func advanceToKeepNowVisible(_ now: Date) {
        guard dataReady, Calendar.current.isDate(timeline.day, inSameDayAs: now),
              now >= timeline.start, now < timeline.end else { return }
        let nowX = CGFloat(now.timeIntervalSince(timeline.start)) * pointsPerSecond
        guard let target = GuideNowFollow.target(nowX: nowX, offset: horizontalOffset,
                                                 viewport: viewportWidth, contentWidth: timelineWidth) else { return }
        horizontalScroller.scroll(toOffset: target)
    }

    private func timelineRow(_ row: GuideTimeline.Row) -> some View {
        ZStack(alignment: .topLeading) {
            Color(nsColor: .controlBackgroundColor)
            ForEach(visibleEvents(row)) { event in
                if let bounds = timeline.bounds(for: event) {
                    programme(event, channel: row.channel, startOffset: CGFloat(bounds.offset) * pointsPerSecond,
                              width: CGFloat(bounds.duration) * pointsPerSecond)
                        .offset(x: CGFloat(bounds.offset) * pointsPerSecond)
                }
            }
        }
        .frame(width: timelineWidth, height: rowHeight)
        .clipped()
        .overlay(alignment: .bottom) { Divider() }
    }

    private func visibleEvents(_ row: GuideTimeline.Row) -> [Programme] {
        let start = timeline.start.timeIntervalSince1970 + Double(horizontalOffset / pointsPerSecond) - 3600
        let width = viewportWidth > 0 ? viewportWidth : 1200
        let end = start + Double(width / pointsPerSecond) + 7200
        return row.events.filter { $0.stop > start && $0.start < end }
    }

    private func programme(_ event: Programme, channel: Channel?, startOffset: CGFloat, width: CGFloat) -> some View {
        let time = timeLabels.label(for: event, format: clockFormat, language: language.language)
        let recording = GuideRecordingIndex.status(for: event, index: recordingIndex)
        let clippedOffset = max(0, horizontalOffset - startOffset)
        let startsOffscreen = clippedOffset > 1 || event.startDate < timeline.start
        return Button {
            selectedID = event.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if recording == .recording {
                        Image(systemName: "circle.fill").font(.system(size: 7))
                            .foregroundStyle(ThemeColors.recording).accessibilityHidden(true)
                    }
                    Text(event.title ?? "–").font(.callout.weight(.medium)).lineLimit(1)
                }
                if let subtitle = event.subtitle, !subtitle.isEmpty, subtitle != event.title {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 6 + min(max(0, horizontalOffset - CGFloat(event.startDate.timeIntervalSince(timeline.start)) * pointsPerSecond), max(0, width - 100)))
            .padding(.trailing, 6)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .controlBackgroundColor))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4).fill(recording == .scheduled ? ThemeColors.recording.opacity(0.14) :
                            selectedID == event.id ? Color.accentColor.opacity(0.22) :
                            event.isCurrent(at: Date()) ? Color.yellow.opacity(0.16) : Color.primary.opacity(0.035))
                    }
                    .overlay {
                        if recording == .scheduled && selectedID == event.id {
                            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
            }
            .overlay(alignment: .leading) {
                if startsOffscreen && clippedOffset < width - 1 {
                    LinearGradient(colors: [.primary.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                        .offset(x: clippedOffset)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            selectedID = event.id
            if let channel = GuideProgrammePlayback.channel(for: event, channel: channel, now: Date()) {
                playChannel(channel)
            }
        })
        .frame(width: max(0, width - 2), height: rowHeight - 4)
        .offset(x: 1, y: 2)
        .clipped()
        .help("\(time) · \(event.title ?? "–")")
        .accessibilityLabel("\(time), \(event.title ?? "–")" + (recording.map { ", " + L10n.text($0 == .recording ? "recordingActive" : "guideScheduled") } ?? ""))
    }
}

private struct GuideNowPointer: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private struct GuideHorizontalOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct GuideVerticalOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

@MainActor
final class GuideInvisibleHorizontalScroller: NSScroller {
    override func draw(_ dirtyRect: NSRect) { }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class GuideHorizontalScrollerController: ObservableObject {
    private weak var scrollView: NSScrollView?
    private weak var scroller: NSScroller?
    private var observations = [NSObjectProtocol]()

    func attach(_ scrollView: NSScrollView) {
        if !(scrollView.horizontalScroller is GuideInvisibleHorizontalScroller) {
            scrollView.horizontalScroller = GuideInvisibleHorizontalScroller(frame: NSRect(x: 0, y: 0, width: 100, height: 14))
        }
        scrollView.hasHorizontalScroller = true
        guard self.scrollView !== scrollView else { synchronize(); return }
        observations.forEach(NotificationCenter.default.removeObserver)
        observations.removeAll()
        self.scrollView = scrollView
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            observations.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.synchronize() }
            })
        }
        synchronize()
    }

    func attach(_ scroller: NSScroller) {
        guard self.scroller !== scroller else { return }
        self.scroller = scroller
        synchronize()
    }

    func synchronize() {
        guard let scroller, let scrollView, let document = scrollView.documentView else { return }
        let visible = scrollView.contentView.bounds.width
        let width = document.bounds.width
        let maximum = max(0, width - visible)
        scroller.isEnabled = maximum > 0
        scroller.knobProportion = width > 0 ? min(1, visible / width) : 1
        scroller.doubleValue = maximum > 0 ? min(1, max(0, scrollView.contentView.bounds.minX / maximum)) : 0
    }

    func scroll(to fraction: Double) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maximum = max(0, document.bounds.width - clip.bounds.width)
        clip.scroll(to: NSPoint(x: CGFloat(min(1, max(0, fraction))) * maximum, y: clip.bounds.minY))
        scrollView.reflectScrolledClipView(clip)
        synchronize()
    }

    func scroll(toOffset offset: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maximum = max(0, document.bounds.width - clip.bounds.width)
        clip.scroll(to: NSPoint(x: min(maximum, max(0, offset)), y: clip.bounds.minY))
        scrollView.reflectScrolledClipView(clip)
        synchronize()
    }

    func scrollPage(_ direction: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maximum = max(0, document.bounds.width - clip.bounds.width)
        let target = min(maximum, max(0, clip.bounds.minX + direction * clip.bounds.width * 0.9))
        clip.scroll(to: NSPoint(x: target, y: clip.bounds.minY))
        scrollView.reflectScrolledClipView(clip)
        synchronize()
    }

    deinit { observations.forEach(NotificationCenter.default.removeObserver) }
}

private struct GuideHorizontalScrollProbe: NSViewRepresentable {
    let controller: GuideHorizontalScrollerController

    final class Probe: NSView {
        weak var controller: GuideHorizontalScrollerController?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); configureLater() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); configureLater() }
        func configureLater() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scrollView = self.enclosingScrollView else { return }
                self.controller?.attach(scrollView)
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        guard view.controller !== controller else { return }
        view.controller = controller
        view.configureLater()
    }
}

private struct GuidePinnedHorizontalScroller: NSViewRepresentable {
    let controller: GuideHorizontalScrollerController

    @MainActor final class Coordinator: NSObject {
        let controller: GuideHorizontalScrollerController
        init(_ controller: GuideHorizontalScrollerController) { self.controller = controller }
        @objc func moved(_ scroller: NSScroller) {
            switch scroller.hitPart {
            case .decrementPage: controller.scrollPage(-1)
            case .incrementPage: controller.scrollPage(1)
            default: controller.scroll(to: scroller.doubleValue)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller) }
    func makeNSView(context: Context) -> NSScroller {
        let scroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 100, height: 14))
        scroller.scrollerStyle = .legacy
        scroller.controlSize = .small
        scroller.target = context.coordinator
        scroller.action = #selector(Coordinator.moved(_:))
        scroller.setAccessibilityLabel(L10n.text("guideScrollTimeline"))
        controller.attach(scroller)
        return scroller
    }
    func updateNSView(_ scroller: NSScroller, context: Context) {
        scroller.setAccessibilityLabel(L10n.text("guideScrollTimeline"))
        controller.attach(scroller)
    }
}

private struct GuideScrollTracking: ViewModifier {
    let update: (CGFloat) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.x + geometry.contentInsets.leading)
            } action: { _, offset in
                update(offset)
            }
        } else {
            content
        }
    }
}

private struct GuideVerticalScrollTracking: ViewModifier {
    let update: (CGFloat) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, offset in
                update(offset)
            }
        } else {
            content
        }
    }
}

private struct GuideLegacyVerticalObserver: NSViewRepresentable {
    let update: (CGFloat) -> Void

    final class Probe: NSView {
        var update: (CGFloat) -> Void = { _ in }
        private weak var scroll: NSScrollView?
        private var observation: NSObjectProtocol?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); configureLater() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); configureLater() }
        func configureLater() { DispatchQueue.main.async { [weak self] in self?.configure() } }
        private func configure() {
            guard let enclosing = enclosingScrollView else { return }
            if scroll !== enclosing {
                if let observation { NotificationCenter.default.removeObserver(observation) }
                scroll = enclosing
                enclosing.contentView.postsBoundsChangedNotifications = true
                observation = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                    object: enclosing.contentView, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.report() }
                    }
            }
            report()
        }
        private func report() {
            guard let scroll, let document = scroll.documentView else { return }
            let bounds = scroll.contentView.bounds
            let y = document.isFlipped ? bounds.minY : document.bounds.height - bounds.maxY
            update(max(0, y))
        }
        deinit { if let observation { NotificationCenter.default.removeObserver(observation) } }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.update = update; view.configureLater() }
}

private struct GuideChannelHeader: View {
    let row: GuideTimeline.Row
    @ObservedObject var monitor: Monitor
    @State private var logo: (key: String, image: NSImage)?

    private var logoKey: String {
        [monitor.connection.baseURL?.absoluteString ?? "", monitor.connection.username,
         row.id, row.channel?.icon_public_url ?? "", String(monitor.channelIconRevision),
         monitor.connected ? "online" : "offline"].joined(separator: "\n")
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                if let logo, logo.key == logoKey {
                    ChannelLogoArtwork(image: logo.image)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 51, height: 42)
            if let number = row.channel?.number, number > 0 {
                Text(number.formatted(.number.grouping(.never)))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 20, alignment: .trailing)
            } else {
                Color.clear.frame(width: 20)
            }
            Text(row.name).font(.callout).lineLimit(1)
        }
        .task(id: logoKey) {
            let key = logoKey
            guard let channel = row.channel, !(channel.icon_public_url ?? "").isEmpty else { logo = nil; return }
            let image = await monitor.channelIcon(for: channel)
            guard !Task.isCancelled else { return }
            logo = image.map { (key, $0) }
        }
    }
}
