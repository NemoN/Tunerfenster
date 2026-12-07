import Foundation
import XCTest
@testable import Tunerfenster

final class ServerAddressTests: XCTestCase {
    private let internalAddress = Connection(address: "http://internal.test:9981", username: "internal", password: "local-password")
    private let externalAddress = Connection(address: "https://external.test:8443", username: "external",
                                             password: "remote-password", remoteAccess: true)

    @MainActor func testInternalFirstThenFailoverAndReturnToInternal() async throws {
        let monitor = try makeMonitor()
        defer { monitor.shutdown() }
        monitor.start(initialConnection: internalAddress, externalConnection: externalAddress)
        try await waitFor { monitor.connected }
        XCTAssertEqual(monitor.connection, internalAddress)
        XCTAssertFalse(AddressURLProtocol.respondedToExternal())

        AddressURLProtocol.setInternalResponse(.unreachable)
        await monitor.refresh(reloadCatalog: true)
        XCTAssertTrue(monitor.connected)
        XCTAssertEqual(monitor.connection, externalAddress)
        XCTAssertEqual(monitor.configuredConnection, internalAddress)
        XCTAssertEqual(monitor.supportedViewingModes, [.tv, .epg])

        AddressURLProtocol.setInternalResponse(.available)
        await monitor.refresh(reloadCatalog: true)
        XCTAssertTrue(monitor.connected)
        XCTAssertEqual(monitor.connection, internalAddress)
        XCTAssertEqual(monitor.supportedViewingModes, ViewingMode.allCases)
    }

    @MainActor func testCanStartOutsideButDoesNotFailOverWhenInternalRejectsLogin() async throws {
        let monitor = try makeMonitor()
        defer { monitor.shutdown() }
        AddressURLProtocol.setInternalResponse(.unreachable)
        monitor.start(initialConnection: internalAddress, externalConnection: externalAddress)
        try await waitFor { monitor.connected }
        XCTAssertEqual(monitor.connection, externalAddress)

        AddressURLProtocol.setInternalResponse(.unauthorized)
        await monitor.refresh(reloadCatalog: true)
        XCTAssertEqual(monitor.connection, internalAddress)
        XCTAssertFalse(monitor.connected)
        XCTAssertNotNil(monitor.error)
        XCTAssertFalse(AddressURLProtocol.respondedToExternal())
    }

    @MainActor func testReturnsToInternalWithoutWaitingForTheRegularStatusInterval() async throws {
        let monitor = try makeMonitor()
        defer { monitor.shutdown() }
        monitor.start(initialConnection: internalAddress, externalConnection: externalAddress)
        try await waitFor { monitor.connected }

        AddressURLProtocol.setInternalResponse(.unreachable)
        await monitor.refresh()
        XCTAssertEqual(monitor.connection, externalAddress)

        AddressURLProtocol.setInternalResponse(.available)
        try await waitFor { monitor.connected && monitor.connection == self.internalAddress }
        XCTAssertEqual(monitor.pollingSeconds, 60)
        XCTAssertEqual(AddressURLProtocol.readInternalCatalog(), false)
    }

    func testAccessModeKeepsCredentialsAndProfilesWithTheirAddress() {
        var local = internalAddress
        local.streamingProfile = "local-profile"
        var remote = externalAddress
        remote.streamingProfile = "remote-profile"
        var draft = ServerConnectionDraft(primary: local, external: remote)
        XCTAssertEqual(draft.mode, .automatic)
        draft.mode = .externalOnly
        XCTAssertEqual(draft.primary, remote)
        XCTAssertNil(draft.fallback)
        draft.mode = .internalOnly
        XCTAssertEqual(draft.primary, local)
        XCTAssertNil(draft.fallback)
        draft.mode = .automatic
        XCTAssertEqual(draft.primary, local)
        XCTAssertEqual(draft.fallback, remote)

        let externalOnly = ServerConnectionDraft(primary: remote)
        XCTAssertEqual(externalOnly.mode, .externalOnly)
        XCTAssertEqual(externalOnly.primary, remote)
        XCTAssertTrue(externalOnly.local.password.isEmpty)
        let internalOnly = ServerConnectionDraft(primary: local)
        XCTAssertEqual(internalOnly.mode, .internalOnly)
        XCTAssertTrue(internalOnly.remote.password.isEmpty)
        XCTAssertTrue(internalOnly.remote.isRemote)
    }

