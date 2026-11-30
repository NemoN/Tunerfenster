import XCTest
@testable import Tunerfenster

final class TunerUsageTests: XCTestCase {
    func tuner(_ name: String, subscribers: Int) -> Tuner {
        Tuner(input: Input(uuid: name, input: name, stream: "Mux in Sat", subs: subscribers),
              previews: [], hasEPG: false, unresolvedTV: false)
    }

    private func usageRows(bps: Double?, cc: Int?, subscriptions: Int = 1) -> [TunerUsage] {
        let input = Input(uuid: "frontend", input: "Tuner #1", subs: subscriptions, bps: bps, cc: cc)
        let tuner = Tuner(input: input, previews: [], hasEPG: false, unresolvedTV: false)
        return TunerUsage.overview(tuners: [tuner], subscriptions: [])
    }

    func testTotalsCountEachOccupiedInputOnceAndKeepIdenticalNamesOnSeparateServers() {
        let first = usageRows(bps: 1_040_000, cc: 3, subscriptions: 4)
        let second = usageRows(bps: 1_040_000, cc: 5)
        let idle = usageRows(bps: 8_000_000, cc: 90, subscriptions: 0)
        let totals = TunerUsageTotals(rows: first + second + idle)
        XCTAssertEqual(totals.bitsPerSecond, 2_080_000)
        XCTAssertEqual(totals.continuityErrors, 8)
        XCTAssertFalse(totals.partialRate)
        XCTAssertFalse(totals.partialErrors)
        XCTAssertEqual(TunerUsageTotals(rows: second).continuityErrors, 5)
    }

    func testTotalsDistinguishZeroFromMissingAndMarkEachPartialColumn() {
        let empty = TunerUsageTotals(rows: [])
        XCTAssertEqual(empty.bitsPerSecond, 0)
        XCTAssertEqual(empty.continuityErrors, 0)
        let unknown = TunerUsageTotals(rows: usageRows(bps: .nan, cc: -1))
        XCTAssertNil(unknown.bitsPerSecond)
        XCTAssertNil(unknown.continuityErrors)
        let measuredZero = usageRows(bps: 0, cc: 0)
        let missingRate = TunerUsageTotals(rows: measuredZero + usageRows(bps: nil, cc: 4))
        XCTAssertEqual(missingRate.bitsPerSecond, 0)
        XCTAssertEqual(missingRate.continuityErrors, 4)
        XCTAssertTrue(missingRate.partialRate)
        XCTAssertFalse(missingRate.partialErrors)
        let missingErrors = TunerUsageTotals(rows: measuredZero + usageRows(bps: 12, cc: nil))
        XCTAssertEqual(missingErrors.bitsPerSecond, 12)
        XCTAssertEqual(missingErrors.continuityErrors, 0)
        XCTAssertFalse(missingErrors.partialRate)
        XCTAssertTrue(missingErrors.partialErrors)
    }

    func testUsageKindsUseServerMarkersAndKeepUnrecognisedUsesSeparate() {
        XCTAssertEqual(Subscription(id: 1, channel: "News", title: "HTTP").usageKind, .tv)
        XCTAssertEqual(Subscription(id: 2, channel: "News", title: "DVR: Evening news").usageKind, .recording)
        XCTAssertEqual(Subscription(id: 3, service: "Tuner/Sat/Mux/Raw PID Subscription", title: "epggrab").usageKind, .epg)
        XCTAssertEqual(Subscription(id: 4, title: "HTTP", client: "Tunerfenster/1.0").usageKind, .preview)
        XCTAssertEqual(Subscription(id: 5, title: "DVR: epggrab documentary").usageKind, .recording)
        XCTAssertEqual(Subscription(id: 6, service: "Tuner/Sat/Mux/Raw PID Subscription", title: "scan").usageKind, .other)
        XCTAssertEqual(Subscription(id: 7, title: "Unknown internal task").usageKind, .other)
        XCTAssertEqual(Subscription(id: 8).usageKind, .other)
    }

