import XCTest
import Combine
import SwiftUI
@testable import Tunerfenster

final class GuideLiveLayoutTests: XCTestCase {
    @MainActor func testChannelHeaderExpandsWithoutOverlappingOrMovingTheTimelineAbruptly() {
        let view = GuideNativeTimeline(frame: NSRect(x: 0, y: 0, width: 500, height: 280))
        var previous = view.channelColumnWidth
        for width in Array(500...720) + Array((500...720).reversed()) {
            view.setFrameSize(NSSize(width: width, height: 280))
            XCTAssertLessThanOrEqual(abs(view.channelColumnWidth - previous), 1)
            XCTAssertFalse(view.logoRect.intersects(view.numberRect))
            XCTAssertGreaterThanOrEqual(view.channelNameX, max(view.logoRect.maxX, view.numberRect.maxX) + 6)
            previous = view.channelColumnWidth
        }
    }

    @MainActor func testCompactGuideGivesTheEmptyInspectorWidthBackToTheTimeline() {
        let content = AnyView(Text("Timeline"))
        let view = GuideLiveSplitContainer(timeline: content, details: content, video: nil)
        view.frame = NSRect(x: 0, y: 0, width: 680, height: 300)
        let timeline = view.subviews[0]
        view.update(timeline: content, details: content, video: nil, showsDetails: false)
        view.layout()
        XCTAssertEqual(timeline.frame, view.bounds)
        XCTAssertTrue(view.subviews[1].isHidden)
        view.update(timeline: content, details: content, video: nil, showsDetails: true)
        view.layout()
        XCTAssertTrue(timeline === view.subviews[0])
        XCTAssertFalse(view.subviews[1].isHidden)
        XCTAssertLessThan(timeline.frame.width, view.bounds.width)
    }

    func testLiveVideoKeepsAspectRatioAndFitsTheGuide() {
        let size = CGSize(width: 1000, height: 600)
        let small = GuideLiveLayout(size: size, preferredWidth: 320, showsVideo: true)
        let large = GuideLiveLayout(size: size, preferredWidth: 640, showsVideo: true)
        XCTAssertEqual(small.videoHeight, (small.sidebarWidth - 2 * small.videoInset) * 9 / 16, accuracy: 0.001)
        XCTAssertEqual(large.videoHeight, (large.sidebarWidth - 2 * large.videoInset) * 9 / 16, accuracy: 0.001)
        XCTAssertGreaterThan(large.videoHeight, small.videoHeight)
        XCTAssertLessThan(large.timelineWidth, small.timelineWidth)
        XCTAssertEqual(large.timelineWidth + large.columnGap + large.sidebarWidth, size.width, accuracy: 0.001)
        XCTAssertEqual(large.detailsHeight + large.rowGap + large.videoHeight + large.videoInset, size.height, accuracy: 0.001)
    }

    func testWidthIsClampedByAvailableHeightAndDetailsWidth() {
        let layout = GuideLiveLayout(size: CGSize(width: 700, height: 400), preferredWidth: 900, showsVideo: true)
        XCTAssertGreaterThanOrEqual(layout.detailsHeight, 100)
        XCTAssertGreaterThanOrEqual(layout.timelineWidth, 260)
        XCTAssertEqual(layout.clampedWidth(900), layout.sidebarWidth, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(layout.clampedWidth(-100), 0)
    }

    func testDetailsUseFullHeightWithoutLiveVideo() {
        let size = CGSize(width: 1000, height: 600)
        let layout = GuideLiveLayout(size: size, preferredWidth: 360, showsVideo: false)
        XCTAssertEqual(layout.detailsHeight, size.height, accuracy: 0.001)
        XCTAssertEqual(layout.videoHeight, 0)
        XCTAssertEqual(layout.rowGap, 0)
        XCTAssertEqual(layout.timelineWidth + layout.columnGap + layout.sidebarWidth, size.width, accuracy: 0.001)
    }

    @MainActor func testShowingPreviewKeepsTimelineHostAndPutsVideoBelowDetails() {
        let view = GuideLiveSplitContainer(timeline: AnyView(Text("Timeline")), details: AnyView(Text("Details")), video: nil)
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
        view.layout()
        let timeline = view.subviews[0], details = view.subviews[1], video = view.subviews[2]
        XCTAssertTrue(video.isHidden)
        XCTAssertEqual(timeline.frame.height, 600, accuracy: 0.001)
        XCTAssertEqual(details.frame.height, 600, accuracy: 0.001)
        view.update(timeline: AnyView(Text("Timeline")), details: AnyView(Text("Details")), video: AnyView(Text("Video")))
        view.layout()
        XCTAssertTrue(timeline === view.subviews[0])
        XCTAssertFalse(video.isHidden)
        XCTAssertEqual(timeline.frame.height, 600, accuracy: 0.001)
        XCTAssertEqual(video.frame.minX - details.frame.minX, GuideLiveLayout.previewInset, accuracy: 0.001)
        XCTAssertEqual(details.frame.maxX - video.frame.maxX, GuideLiveLayout.previewInset, accuracy: 0.001)
        XCTAssertEqual(view.bounds.maxY - video.frame.maxY, GuideLiveLayout.previewInset, accuracy: 0.001)
        XCTAssertGreaterThan(video.frame.minY, details.frame.maxY)
        view.update(timeline: AnyView(Text("Timeline")), details: AnyView(Text("Details")), video: nil)
        view.layout()
        XCTAssertTrue(timeline === view.subviews[0])
        XCTAssertTrue(video.isHidden)
        XCTAssertEqual(details.frame.height, 600, accuracy: 0.001)
    }

    @MainActor func testSidebarAndProportionalPreviewRestoreAcrossLaunches() throws {
        let suite = "GuideLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func makeView(video: Bool) -> GuideLiveSplitContainer {
            let view = GuideLiveSplitContainer(timeline: AnyView(Text("Timeline")), details: AnyView(Text("Details")),
                                               video: video ? AnyView(Text("Video")) : nil, defaults: defaults)
            view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
            view.layout()
            return view
        }
        let first = makeView(video: true)
        XCTAssertTrue(first.subviews[4].accessibilityPerformIncrement())
        XCTAssertTrue(first.subviews[3].accessibilityPerformIncrement())
        first.layout()
        let savedWidth = first.subviews[1].frame.width
        let savedVideoHeight = first.subviews[2].frame.height
        let restored = makeView(video: true)
        XCTAssertEqual(restored.subviews[1].frame.width, savedWidth, accuracy: 0.001)
        XCTAssertEqual(restored.subviews[2].frame.height, savedVideoHeight, accuracy: 0.001)
        let withoutVideo = makeView(video: false)
        XCTAssertEqual(withoutVideo.subviews[1].frame.width, savedWidth, accuracy: 0.001)
        restored.frame = NSRect(x: 0, y: 0, width: 700, height: 400)
        restored.layout()
        restored.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        restored.layout()
        XCTAssertEqual(restored.subviews[1].frame.width, savedWidth, accuracy: 0.001)
    }
}

final class ProgrammeGuideTests: XCTestCase {
    func testLiveSearchPlaybackTargetsChannelsAndOnlyCurrentlyAiringProgrammes() {
        let channel = Channel(uuid: "news", name: "News")
        let event = Programme(eventId: 7, channelUuid: channel.uuid, start: 100, stop: 200)
        let programmeHit = GlobalSearchHit(source: nil, value: .programme(event))
        let channelHit = GlobalSearchHit(source: nil, value: .channel(channel))
        let recordingHit = GlobalSearchHit(source: nil, value: .recording(SavedRecording(uuid: "saved")))

        XCTAssertEqual(channelHit.liveChannelID(at: event.startDate), channel.uuid)
        XCTAssertNil(programmeHit.liveChannelID(at: event.startDate.addingTimeInterval(-1)))
        XCTAssertEqual(programmeHit.liveChannelID(at: event.startDate), channel.uuid)
        XCTAssertNil(programmeHit.liveChannelID(at: event.stopDate))
        XCTAssertNil(recordingHit.liveChannelID(at: event.startDate))
    }

    func testGlobalSearchUsesLiteralFullTextAcrossServersAndKeepsOnlyMatchingAirings() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let first = API(connection: .init(address: "http://first.invalid/tvh", username: "", password: ""), configuration: config)
        let second = API(connection: .init(address: "http://second.invalid/tvh", username: "", password: ""), configuration: config)
        defer { first.close(); second.close(); ManagementURLProtocol.response = nil }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(url.path, "/tvh/api/epg/events/grid")
            XCTAssertEqual(query["title"], #"1\+2"#)
            XCTAssertEqual(query["fulltext"], "1")
            XCTAssertEqual(query["lang"], "deu")
            XCTAssertEqual(query["limit"], String(GlobalSearch.limit + 1))
            XCTAssertTrue(query["filter"]?.contains("1800000000") == true)
            return Data(#"{"entries":[{"eventId":1,"channelUuid":"one","start":1800086400,"stop":1800088200,"description":"Runde 1+2"},{"eventId":2,"channelUuid":"one","start":1799990000,"stop":1799998200,"title":"1+2"},{"eventId":3,"channelUuid":"one","start":1800086400,"stop":1800088200,"title":"Kein Treffer"}],"totalCount":60}"#.utf8)
        }
        let matches = await GlobalSearch.programmes(in: [.init(id: "first", name: "First", api: first),
                                                         .init(id: "second", name: "Second", api: second)],
                                                    term: "1+2", language: .german, now: now)
        XCTAssertEqual(matches.hits.map(\.id.server), ["first", "second"])
        XCTAssertEqual(matches.hits.map(\.id.item), ["1", "1"])
        XCTAssertTrue(matches.hasMore)
        XCTAssertFalse(matches.failed)
    }