    func testStoredAccessModeRetainsBothAccountsWhenReopened() throws {
        let suite = "Tunerfenster.AccessMode.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ServerProfileStore(defaults: defaults)
        var local = internalAddress
        local.streamingProfile = "pass"
        var remote = externalAddress
        remote.auth = "basic"
        remote.hlsQuality = .source
        let passwords = [local.keychainAccount: local.password, remote.keychainAccount: remote.password]
        var draft = ServerConnectionDraft(primary: local, external: remote)
        for mode in [ServerConnectionDraft.Mode.externalOnly, .automatic, .internalOnly, .externalOnly, .automatic] {
            draft.mode = mode
            store.save([ServerProfile(id: "server", name: "TV", addresses: draft, timeZoneID: nil)])
            let saved = try XCTUnwrap(store.load().first)
            let data = try XCTUnwrap(defaults.data(forKey: ServerProfileStore.key))
            for password in passwords.values {
                XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(password))
            }
            draft = saved.settingsDraft { passwords[$0] ?? "" }
            XCTAssertEqual(draft.mode, mode)
            XCTAssertEqual(draft.local, local)
            XCTAssertEqual(draft.remote, remote)
            XCTAssertEqual(draft.primary, mode == .externalOnly ? remote : local)
            XCTAssertEqual(draft.fallback, mode == .automatic ? remote : nil)
            XCTAssertEqual(saved.externalAddress != nil, mode == .automatic)
        }
    }

    func testHLSQualityPersistsForEitherRemoteAccessMode() throws {
        var remote = externalAddress
        remote.hlsQuality = .source
        for profile in [ServerProfile(connection: remote),
                        ServerProfile(connection: internalAddress, externalConnection: remote)] {
            let data = try JSONEncoder().encode(profile)
            let saved = try JSONDecoder().decode(ServerProfile.self, from: data)
            XCTAssertEqual(saved.externalAddress?.hlsQuality ?? saved.hlsQuality, .source)
        }
    }

    func testExternalAddressRequiresHTTPSCredentialsAndAnotherAddress() {
        XCTAssertTrue(internalAddress.acceptsExternal(externalAddress))
        var invalid = externalAddress
        invalid.address = "http://external.test:8443"
        XCTAssertFalse(internalAddress.acceptsExternal(invalid))
        invalid = externalAddress
        invalid.password = ""
        XCTAssertFalse(internalAddress.acceptsExternal(invalid))
        let sameHost = Connection(address: "https://EXTERNAL.test:8443/", username: "another", password: "")
        XCTAssertFalse(sameHost.acceptsExternal(externalAddress))
    }

    @MainActor private func makeMonitor() throws -> Monitor {
        let key = "Tunerfenster.ServerAddressTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defaults.set(60, forKey: PollingInterval.key)
        addTeardownBlock { defaults.removePersistentDomain(forName: key) }
        AddressURLProtocol.setInternalResponse(.available)
        return Monitor(selectionStore: SelectionStore(defaults: defaults), preferences: defaults) { connection in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [AddressURLProtocol.self]
            return API(connection: connection, configuration: configuration)
        }
    }

    @MainActor private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<225 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Monitor did not finish connecting")
    }
}

private final class AddressURLProtocol: URLProtocol {
    enum InternalResponse { case available, unreachable, unauthorized }
    private static let lock = NSLock()
    private static var internalResponse = InternalResponse.available
    private static var sawExternal = false
    private static var sawInternalCatalog = false

    static func setInternalResponse(_ value: InternalResponse) {
        lock.withLock {
            internalResponse = value
            sawExternal = false
            sawInternalCatalog = false
        }
    }

    static func respondedToExternal() -> Bool { lock.withLock { sawExternal } }
    static func readInternalCatalog() -> Bool { lock.withLock { sawInternalCatalog } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let mode = Self.lock.withLock {
            if url.host == "external.test" {
                Self.sawExternal = true
                return InternalResponse.available
            }
            if url.path == "/api/mpegts/service/grid" { Self.sawInternalCatalog = true }
            return Self.internalResponse
        }
        if mode == .unreachable {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let code = mode == .unauthorized ? 403 : 200
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"entries":[],"total":0}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
