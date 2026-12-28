import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// A portable allowlist. Never serialize the defaults domain, server profiles,
/// viewing history, notification permissions, file bookmarks or credentials.
struct SettingsArchive: Codable, Equatable {
    struct Server: Codable, Equatable {
        var channels: ChannelLibrary
        var before: Int?
        var after: Int?
        var profile: String?
        var pictures: [String: PicturePreferences]?
    }
    var format = 1
    var strings = [String: String]()
    var numbers = [String: Double]()
    var flags = [String: Bool]()
    var picture = PicturePreferences()
    var shortcuts = [String: String]()
    var servers = [String: Server]()

    static let textKeys = [BrowserListStyle.key, TitlePictureStyle.key, "interfaceLanguage", "appAppearance", "clockFormat", "appAccent", "launchSection",
                           "automaticAudioLanguage", "automaticSubtitleLanguage", "timeshiftMode"]
    static let limits: [String: ClosedRange<Double>] = [
        "interfaceTextSize": 11...18, "workspaceZoom": 80...135, "channelLogoPercent": 65...115,
        "forecastMbps": 1...100, "networkBufferMS": 250...10000, "dvr.before": -1...1440, "dvr.after": -1...1440,
        "localTimeshiftDurationMinutes": 1...1440, "localTimeshiftStorageMiB": 16...32768,
        "preferredColumns": 0...100, "guideTimelineZoomV2": 0.1...1000
    ]
    static let flagKeys = ["onlyBusy", "returnLiveAfterRecording", "recordingSeriesAutoplay", "guideCompactRows",
                           "showGuideLiveVideo", "tvDrawerLogosOnly", "hideGuideChannelNames", "showQuality",
                           "reverseChannelKeys", "restoreTVWindows", "preloadNextChannel", "preloadPrevious",
                           "exclusiveTVAudio", "tvExternalChannelList", "tvInlineChannelsVisible", "focusedDetailsVisible"]

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func capture(_ store: UserDefaults, profiles: [String: String]) -> Self {
        var result = Self()
        for key in textKeys { result.strings[key] = store.string(forKey: key) }
        for (key, range) in limits where store.object(forKey: key) != nil {
            let value = store.double(forKey: key)
            if range.contains(value) { result.numbers[key] = value }
        }
        for key in flagKeys where store.object(forKey: key) != nil { result.flags[key] = store.bool(forKey: key) }
        result.picture = .read(nil, in: store)
        if let data = store.data(forKey: "customShortcuts") {
            result.shortcuts = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        }
        let keys = store.dictionaryRepresentation().keys.filter { $0.hasPrefix(PicturePreferences.key + ".") }
        for (id, fingerprint) in profiles {
            let itemPrefix = PicturePreferences.key + "." + fingerprint + "."
            var overrides = [String: PicturePreferences]()
            for key in keys where key.hasPrefix(itemPrefix) {
                guard let data = store.data(forKey: key), let value = try? JSONDecoder().decode(PicturePreferences.self, from: data) else { continue }
                overrides[String(key.dropFirst(itemPrefix.count))] = value
            }
            let prefix = "dvr.\(id)."
            result.servers[fingerprint] = Server(channels: .read(server: id, from: store),
                before: store.object(forKey: prefix + "before") as? Int,
                after: store.object(forKey: prefix + "after") as? Int, profile: store.string(forKey: prefix + "profile"),
                pictures: overrides.isEmpty ? nil : overrides)
        }
        return result
    }

    private static func validText(_ key: String, _ text: String) -> Bool {
        switch key {
        case BrowserListStyle.key: return BrowserListStyle(rawValue: text) != nil
        case TitlePictureStyle.key: return TitlePictureStyle(rawValue: text) != nil
        case "interfaceLanguage": return AppLanguage(rawValue: text) != nil
        case "appAppearance": return AppAppearance(rawValue: text) != nil
        case "clockFormat": return ClockFormat(rawValue: text) != nil
        case "appAccent": return AppAccent(rawValue: text) != nil
        case "launchSection": return text.isEmpty || ViewingMode(rawValue: text) != nil
        case "timeshiftMode": return TimeshiftMode(rawValue: text) != nil
        default: return textKeys.contains(key) && text.count < 128
        }
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count < 8_000_000, let value = try? JSONDecoder().decode(Self.self, from: data),
              value.format == 1, abs(Double(value.picture.delay)) <= 5000,
              value.strings.allSatisfy({ validText($0.key, $0.value) }),
              value.flags.keys.allSatisfy(flagKeys.contains),
              value.numbers.allSatisfy({ limits[$0.key]?.contains($0.value) == true }),
              value.shortcuts.allSatisfy({ AppShortcut(rawValue: $0.key) != nil &&
                  ($0.value.isEmpty || AppShortcut.choices.contains($0.value)) }),
              Set(value.shortcuts.values.filter { !$0.isEmpty }).count == value.shortcuts.values.filter({ !$0.isEmpty }).count,
              value.servers.values.allSatisfy({ server in
                  (server.pictures ?? [:]).allSatisfy { !$0.key.isEmpty && (-5000...5000).contains($0.value.delay) } &&
                  Set(server.channels.layouts.map(\.id)).count == server.channels.layouts.count &&
                  [server.before, server.after].compactMap { $0 }.allSatisfy((-1...1440).contains) &&
                  server.channels.layouts.allSatisfy { (0...100).contains($0.columns) } &&
                  Set(server.channels.groups.map(\.id)).count == server.channels.groups.count
              }) else { throw AppError.message("settingsInvalid") }
        return value
    }

