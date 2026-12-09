import Combine
import XCTest
@testable import Tunerfenster

final class AppMenuStateTests: XCTestCase {
    @MainActor func testOnlyChangesToCommandsOnTheActiveServerUpdateTheMenu() async throws {
        let suite = "Tunerfenster.AppMenuStateTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Monitor(preferences: defaults)
        let second = Monitor(preferences: defaults)
        let nodes = [ServerFleet.Node(profile: .init(id: "a", connection: first.connection), monitor: first),
                     ServerFleet.Node(profile: .init(id: "b", connection: second.connection), monitor: second)]
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "a", persistSelection: { _ in })
        let updater = UpdateChecker(defaults: defaults, fetchLatest: { nil })
        let menu = AppMenuState(fleet: fleet, updater: updater)
        var changes = 0
        let subscription = menu.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        first.lastUpdate = Date()
        first.connected = true
        first.loading = false
        second.paused = true
        updater.automaticChecks = false
        await afterMainQueueUpdates()
        XCTAssertEqual(changes, 0)

        fleet.activate("b")
        await afterMainQueueUpdates()
        XCTAssertEqual(menu.playback.pauseTitle, "resume")
        XCTAssertEqual(changes, 1)

        first.paused = true
        second.lastUpdate = Date()
        second.paused = false
        second.paused = true
        await afterMainQueueUpdates()
        XCTAssertEqual(changes, 1)

        second.paused = false
        fleet.setMode(.tv)
        second.setTimeshiftMode(.off)
        await afterMainQueueUpdates()
        XCTAssertEqual(menu.playback.pauseTitle, "recordingTogglePause")
        XCTAssertFalse(menu.playback.canPause)
        XCTAssertEqual(changes, 2)

        second.setTimeshiftMode(.client)
        await afterMainQueueUpdates()
        XCTAssertTrue(menu.playback.canPause)
        XCTAssertEqual(changes, 3)

        await updater.check()
        XCTAssertFalse(menu.isChecking)
        XCTAssertEqual(changes, 5)
    }

    private func afterMainQueueUpdates() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
