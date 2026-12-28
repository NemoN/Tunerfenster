import AppKit
import XCTest
@testable import Tunerfenster

final class ChannelSwitchingTests: XCTestCase {
    private let suite = "Tunerfenster.Switching." + UUID().uuidString
    private let tracks = [
        PlaybackTrack(id: -1, name: "Disable"),
        PlaybackTrack(id: 1, name: "Audio description for the visually impaired - [German]"),
        PlaybackTrack(id: 2, name: "Track 2 - [English]", language: "ger"),
        PlaybackTrack(id: 3, name: "Track 3 - [English]"),
        PlaybackTrack(id: 4, name: "Original", language: "fre")
    ]

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testAudioPrefersMetadataThenLabelsAndRegularMix() {
        func pick(_ code: String) -> Int32? {
            AudioPreference.target(tracks: tracks, manual: nil, manualID: nil, language: code)
        }
        XCTAssertEqual(pick("de"), 2)
        XCTAssertEqual(pick("en"), 3)
        XCTAssertEqual(pick("fr"), 4)
        XCTAssertNil(pick(""))
        XCTAssertNil(pick("es"))
        XCTAssertNil(AudioPreference.target(tracks: [], manual: nil, manualID: nil, language: "en"))
    }

    func testManualAudioSelectionWinsAndMissingTrackCanAppearLater() {
        let options = tracks + [PlaybackTrack(id: 9, name: "Original", language: "eng")]
        func pick(_ name: String, _ id: Int32?, _ items: [PlaybackTrack]) -> Int32? {
            AudioPreference.target(tracks: items, manual: name, manualID: id, language: "de")
        }
        XCTAssertEqual(pick(SubtitlePreference.off, nil, options), -1)
        XCTAssertEqual(pick("Original", 9, options), 9)
        XCTAssertEqual(pick("Original", nil, tracks), 4)
        XCTAssertEqual(pick("Original", 4, Array(tracks.dropLast())), 2)
        XCTAssertEqual(pick("Original", 4, options), 4)
    }

    func testChannelKeysDefaultToListOrderAndCanBeReversed() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(ChannelKeys.direction(125, defaults: defaults), 1)
        XCTAssertEqual(ChannelKeys.direction(126, defaults: defaults), -1)
        defaults.set(true, forKey: ChannelKeys.reversedKey)
        XCTAssertEqual(ChannelKeys.direction(125, defaults: defaults), -1)
        XCTAssertEqual(ChannelKeys.direction(126, defaults: defaults), 1)
        XCTAssertNil(ChannelKeys.direction(123, defaults: defaults))
        XCTAssertNil(ChannelKeys.direction(124, defaults: defaults))
    }

    func testServerTuningFailuresUseSpecificCodesAndLeaveUnknownErrorsAlone() {
        XCTAssertEqual(TuningFailure(message: ["subscriptionError": .string("noFreeAdapter")]), .busy)
        XCTAssertEqual(TuningFailure(message: ["subscriptionError": .string("badSignal"), "status": .string("Tuning failed")]), .signal)
        XCTAssertEqual(TuningFailure(message: ["status": .string("No signal")]), .signal)
        XCTAssertEqual(TuningFailure(message: ["error": .string("Adapter in use by another subscription")]), .busy)
        XCTAssertEqual(TuningFailure("tuningFailed"), .tuning)
        XCTAssertEqual(TuningFailure("scrambled"), .scrambled)
        XCTAssertNil(TuningFailure("No service assigned to channel"))
        XCTAssertNil(TuningFailure(message: [:]))
    }

    func testSubscriptionErrorRequiresOneMatchingStreamFromThisApp() {
        let service = Service(uuid: "a", network: "DVB", multiplex: "123", svcname: "News")
        let missing = Subscription(id: 1, service: "SAT/1/DVB/123/News", client: "Tunerfenster/3", state: "No signal")
        let other = Subscription(id: 2, service: missing.service, client: "Kodi", state: "No free adapter")
        XCTAssertEqual(TuningFailure.reported(for: service, in: [missing, other]), .signal)
        XCTAssertNil(TuningFailure.reported(for: service, in: [other]))
        XCTAssertNil(TuningFailure.reported(for: service, in: [missing, missing]))
        XCTAssertNil(TuningFailure.reported(for: Service(uuid: "b", svcname: "Other"), in: [missing]))
    }

    @MainActor func testPreloadingIsOptInAndPersistsAcrossMonitors() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let monitor = Monitor(preferences: defaults)
        XCTAssertFalse(monitor.preloadNextChannel)
        monitor.setPreloadNextChannel(true)
        XCTAssertTrue(Monitor(preferences: defaults).preloadNextChannel)
        XCTAssertEqual(monitor.liveCount, 0)
        monitor.setPreloadNextChannel(false)
        XCTAssertFalse(Monitor(preferences: defaults).preloadNextChannel)
    }

    @MainActor func testOnlyLatestCandidateStartsAndWrongTargetCancelsIt() async throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let slot = ChannelPreloader()
        let first = ChannelPreloader.Key(tuner: "a", path: "one", mode: .off)
        let second = ChannelPreloader.Key(tuner: "a", path: "two", mode: .off)
        let started = expectation(description: "only second candidate starts")
        slot.prepare(first, preferences: defaults) { _ in XCTFail("Stale selection started") }
        slot.prepare(second, preferences: defaults, delay: .zero) { player in
            XCTAssertNil(player.beganWatching)
            started.fulfill()
        }
        slot.prepare(second, preferences: defaults, delay: .zero) { _ in XCTFail("Duplicate preparation") }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertNotNil(slot.player)
        XCTAssertNil(slot.take(.init(tuner: "a", path: "two", mode: .client)))
        XCTAssertNil(slot.player)
        XCTAssertNil(slot.key)
    }

    @MainActor func testFailedPreloadDoesNotRetryUntilTheSelectionChanges() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let slot = ChannelPreloader()
        let key = ChannelPreloader.Key(tuner: "a", path: "one", mode: .off)
        let attempted = expectation(description: "candidate fails")
        slot.prepare(key, preferences: defaults, delay: .zero) { _ in
            attempted.fulfill()
            throw URLError(.cannotConnectToHost)
        }
        await fulfillment(of: [attempted], timeout: 2)
        XCTAssertNil(slot.player)
        XCTAssertEqual(slot.key, key)
        slot.prepare(key, preferences: defaults, delay: .zero) { _ in XCTFail("Unexpected retry") }
        await Task.yield()
        slot.cancel()
        XCTAssertNil(slot.key)
    }
}