    func testProgrammeAndRecordingImageFieldsDecodeInDisplayOrder() throws {
        let decoder = JSONDecoder()
        let event = try decoder.decode(Programme.self, from: Data(#"{"eventId":1,"channelUuid":"a","start":1,"stop":2,"image":" cover ","imagePoster":"cover","imageStill":"still","imageBackdrop":" "}"#.utf8))
        let recording = try decoder.decode(SavedRecording.self, from: Data(#"{"uuid":"a","image":"cover","image_poster":"cover","image_still":"still"}"#.utf8))
        XCTAssertEqual(event.imageReferences, ["still", "cover"])
        XCTAssertEqual(recording.imageReferences, event.imageReferences)
        XCTAssertTrue(Programme(eventId: 2, channelUuid: "a", start: 2, stop: 3).imageReferences.isEmpty)
        XCTAssertTrue(SavedRecording(uuid: "a").imageReferences.isEmpty)
    }

    func testExternalProgrammeImagesUsePublicWebAddresses() {
        let api = API(connection: Connection(address: "http://tvh.invalid/tvh", username: "", password: ""))
        defer { api.close() }
        let provider = "https://provider.invalid/episode.jpg?size=640"
        XCTAssertNil(api.serverImageURL(for: provider))
        XCTAssertEqual(ProgrammeImages.providerURL(for: provider)?.absoluteString, provider)
        for invalid in ["file:///tmp/image", "picon://icon.png", "https://user:pass@provider.invalid/image", "imagecache/2"] {
            XCTAssertNil(ProgrammeImages.providerURL(for: invalid))
        }
    }

    func testImageCacheFallsBackAfterInvalidImageAndReusesThumbnail() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://tvh.invalid/tvh", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 900,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        ManagementURLProtocol.response = { request in
            switch request.url?.path {
            case "/tvh/imagecache/1": return Data("unavailable".utf8)
            case "/tvh/imagecache/2": return png
            default: XCTFail("Unexpected image request"); return Data()
            }
        }
        let loaded = await api.programmeImage(for: ["imagecache/1", "imagecache/2"])
        let image = try XCTUnwrap(loaded)
        XCTAssertEqual(image.width, 960)
        XCTAssertEqual(image.height, 540)
        ManagementURLProtocol.response = { _ in XCTFail("Image was already cached"); return Data() }
        let cached = await api.programmeImage(for: ["imagecache/2"])
        XCTAssertTrue(cached === image)
    }

    @MainActor func testNativeTimelineHitTestingAndPlayback() throws {
        let now = Date()
        let channel = Channel(uuid: "one", name: "One", number: 1234)
        let current = Programme(eventId: 101, channelUuid: channel.uuid,
                                start: now.timeIntervalSince1970 - 600, stop: now.timeIntervalSince1970 + 600,
                                title: "Programme title", subtitle: "Episode title")
        let next = Programme(eventId: 102, channelUuid: channel.uuid,
                             start: current.stop, stop: current.stop + 600)
        let timeline = GuideTimeline(day: now, events: [current, next], channels: [channel], now: now)
        let native = GuideNativeTimeline(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        let monitor = Monitor()
        var selected: Int?
        var played: String?
        native.update(timeline: timeline, monitor: monitor, selectedID: nil, dataReady: false,
                      navigation: GuideNavigation(target: now, isToday: true), hasLiveStream: false,
                      recordingIndex: nil, clockFormat: .twentyFourHour, language: .german,
                      select: { selected = $0 }, playChannel: { played = $0.uuid })
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        let numberWidth = ("1234" as NSString).size(withAttributes: [.font: numberFont]).width
        XCTAssertGreaterThanOrEqual(native.numberColumnWidth, numberWidth)
        XCTAssertEqual(native.visibleRows(in: NSRect(x: 0, y: 0, width: 500, height: 56)), 0..<1)
        let rect = try XCTUnwrap(native.eventRect(current, row: 0))
        let hit = try XCTUnwrap(native.event(at: NSPoint(x: rect.midX, y: rect.midY)))
        XCTAssertEqual(hit.0.id, current.id)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = native
        native.layoutSubtreeIfNeeded()
        let canvas = try XCTUnwrap(native.subviews.compactMap { $0 as? NSScrollView }.first?.documentView)
        let mouse = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
            location: canvas.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        canvas.mouseMoved(with: mouse)
        XCTAssertEqual(canvas.toolTip, "Programme title\nEpisode title")
        native.selectEvent(hit.0, channel: hit.1, double: false)
        XCTAssertEqual(selected, current.id)
        XCTAssertNil(played)
        native.selectEvent(hit.0, channel: hit.1, double: true)
        XCTAssertEqual(played, channel.uuid)
        played = nil
        native.selectEvent(next, channel: channel, double: true)
        XCTAssertNil(played)
        XCTAssertTrue(native.moveSelection(keyCode: 124))
        XCTAssertEqual(selected, next.id)
        native.update(timeline: timeline, monitor: monitor, selectedID: current.id, dataReady: false,
                      navigation: GuideNavigation(target: now, isToday: true), hasLiveStream: false,
                      recordingIndex: nil, zoomScale: 2, clockFormat: .twentyFourHour, language: .german,
                      select: { selected = $0 }, playChannel: { played = $0.uuid })
        let zoomed = try XCTUnwrap(native.eventRect(current, row: 0))
        XCTAssertEqual(zoomed.width + 2, (rect.width + 2) * 2, accuracy: 0.01)

        let fullWidth = native.channelColumnWidth
        let scroll = try XCTUnwrap(native.subviews.compactMap { $0 as? NSScrollView }.first)
        for logosOnly in [true, false] {
            native.update(timeline: timeline, monitor: monitor, selectedID: current.id, dataReady: false,
                          navigation: GuideNavigation(target: now, isToday: true), hasLiveStream: false,
                          recordingIndex: nil, zoomScale: 2, logosOnly: logosOnly,
                          clockFormat: .twentyFourHour, language: .german,
                          select: { selected = $0 }, playChannel: { played = $0.uuid })
            native.layoutSubtreeIfNeeded()
            let expected = logosOnly ? GuideNativeTimeline.channelLogoWidth + 16 : fullWidth
            XCTAssertEqual(native.channelColumnWidth, expected)
            XCTAssertEqual(scroll.frame.minX, expected)
            XCTAssertEqual(native.selectedID, current.id)
            XCTAssertEqual(native.timeline.rows.map(\.id), logosOnly ? [] : [channel.uuid])
        }
    }

    func testLogosOnlyKeepsRowsWithUsableLogoReferencesAndPreservesTimeRange() {
        let now = Date()
        let available = Channel(uuid: "available", name: "Available", icon_public_url: "imagecache/1")
        let failed = Channel(uuid: "failed", name: "Failed", icon_public_url: "imagecache/2")
        let missing = Channel(uuid: "missing", name: "Missing")
        let blank = Channel(uuid: "blank", name: "Blank", icon_public_url: " \n ")
        let channels = [available, failed, missing, blank]
        let events = channels.enumerated().map { index, channel in
            Programme(eventId: index + 1, channelUuid: channel.uuid,
                      start: now.timeIntervalSince1970, stop: now.timeIntervalSince1970 + 600)
        }
        let timeline = GuideTimeline(day: now, events: events, channels: channels, now: now)
        let filtered = timeline.logosOnly(excluding: [failed.uuid])
        XCTAssertEqual(filtered.rows.map(\.id), [available.uuid])
        XCTAssertEqual(filtered.start, timeline.start)
        XCTAssertEqual(filtered.end, timeline.end)
    }

    func testTimelineZoomStepsAndKeepsTheSameCenterTime() {
        XCTAssertEqual(GuideTimelineZoom.step(1, by: -1), 0.75)
        XCTAssertEqual(GuideTimelineZoom.step(0.5, by: -1), 0.5)
        XCTAssertEqual(GuideTimelineZoom.step(1, by: 1), 1.5)
        XCTAssertEqual(GuideTimelineZoom.step(3, by: 1), 3)
        XCTAssertEqual(GuideTimelineZoom.normalized(.nan), 1)
        let start = Date(timeIntervalSince1970: 10_000)
        let center = start.addingTimeInterval(3600)
        XCTAssertEqual(GuideTimelineZoom.offset(keeping: center, timelineStart: start, scale: 0.1, anchorX: 100), 260, accuracy: 0.001)
    }

    func testInitialTimelineOffsetPlacesNowNearChannelColumn() throws {
        let start = Date(timeIntervalSince1970: 10_000)
        let end = start.addingTimeInterval(86_400)
        let now = start.addingTimeInterval(3600)
        for width: CGFloat in [320, 1000, 1600] {
            let offset = try XCTUnwrap(GuideTimelineZoom.nowOffset(now: now, start: start, end: end,
                                                                   scale: 0.1, viewportWidth: width))
            XCTAssertEqual(360 - offset, width * 0.1, accuracy: 0.001)
        }
        let nearStart = try XCTUnwrap(GuideTimelineZoom.nowOffset(now: start.addingTimeInterval(60), start: start,
                                                                  end: end, scale: 0.1, viewportWidth: 1000))
        XCTAssertEqual(nearStart, 0)
        let nearEnd = try XCTUnwrap(GuideTimelineZoom.nowOffset(now: end.addingTimeInterval(-60), start: start,
                                                                end: end, scale: 0.1, viewportWidth: 1000))
        XCTAssertEqual(nearEnd, 8534, accuracy: 0.001)
        XCTAssertNil(GuideTimelineZoom.nowOffset(now: end, start: start, end: end, scale: 0.1, viewportWidth: 1000))
    }

    @MainActor func testNativeTimelineFollowsClockUntilManualHorizontalScrolling() throws {
        let now = Date()
        let noon = try XCTUnwrap(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: now))
        let events = (1...12).map { number in
            Programme(eventId: number, channelUuid: "channel-\(number)",
                      start: noon.timeIntervalSince1970 - 3600, stop: noon.timeIntervalSince1970 + 3600)
        }
        let timeline = GuideTimeline(day: now, events: events, channels: [], window: GuideTimelineWindow(around: now))
        let native = GuideNativeTimeline(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        let monitor = Monitor()
        func update(_ navigation: GuideNavigation, ready: Bool, at time: Date = Date()) {
            native.update(timeline: timeline, monitor: monitor, selectedID: nil, dataReady: ready,
                          navigation: navigation, hasLiveStream: false, recordingIndex: nil,
                          clockFormat: .twentyFourHour, language: .german, now: time, select: { _ in }, playChannel: { _ in })
        }
        func assertMarkerPosition(at time: Date = Date(), line: UInt = #line) {
            let marker = CGFloat(time.timeIntervalSince(timeline.start)) * native.pointsPerSecond - native.offset.x
            XCTAssertEqual(marker, native.viewport.width * 0.1, accuracy: 2, line: line)
        }

        let opening = GuideNavigation(target: now, isToday: true)
        update(opening, ready: true)
        native.layout()
        assertMarkerPosition()

        let scroll = try XCTUnwrap(native.subviews.compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: NSPoint(x: native.offset.x, y: 56))
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        native.tick(at: noon)
        assertMarkerPosition(at: noon)
        let firstOffset = native.offset.x
        let later = noon.addingTimeInterval(60)
        native.tick(at: later)
        assertMarkerPosition(at: later)
        XCTAssertEqual(native.offset.x - firstOffset, 60 * native.pointsPerSecond, accuracy: 1)
        XCTAssertEqual(native.offset.y, 56, accuracy: 1)

        let duringRefresh = later.addingTimeInterval(60)
        update(opening, ready: false, at: later)
        native.tick(at: duringRefresh)
        assertMarkerPosition(at: duringRefresh)
        XCTAssertEqual(native.offset.y, 56, accuracy: 1)

        let manualX = native.offset.x - 120
        scroll.contentView.scroll(to: NSPoint(x: manualX, y: native.offset.y))
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        update(opening, ready: true, at: duringRefresh)
        native.tick(at: duringRefresh.addingTimeInterval(60))
        XCTAssertEqual(native.offset.x, manualX, accuracy: 1)

        let filterChange = GuideNavigation(target: now, isToday: true)
        update(filterChange, ready: false, at: duringRefresh)
        assertMarkerPosition(at: duringRefresh)
    }

    @MainActor func testNativeTimelineReanchorsAfterOvernightWakeBeforeDataLoads() throws {
        let calendar = Calendar.current
        let wake = try XCTUnwrap(calendar.date(bySettingHour: 9, minute: 52, second: 0, of: Date()))
        let beforeSleep = try XCTUnwrap(calendar.date(byAdding: .hour, value: -12, to: wake))
        let native = GuideNativeTimeline(frame: NSRect(x: 0, y: 0, width: 590, height: 400))
        let monitor = Monitor()
        native.layout()

        func update(_ timeline: GuideTimeline, _ navigation: GuideNavigation, at time: Date, ready: Bool,
                    zoom: Double = 1, line: UInt = #line) {
            native.update(timeline: timeline, monitor: monitor, selectedID: nil, dataReady: ready,
                          navigation: navigation, hasLiveStream: false, recordingIndex: nil, zoomScale: zoom,
                          clockFormat: .twentyFourHour, language: .german, now: time, select: { _ in }, playChannel: { _ in })
            assertMarkerPosition(at: time, line: line)
        }
        func assertMarkerPosition(at time: Date, line: UInt = #line) {
            let marker = CGFloat(time.timeIntervalSince(native.timeline.start)) * native.pointsPerSecond - native.offset.x
            XCTAssertEqual(marker, native.viewport.width * 0.1, accuracy: 1, line: line)
        }

        let yesterday = GuideTimeline(day: beforeSleep, events: [], channels: [], now: beforeSleep)
        update(yesterday, GuideNavigation(target: yesterday.day, isToday: true), at: beforeSleep, ready: true)

        let emptyToday = GuideTimeline(day: wake, events: [], channels: [], now: wake)
        let wakeNavigation = GuideNavigation(target: emptyToday.day, isToday: true)
        update(emptyToday, wakeNavigation, at: wake, ready: false)

        let event = Programme(eventId: 1, channelUuid: "a", start: wake.addingTimeInterval(-3600).timeIntervalSince1970,
                              stop: wake.addingTimeInterval(1800).timeIntervalSince1970)
        let loadedToday = GuideTimeline(day: wake, events: [event], channels: [], now: wake)
        XCTAssertNotEqual(emptyToday.start, loadedToday.start)
        update(loadedToday, wakeNavigation, at: wake, ready: true)

        let window = NSWindow(contentRect: native.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = native
        native.layoutSubtreeIfNeeded()
        update(loadedToday, wakeNavigation, at: wake, ready: true)
        window.contentView = nil

        let nearMidnight = loadedToday.end.addingTimeInterval(-60)
        native.tick(at: nearMidnight)
        assertMarkerPosition(at: nearMidnight)

        native.setFrameSize(NSSize(width: 940, height: 400))
        native.layout()
        update(loadedToday, wakeNavigation, at: nearMidnight, ready: true, zoom: 0.5)
    }

    func testNowFollowingAdvancesBeforeMarkerLeavesAndRespectsManualBrowsing() {
        XCTAssertNil(GuideNowFollow.target(nowX: 790, offset: 0, viewport: 1000, contentWidth: 5000))
        XCTAssertEqual(GuideNowFollow.target(nowX: 800, offset: 0, viewport: 1000, contentWidth: 5000), 400)
        XCTAssertEqual(GuideNowFollow.target(nowX: 4800, offset: 4000, viewport: 1000, contentWidth: 5000), nil)
        XCTAssertNil(GuideNowFollow.target(nowX: 999, offset: 1500, viewport: 1000, contentWidth: 5000))
        XCTAssertNil(GuideNowFollow.target(nowX: 1100, offset: 0, viewport: 1000, contentWidth: 5000))
        XCTAssertNil(GuideNowFollow.target(nowX: 0, offset: 0, viewport: 0, contentWidth: 5000))
    }

    func testOnlyCurrentProgrammeStartsItsMatchingChannel() {
        let now = Date(timeIntervalSince1970: 200)
        let channel = Channel(uuid: "channel", name: "News")
        let current = Programme(eventId: 1, channelUuid: "channel", start: 100, stop: 300)
        let future = Programme(eventId: 2, channelUuid: "channel", start: 300, stop: 400)
        let past = Programme(eventId: 3, channelUuid: "channel", start: 50, stop: 200)
        XCTAssertEqual(GuideProgrammePlayback.channel(for: current, channel: channel, now: now)?.uuid, channel.uuid)
        XCTAssertNil(GuideProgrammePlayback.channel(for: future, channel: channel, now: now))
        XCTAssertNil(GuideProgrammePlayback.channel(for: past, channel: channel, now: now))
        XCTAssertNil(GuideProgrammePlayback.channel(for: current, channel: nil, now: now))
        XCTAssertNil(GuideProgrammePlayback.channel(for: current, channel: Channel(uuid: "other", name: "Other"), now: now))
    }

    func testGroupSelectionIsRestoredPerServerIncludingAllGroups() throws {
        let suite = "GuideGroupPreferencesTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tags = [GuideTag(key: "favorites", val: "Favoriten"), GuideTag(key: "news", val: "Nachrichten")]
        XCTAssertEqual(GuideGroupPreferences.selected(serverID: "one", tags: tags, defaults: defaults), "favorites")
        GuideGroupPreferences.save("news", serverID: "one", defaults: defaults)
        GuideGroupPreferences.save("", serverID: "two", defaults: defaults)
        XCTAssertEqual(GuideGroupPreferences.selected(serverID: "one", tags: tags, defaults: defaults), "news")
        XCTAssertEqual(GuideGroupPreferences.selected(serverID: "two", tags: tags, defaults: defaults), "")
        XCTAssertEqual(GuideGroupPreferences.selected(serverID: "three", tags: tags, defaults: defaults), "favorites")
        XCTAssertEqual(GuideGroupPreferences.selected(serverID: "one", tags: [tags[0]], defaults: defaults), "favorites")
    }

    @MainActor func testPinnedHorizontalScrollerTracksAndControlsTimeline() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 1_500, height: 100))
        scroll.documentView = document
        let scroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 300, height: 14))
        let controller = GuideHorizontalScrollerController()
        scroll.hasHorizontalScroller = true
        controller.attach(scroll)
        controller.attach(scroller)
        XCTAssertTrue(scroll.hasHorizontalScroller)
        XCTAssertTrue(scroll.horizontalScroller is GuideInvisibleHorizontalScroller)
        XCTAssertTrue(scroller.isEnabled)
        controller.scroll(to: 0.5)
        let maximum = document.bounds.width - scroll.contentView.bounds.width
        XCTAssertEqual(scroll.contentView.bounds.minX, maximum / 2, accuracy: 1)
        XCTAssertEqual(scroller.doubleValue, 0.5, accuracy: 0.01)
        scroll.contentView.scroll(to: NSPoint(x: maximum, y: 0))
        controller.synchronize()
        XCTAssertEqual(scroller.doubleValue, 1, accuracy: 0.01)
        controller.scroll(to: -1)
        XCTAssertEqual(scroll.contentView.bounds.minX, 0, accuracy: 1)
    }

    func testVisibleRowsTrackScrollingAndClampAfterFiltering() {
        let top = GuideVisibleRows.range(count: 1_000, offset: 0, height: 560, rowHeight: 56, headerHeight: 30)
        XCTAssertTrue(top.contains(0))
        XCTAssertLessThan(top.count, 20)
        let scrolled = GuideVisibleRows.range(count: 1_000, offset: 5_600, height: 560, rowHeight: 56, headerHeight: 30)
        XCTAssertTrue(scrolled.contains(100))
        XCTAssertLessThan(scrolled.count, 20)
        XCTAssertTrue(GuideVisibleRows.range(count: 3, offset: 5_600, height: 560, rowHeight: 56, headerHeight: 30).isEmpty)
    }

    func testSmallVerticalScrollsDoNotChangeTheVisibleRowWindow() {
        func rows(_ offset: CGFloat) -> Range<Int> {
            GuideVisibleRows.range(count: 1_000, offset: offset, height: 560, rowHeight: 56, headerHeight: 30)
        }
        XCTAssertEqual(rows(112), rows(113))
        XCTAssertNotEqual(rows(112), rows(168))
        XCTAssertTrue(rows(168).contains(3))
    }

    func testTimelineSortsChannelNumbersBeforeUnnumberedChannels() throws {
        let channels = [Channel(uuid: "a", name: "Alpha"), Channel(uuid: "b", name: "Beta", number: 2),
                        Channel(uuid: "c", name: "Charlie", number: 1), Channel(uuid: "d", name: "Delta", number: 0)]
        let day = Calendar.current.startOfDay(for: Date())
        let events = channels.enumerated().map { index, channel in
            Programme(eventId: index, channelUuid: channel.uuid, start: day.timeIntervalSince1970 + 3600,
                      stop: day.timeIntervalSince1970 + 7200)
        }
        let guide = GuideTimeline(day: day, events: events, channels: channels)
        XCTAssertEqual(guide.rows.map(\.name), ["Charlie", "Beta", "Alpha", "Delta"])
        XCTAssertEqual(try JSONDecoder().decode(Channel.self, from: Data("{\"uuid\":\"c\",\"name\":\"C\",\"number\":2}".utf8)).number, 2)
    }

    func testContinuousWindowKeepsEventsAcrossDSTAndMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
        let window = GuideTimelineWindow(around: day, calendar: calendar)
        let event = Programme(eventId: 1, channelUuid: "a", start: next.timeIntervalSince1970 - 1800,
                              stop: next.timeIntervalSince1970 + 1800)
        let guide = GuideTimeline(day: day, events: [event], channels: [], calendar: calendar,
                                  now: day, window: window)
        XCTAssertEqual(next.timeIntervalSince(day), 23 * 3600)
        XCTAssertEqual(guide.start, window.start)
        XCTAssertEqual(guide.end, window.end)
        XCTAssertEqual(guide.bounds(for: event)?.duration, 3600)
        XCTAssertTrue(window.contains(next))
    }

    @MainActor func testNeighbourPagesAreMergedAndScopedToServerAndFilters() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let day = Calendar.current.startOfDay(for: Date())
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
        var requests = 0
        let lock = NSLock()
        ManagementURLProtocol.response = { request in
            lock.lock(); requests += 1; lock.unlock()
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let filter = try XCTUnwrap(items.first { $0.name == "filter" }?.value)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(filter.utf8)) as? [[String: Any]])
            let start = try XCTUnwrap(fields.first { $0["field"] as? String == "stop" }?["value"] as? Int)
            let events: [[String: Any]] = [
                ["eventId": start, "channelUuid": "a", "start": start + 60, "stop": start + 120],
                ["eventId": 77, "channelUuid": "a", "start": Int(tomorrow.timeIntervalSince1970) - 60,
                 "stop": Int(tomorrow.timeIntervalSince1970) + 60]
            ]
            return try JSONSerialization.data(withJSONObject: ["entries": events, "totalCount": events.count])
        }
        let model = ProgrammeGuideModel()
        let first = GuideQuery(day: day)
        await model.load(api: api, query: first, language: .german, identity: "one")
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(model.events.filter { $0.id == 77 }.count, 1)
        XCTAssertEqual(model.eventCount(for: first), 2)
        XCTAssertEqual(model.eventCount(for: GuideQuery(day: tomorrow)), 1)
        XCTAssertEqual(model.eventCount(for: GuideQuery(day: day, channel: "other")), 0)
        XCTAssertEqual(model.loadedQuery, first)
        await model.load(api: api, query: GuideQuery(day: tomorrow), language: .german, identity: "one")
        XCTAssertEqual(requests, 4, "Only the next missing neighbour is fetched")
        XCTAssertEqual(model.events.filter { $0.id == 77 }.count, 1)
        await model.load(api: api, query: first, language: .german, identity: "other-server")
        XCTAssertEqual(requests, 7, "A different server cannot reuse cached pages")
    }

    @MainActor func testNowFilterPreloadsFullNeighbouringDays() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let day = Calendar.current.startOfDay(for: Date())
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
        let lock = NSLock()
        var requests = 0, nowRequests = 0
        var dayRequests = [Int: Int]()
        ManagementURLProtocol.response = { request in
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let filter = items.first(where: { $0.name == "filter" })?.value.flatMap { $0.data(using: .utf8) }
            let fields = filter.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [[String: Any]] }
            let requestedDay = fields?.first(where: { $0["field"] as? String == "stop" })?["value"] as? Int
            lock.lock()
            requests += 1
            if items.contains(where: { $0.name == "mode" && $0.value == "now" }) { nowRequests += 1 }
            if let requestedDay { dayRequests[requestedDay, default: 0] += 1 }
            lock.unlock()
            return Data("{\"entries\":[],\"totalCount\":0}".utf8)
        }
        let model = ProgrammeGuideModel()
        await model.load(api: api, query: GuideQuery(day: day, nowOnly: true), language: .german, identity: "one")
        XCTAssertEqual(requests, 3)
        XCTAssertEqual(nowRequests, 1)
        await model.load(api: api, query: GuideQuery(day: tomorrow), language: .german, identity: "one")
        XCTAssertEqual(requests, 5, "The now-only day and the new neighbour are preloaded as full days")
        XCTAssertEqual(dayRequests[Int(tomorrow.timeIntervalSince1970)], 1, "The selected day uses the preloaded page")
        XCTAssertEqual(model.loadedQuery, GuideQuery(day: tomorrow))
    }

    @MainActor func testStaleNeighbourPagesAreRefetchedBeforeDisplay() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let day = Calendar.current.startOfDay(for: Date())
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
        let lock = NSLock()
        var requests = 0
        var title = "Old"
        ManagementURLProtocol.response = { request in
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let filter = try XCTUnwrap(items.first(where: { $0.name == "filter" })?.value)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(filter.utf8)) as? [[String: Any]])
            let start = try XCTUnwrap(fields.first(where: { $0["field"] as? String == "stop" })?["value"] as? Int)
            lock.lock(); requests += 1; let currentTitle = title; lock.unlock()
            let event: [String: Any] = ["eventId": start, "channelUuid": "a", "start": start + 60,
                                        "stop": start + 120, "title": currentTitle]
            return try JSONSerialization.data(withJSONObject: ["entries": [event], "totalCount": 1])
        }
        var now = Date()
        let model = ProgrammeGuideModel(cacheLifetime: 60, clock: { now })
        await model.load(api: api, query: GuideQuery(day: day), language: .german, identity: "one")
        XCTAssertEqual(requests, 3)
        now.addTimeInterval(61)
        title = "New"
        await model.load(api: api, query: GuideQuery(day: tomorrow), language: .german, identity: "one")
        XCTAssertEqual(requests, 6, "The stale selected day and both stale or missing neighbours are fetched")
        XCTAssertEqual(model.loadedQuery, GuideQuery(day: tomorrow))
        XCTAssertEqual(model.events.first?.title, "New")
    }

    func testRecordingMarkersUseUpcomingServerStateAndPreferRunningRecordings() {
        var event = Programme(eventId: 42, channelUuid: "channel", start: 10, stop: 20)
        event.dvrUuid = "old"
        event.dvrState = "recording"
        let scheduled = RecordingEntry(uuid: "one", channel: "channel", broadcast: 42, sched_status: "scheduled")
        let running = RecordingEntry(uuid: "two", channel: "channel", broadcast: 42, sched_status: "recording")
        let other = RecordingEntry(uuid: "other", channel: "other", broadcast: 42, sched_status: "recording")
        XCTAssertEqual(GuideRecordingIndex.status(for: event, index: nil), .recording)
        XCTAssertEqual(GuideRecordingIndex.status(for: event, index: GuideRecordingIndex(entries: [scheduled, other])), .scheduled)
        XCTAssertEqual(GuideRecordingIndex.status(for: event, index: GuideRecordingIndex(entries: [running, scheduled])), .recording)
        XCTAssertNil(GuideRecordingIndex.status(for: event, index: GuideRecordingIndex(entries: [other])))
        let uuidOnly = RecordingEntry(uuid: "old", channel: "channel", broadcast: 0, sched_status: "recording")
        XCTAssertEqual(GuideRecordingIndex.status(for: event, index: GuideRecordingIndex(entries: [uuidOnly])), .recording)
        let completed = RecordingEntry(uuid: "old", channel: "channel", broadcast: 42, sched_status: "completed")
        XCTAssertNil(GuideRecordingIndex.status(for: event, index: GuideRecordingIndex(entries: [completed])))
    }

    func testTimerAirtimeFallbackRequiresExactTimesAndNoBroadcastID() {
        let event = Programme(eventId: 42, channelUuid: "a", start: 100, stop: 200)
        let timer = RecordingEntry(uuid: "timer", channel: "a", broadcast: nil, sched_status: "scheduled",
                                   start: 100, stop: 200)
        let index = GuideRecordingIndex(entries: [timer])
        XCTAssertEqual(index.status(for: event), .scheduled)
        XCTAssertNil(index.status(for: Programme(eventId: 43, channelUuid: "a", start: 110, stop: 200)))
        XCTAssertNil(index.status(for: Programme(eventId: 44, channelUuid: "a", start: 100, stop: 210)))
        let linked = RecordingEntry(uuid: "linked", channel: "a", broadcast: 45, sched_status: "scheduled",
                                    start: 100, stop: 200)
        XCTAssertNil(GuideRecordingIndex(entries: [linked]).status(for: event))
    }

    @MainActor func testReopenedGuideMarksTimerWithoutBroadcastOrEPGRecordingID() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://tvh.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        ManagementURLProtocol.response = { request in
            switch request.url?.path {
            case "/api/epg/events/grid":
                return Data(#"""
                    {"entries":[
                        {"eventId":42,"channelUuid":"a","start":36000,"stop":39600},
                        {"eventId":43,"channelUuid":"a","start":39600,"stop":43200},
                        {"eventId":44,"channelUuid":"b","start":36000,"stop":39600}
                    ],"totalCount":3}
                    """#.utf8)
            case "/api/dvr/entry/grid_upcoming":
                return Data(#"""
                    {"entries":[
                        {"uuid":"timer","channel":"a","broadcast":0,"start":36000,"stop":39600,
                         "start_real":35880,"stop_real":39720,"sched_status":"scheduled"}
                    ],"total":1}
                    """#.utf8)
            default: XCTFail("Unexpected request"); return Data()
            }
        }
        let planned = try await api.plannedRecordings()
        XCTAssertEqual(planned.map(\.id), ["timer"])
        let guide = ProgrammeGuideModel()
        let query = GuideQuery(day: Date(timeIntervalSince1970: 36000))
        await guide.load(api: api, query: query, language: .german)
        await guide.refreshRecordingIndex(api: api)
        let index = try XCTUnwrap(guide.recordingIndex)
        let marked = guide.events.filter { index.status(for: $0) == .scheduled }
        XCTAssertEqual(marked.map(\.id), [42])

        ManagementURLProtocol.response = { _ in Data(#"{"entries":[],"total":0}"#.utf8) }
        await guide.refreshRecordingIndex(api: api)
        XCTAssertTrue(guide.events.allSatisfy { guide.recordingIndex?.status(for: $0) == nil })
    }

    func testSelectionKeepsServerIdentityEvenWhenEventAndChannelIDsCollide() throws {
        let remote = Programme(eventId: 42, channelUuid: "same", start: 1, stop: 100, title: "Remote")
        let local = Programme(eventId: 42, channelUuid: "same", start: 1, stop: 100, title: "Local")
        let live = GuideSelectedProgramme(event: remote, serverID: "remote", channelName: "Remote channel")
        func resolve(_ id: Int?, liveSelected: Bool, server: String = "local") -> GuideSelectedProgramme? {
            GuideSelectedProgramme.resolve(selectedID: id, live: live, liveSelected: liveSelected,
                                           guideServerID: server, events: [local], channelNames: ["same": "Local channel"])
        }
        let automatic = try XCTUnwrap(resolve(nil, liveSelected: true))
        XCTAssertEqual(automatic.event.title, "Remote")
        XCTAssertEqual(automatic.serverID, "remote")
        XCTAssertEqual(automatic.channelName, "Remote channel")
        let clicked = try XCTUnwrap(resolve(42, liveSelected: false))
        XCTAssertEqual(clicked.event.title, "Local")
        XCTAssertEqual(clicked.serverID, "local")
        XCTAssertEqual(clicked.channelName, "Local channel")
        XCTAssertNil(resolve(nil, liveSelected: false))
        XCTAssertNil(GuideSelectedProgramme.resolve(selectedID: 42, live: live, liveSelected: false,
                                                      guideServerID: "local", events: [], channelNames: [:]))
        let sameServerFallback = try XCTUnwrap(GuideSelectedProgramme.resolve(selectedID: 42, live: live, liveSelected: false,
                                                                                  guideServerID: "remote", events: [], channelNames: [:]))
        XCTAssertEqual(sameServerFallback.event.title, "Remote")
    }

    func testGuideChannelPlaybackUsesMappedCompatibleServiceAndPrefersCurrentTuner() throws {
        let satellite = Multiplex(uuid: "sat", delsys: "DVB-S2")
        let cable = Multiplex(uuid: "cable", delsys: "DVB-C")
        let choices = [StreamChoice(service: Service(uuid: "sat-service"), name: "Test", mapped: true, multiplex: satellite),
                       StreamChoice(service: Service(uuid: "cable-service"), name: "Test", mapped: true, multiplex: cable)]
        let channel = Channel(uuid: "channel", name: "Test", services: ["sat-service", "cable-service"])
        let tuners = [Tuner(input: Input(uuid: "a", input: "DVB-S2 #1", subs: 0), previews: [], hasEPG: false, unresolvedTV: false),
                      Tuner(input: Input(uuid: "b", input: "DVB-C #2", subs: 1), previews: [], hasEPG: false, unresolvedTV: false)]
        let preferred = try XCTUnwrap(ChannelPlayback.target(channel: channel, tuners: tuners, choices: choices, preferredID: "DVB-C #2"))
        XCTAssertEqual(preferred.0.id, "DVB-C #2")
        XCTAssertEqual(preferred.1.id, "cable-service")
        let free = try XCTUnwrap(ChannelPlayback.target(channel: channel, tuners: tuners, choices: choices, preferredID: nil))
        XCTAssertEqual(free.0.id, "DVB-S2 #1")
        XCTAssertEqual(free.1.id, "sat-service")
        XCTAssertNil(ChannelPlayback.target(channel: Channel(uuid: "other", name: "Other"), tuners: tuners, choices: choices, preferredID: nil))
    }

    @MainActor func testTimelineUpdatesAfterGuideDataChanges() {
        let model = ProgrammeGuideModel()
        let day = Calendar.current.startOfDay(for: Date())
        let start = day.addingTimeInterval(3600).timeIntervalSince1970
        model.events = [Programme(eventId: 1, channelUuid: "a", start: start, stop: start + 1800)]
        model.channels = [Channel(uuid: "a", name: "First")]
        XCTAssertEqual(model.timeline(for: day).rows.first?.name, "First")
        model.channels = [Channel(uuid: "a", name: "Renamed")]
        XCTAssertEqual(model.timeline(for: day).rows.first?.name, "Renamed")
        model.events = []
        XCTAssertTrue(model.timeline(for: day).rows.isEmpty)
    }

    func testDayRolloverFollowsTodayButPreservesExplicitOtherDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 23, minute: 59)))
        let after = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 0, minute: 1)))
        let today = calendar.startOfDay(for: before)
        let tomorrow = calendar.startOfDay(for: after)
        let chosenFuture = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: today))
        let chosenPast = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        func selection(_ day: Date, nowOnly: Bool = false) -> Date {
            GuideDayRollover.selection(day, previouslyObserved: today, now: after, nowOnly: nowOnly, calendar: calendar)
        }
        XCTAssertEqual(selection(today), tomorrow)
        XCTAssertEqual(selection(chosenFuture), chosenFuture)
        XCTAssertEqual(selection(chosenPast), chosenPast)
        XCTAssertEqual(selection(chosenPast, nowOnly: true), tomorrow)
        XCTAssertEqual(GuideDayRollover.selection(today, previouslyObserved: today, now: before,
                                                   nowOnly: false, calendar: calendar), today)
        let afterSleep = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: after))
        XCTAssertEqual(GuideDayRollover.selection(today, previouslyObserved: today, now: afterSleep,
                                                   nowOnly: false, calendar: calendar), calendar.startOfDay(for: afterSleep))
    }

    func testWakeRefreshesAndRepositionsTodayButPreservesAnotherSelectedDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 9)))
        let future = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: yesterday))
        let wake = GuideClockUpdate(day: yesterday, previouslyObserved: yesterday, now: now,
                                    nowOnly: false, afterWake: true, connected: false, calendar: calendar)
        XCTAssertEqual(wake.day, calendar.startOfDay(for: now))
        XCTAssertTrue(wake.repositionToNow)
        XCTAssertTrue(wake.refresh)
        let chosen = GuideClockUpdate(day: future, previouslyObserved: yesterday, now: now,
                                      nowOnly: false, afterWake: true, connected: true, calendar: calendar)
        XCTAssertEqual(chosen.day, future)
        XCTAssertFalse(chosen.repositionToNow)
        XCTAssertTrue(chosen.refresh)
        let midnight = GuideClockUpdate(day: yesterday, previouslyObserved: yesterday, now: now,
                                        nowOnly: true, afterWake: false, connected: true, calendar: calendar)
        XCTAssertTrue(midnight.repositionToNow)
        XCTAssertTrue(midnight.refresh)
        let ordinaryMidnight = GuideClockUpdate(day: yesterday, previouslyObserved: yesterday, now: now,
                                                nowOnly: false, afterWake: false, connected: true, calendar: calendar)
        XCTAssertEqual(ordinaryMidnight.day, calendar.startOfDay(for: now))
        XCTAssertTrue(ordinaryMidnight.repositionToNow)
        XCTAssertTrue(ordinaryMidnight.refresh)
        let sameDayWake = GuideClockUpdate(day: calendar.startOfDay(for: now),
                                           previouslyObserved: calendar.startOfDay(for: now), now: now,
                                           nowOnly: false, afterWake: true, connected: false, calendar: calendar)
        XCTAssertTrue(sameDayWake.repositionToNow)
        XCTAssertTrue(sameDayWake.refresh)
    }

    func testTodayNavigationAfterOvernightWakeKeepsNowVisibleAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 24)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 8)))
        let update = GuideClockUpdate(day: yesterday, previouslyObserved: yesterday, now: now,
                                      nowOnly: false, afterWake: true, connected: true, calendar: calendar)
        let event = Programme(eventId: 1, channelUuid: "a", start: now.addingTimeInterval(-1800).timeIntervalSince1970,
                              stop: now.addingTimeInterval(1800).timeIntervalSince1970)
        let timeline = GuideTimeline(day: update.day, events: [event], channels: [], calendar: calendar, now: now)
        let visibleDuration: TimeInterval = 4 * 3600
        let initial = timeline.initialTime(now: now, visibleDuration: visibleDuration, calendar: calendar)
        XCTAssertTrue(update.repositionToNow)
        XCTAssertTrue(update.refresh)
        XCTAssertLessThanOrEqual(initial, now)
        XCTAssertLessThan(now.timeIntervalSince(initial), visibleDuration)
        XCTAssertEqual(timeline.end.timeIntervalSince(calendar.startOfDay(for: now)), 25 * 3600)
    }

    @MainActor func testRefreshRetriesAfterFailureAndDoesNotRestoreStaleNeighbourEvents() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let day = Calendar.current.startOfDay(for: Date())
        let start = Int(day.timeIntervalSince1970)
        var requestCount = 0
        var failNext = false
        var title = "Old"
        let lock = NSLock()
        ManagementURLProtocol.response = { _ in
            lock.lock()
            requestCount += 1
            let fails = failNext
            failNext = false
            let currentTitle = title
            lock.unlock()
            if fails { throw URLError(.notConnectedToInternet) }
            let entries: [[String: Any]] = [["eventId": 77, "channelUuid": "a", "start": start + 60,
                                             "stop": start + 3600, "title": currentTitle]]
            return try JSONSerialization.data(withJSONObject: ["entries": entries, "totalCount": 1])
        }
        let model = ProgrammeGuideModel()
        let query = GuideQuery(day: day)
        let first = UUID(), wake = UUID()
        await model.load(api: api, query: query, language: .german, identity: "one", refreshID: first)
        XCTAssertEqual(model.events.first?.title, "Old")
        failNext = true
        title = "New"
        await model.load(api: api, query: query, language: .german, identity: "one", refreshID: wake)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.completedRefreshID, first)
        await model.load(api: api, query: query, language: .german, identity: "one", refreshID: wake)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.completedRefreshID, wake)
        XCTAssertEqual(model.events.map(\.title), ["New"])
        XCTAssertEqual(requestCount, 5)
    }

    func testInitialTimelinePositionShowsEarliestCurrentProgrammeFromItsStart() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 29)))
        let now = day.addingTimeInterval(90 * 60)
        let long = Programme(eventId: 1, channelUuid: "a", start: day.timeIntervalSince1970 - 90 * 60,
                             stop: day.timeIntervalSince1970 + 2 * 3600)
        let shorter = Programme(eventId: 2, channelUuid: "b", start: day.timeIntervalSince1970 + 3600,
                                stop: day.timeIntervalSince1970 + 3 * 3600)
        let ended = Programme(eventId: 3, channelUuid: "c", start: day.timeIntervalSince1970 - 2 * 3600,
                              stop: day.timeIntervalSince1970 + 30 * 60)
        let guide = GuideTimeline(day: day, events: [shorter, ended, long], channels: [], calendar: calendar, now: now)
        XCTAssertEqual(guide.initialTime(now: now, calendar: calendar), shorter.startDate)
        XCTAssertEqual(guide.initialTime(now: now.addingTimeInterval(86400), calendar: calendar), guide.start)
        let emptyGuide = GuideTimeline(day: day, events: [], channels: [], calendar: calendar, now: now)
        XCTAssertEqual(emptyGuide.initialTime(now: now, calendar: calendar), now.addingTimeInterval(-1800))
    }

    func testInitialPositionKeepsNowVisibleDespiteAllDayProgramme() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 29)))
        let now = day.addingTimeInterval(16 * 3600)
        let allDay = Programme(eventId: 1, channelUuid: "arte", start: day.addingTimeInterval(6 * 3600).timeIntervalSince1970,
                               stop: day.addingTimeInterval(30 * 3600).timeIntervalSince1970)
        let current = Programme(eventId: 2, channelUuid: "rtl", start: day.addingTimeInterval(15 * 3600).timeIntervalSince1970,
                                stop: day.addingTimeInterval(17 * 3600).timeIntervalSince1970)
        let guide = GuideTimeline(day: day, events: [allDay, current], channels: [], calendar: calendar, now: now)
        XCTAssertEqual(guide.initialTime(now: now, visibleDuration: 4 * 3600, calendar: calendar),
                       current.startDate)
        XCTAssertEqual(guide.initialTime(now: now, visibleDuration: 2 * 3600, calendar: calendar),
                       current.startDate)
        XCTAssertEqual(guide.initialTime(now: now, visibleDuration: 30 * 3600, calendar: calendar), current.startDate)
        let allDayOnly = GuideTimeline(day: day, events: [allDay], channels: [], calendar: calendar, now: now)
        XCTAssertEqual(allDayOnly.initialTime(now: now, visibleDuration: 4 * 3600, calendar: calendar),
                       now.addingTimeInterval(-1800))
        XCTAssertNotNil(guide.bounds(for: allDay), "Long programmes remain available by scrolling back")
    }

    func testTodayTimelineTrimsOnlyEmptyLeadingTimeAndAdvancesWhenEventsDisappear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 28)))
        let start = day.timeIntervalSince1970
        let now = day.addingTimeInterval(21 * 3600 + 4 * 60)
        let older = Programme(eventId: 1, channelUuid: "a", start: start + 19 * 3600, stop: start + 20 * 3600)
        let current = Programme(eventId: 2, channelUuid: "a", start: start + 20 * 3600 + 15 * 60, stop: start + 22 * 3600)
        let future = Programme(eventId: 3, channelUuid: "a", start: start + 22 * 3600, stop: start + 23 * 3600)
        func timeline(_ events: [Programme], now: Date = now) -> GuideTimeline {
            GuideTimeline(day: day, events: events, channels: [], calendar: calendar, now: now)
        }
        XCTAssertEqual(timeline([older, current, future]).start, day.addingTimeInterval(19 * 3600))
        XCTAssertEqual(timeline([current, future]).start, day.addingTimeInterval(20 * 3600))
        XCTAssertEqual(timeline([future]).start, day)
        XCTAssertEqual(timeline([current], now: day.addingTimeInterval(86400)).start, day)
        XCTAssertEqual(timeline([]).start, day)
    }

    func testTimelineKeepsGapsAndDisplaysProgrammeStartingBeforeLocalDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let start = day.timeIntervalSince1970
        let channels = [Channel(uuid: "b", name: "B"), Channel(uuid: "a", name: "A")]
        let first = Programme(eventId: 1, channelUuid: "a", start: start - 1800, stop: start + 1800)
        let second = Programme(eventId: 2, channelUuid: "a", start: start + 3600, stop: start + 5400)
        let other = Programme(eventId: 3, channelUuid: "b", start: start + 600, stop: start + 1200)
        let timeline = GuideTimeline(day: day, events: [other, second, first], channels: channels, calendar: calendar)
        XCTAssertEqual(timeline.end.timeIntervalSince(timeline.start), 23 * 3600 + 1800)
        XCTAssertEqual(timeline.rows.map(\.name), ["A", "B"])
        XCTAssertEqual(timeline.rows[0].events.map(\.id), [1, 2])
        XCTAssertEqual(timeline.bounds(for: first)?.offset, 0)
        XCTAssertEqual(timeline.bounds(for: first)?.duration, 3600)
        XCTAssertEqual(timeline.bounds(for: second)?.offset, 5400)
    }

    func testTimelineExtendsBeyondMidnightToShowFullProgramme() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25)))
        let dayEnd = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
        let crossing = Programme(eventId: 1, channelUuid: "a", start: dayEnd.timeIntervalSince1970 - 45 * 60,
                                 stop: dayEnd.timeIntervalSince1970 + 75 * 60)
        let outside = Programme(eventId: 2, channelUuid: "a", start: dayEnd.timeIntervalSince1970,
                                stop: dayEnd.timeIntervalSince1970 + 7200)
        let timeline = GuideTimeline(day: day, events: [crossing, outside], channels: [], calendar: calendar,
                                     now: day.addingTimeInterval(2 * 86400))
        XCTAssertEqual(dayEnd.timeIntervalSince(day), 25 * 3600)
        XCTAssertEqual(timeline.end, dayEnd.addingTimeInterval(90 * 60))
        XCTAssertEqual(timeline.rows.first?.events.map(\.id), [1])
        XCTAssertEqual(timeline.bounds(for: crossing)?.duration, 120 * 60)
    }

    func testDayTimelineFiltersPrefetchedNeighboursAndKeepsCrossingProgrammes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
        let previous = Programme(eventId: 1, channelUuid: "a", start: day.timeIntervalSince1970 - 7200,
                                 stop: day.timeIntervalSince1970 - 3600)
        let crossing = Programme(eventId: 2, channelUuid: "a", start: next.timeIntervalSince1970 - 1800,
                                 stop: next.timeIntervalSince1970 + 3600)
        let following = Programme(eventId: 3, channelUuid: "a", start: next.timeIntervalSince1970 + 3600,
                                  stop: next.timeIntervalSince1970 + 7200)
        let timeline = GuideTimeline(day: day, events: [previous, crossing, following], channels: [],
                                     calendar: calendar, now: next)
        XCTAssertEqual(timeline.rows.first?.events.map(\.id), [2])
        XCTAssertEqual(timeline.start, day)
        XCTAssertEqual(timeline.end, next.addingTimeInterval(3600))
        XCTAssertEqual(timeline.bounds(for: crossing)?.duration, 5400)
    }

    func testFavoritesAreOrderedFirstForBothLanguages() {
        let tags = [GuideTag(key: "sport", val: "Sport"), GuideTag(key: "hd", val: "HDTV"),
                    GuideTag(key: "f", val: "Favoriten")]
        XCTAssertEqual(GuideTag.ordered(tags).map(\.key), ["f", "hd", "sport"])
        XCTAssertTrue(GuideTag(key: "f", val: "Favorites").isFavorites)
        XCTAssertTrue(GuideTag(key: "f", val: "Favourites").isFavorites)
        XCTAssertFalse(GuideTag(key: "f", val: "Favorite sports").isFavorites)
    }

    func testDayQueryUsesLocalDayBoundariesAndEscapesSearch() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 12)))
        let query = GuideQuery(day: day, channel: "channel", tag: "group", title: "A+B")
        let items = Dictionary(uniqueKeysWithValues: query.items(language: .german, offset: 500, calendar: calendar).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["channel"], "channel")
        XCTAssertEqual(items["channelTag"], "group")
        XCTAssertEqual(items["title"], "A\\+B")
        XCTAssertEqual(items["start"], "500")
        XCTAssertEqual(items["lang"], "deu")
        let data = try XCTUnwrap(items["filter"]?.data(using: .utf8))
        let filters = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let start = calendar.startOfDay(for: day)
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(end.timeIntervalSince(start), 23 * 3600)
        XCTAssertEqual(filters.first { $0["field"] as? String == "stop" }?["value"] as? Int, Int(start.timeIntervalSince1970))
        XCTAssertEqual(filters.first { $0["field"] as? String == "start" }?["value"] as? Int, Int(end.timeIntervalSince1970))
    }

    func testDayExcludesEventsExactlyOutsideItsBoundaries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = Date(timeIntervalSince1970: 1_728_000)
        let query = GuideQuery(day: day, channel: "channel")
        let start = calendar.startOfDay(for: day).timeIntervalSince1970
        let includes = query.eventFilter(calendar: calendar)
        XCTAssertFalse(includes(Programme(eventId: 1, channelUuid: "channel", start: start - 60, stop: start)))
        XCTAssertFalse(includes(Programme(eventId: 2, channelUuid: "channel", start: start + 86400, stop: start + 86500)))
        XCTAssertTrue(includes(Programme(eventId: 3, channelUuid: "channel", start: start - 60, stop: start + 60)))
        XCTAssertFalse(includes(Programme(eventId: 4, channelUuid: "other", start: start, stop: start + 60)))
    }

    func testNowQueryDoesNotRestrictToSelectedDay() {
        let query = GuideQuery(day: .distantPast, nowOnly: true)
        let items = query.items(language: .english, offset: 0)
        XCTAssertEqual(items.first { $0.name == "mode" }?.value, "now")
        XCTAssertFalse(items.contains { $0.name == "filter" })
    }
}

final class ManagementURLProtocol: URLProtocol {
    static var response: ((URLRequest) throws -> Data)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data = try Self.response!(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class RecordingManagementAPITests: XCTestCase {
    @MainActor func testScheduleAnAlternativeOnAnotherChannelOnlyRecordsTheSelectedAiring() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://repeats.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let start = Int(Date().timeIntervalSince1970)
        let original = Programme(eventId: 10, channelUuid: "one", start: Double(start + 300), stop: Double(start + 900))
        func airing(_ id: Int, _ offset: Int, channel: String = "two", duration: Int = 600) -> [String: Any] {
            ["eventId": id, "start": start + offset, "stop": start + offset + duration,
             "channelUuid": channel, "channelName": "Channel " + channel, "title": "The harbour"]
        }
        let repeatAiring = airing(21, 86_400)
        let entries = [repeatAiring, airing(10, 300, channel: "one"), airing(12, -60), airing(19, 3600),
                       airing(0, 3600), airing(13, 30, channel: ""), airing(22, 4000, duration: 0), repeatAiring]
        var writes = 0
        var timers = [[String: Any]]()
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "repeats.invalid")
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            switch url.path {
            case "/api/epg/events/alternative":
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(value("eventId"), "10")
                XCTAssertEqual(value("lang"), "deu")
                return try JSONSerialization.data(withJSONObject: ["entries": entries, "totalCount": entries.count])
            case "/api/epg/events/load":
                XCTAssertEqual(value("eventId"), "21")
                return try JSONSerialization.data(withJSONObject: ["entries": [repeatAiring]])
            case "/api/dvr/entry/grid_upcoming":
                return try JSONSerialization.data(withJSONObject: ["entries": timers])
            case "/api/dvr/config/grid":
                return Data(#"{"entries":[{"uuid":"profile","name":""}]}"#.utf8)
            case "/api/dvr/entry/create_by_event":
                XCTAssertEqual(request.httpMethod, "POST")
                let form = try Self.formItems(request)
                XCTAssertEqual(form.first { $0.name == "event_id" }?.value, "21")
                XCTAssertEqual(form.first { $0.name == "config_uuid" }?.value, "profile")
                writes += 1
                timers = [["uuid": "timer", "channel": "two", "broadcast": 21, "sched_status": "scheduled"]]
                return Data(#"{"uuid":["timer"]}"#.utf8)
            default: XCTFail("Unexpected request: " + url.path); return Data()
            }
        }
        let airings = try await api.alternativeAirings(for: original, language: .german)
        XCTAssertEqual(airings.map(\.id), [19, 21])
        let selected = try XCTUnwrap(airings.last)
        let guide = ProgrammeGuideModel()
        guide.events = [original, selected]
        let scheduled = await guide.schedule(selected, api: api, language: .german)
        XCTAssertEqual(scheduled?.dvrUuid, "timer")
        XCTAssertEqual(guide.events.first, original)
        await guide.refreshRecordingIndex(api: api)
        XCTAssertEqual(guide.recordingIndex?.status(for: selected), .scheduled)
        XCTAssertNil(guide.recordingIndex?.status(for: original))
        let duplicate = await guide.schedule(selected, api: api, language: .german)
        XCTAssertNil(duplicate)
        timers[0]["broadcast"] = 0
        timers[0]["start"] = selected.start
        timers[0]["stop"] = selected.stop
        let timeBasedDuplicate = await guide.schedule(selected, api: api, language: .german)
        XCTAssertNil(timeBasedDuplicate)
        XCTAssertEqual(writes, 1)
    }

    func testAutoTimerPreviewOnlyReadsScopedEPGAndKeepsUniqueEventsInTheHorizon() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://preview.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = Int(now.timeIntervalSince1970)
        let rule = AutoRecordingRuleEdits(title: "1+2", channel: "one", tag: "regional").previewRule(basedOn: nil)
        var offsets = [String]()
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "preview.invalid")
            XCTAssertEqual(url.path, "/api/epg/events/grid")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertTrue(url.absoluteString.contains("%2B"))
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let parameters = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(parameters["title"], #"1\+2"#)
            XCTAssertEqual(parameters["channel"], "one")
            XCTAssertEqual(parameters["channelTag"], "regional")
            XCTAssertEqual(parameters["lang"], "deu")
            XCTAssertEqual(parameters["dir"], "ASC")
            func row(_ id: Int, _ relative: Int) -> [String: Any] {
                ["eventId": id, "channelUuid": "one", "start": start + relative, "stop": start + relative + 1800]
            }
            let offset = try XCTUnwrap(parameters["start"])
            offsets.append(offset)
            let page = offset == "0" ? [row(4, 7200), row(2, -60), row(1, -1800)] :
                [row(4, 7200), row(3, 3600), row(5, 14 * 86_400)]
            return try JSONSerialization.data(withJSONObject: ["entries": page, "totalCount": 6])
        }
        let result = try await AutoTimerPreviewSearch(rule: rule, language: .german).load(from: api, now: now, timeZone: .gmt)
        XCTAssertEqual(offsets, ["0", "3"])
        XCTAssertEqual(result.map(\.id), [2, 3, 4])
    }

    @MainActor func testFleetSharesTheActiveLibraryAndRequestsOnlyOtherServersAfterSwitch() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let first = API(connection: .init(address: "http://one.invalid", username: "", password: ""), configuration: config)
        let second = API(connection: .init(address: "http://two.invalid", username: "", password: ""), configuration: config)
        let suite = "FleetRequests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let preferences = CommercialPreferences(defaults: defaults)
        preferences.host = "/" // This fixture only serves the HTTP catalogue.
        let library = RecordingLibrary(commercialPreferences: preferences, preferences: defaults)
        defer {
            library.configure(nil)
            defaults.removePersistentDomain(forName: suite)
            first.close(); second.close(); ManagementURLProtocol.response = nil
        }
        let lock = NSLock()
        var hits = [String: Int]()
        ManagementURLProtocol.response = { request in
            let url = try XCTUnwrap(request.url), host = try XCTUnwrap(url.host)
            lock.withLock { hits[host + url.path, default: 0] += 1 }
            switch url.path {
            case "/api/dvr/entry/grid":
                return Data("{\"entries\":[{\"uuid\":\"item\",\"disp_title\":\"\(host)\",\"sched_status\":\"completed\",\"filesize\":1}],\"total\":1}".utf8)
            case "/api/dvr/config/grid":
                return Data("{\"entries\":[{\"uuid\":\"root\",\"storage\":\"/\(host)\"}],\"total\":1}".utf8)
            default: XCTFail("Unexpected request: \(url.path)"); return Data()
            }
        }
        let sources = [RecordingServerSource(id: "one", name: "One", api: first),
                       RecordingServerSource(id: "two", name: "Two", api: second)]
        let catalogue = FleetRecordingCatalogue()
        for source in sources {
            lock.withLock { hits.removeAll() }
            let loaded = expectation(description: "Active library loaded")
            library.configure(source.api)
            let observer = library.$items.dropFirst().sink { items in
                if !items.isEmpty { loaded.fulfill() }
            }
            library.setActive(true)
            await fulfillment(of: [loaded], timeout: 3)
            observer.cancel()
            await catalogue.refresh(sources, active: (source.id, library))
            XCTAssertEqual(catalogue.groups.map { $0.items.first?.name }, ["one.invalid", "two.invalid"])
            XCTAssertEqual(catalogue.groups.map { $0.roots.first?.storage }, ["/one.invalid", "/two.invalid"])
            let counts = lock.withLock { hits }
            for host in ["one.invalid", "two.invalid"] {
                XCTAssertEqual(counts[host + "/api/dvr/entry/grid"], 1)
                XCTAssertEqual(counts[host + "/api/dvr/config/grid"], 1)
            }
        }
        let local = SavedRecording(uuid: "local", disp_title: "Local copy", filesize: 1, sched_status: "completed")
        let disconnected = RecordingServerSource(id: "two", name: "Two", api: nil)
        await catalogue.refresh([disconnected], active: ("two", library), localRecordings: ["two": [local]])
        let offline = try XCTUnwrap(catalogue.groups.first)
        XCTAssertEqual(offline.items, [local])
        XCTAssertTrue(offline.remoteIDs.isEmpty)
        XCTAssertNotNil(offline.error)
    }

    @MainActor func testMultipleServersKeepEntriesAndActionsOnTheirOwnServer() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let first = API(connection: Connection(address: "http://first.invalid", username: "", password: ""), configuration: config)
        let second = API(connection: Connection(address: "http://second.invalid", username: "", password: ""), configuration: config)
        defer { first.close(); second.close(); ManagementURLProtocol.response = nil }
        let uuid = String(repeating: "a", count: 32)
        let future = Int(Date().timeIntervalSince1970) + 3600
        ManagementURLProtocol.response = { request in
            let host = request.url?.host ?? ""
            if request.httpMethod == "POST" {
                XCTAssertEqual(host, "second.invalid")
                XCTAssertEqual(request.url?.path, "/api/dvr/entry/cancel")
                return Data("{}".utf8)
            }
            switch request.url?.path {
            case "/api/dvr/entry/grid_upcoming":
                return try JSONSerialization.data(withJSONObject: ["entries": [
                    ["uuid": uuid, "disp_title": host, "start": future, "sched_status": "scheduled", "autorec": uuid],
                    ["uuid": String(repeating: "b", count: 32), "disp_title": host, "start": future + 1, "sched_status": "scheduled"]
                ], "total": 2])
            case "/api/dvr/entry/grid":
                return Data("{\"entries\":[{\"uuid\":\"\(uuid)\",\"disp_title\":\"\(host)\",\"start\":1,\"sched_status\":\"completed\",\"filesize\":10}],\"total\":1}".utf8)
            case "/api/dvr/entry/grid_failed":
                return Data("{\"entries\":[{\"uuid\":\"\(uuid)\",\"disp_title\":\"\(host)\",\"status\":\"No free tuner\",\"sched_status\":\"missed\"}],\"total\":1}".utf8)
            case "/api/dvr/autorec/grid":
                return Data("{\"entries\":[{\"uuid\":\"\(uuid)\",\"title\":\"\(host)\",\"channel\":\"channel\",\"enabled\":true}],\"total\":1}".utf8)
            case "/api/channeltag/list":
                return Data(#"{"entries":[{"key":"fav","val":"Favourites"}]}"#.utf8)
            case "/api/channel/grid":
                return Data("{\"entries\":[{\"uuid\":\"channel\",\"name\":\"\(host) channel\"}],\"total\":1}".utf8)
            case "/api/dvr/config/grid": return Data("{\"entries\":[],\"total\":0}".utf8)
            default: XCTFail("Unexpected request \(request.url?.path ?? "")"); return Data()
            }
        }
        let sources = [RecordingServerSource(id: "one", name: "One", api: first),
                       RecordingServerSource(id: "two", name: "Two", api: second),
                       RecordingServerSource(id: "offline", name: "Offline", api: nil)]
        let model = RecordingManagementModel()
        await model.refresh(sources: sources, section: .planned)
        XCTAssertEqual(model.groups.map(\.id), ["one", "two", "offline"])
        XCTAssertEqual(model.groups[0].recordings.first?.name, "first.invalid")
        XCTAssertEqual(model.groups[1].recordings.first?.name, "second.invalid")
        XCTAssertNotNil(model.groups[2].error)
        XCTAssertNotEqual(RecordingServerItemID(serverID: "one", itemID: uuid), RecordingServerItemID(serverID: "two", itemID: uuid))
        let cancelled = await model.perform(sources: sources, section: .planned) { try await second.cancelPlannedRecording(id: uuid) }
        XCTAssertTrue(cancelled)
        await model.refresh(sources: sources, section: .failed)
        XCTAssertEqual(model.loadedSection, .failed)
        XCTAssertEqual(model.groups[1].recordings.first?.status, "No free tuner")
        await model.refresh(sources: sources, section: .rules)
        XCTAssertEqual(model.loadedSection, .rules)
        XCTAssertEqual(model.groups[0].rules.first?.title, "first.invalid")
        XCTAssertEqual(model.groups[1].channelOptions?.channels.first?.name, "second.invalid channel")
        for (group, host) in zip(model.groups, ["first.invalid", "second.invalid"]) {
            let rule = try XCTUnwrap(group.rules.first)
            XCTAssertEqual(group.recordings(for: rule).map(\.name), [host])
            XCTAssertNil(group.plannedError)
        }
        var updates = 0
        let observer = model.objectWillChange.sink { _ in updates += 1 }
        await model.refresh(sources: sources, section: .rules, background: true)
        XCTAssertEqual(updates, 0)
        observer.cancel()
        let normalResponse = try XCTUnwrap(ManagementURLProtocol.response)
        ManagementURLProtocol.response = { request in
            if request.url?.host == "second.invalid" && request.url?.path == "/api/channel/grid" {
                throw URLError(.notConnectedToInternet)
            }
            return try normalResponse(request)
        }
        await model.refresh(sources: sources, section: .rules)
        XCTAssertEqual(model.groups[1].rules.first?.title, "second.invalid")
        XCTAssertNotNil(model.groups[1].error)
        ManagementURLProtocol.response = { request in
            if request.url?.host == "second.invalid" && request.url?.path == "/api/dvr/entry/grid_upcoming" {
                throw URLError(.notConnectedToInternet)
            }
            return try normalResponse(request)
        }
        await model.refresh(sources: sources, section: .rules)
        XCTAssertNotNil(model.groups[1].plannedError)
        XCTAssertNil(model.groups[1].error)
        XCTAssertEqual(model.groups[1].rules.first?.title, "second.invalid")
        ManagementURLProtocol.response = normalResponse
        let catalogue = FleetRecordingCatalogue()
        await catalogue.refresh(sources)
        XCTAssertEqual(catalogue.groups.map(\.id), ["one", "two", "offline"])
        XCTAssertEqual(catalogue.groups[0].items.first?.name, "first.invalid")
        XCTAssertEqual(catalogue.groups[1].items.first?.name, "second.invalid")
        XCTAssertNotNil(catalogue.groups[2].error)
        var updated = catalogue.groups[0].items
        updated[0].fileDuration = 123
        catalogue.replaceActive(.init(id: "one", name: "One", remote: updated, roots: [], error: nil))
        var catalogueUpdates = 0
        let catalogueObserver = catalogue.objectWillChange.sink { _ in catalogueUpdates += 1 }
        await catalogue.refresh(sources, background: true)
        XCTAssertEqual(catalogue.groups[0].items.first?.fileDuration, 123)
        XCTAssertEqual(catalogueUpdates, 0)
        catalogueObserver.cancel()
        XCTAssertTrue(RecordingServerFilter.all.includes("one"))
        XCTAssertTrue(RecordingServerFilter.server("two").includes("two"))
        XCTAssertFalse(RecordingServerFilter.server("two").includes("one"))
        XCTAssertEqual(RecordingWorkspaceSection.allCases, [.recordings, .planned, .failed, .rules])
    }

    func testGuideRecoversMalformedBroadcastText() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        ManagementURLProtocol.response = { _ in
            var data = Data("{\"entries\":[{\"eventId\":1,\"channelUuid\":\"channel\",\"start\":1,\"stop\":2,\"title\":\"Bad ".utf8)
            data.append(0xC3)
            data.append(contentsOf: Data(" text\"}],\"totalCount\":1}".utf8))
            return data
        }
        let events = try await api.guideEvents(query: GuideQuery(day: .now, nowOnly: true), language: .german)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].title, "Bad � text")
    }
    @MainActor func testGuideCancelsOnlyAnUnambiguousFutureTimerAndClearsTheEvent() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://test.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let start = Date().timeIntervalSince1970.rounded() + 3600
        var event = Programme(eventId: 12, channelUuid: "one", start: start, stop: start + 1800, dvrState: "scheduled")
        let id = String(repeating: "a", count: 32)
        let timer: [String: Any] = ["uuid": id, "channel": "one", "broadcast": 0, "start": start,
                                    "stop": start + 1800, "sched_status": "scheduled"]
        var timers = [timer]
        var cancellations = 0
        ManagementURLProtocol.response = { request in
            if request.url?.path == "/api/dvr/entry/cancel" {
                XCTAssertEqual(request.httpMethod, "POST")
                cancellations += 1
                return Data("{}".utf8)
            }
            XCTAssertEqual(request.url?.path, "/api/dvr/entry/grid_upcoming")
            return try JSONSerialization.data(withJSONObject: ["entries": timers, "total": timers.count])
        }
        let model = ProgrammeGuideModel()
        model.events = [event]
        timers.append(timer.merging(["uuid": String(repeating: "b", count: 32)]) { _, new in new })
        let ambiguous = await model.cancelSchedule(event, api: api)
        XCTAssertNil(ambiguous)
        timers.removeLast()
        event.dvrUuid = String(repeating: "f", count: 32)
        let replaced = await model.cancelSchedule(event, api: api)
        XCTAssertNil(replaced)
        XCTAssertEqual(cancellations, 0)
        event.dvrUuid = nil
        timers.append(timer.merging(["channel": "two"]) { _, new in new })
        let cancelled = await model.cancelSchedule(event, api: api)
        XCTAssertNotNil(cancelled)
        XCTAssertNil(model.events.first?.dvrState)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(cancellations, 1)
    }

    private static func formItems(_ request: URLRequest) throws -> [URLQueryItem] {
        let data: Data
        if let body = request.httpBody { data = body }
        else {
            let stream = try XCTUnwrap(request.httpBodyStream)
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = stream.read(&buffer, maxLength: buffer.count)
            data = Data(buffer.prefix(max(0, count)))
        }
        var form = URLComponents()
        form.percentEncodedQuery = String(decoding: data, as: UTF8.self)
        return try XCTUnwrap(form.queryItems)
    }

    func testCreateAutoTimerUsesLiteralProgrammeTitleChannelAndRecordingProfile() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://programme.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        var writes = 0
        ManagementURLProtocol.response = { request in
            switch request.url?.path {
            case "/api/dvr/entry/grid_upcoming": return Data(#"{"entries":[]}"#.utf8)
            case "/api/dvr/config/grid": return Data(#"{"entries":[{"uuid":"profile","name":"Archive"}]}"#.utf8)
            case "/api/dvr/autorec/create":
                XCTAssertEqual(request.httpMethod, "POST")
                let items = try Self.formItems(request)
                let conf = try XCTUnwrap(items.first { $0.name == "conf" }?.value)
                let node = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(conf.utf8)) as? [String: Any])
                XCTAssertEqual(node["title"] as? String, #"Meer \(1\+2\)"#)
                XCTAssertEqual(node["channel"] as? String, "sender-zwei")
                XCTAssertEqual(node["config_uuid"] as? String, "profile")
                XCTAssertEqual(node["weekdays"] as? [Int], [1, 3, 7])
                XCTAssertEqual(node["start"] as? String, "23:05")
                XCTAssertEqual(node["start_window"] as? String, "01:15")
                writes += 1
                return Data("{}".utf8)
            default: XCTFail("Unexpected request"); return Data()
            }
        }
        try await api.createAutoRecordingRule(.init(title: "Meer (1+2)", channel: "sender-zwei", tag: "",
                                                    weekdays: [7, 1, 3], timeWindow: .between(start: 1385, end: 75)))
        XCTAssertEqual(writes, 1)
    }

    func testAutoTimerWritesOnlyEditedFieldsAndDeletesOneRule() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://rules.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let id = String(repeating: "a", count: 32), otherID = String(repeating: "b", count: 32)
        var rules: [[String: Any]] = [
            ["uuid": id, "title": "News.*", "channel": "one", "tag": "local", "enabled": true,
             "weekdays": [6, 7], "start": "18:05", "start_window": "20:05"],
            ["uuid": otherID, "title": "Sport"]
        ]
        var writes = [String]()
        ManagementURLProtocol.response = { request in
            let path = try XCTUnwrap(request.url?.path)
            if request.httpMethod == "GET" {
                XCTAssertEqual(path, "/api/dvr/autorec/grid")
                return try JSONSerialization.data(withJSONObject: ["entries": rules, "total": rules.count])
            }
            let items = try Self.formItems(request)
            XCTAssertEqual(items.count, 1)
            writes.append(path)
            switch path {
            case "/api/idnode/save":
                XCTAssertEqual(items.first?.name, "node")
                let node = try XCTUnwrap(JSONSerialization.jsonObject(with: Data((items.first?.value ?? "").utf8)) as? [String: Any])
                XCTAssertEqual(node["uuid"] as? String, id)
                if writes.count == 1 {
                    XCTAssertEqual(Set(node.keys), ["uuid", "tag", "enabled"])
                    XCTAssertEqual(node["tag"] as? String, "")
                    XCTAssertEqual(node["enabled"] as? Bool, false)
                } else {
                    XCTAssertEqual(Set(node.keys), ["uuid", "weekdays", "start", "start_window"])
                    XCTAssertEqual(node["weekdays"] as? [Int], Array(1...7))
                    XCTAssertEqual(node["start"] as? String, "Any")
                    XCTAssertEqual(node["start_window"] as? String, "Any")
                }
                rules[0].merge(node) { _, new in new }
            case "/api/idnode/delete":
                XCTAssertEqual(items, [.init(name: "uuid", value: id)])
                rules.removeAll { $0["uuid"] as? String == id }
            default: XCTFail("Unexpected POST to " + path)
            }
            return Data("{}".utf8)
        }
        try await api.saveAutoRecordingRule(id: id, edits: .init(tag: "", enabled: false))
        try await api.saveAutoRecordingRule(id: id, edits: .init(weekdays: [7, 6], timeWindow: .between(start: 1085, end: 1205)))
        try await api.saveAutoRecordingRule(id: id, edits: .init(weekdays: Set(1...7), timeWindow: .anyTime))
        try await api.deleteAutoRecordingRule(id: id)
        for missingID in [id, "invalid"] {
            do { try await api.deleteAutoRecordingRule(id: missingID); XCTFail("Expected a missing rule") }
            catch { XCTAssertEqual(error.localizedDescription, AppError.message("ruleChanged").localizedDescription) }
        }
        XCTAssertEqual(writes, ["/api/idnode/save", "/api/idnode/save", "/api/idnode/delete"])
        XCTAssertEqual(rules.compactMap { $0["uuid"] as? String }, [otherID])
    }

    func testAutoTimerProfileOverridesFiltersAndResetToDefaults() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://rules.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let id = String(repeating: "c", count: 32)
        var stored: [String: Any] = ["uuid": id, "cat1": "Science"]
        var writes = 0
        ManagementURLProtocol.response = { request in
            switch request.url?.path {
            case "/api/dvr/entry/grid_upcoming": return Data(#"{"entries":[]}"#.utf8)
            case "/api/dvr/config/grid": return Data(#"{"entries":[{"uuid":"default","name":""},{"uuid":"archive","name":"Archiv"}]}"#.utf8)
            case "/api/dvr/autorec/grid":
                return try JSONSerialization.data(withJSONObject: ["entries": [stored]])
            case "/api/dvr/autorec/create", "/api/idnode/save":
                let form = try Self.formItems(request)
                let json = try XCTUnwrap(form.first?.value)
                let node = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
                writes += 1
                if writes == 1 {
                    XCTAssertEqual(form.first?.name, "conf")
                    XCTAssertEqual(node["config_uuid"] as? String, "archive")
                    XCTAssertEqual(node["record"] as? Int, 6)
                    XCTAssertEqual(node["start_extra"] as? Int, 3)
                    XCTAssertEqual(node["stop_extra"] as? Int, 12)
                    XCTAssertEqual(node["btype"] as? Int, 1)
                    XCTAssertEqual(node["fulltext"] as? Bool, true)
                    stored["config_name"] = node["config_uuid"]
                } else {
                    XCTAssertEqual(form.first?.name, "node")
                    XCTAssertEqual(Set(node.keys), ["uuid", "config_name", "start_extra", "record", "fulltext"])
                    XCTAssertEqual(node["uuid"] as? String, id)
                    XCTAssertEqual(node["record"] as? Int, 15)
                    XCTAssertEqual(node["start_extra"] as? Int, 0)
                    XCTAssertEqual(node["fulltext"] as? Bool, false)
                    XCTAssertEqual(node["config_name"] as? String, "default")
                }
                stored.merge(node) { _, value in value }
                return Data("{}".utf8)
            default: XCTFail("Unexpected request"); return Data()
            }
        }
        let edits = AutoRecordingRuleEdits(title: "Science", duplicateMode: 6, profileID: "archive",
                                           preRoll: 3, postRoll: 12, broadcastType: 1, fullText: true)
        try await api.createAutoRecordingRule(edits)
        let reset = AutoRecordingRuleEdits(duplicateMode: 15, profileID: "default", preRoll: 0, fullText: false)
        try await api.saveAutoRecordingRule(id: id, edits: reset)
        try await api.saveAutoRecordingRule(id: id, edits: reset)
        do {
            try await api.createAutoRecordingRule(.init(title: "Science", profileID: "removed"))
            XCTFail("Must report the unavailable profile")
        } catch { XCTAssertEqual(error.localizedDescription, AppError.message("ruleProfileUnavailable").localizedDescription) }
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(stored["cat1"] as? String, "Science")
    }

    func testAutoTimerReportsUnconfirmedServerChanges() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: .init(address: "http://rules.invalid", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let id = String(repeating: "a", count: 32)
        ManagementURLProtocol.response = { request in
            if request.httpMethod == "POST" { return Data("{}".utf8) }
            return try JSONSerialization.data(withJSONObject: ["entries": [["uuid": id, "title": "News"]]])
        }
        do { try await api.saveAutoRecordingRule(id: id, edits: .init(title: "Sport")); XCTFail("Expected an unconfirmed save") }
        catch { XCTAssertEqual(error.localizedDescription, AppError.message("ruleSaveUnconfirmed").localizedDescription) }
        do { try await api.deleteAutoRecordingRule(id: id); XCTFail("Expected an unconfirmed deletion") }
        catch { XCTAssertEqual(error.localizedDescription, AppError.message("ruleDeleteUnconfirmed").localizedDescription) }
    }

    func testNeverCancelsARecordingThatHasAlreadyStarted() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        let id = String(repeating: "a", count: 32)
        ManagementURLProtocol.response = { request in
            XCTAssertEqual(request.url?.path, "/api/dvr/entry/grid_upcoming")
            return Data("{\"entries\":[{\"uuid\":\"\(id)\",\"start\":\(Int(Date().timeIntervalSince1970) + 300),\"sched_status\":\"recording\"}],\"total\":1}".utf8)
        }
        do { try await api.cancelPlannedRecording(id: id); XCTFail("Must not cancel a running recording") }
        catch { XCTAssertEqual(error.localizedDescription, AppError.message("plannedRecordingChanged").localizedDescription) }
    }

    func testRejectsInvalidRecordingIDBeforeMakingRequest() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementURLProtocol.self]
        let api = API(connection: Connection(address: "http://localhost:9981", username: "", password: ""), configuration: config)
        defer { api.close(); ManagementURLProtocol.response = nil }
        ManagementURLProtocol.response = { _ in XCTFail("Invalid IDs must never reach the server"); return Data() }
        do { try await api.cancelPlannedRecording(id: "invalid"); XCTFail("Expected validation error") }
        catch { XCTAssertEqual(error.localizedDescription, AppError.message("plannedRecordingChanged").localizedDescription) }
    }
}

final class OfflineRecordingTests: XCTestCase {
    @MainActor func testFleetRetainsLocalItemsForDisconnectedServer() async {
        let recording = SavedRecording(uuid: "1234567890abcdef1234567890abcdef", disp_title: "Local", filesize: 1, sched_status: "completed")
        let sources = [RecordingServerSource(id: "first", name: "First", api: nil),
                       RecordingServerSource(id: "second", name: "Second", api: nil)]
        let catalogue = FleetRecordingCatalogue()
        let orphan = SavedRecording(uuid: "local-only:orphan.ts", disp_title: "Orphan", filesize: 1, sched_status: "completed")
        await catalogue.refresh(sources, localRecordings: ["second": [recording]], unmatched: [orphan])
        XCTAssertTrue(catalogue.groups[0].items.isEmpty)
        XCTAssertEqual(catalogue.groups[1].items, [recording])
        XCTAssertTrue(catalogue.groups[1].remoteIDs.isEmpty)
        XCTAssertNotNil(catalogue.groups[1].error)
        XCTAssertEqual(catalogue.groups[2].id, FleetRecordingCatalogue.localGroupID)
        XCTAssertEqual(catalogue.groups[2].items, [orphan])
    }
    @MainActor func testLocalCopyCanBeListedPlayedAndRemovedWithoutServer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Tunerfenster", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scope = try XCTUnwrap(SelectionStore.scope(for: Connection(address: "http://example.test:9981", username: "user", password: "")))
        let id = "1234567890abcdef1234567890abcdef"
        let entry = OfflineRecording(id: scope + "\n" + id, title: "Local programme", channel: "Channel", date: Date(), filename: "recording.ts", duration: 120)
        try JSONEncoder().encode([entry]).write(to: directory.appendingPathComponent("recordings.json"))
        let file = directory.appendingPathComponent(entry.filename)
        try Data([1]).write(to: file)
        let trash = root.appendingPathComponent("trash.ts")
        let offline = OfflineRecordings(root: root, trash: { try FileManager.default.moveItem(at: $0, to: trash) })
        let library = RecordingLibrary()
        library.configure(nil)
        library.setActive(true)
        library.setLocalRecordings(offline.localRecordings(scope: scope), scope: scope)
        let item = try XCTUnwrap(library.displayItems.first)
        XCTAssertTrue(library.listSnapshot(sort: .dateNewest, search: "Local").filtered.contains { $0.id == id })
        library.select(item)
        await library.play(item, local: true)
        XCTAssertTrue(library.playbackRequested)
        XCTAssertTrue(library.isPlayingLocal(item))
        library.stopPlayback()
        let orphanRecords = offline.unmatchedRecordings(knownScopes: [])
        library.setLocalRecordings(orphanRecords, scope: nil)
        let orphan = try XCTUnwrap(library.displayItems.first)
        XCTAssertTrue(orphan.id.hasPrefix("local-only:"))
        let resume = RecordingProgress(playposition: 38, playcount: 0)
        offline.saveProgress(resume, recordingID: orphan.id, scope: nil)
        let reopened = OfflineRecordings(root: root)
        let downloaded = try XCTUnwrap(reopened.localRecordings(scope: scope).first?.0)
        XCTAssertEqual(downloaded.progress, resume)
        let localFilter = RecordingFilters(watch: .started, onMac: true)
        let cached = RecordingListSnapshot(items: [downloaded], storageRoots: [], sort: .dateNewest, term: "")
        XCTAssertEqual(localFilter.results(in: cached, local: { reopened.isAvailable(recordingID: $0.id, scope: scope) },
                                           progress: { $0.progress }).map(\.id), [id])
        await library.play(orphan, local: true)
        XCTAssertTrue(library.isPlayingLocal(orphan))
        library.stopPlayback()
        try offline.remove(entry)
        library.setLocalRecordings(offline.localRecordings(scope: scope), scope: scope)
        XCTAssertTrue(library.displayItems.isEmpty)
        XCTAssertTrue(offline.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(try JSONDecoder().decode([OfflineRecording].self, from: Data(contentsOf: directory.appendingPathComponent("recordings.json"))).isEmpty)
        library.setActive(false)
    }

    @MainActor func testFailedLocalDeletionKeepsFileAndIndex() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Tunerfenster", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let entry = OfflineRecording(id: "scope\nrecording", title: "Recording", channel: nil, date: nil, filename: "file.ts", duration: 1)
        let index = directory.appendingPathComponent("recordings.json")
        try JSONEncoder().encode([entry]).write(to: index)
        let file = directory.appendingPathComponent(entry.filename)
        try Data([1]).write(to: file)
        let offline = OfflineRecordings(root: root, trash: { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertThrowsError(try offline.remove(entry))
        XCTAssertEqual(offline.items, [entry])
        XCTAssertEqual(try JSONDecoder().decode([OfflineRecording].self, from: Data(contentsOf: index)), [entry])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(offline.availableIDs.contains(entry.id))
    }
    @MainActor func testAvailabilityTracksFilesAndSeparatesServers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Tunerfenster", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let first = try XCTUnwrap(SelectionStore.scope(for: Connection(address: "http://first.example:9981", username: "user", password: "")))
        let second = try XCTUnwrap(SelectionStore.scope(for: Connection(address: "http://second.example:9981", username: "user", password: "")))
        let recordingID = "same-recording-id"
        let entries = [
            OfflineRecording(id: first + "\n" + recordingID, title: "First", channel: nil, date: nil, filename: "first.ts", duration: 10),
            OfflineRecording(id: second + "\n" + recordingID, title: "Second", channel: nil, date: nil, filename: "second.ts", duration: 10)
        ]
        try JSONEncoder().encode(entries).write(to: directory.appendingPathComponent("recordings.json"))
        let firstFile = directory.appendingPathComponent("first.ts")
        try Data([1]).write(to: firstFile)
        let offline = OfflineRecordings(root: root)
        XCTAssertTrue(offline.isAvailable(recordingID: recordingID, scope: first))
        XCTAssertFalse(offline.isAvailable(recordingID: recordingID, scope: second))
        XCTAssertFalse(offline.isAvailable(recordingID: recordingID, scope: nil))
        let orphan = try XCTUnwrap(offline.unmatchedRecordings(knownScopes: [first]).first?.0)
        XCTAssertEqual(orphan.id, "local-only:second.ts")
        XCTAssertEqual(offline.item(recordingID: orphan.id, scope: nil)?.filename, "second.ts")
        XCTAssertFalse(offline.isAvailable(recordingID: orphan.id, scope: nil))
        try Data([1]).write(to: directory.appendingPathComponent("second.ts"))
        try FileManager.default.removeItem(at: firstFile)
        offline.refreshAvailability()
        XCTAssertFalse(offline.isAvailable(recordingID: recordingID, scope: first))
        XCTAssertTrue(offline.isAvailable(recordingID: recordingID, scope: second))
    }

    @MainActor func testOfflineFilenamesCannotEscapeTheirDirectory() {
        XCTAssertTrue(OfflineRecordings.validFilename("recording.ts"))
        XCTAssertFalse(OfflineRecordings.validFilename("../recording.ts"))
        XCTAssertFalse(OfflineRecordings.validFilename("/tmp/recording.ts"))
        XCTAssertFalse(OfflineRecordings.validFilename(".."))
        XCTAssertFalse(OfflineRecordings.validFilename(""))
    }
}