    func testOverviewGroupsConcurrentUsesByFullInputNameWithoutPrefixCollisions() {
        let a = tuner("Adapter DVB-S/S2 #1", subscribers: 4)
        let b = tuner("Adapter DVB-S/S2 #10", subscribers: 1)
        let longer = tuner(a.id + "/extra", subscribers: 1)
        let subscriptions = [
            Subscription(id: 4, channel: "News", service: a.id + "/Sat/Mux/News", title: "HTTP", client: AppInfo.userAgent),
            Subscription(id: 2, channel: "News", service: a.id + "/Sat/Mux/News", title: "DVR: Evening news"),
            Subscription(id: 1, channel: "News", service: a.id + "/Sat/Mux/News", title: "HTSP", client: "Kodi"),
            Subscription(id: 3, service: a.id + "/Sat/Mux/Raw PID Subscription", title: "epggrab"),
            Subscription(id: 5, channel: "Sport", service: b.id + "/Sat/Mux/Sport", title: "HTTP"),
            Subscription(id: 6, channel: "Film", service: longer.id + "/Sat/Mux/Film", title: "HTTP")
        ]
        let result = TunerUsage.overview(tuners: [a, b, longer], subscriptions: subscriptions)
        XCTAssertEqual(result.map(\.id), [a.id, b.id, longer.id])
        XCTAssertEqual(result[0].subscriptions.map(\.id), [1, 2, 3, 4])
        XCTAssertEqual(result[0].subscriptions.map(\.usageKind), [.tv, .recording, .epg, .preview])
        XCTAssertEqual(result[1].subscriptions.map(\.id), [5])
        XCTAssertEqual(result[2].subscriptions.map(\.id), [6])
        XCTAssertTrue(result.allSatisfy { $0.unassignedCount == 0 })
    }

