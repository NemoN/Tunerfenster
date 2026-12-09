import Foundation
import Combine

/// TVHeadend publishes HTTP and HTSP under the same Bonjour instance name.
@MainActor
final class ServerDiscovery: NSObject, ObservableObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    struct Result: Identifiable {
        let name: String
        let address: String
        let assumedPort: Bool
        var id: String { address }
    }

    private struct Key: Hashable {
        let name: String
        let type: String
        let domain: String
        init(_ service: NetService) {
            name = service.name; type = service.type; domain = service.domain
        }
    }

    @Published private(set) var results = [Result]()
    @Published private(set) var error: AppError?
    private var browsers = [NetServiceBrowser]()
    private var services = [Key: NetService]()
    private var resolving = Set<Key>()
    private var resolved = Set<Key>()
    private static let http = "_http._tcp."
    private static let htsp = "_htsp._tcp."

    func start() {
        stop()
        error = nil
        results = []
        for type in [Self.http, Self.htsp] {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browsers.append(browser)
            browser.searchForServices(ofType: type, inDomain: "local.")
        }
    }

    func stop() {
        for browser in browsers { browser.delegate = nil; browser.stop() }
        for service in services.values { service.delegate = nil; service.stop() }
        browsers.removeAll(); services.removeAll(); resolving.removeAll(); resolved.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        let key = Key(service)
        guard services[key] == nil else { return }
        services[key] = service
        for (candidate, item) in services where candidate.name == key.name && candidate.domain == key.domain {
            guard candidate.type == Self.htsp || candidate.name.localizedCaseInsensitiveContains("tvheadend") ||
                    services.values.contains(where: { $0.name == candidate.name && $0.domain == candidate.domain && $0.type == Self.htsp }) else { continue }
            if resolving.insert(candidate).inserted {
                item.delegate = self
                item.resolve(withTimeout: 5)
            }
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let key = Key(service)
        if let old = services.removeValue(forKey: key) { old.delegate = nil; old.stop() }
        resolving.remove(key); resolved.remove(key)
        update()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        error = .message("bonjourSearchFailed")
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let key = Key(sender)
        guard services[key] === sender else { return }
        resolved.insert(key)
        update()
    }

    private func update() {
        var found = [String: Result]()
        let entries = resolved.compactMap { services[$0] }
        for service in entries {
            guard let host = service.hostName else { continue }
            let pair = entries.first { $0.type != service.type && $0.name == service.name &&
                $0.domain == service.domain && $0.hostName == host }
            let htspOnly = service.type == Self.htsp
            if htspOnly && pair != nil { continue }
            if !htspOnly && pair == nil && !service.name.localizedCaseInsensitiveContains("tvheadend") { continue }
            let txt = service.txtRecordData().map(NetService.dictionary(fromTXTRecord:))
            let path = txt?["path"].flatMap { String(data: $0, encoding: .utf8) }
            guard let address = Self.address(host: host, port: htspOnly ? 9981 : service.port,
                                             path: htspOnly ? nil : path) else { continue }
            found[address] = Result(name: service.name, address: address, assumedPort: htspOnly)
        }
        results = found.values.sorted { ($0.name, $0.address) < ($1.name, $1.address) }
    }

    static func address(host: String, port: Int, path: String?) -> String? {
        guard (1...65535).contains(port), !host.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = "http"
        parts.host = host.hasSuffix(".") ? String(host.dropLast()) : host
        parts.port = port
        if let path, path != "/", path.hasPrefix("/") { parts.path = path }
        return parts.url?.absoluteString
    }
}