    func apply(_ store: UserDefaults, profiles: [String: String]) throws {
        let data = try JSONEncoder().encode(self)
        _ = try Self.decode(data)
        for key in Self.textKeys { store.set(strings[key], forKey: key) }
        for key in Self.limits.keys { store.set(numbers[key], forKey: key) }
        for key in Self.flagKeys { store.set(flags[key], forKey: key) }
        store.set(try JSONEncoder().encode(shortcuts), forKey: "customShortcuts")
        for (id, fingerprint) in profiles {
            guard let server = servers[fingerprint] else { continue }
            let prefix = "dvr.\(id)."
            let itemPrefix = PicturePreferences.key + "." + fingerprint + "."
            for key in store.dictionaryRepresentation().keys where key.hasPrefix(itemPrefix) { store.removeObject(forKey: key) }
            for (channel, picture) in server.pictures ?? [:] {
                store.set(try JSONEncoder().encode(picture), forKey: itemPrefix + channel)
            }
            store.set(server.profile, forKey: prefix + "profile")
            store.set(server.before, forKey: prefix + "before")
            store.set(server.after, forKey: prefix + "after")
            store.set(try JSONEncoder().encode(server.channels), forKey: ChannelLibrary.key(id))
        }
        picture.save(nil, in: store)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

/// Coordinate with iCloud Drive outside the playback/UI actor. Recheck the
/// exact bytes inside the writer accessor, after any other file presenters.
enum SettingsFile {
    static func read(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .utility) {
            var error: NSError?
            var result: Result<Data, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
                result = Result {
                    let stream = try FileHandle(forReadingFrom: file)
                    defer { try? stream.close() }
                    let data = try stream.read(upToCount: 8_000_000) ?? Data()
                    guard data.count < 8_000_000 else { throw AppError.message("settingsInvalid") }
                    return data
                }
            }
            if let error { throw error }
            guard let result else { throw AppError.message("settingsInvalid") }
            return try result.get()
        }.value
    }

    static func write(_ data: Data, to url: URL, replacing previous: Data? = nil) async throws {
        _ = try SettingsArchive.decode(data)
        try await Task.detached(priority: .utility) {
            var error: NSError?
            var result: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { file in
                result = Result {
                    if let previous {
                        guard NSFileVersion.unresolvedConflictVersionsOfItem(at: file)?.isEmpty != false,
                              try Data(contentsOf: file, options: .mappedIfSafe) == previous else {
                            throw AppError.message("settingsSyncConflict")
                        }
                    }
                    try data.write(to: file, options: .atomic)
                }
            }
            if let error { throw error }
            guard let result else { throw AppError.message("settingsInvalid") }
            try result.get()
        }.value
    }
}

@MainActor
final class SettingsTransfer: ObservableObject {
    static let shared = SettingsTransfer()
    @Published private(set) var busy = false
    enum Notice {
        case exported(String), imported, failure(AppError)

        var text: String {
            switch self {
            case .exported(let file): file
            case .imported: L10n.text("settingsImported")
            case .failure(let error): error.localizedDescription
            }
        }
    }
    @Published private(set) var message: Notice?
    @Published private(set) var file: URL?
    private var baseline: SettingsArchive?
    private var version: String?
    private let store = UserDefaults.standard
    private let path = "preferencesSyncFile"
    private let versionKey = "preferencesSyncVersion"
    private let baselineKey = "preferencesSyncBaseline"

    private init() {
        file = store.url(forKey: path)
        version = store.string(forKey: versionKey)
        if let data = store.data(forKey: baselineKey) { baseline = try? SettingsArchive.decode(data) }
    }

    private func profiles(_ fleet: ServerFleet) -> [String: String] {
        Dictionary(uniqueKeysWithValues: fleet.nodes.map { node in
            let profile = node.profile
            let address = SelectionStore.address(for: Connection(address: profile.address, username: "", password: "")) ?? node.id
            return (node.id, SettingsArchive.digest(Data((address + "\n" + profile.username).utf8)))
        })
    }

