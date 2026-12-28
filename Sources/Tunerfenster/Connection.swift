import Foundation
import CoreGraphics
import Security

struct Connection: Codable, Equatable, Sendable {
    var address: String
    var username: String
    var password: String
    var auth: String = "digest"
    var streamingProfile: String?
    var remoteAccess: Bool?
    var hlsQuality: HLSQuality?

    var isRemote: Bool { remoteAccess == true }
    var isValid: Bool {
        guard let baseURL, ["digest", "basic", "none"].contains(auth) else { return false }
        return !isRemote || (baseURL.scheme?.lowercased() == "https" && auth != "none" && !username.isEmpty && !password.isEmpty)
    }

    func acceptsExternal(_ external: Connection?) -> Bool {
        guard let external else { return true }
        return !isRemote && external.isRemote && external.isValid &&
            SelectionStore.address(for: self) != SelectionStore.address(for: external)
    }

    var keychainAccount: String { address + "|" + username }

    func savePassword() throws {
        try Keychain.save(password: password, account: keychainAccount)
    }

    var baseURL: URL? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              !parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).hasSuffix("api") else { return nil }
        return parts.url
    }

    static func initial() -> Connection {
        let arguments = ProcessInfo.processInfo.arguments
        // Read the installer's authorised configuration from a pipe to keep
        // credentials out of argv and avoid another Documents read.
        if arguments.contains("--import-connection-stdin") {
            return (try? fromImportData(FileHandle.standardInput.readDataToEndOfFile())) ??
                Connection(address: "", username: "", password: "")
        }
        if let index = arguments.firstIndex(of: "--env-file"), arguments.indices.contains(index + 1),
           let text = try? String(contentsOfFile: arguments[index + 1], encoding: .utf8) {
            return fromEnvironment(text)
        }
        if let address = UserDefaults.standard.string(forKey: "serverAddress") {
            let user = UserDefaults.standard.string(forKey: "serverUser") ?? ""
            return Connection(address: address, username: user, password: Keychain.load(account: address + "|" + user),
                              auth: UserDefaults.standard.string(forKey: "serverAuth") ?? "digest",
                              remoteAccess: UserDefaults.standard.object(forKey: "serverRemoteAccess") as? Bool)
        }
        if let path = Bundle.main.url(forResource: "Bootstrap", withExtension: "plist"),
           let data = try? Data(contentsOf: path),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String],
           let envPath = dict["EnvironmentFile"], let env = try? String(contentsOfFile: envPath, encoding: .utf8) {
            return fromEnvironment(env)
        }
        return Connection(address: "http://tvheadend.local:9981", username: "", password: "")
    }

    static func fromImportData(_ data: Data) throws -> Connection {
        let connection = try JSONDecoder().decode(Connection.self, from: data)
        guard connection.isValid else {
            throw AppError.message("invalidAddressInput")
        }
        return connection
    }

    static func fromEnvironment(_ text: String) -> Connection {
        var values = [String: String]()
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#"), let separator = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<separator].replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
            var value = String(trimmed[trimmed.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, (value.first == "\"" && value.last == "\"" || value.first == "'" && value.last == "'") {
                value.removeFirst(); value.removeLast()
            } else if let comment = value.range(of: " #") {
                value = String(value[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            values[key] = value
        }
        return Connection(address: values["TVH_URL"] ?? "", username: values["TVH_USER"] ?? "", password: values["TVH_PASS"] ?? "", auth: values["TVH_AUTH"] ?? "digest")
    }

    func save() throws {
        guard isValid else { throw AppError.message(isRemote ? "remoteConnectionRequired" : "invalidAddressInput") }
        try savePassword()
        saveAsCurrent()
    }

    func saveAsCurrent() {
        UserDefaults.standard.set(address, forKey: "serverAddress")
        UserDefaults.standard.set(username, forKey: "serverUser")
        UserDefaults.standard.set(auth, forKey: "serverAuth")
        UserDefaults.standard.set(remoteAccess, forKey: "serverRemoteAccess")
    }
}

enum Keychain {
    static func query(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.local.Tunerfenster", kSecAttrAccount as String: account]
    }
    static func load(account: String) -> String {
        var query = query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(password: String, account: String) throws {
        let query = query(account: account)
        let attributes = [kSecValueData as String: Data(password.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = Data(password.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw AppError.message("keychainSaveFailed") }
        } else if status != errSecSuccess {
            throw AppError.message("keychainUnavailable")
        }
    }
}

enum AppError: LocalizedError, Equatable {
    case message(String, [String] = [])
    indirect case context(String, AppError)
    var errorDescription: String? { description(language: L10n.language) }
    func description(language: AppLanguage) -> String {
        switch self {
        case .message(let key, let arguments): return L10n.text(key, arguments: arguments, language: language)
        case .context(let key, let error): return L10n.text(key, arguments: [error.description(language: language)], language: language)
        }
    }
    static func wrapping(_ error: Error, retrying: Bool = false) -> AppError {
        if let error = error as? AppError { return error }
        if let failure = error as? TuningFailure { return .message(failure.rawValue) }
        if error is URLError { return .message(retrying ? "networkUnavailable" : "serverUnreachable") }
        if let file = error as? CocoaError {
            switch file.code {
            case .fileReadNoPermission, .fileWriteNoPermission: return .message("fileNoAccess")
            case .fileWriteOutOfSpace: return .message("fileNoSpace")
            case .fileNoSuchFile, .fileReadNoSuchFile: return .message("fileMissing")
            default: break
            }
        }
        let error = error as NSError
        return .message("unexpectedError", [error.domain, String(error.code)])
    }
}

final class API: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let connection: Connection
    // Set by Monitor before publishing the client to other tasks.
    var serverID = ""
    private var session: URLSession!
    private let sessionLock = NSLock()
    private var closed = false
    private var requests = [UUID: @Sendable () -> Void]()
    private let programmeImages = ProgrammeImages()
    @MainActor var serviceQuality = [String: (expires: Date, task: Task<ChannelPictureQuality?, Never>)]()
    @MainActor var qualityAccessRetry = Date.distantPast
    @MainActor var extendingRecordings = Set<String>()
    @MainActor private var diskSpaceRequest: (date: Date, task: Task<Int64?, Never>)?

    init(connection: Connection, configuration: URLSessionConfiguration = .ephemeral) {
        self.connection = connection
        super.init()
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 12
        configuration.urlCredentialStorage = nil
        configuration.httpAdditionalHeaders = ["User-Agent": AppInfo.userAgent]
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func close() {
        let active = sessionLock.withLock { () -> [UUID: @Sendable () -> Void]? in
            guard !closed else { return nil }
            closed = true
            return requests
        }
        guard let active else { return }
        if active.isEmpty { session.invalidateAndCancel() }
        for cancel in active.values { cancel() }
    }

    private func withSession<T: Sendable>(_ operation: @escaping @Sendable (URLSession) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let id = UUID()
        let task = try sessionLock.withLock {
            guard !closed else { throw URLError(.cancelled) }
            let session: URLSession = self.session
            let task = Task {
                try Task.checkCancellation()
                return try await operation(session)
            }
            requests[id] = { task.cancel() }
            return task
        }
        defer {
            // A registered request may still be entering Foundation when close() cancels it.
            let shouldInvalidate = sessionLock.withLock {
                requests.removeValue(forKey: id)
                return closed && requests.isEmpty
            }
            if shouldInvalidate { session.invalidateAndCancel() }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await withSession { try await $0.data(for: request) }
    }

    static func endpointUnreachable(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost,
             .notConnectedToInternet, .timedOut, .dataNotAllowed, .resourceUnavailable:
            return true
        default:
            return false
        }
    }

    func url(path: String, query: [URLQueryItem] = []) throws -> URL {
        guard !connection.isRemote || connection.isValid else { throw AppError.message("remoteConnectionRequired") }
        guard let base = connection.baseURL,
              var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw AppError.message("invalidAddressSettings")
        }
        components.queryItems = query.isEmpty ? nil : query
        // TVHeadend decodes a bare plus as a space, including in programme titles and regexes.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw AppError.message("invalidAddress") }
        return url
    }

    func read<T: Decodable>(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval? = nil) async throws -> T {
        let target = try url(path: "api/" + path, query: query)
        return try await readJSON(path, at: target, timeout: timeout)
    }

    @MainActor func freeRecordingBytes() async -> Int64? {
        guard !connection.isRemote else { return nil }
        if let request = diskSpaceRequest, Date().timeIntervalSince(request.date) < 60 {
            return await request.task.value
        }
        // A fresh comet mailbox includes TVHeadend's storage snapshot. Share it across planning views.
        let task = Task<Int64?, Never> {
            let path = "comet/poll"
            guard let target = try? url(path: path, query: [.init(name: "immediate", value: "1")]),
                  let report: RecordingSpaceReport = try? await readJSON(path, at: target, timeout: 5) else { return nil }
            return report.freeBytes
        }
        diskSpaceRequest = (Date(), task)
        return await task.value
    }

    private func readJSON<T: Decodable>(_ path: String, at target: URL, timeout: TimeInterval?) async throws -> T {
        let request = timeout.map { URLRequest(url: target, timeoutInterval: $0) } ?? URLRequest(url: target)
        let (data, response) = try await data(for: request)
        guard let response = response as? HTTPURLResponse else { throw AppError.message("invalidResponse") }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: throw AppError.message("missingPermissions")
        default: throw AppError.message("httpError", [String(response.statusCode), path])
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            // Some EPG broadcasts contain malformed UTF-8 in programme text.
            // Keep the remaining events and replace invalid bytes in that text.
            if path.hasPrefix("epg/events/"), String(data: data, encoding: .utf8) == nil,
               let repaired = String(decoding: data, as: UTF8.self).data(using: .utf8),
               let result = try? JSONDecoder().decode(T.self, from: repaired) { return result }
            throw AppError.message("responseUnreadable", [path])
        }
    }

    func post<T: Decodable>(_ path: String, form: [URLQueryItem]) async throws -> T {
        var request = URLRequest(url: try url(path: "api/" + path))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = form
        // In a form body '+' means a space; URLComponents otherwise leaves it literal.
        request.httpBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await data(for: request)
        guard let response = response as? HTTPURLResponse else { throw AppError.message("invalidResponse") }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: throw AppError.message("missingPermissions")
        default: throw AppError.message("httpError", [String(response.statusCode), path])
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw AppError.message("responseUnreadable", [path]) }
    }

    func all<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> [T] {
        var items = [T]()
        while true {
            try Task.checkCancellation()
            let response: GridResponse<T> = try await read(path, query: query + [URLQueryItem(name: "start", value: String(items.count)), URLQueryItem(name: "limit", value: "1000")])
            items.append(contentsOf: response.entries)
            let total = response.total ?? response.totalCount
            if response.entries.isEmpty || total.map({ items.count >= $0 }) == true || (total == nil && response.entries.count < 1000) { return items }
            guard items.count < 100_000 else { throw AppError.message("catalogTooLarge") }
        }
    }

    func streamingProfiles() async throws -> [StreamingProfile] {
        if connection.isRemote {
            let http: GridResponse<StreamingProfile.Entry> = try await read("profile/list")
            return StreamingProfile.merge(http: http.entries, htsp: []).filter(\.availableForRemote)
        }
        async let http: GridResponse<StreamingProfile.Entry> = read("profile/list")
        async let htsp: GridResponse<StreamingProfile.Entry> = read("profile/list", query: [.init(name: "htsp", value: "1")])
        return try await StreamingProfile.merge(http: http.entries, htsp: htsp.entries)
    }

    private func profile(for preview: Preview, selected: String?) throws -> String {
        if connection.isRemote {
            guard preview.path.hasPrefix("stream/channel/"), let id = selected else {
                throw AppError.message("remoteProfileRequired")
            }
            return id
        }
        return preview.path.hasPrefix("stream/") ? connection.streamingProfile ?? "pass" : "pass"
    }

    func streamURL(for preview: Preview, selectedProfile: String? = nil) throws -> URL {
        try url(path: preview.path, query: [URLQueryItem(name: "profile", value: profile(for: preview, selected: selectedProfile)), URLQueryItem(name: "weight", value: "1")])
    }

    func channelIconURL(for channel: Channel) -> URL? {
        serverImageURL(for: channel.icon_public_url)
    }

    func serverImageURL(for value: String?) -> URL? {
        guard let base = connection.baseURL, let reference = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !reference.isEmpty else { return nil }
        // Relative image-cache links belong to the configured TVHeadend webroot.
        // Absolute links must have that same origin before using this session.
        let root = base.appendingPathComponent("")
        guard let candidate = URL(string: reference, relativeTo: root)?.absoluteURL,
              candidate.scheme == base.scheme, candidate.host == base.host, candidate.port == base.port,
              candidate.user == nil, candidate.password == nil, candidate.fragment == nil else { return nil }
        let prefix = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = candidate.path
        guard prefix.isEmpty || path.hasPrefix("/" + prefix + "/") else { return nil }
        return candidate
    }

    func programmeImage(for references: [String]) async -> CGImage? {
        await programmeImages.load(references, serverURL: serverImageURL(for:)) { url in
            try await withSession { try await $0.download(from: url) }
        }
    }

    func channelIconData(from url: URL) async throws -> Data? {
        let (data, response) = try await data(for: URLRequest(url: url))
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              !data.isEmpty, data.count <= 5_000_000 else { return nil }
        // TVHeadend imagecache can omit Content-Type even for a valid PNG.
        return data
    }

    func ticketURL(for preview: Preview, selectedProfile: String? = nil, preferAdaptive: Bool = false) async throws -> URL {
        let expected = try streamURL(for: preview, selectedProfile: selectedProfile)
        let profile = try profile(for: preview, selected: selectedProfile)
        let requestURL = try url(path: "play/ticket/" + preview.path, query: [URLQueryItem(name: "profile", value: profile)])
        let (data, response) = try await data(for: URLRequest(url: requestURL))
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let playlist = String(data: data, encoding: .utf8) else {
            throw AppError.message("streamNotAuthorized")
        }
        let stream = try Self.authorizedStreamURL(playlist: playlist, expected: expected)
        if preferAdaptive, connection.isRemote, connection.streamingProfile == nil,
           let quality = connection.hlsQuality,
           response.value(forHTTPHeaderField: "X-Tunerfenster-HLS-Quality") != "1" {
            throw AppError.message("hlsQualityUnavailable", [quality.title])
        }
        if preferAdaptive, connection.isRemote, connection.streamingProfile == nil,
           response.value(forHTTPHeaderField: "X-Tunerfenster-HLS") == "1",
           let master = Self.adaptiveMasterURL(stream: stream, expected: expected,
                                               quality: connection.hlsQuality,
                                               reportsQuality: response.value(forHTTPHeaderField: "X-Tunerfenster-HLS-Quality") == "1") {
            return master
        }
        return stream
    }

    static func adaptiveMasterURL(stream: URL, expected: URL, quality: HLSQuality? = nil, reportsQuality: Bool = false) -> URL? {
        let channel = expected.lastPathComponent
        guard channel.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil,
              stream.scheme == "https", stream.path == expected.path,
              expected.path.hasSuffix("/stream/channel/" + channel),
              var parts = URLComponents(url: expected, resolvingAgainstBaseURL: false),
              let query = URLComponents(url: stream, resolvingAgainstBaseURL: false)?.queryItems,
              let ticket = query.first(where: { $0.name == "ticket" })?.value,
              let profile = query.first(where: { $0.name == "profile" })?.value else { return nil }
        parts.path = String(parts.path.dropLast(("/stream/channel/" + channel).count)) + "/hls/" + channel + "/master.m3u8"
        parts.queryItems = [.init(name: "ticket", value: ticket), .init(name: "profile", value: profile)]
        if reportsQuality || quality != nil {
            parts.queryItems?.append(.init(name: "quality", value: quality?.rawValue ?? "auto"))
        }
        return parts.url
    }

    static func authorizedStreamURL(playlist: String, expected: URL) throws -> URL {
        let lines = playlist.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let line = lines.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
              let candidate = URL(string: line, relativeTo: expected)?.absoluteURL,
              candidate.scheme == expected.scheme, candidate.host == expected.host, candidate.port == expected.port,
              candidate.user == nil, candidate.password == nil,
              var parts = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
              parts.queryItems?.contains(where: { $0.name == "ticket" && !($0.value ?? "").isEmpty }) == true else {
            throw AppError.message("missingTicket")
        }
        var query = (parts.queryItems ?? []).filter { !["profile", "weight"].contains($0.name) }
        let profile = URLComponents(url: expected, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "profile" }?.value
        query.append(URLQueryItem(name: "profile", value: profile ?? "pass"))
        query.append(URLQueryItem(name: "weight", value: "1"))
        parts.queryItems = query
        guard let result = parts.url else { throw AppError.message("invalidTicket") }
        return result
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        let allowed = connection.auth == "basic" ? [NSURLAuthenticationMethodHTTPBasic] : [NSURLAuthenticationMethodHTTPDigest]
        if connection.auth != "none", allowed.contains(method), challenge.previousFailureCount == 0,
           challenge.protectionSpace.host == connection.baseURL?.host {
            completionHandler(.useCredential, URLCredential(user: connection.username, password: connection.password, persistence: .forSession))
        } else if [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest].contains(method) {
            completionHandler(.cancelAuthenticationChallenge, nil)
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