    func testMissingSubscriptionDetailsDoNotHideAnOccupiedTunerOrInventAnAssignment() {
        let occupied = tuner("Busy", subscribers: 3)
        let idle = tuner("Idle", subscribers: 0)
        let subscriptions = [
            Subscription(id: 1, channel: "News", service: "Busy/Sat/Mux/News", title: "HTTP"),
            Subscription(id: 2, title: "DVR: Not assigned yet"),
            Subscription(id: 3, service: "Other tuner/Sat/Mux/News", title: "HTTP"),
            Subscription(id: 4, service: "Idle/Sat/Mux/News", title: "HTTP")
        ]
        let result = TunerUsage.overview(tuners: [occupied, idle], subscriptions: subscriptions)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, occupied.id)
        XCTAssertEqual(result[0].subscriptions.map(\.id), [1])
        XCTAssertEqual(result[0].unassignedCount, 2)
        XCTAssertTrue(TunerUsage.overview(tuners: [], subscriptions: subscriptions).isEmpty)
    }

    func testLogoUsesSubscriptionServiceEvenWithDuplicateNamesAndSlashesInTheInputName() {
        let input = tuner("Adapter DVB-S/S2 #1", subscribers: 1).input
        let service = Service(uuid: "sat", network: "Sat", multiplex: "Mux", svcname: "Service A")
        let channels = [Channel(uuid: "cable", name: "News", services: ["cable"]),
                        Channel(uuid: "sat", name: "News", services: ["sat"])]
        var subscription = Subscription(id: 1, service: input.input + "/" + service.path, client: AppInfo.userAgent)
        XCTAssertEqual(subscription.usageChannel(on: input, services: [service], channels: channels)?.uuid, "sat")
        let aliases = channels + [Channel(uuid: "other", name: "Regional", services: ["sat"])]
        XCTAssertNil(subscription.usageChannel(on: input, services: [service], channels: aliases))
        subscription.channel = "Regional"
        XCTAssertEqual(subscription.usageChannel(on: input, services: [service], channels: aliases)?.uuid, "other")
        subscription.channel = "Unrelated"
        XCTAssertNil(subscription.usageChannel(on: input, services: [service], channels: aliases))
    }

    func testLogoNameFallbackRequiresAnUnambiguousChannelAndSkipsRawSubscriptions() {
        let input = tuner("Tuner", subscribers: 1).input
        let news = Channel(uuid: "news", name: "News")
        var subscription = Subscription(id: 1, channel: "News", service: "Tuner/Sat/Mux/News")
        XCTAssertEqual(subscription.usageChannel(on: input, services: [], channels: [news]), news)
        XCTAssertNil(subscription.usageChannel(on: input, services: [], channels: [news, Channel(uuid: "b", name: "News")]))
        subscription.service = "Tuner/Sat/Mux/Raw PID Subscription"
        XCTAssertNil(subscription.usageChannel(on: input, services: [], channels: [news]))
    }

    func testRecordingMarkersUseActiveDVRSubscriptionsOnTheCorrectInput() {
        let a = tuner("Adapter DVB-S/S2 #1", subscribers: 2)
        let b = tuner("Adapter DVB-S/S2 #10", subscribers: 2)
        let idle = tuner("Idle", subscribers: 0)
        let subscriptions = [
            Subscription(id: 1, channel: "News", service: a.id + "/Sat/Mux/News", title: "HTTP"),
            Subscription(id: 2, service: a.id + "/Sat/Mux/Raw PID Subscription", title: "epggrab"),
            Subscription(id: 3, channel: "Film", service: b.id + "/Sat/Mux/Film", title: "DVR: Film"),
            Subscription(id: 4, channel: "News", service: b.id + "/Sat/Mux/News", title: "DVR: News"),
            Subscription(id: 5, title: "DVR: Not assigned yet"),
            Subscription(id: 6, service: idle.id + "/Sat/Mux/Film", title: "DVR: Stale status"),
            Subscription(id: 7, service: a.id + "/Sat/Mux/News", title: "HTTP", client: AppInfo.userAgent)
        ]
        XCTAssertEqual(TunerUsage.recordingInputIDs(tuners: [a, b, idle], subscriptions: subscriptions), [b.id])
        XCTAssertTrue(TunerUsage.recordingInputIDs(tuners: [a, b, idle], subscriptions: []).isEmpty,
                      "The indicator must disappear after the recorder subscription ends")
    }

    func testRecordingMarkerFollowsSwappedHeaderRatherThanOriginalTile() {
        let six = tuner("6", subscribers: 0)
        let eight = tuner("8", subscribers: 2)
        let subscriptions = [Subscription(id: 1, channel: "RTL", service: "8/Sat/Mux/RTL", title: "DVR: Programme")]
        let recordingInputs = TunerUsage.recordingInputIDs(tuners: [six, eight], subscriptions: subscriptions)
        let presentation = TunerHeaders.presentation(tuners: [six, eight], manualSources: [six.id: [eight.id]],
                                                       manualPaths: [six.id: "RTL"], activeIDs: [six.id, eight.id])
        XCTAssertTrue(recordingInputs.contains(presentation.headers[six.id]!))
        XCTAssertFalse(recordingInputs.contains(presentation.headers[eight.id]!))
    }

    func testUsageNamesAndDetailsPreferChannelAndRecorderProgrammeWithoutLeakingServicePaths() {
        let input = tuner("Adapter DVB-S/S2 #1", subscribers: 1).input
        let recording = Subscription(id: 1, channel: "News", service: input.id + "/Sat/Mux/Raw", title: "DVR: Evening news")
        XCTAssertEqual(recording.usageName(for: input), "News")
        XCTAssertEqual(recording.usageDetail, "Evening news")
        let epg = Subscription(id: 2, service: input.id + "/Sat/Mux/Raw PID Subscription", title: "epggrab")
        XCTAssertEqual(epg.usageName(for: input), "Mux in Sat")
        let tv = Subscription(id: 3, service: input.id + "/Sat/Mux/News", title: "HTTP", client: "Kodi")
        XCTAssertEqual(tv.usageName(for: input), "News")
        XCTAssertEqual(tv.usageDetail, "Kodi")
        XCTAssertNil(Subscription(id: 4, client: AppInfo.userAgent).usageDetail)
    }
}
