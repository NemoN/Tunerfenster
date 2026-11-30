import XCTest
@testable import Tunerfenster

final class ServerFleetTests: XCTestCase {
    @MainActor func testStoppingGuideStreamAlsoMutesRemoteServerWithoutChangingSelections() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Monitor(), second = Monitor()
        let tuner = Tuner(input: Input(uuid: "one", input: "DVB-S2 #1"),
                          previews: [Preview(id: 1, title: "Test", path: "stream/test", sourceState: "Running")],
                          hasEPG: false, unresolvedTV: false)
        first.connected = true; second.connected = true
        first.tuners = [tuner]; second.tuners = [tuner]
        let nodes = [ServerFleet.Node(profile: .init(id: "a", connection: first.connection), monitor: first),
                     ServerFleet.Node(profile: .init(id: "b", connection: second.connection), monitor: second)]
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "a", persistSelection: { _ in })
        second.toggleAudio(tuner.id)
        fleet.setMode(.epg)
        XCTAssertEqual(fleet.guideTile?.server.id, "b")
        fleet.stopGuideStream()
        XCTAssertNil(fleet.guideTile)
        XCTAssertNil(second.audioID)
        XCTAssertTrue(second.playbackTuners.isEmpty)
        XCTAssertNotNil(second.preview(for: tuner))
        XCTAssertEqual(fleet.active.viewingMode, .epg)
        fleet.shutdown()
    }

    @MainActor func testEPGKeepsAudibleStreamFromAnotherServer() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Monitor(), second = Monitor()
        let tuner = Tuner(input: Input(uuid: "1", input: "Tuner #1"),
                          previews: [Preview(id: 1, title: "Test", path: "stream/test", sourceState: "Running")],
                          hasEPG: false, unresolvedTV: false)
        first.connected = true; second.connected = true
        first.tuners = [tuner]; second.tuners = [tuner]
        let nodes = [ServerFleet.Node(profile: .init(id: "a", connection: first.connection), monitor: first),
                     ServerFleet.Node(profile: .init(id: "b", connection: second.connection), monitor: second)]
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "a", persistSelection: { _ in })
        second.toggleAudio(tuner.id)
        fleet.setMode(.epg)
        XCTAssertEqual(fleet.guideTile?.server.id, "b")
        XCTAssertTrue(first.playbackTuners.isEmpty)
        XCTAssertEqual(second.playbackTuners.map(\.id), [tuner.id])
        XCTAssertEqual(second.audioID, tuner.id)
        fleet.toggleMute()
        XCTAssertNil(second.audioID)
        XCTAssertEqual(second.playbackTuners.map(\.id), [tuner.id])
        fleet.toggleMute()
        XCTAssertEqual(second.audioID, tuner.id)
        fleet.activate("b")
        XCTAssertEqual(fleet.guideTile?.server.id, "b")
        XCTAssertEqual(second.playbackTuners.map(\.id), [tuner.id])
        XCTAssertEqual(second.audioID, tuner.id)
        fleet.activate("a")
        XCTAssertEqual(fleet.guideTile?.server.id, "b")
        XCTAssertEqual(second.playbackTuners.map(\.id), [tuner.id])
        XCTAssertEqual(second.audioID, tuner.id)
        fleet.setMode(.recordings)
        XCTAssertNil(fleet.guideTile)
        XCTAssertTrue(second.playbackTuners.isEmpty)
        fleet.shutdown()
    }

    @MainActor func testGuideTVRoundTripKeepsTheStreamAndOriginalGuideServer() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let other = Tuner(input: Input(uuid: "other", input: "DVB-C #1"), previews: [],
                          hasEPG: false, unresolvedTV: false)
        let guide = Tuner(input: Input(uuid: "guide", input: "DVB-S2 #1"), previews: [],
                          hasEPG: false, unresolvedTV: false)
        let choice = StreamChoice(service: Service(uuid: "guide-service"), name: "Guide TV", mapped: true, multiplex: nil)

        for remote in [false, true] {
            let first = Monitor(), second = Monitor()
            first.tuners = [other, guide]; second.tuners = [other, guide]
            first.connected = true; second.connected = true
            let nodes = [ServerFleet.Node(profile: .init(id: "a", connection: first.connection), monitor: first),
                         ServerFleet.Node(profile: .init(id: "b", connection: second.connection), monitor: second)]
            let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "a", persistSelection: { _ in })
            let source = remote ? second : first
            source.focus(other.id)
            source.choose(choice, for: guide)
            source.toggleAudio(guide.id)
            fleet.setMode(.epg)
            XCTAssertEqual(fleet.guideTile?.tuner.id, guide.id)
            if !remote { source.toggleAudio(guide.id) }

            fleet.openGuideStreamInTV()

            XCTAssertTrue(fleet.active === source)
            XCTAssertEqual(source.viewingMode, .tv)
            XCTAssertEqual(source.focusedID, guide.id)
            XCTAssertEqual(source.preview(for: guide), choice.preview)
            XCTAssertEqual(source.audioID, remote ? guide.id : nil)
            XCTAssertEqual(fleet.nodes.flatMap { $0.monitor.playbackTuners.map(\.id) }, [guide.id])
            XCTAssertNil(fleet.guideTile)

            fleet.leaveZoom()

            XCTAssertEqual(fleet.activeID, "a")
            XCTAssertEqual(fleet.active.viewingMode, .epg)
            XCTAssertEqual(fleet.guideTile?.server.id, remote ? "b" : "a")
            XCTAssertEqual(fleet.guideTile?.tuner.id, guide.id)
            XCTAssertEqual(source.preview(for: guide), choice.preview)
            XCTAssertEqual(source.audioID, remote ? guide.id : nil)
            XCTAssertEqual(fleet.nodes.flatMap { $0.monitor.playbackTuners.map(\.id) }, [guide.id])

            fleet.setMode(.tv)
            fleet.leaveZoom()
            XCTAssertEqual(fleet.active.viewingMode, .mosaic)
            fleet.shutdown()
        }
    }

    func testServerProfilesNeverPersistPasswords() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ServerProfileStore(defaults: defaults)
        let connection = Connection(address: "http://tv.example:9981", username: "alice", password: "private-password", auth: "basic")
        let profile = ServerProfile(id: "a", name: "Wohnzimmer", connection: connection, timeZoneID: "America/Toronto")
        store.save([profile])
        XCTAssertEqual(store.load(), [profile])
        let data = try XCTUnwrap(defaults.data(forKey: ServerProfileStore.key))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(connection.password))
    }

    func testOlderServerProfilesUseTheMacTimeZoneByDefault() throws {
        let data = Data(#"{"id":"a","name":"","address":"http://tv.example","username":"","auth":"digest"}"#.utf8)
        let profile = try JSONDecoder().decode(ServerProfile.self, from: data)
        XCTAssertNil(profile.timeZoneID)
        XCTAssertEqual(profile.timerTimeZone.identifier, TimeZone.autoupdatingCurrent.identifier)
    }

    @MainActor func testServersKeepDuplicateTunerNamesSeparateAndSwitchModesTogether() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = Connection(address: "http://server-a:9981", username: "a", password: "")
        let b = Connection(address: "http://server-b:9981", username: "b", password: "")
        let first = Monitor(), second = Monitor()
        first.connection = a; second.connection = b
        let tuner = Tuner(input: Input(uuid: "one", input: "DVB-S2 #1"), previews: [], hasEPG: false, unresolvedTV: false)
        first.tuners = [tuner]; second.tuners = [tuner]
        let nodes = [ServerFleet.Node(profile: .init(id: "a", connection: a), monitor: first),
                     ServerFleet.Node(profile: .init(id: "b", connection: b), monitor: second)]
        var selected: Connection?
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "a", persistSelection: { selected = $0 })
        XCTAssertEqual(fleet.tiles.count, 2)
        XCTAssertEqual(Set(fleet.tiles.map(\.id)).count, 2)
        fleet.setMode(.tv)
        XCTAssertTrue(second.playbackTuners.isEmpty)
        fleet.setMode(.mosaic)
        XCTAssertEqual(second.playbackTuners.count, 1)
        fleet.focus(fleet.tiles[1])
        XCTAssertTrue(fleet.active === second)
        XCTAssertEqual(fleet.active.focusedID, tuner.id)
        XCTAssertEqual(selected, b)
        fleet.setMode(.recordings)
        XCTAssertTrue(first.playbackTuners.isEmpty)
        fleet.activate("a")
        XCTAssertEqual(fleet.active.viewingMode, .recordings)
        XCTAssertTrue(fleet.active === first)
        XCTAssertTrue(second.playbackTuners.isEmpty)
    }

    @MainActor func testCanonicalDuplicateIsRejectedBeforeSavingCredentials() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let connection = Connection(address: "http://TV.example:9981/", username: "alice", password: "")
        let monitor = Monitor(); monitor.connection = connection
        let node = ServerFleet.Node(profile: .init(id: "a", connection: connection), monitor: monitor)
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: [node], activeID: "a", persistSelection: { _ in })
        let duplicate = Connection(address: "http://tv.example:9981", username: "alice", password: "different")
        XCTAssertThrowsError(try fleet.save(id: nil, name: "", connection: duplicate, timeZoneID: nil))
        XCTAssertEqual(fleet.nodes.count, 1)
    }

    @MainActor func testMuteShortcutTargetsTheAudibleServer() throws {
        let suite = "Tunerfenster.ServerFleetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = Connection(address: "http://server-a:9981", username: "", password: "")
        let b = Connection(address: "http://server-b:9981", username: "", password: "")
        let first = Monitor(), second = Monitor()
        first.connection = a; second.connection = b
        let preview = Preview(id: 1, title: "Test", path: "stream/test", sourceState: "Running")
        let tuner = Tuner(input: Input(uuid: "1", input: "Tuner #1"), previews: [preview], hasEPG: false, unresolvedTV: false)
        first.connected = true; second.connected = true
        first.tuners = [tuner]; second.tuners = [tuner]
        let nodes = [ServerFleet.Node(profile: .init(id: "a", connection: a), monitor: first),
                     ServerFleet.Node(profile: .init(id: "b", connection: b), monitor: second)]
        let fleet = ServerFleet(store: .init(defaults: defaults), nodes: nodes, activeID: "a", persistSelection: { _ in })
        second.toggleAudio(tuner.id)
        XCTAssertEqual(second.audioID, tuner.id)
        fleet.toggleMute()
        XCTAssertNil(second.audioID)
        XCTAssertNil(first.audioID)
        fleet.toggleMute()
        XCTAssertEqual(second.audioID, tuner.id)
        XCTAssertNil(first.audioID)
    }
}