    func stop() {
        file = nil
        baseline = nil
        version = nil
        message = nil
        for key in [path, versionKey, baselineKey] { store.removeObject(forKey: key) }
    }

    private func remember(file: URL, data: Data, local: SettingsArchive) throws {
        let captured = try local.encoded()
        version = SettingsArchive.digest(data)
        baseline = local
        self.file = file
        store.set(file, forKey: path)
        store.set(version, forKey: versionKey)
        store.set(captured, forKey: baselineKey)
    }

    private func apply(_ value: SettingsArchive, to fleet: ServerFleet) throws {
        try value.apply(store, profiles: profiles(fleet))
        fleet.nodes.forEach {
            $0.monitor.reloadChannelLibrary()
            $0.monitor.preloadPrevious = store.bool(forKey: "preloadPrevious")
        }
        fleet.setTimeshiftMode(TimeshiftMode.load(from: store))
        fleet.setPreloadNextChannel(store.bool(forKey: "preloadNextChannel"))
        fleet.tvWindows.exclusiveAudio = store.object(forKey: "exclusiveTVAudio") as? Bool ?? true
        LanguageStore.shared.language = AppLanguage.initial()
    }

    func choose(fleet: ServerFleet, existing: Bool, sync: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            await transfer(fleet: fleet, existing: existing, sync: sync)
        }
    }

    private func transfer(fleet: ServerFleet, existing: Bool, sync: Bool) async {
        let panel: NSSavePanel = existing ? NSOpenPanel() : NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Tunerfenster.json"
        if sync {
            let drive = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            if FileManager.default.fileExists(atPath: drive.path) { panel.directoryURL = drive }
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data: Data
            let local: SettingsArchive
            if existing {
                data = try await SettingsFile.read(url)
                let value = try SettingsArchive.decode(data)
                let alert = NSAlert()
                alert.messageText = L10n.text("settingsConfirm")
                alert.addButton(withTitle: L10n.text("settingsImport"))
                alert.addButton(withTitle: L10n.text("cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                try apply(value, to: fleet)
                local = SettingsArchive.capture(store, profiles: profiles(fleet))
                message = .imported
            } else {
                local = SettingsArchive.capture(store, profiles: profiles(fleet))
                data = try local.encoded()
                try await SettingsFile.write(data, to: url)
                message = .exported(url.lastPathComponent)
            }
            if sync { try remember(file: url, data: data, local: local) }
        } catch { message = .failure(.wrapping(error)) }
    }

    func synchronize(_ fleet: ServerFleet) async {
        guard !busy, fleet.ready, let file, let baseline, let version else { return }
        busy = true
        defer { busy = false }
        do {
            let remote = try await SettingsFile.read(file)
            guard !Task.isCancelled, fleet.ready, self.file == file else { return }
            let local = SettingsArchive.capture(store, profiles: profiles(fleet))
            let changed = SettingsArchive.digest(remote) != version
            guard changed || local != baseline else { return }
            if changed {
                guard local == baseline else { throw AppError.message("settingsSyncConflict") }
                try apply(SettingsArchive.decode(remote), to: fleet)
                try remember(file: file, data: remote, local: SettingsArchive.capture(store, profiles: profiles(fleet)))
            } else {
                var merged = local
                let other = try SettingsArchive.decode(remote)
                merged.servers.merge(other.servers) { current, _ in current }
                let data = try merged.encoded()
                try await SettingsFile.write(data, to: file, replacing: remote)
                try remember(file: file, data: data, local: local)
            }
            message = nil
        } catch { message = .failure(.wrapping(error)) }
    }
}

struct SettingsTransferView: View {
    @ObservedObject var fleet: ServerFleet
    @ObservedObject private var transfer = SettingsTransfer.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(L10n.text("settingsExport")) { transfer.choose(fleet: fleet, existing: false, sync: false) }
                Button(L10n.text("settingsImport")) { transfer.choose(fleet: fleet, existing: true, sync: false) }
            }
            HStack {
                Menu(L10n.text("settingsCloud")) {
                    Button(L10n.text("settingsNew")) { transfer.choose(fleet: fleet, existing: false, sync: true) }
                    Button(L10n.text("settingsExisting")) { transfer.choose(fleet: fleet, existing: true, sync: true) }
                }.fixedSize()
                if let file = transfer.file {
                    Text(file.lastPathComponent).lineLimit(1)
                    Button(L10n.text("settingsCloudStop")) { transfer.stop() }
                }
            }
            Text(L10n.text("settingsCloudText")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = transfer.message { Text(message.text).font(.caption).textSelection(.enabled) }
        }.disabled(transfer.busy)
    }
}
