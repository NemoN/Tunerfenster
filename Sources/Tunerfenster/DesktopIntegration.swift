import CoreSpotlight
import SwiftUI
import WidgetKit

enum DesktopTarget: Equatable {
    case channel(String, String), recording(String, String), programme(String, Int)

    var identifier: String {
        switch self {
        case .channel(let server, let id): "live/\(server)/\(id)"
        case .recording(let server, let id): "dvr/\(server)/\(id)"
        case .programme(let server, let id): "guide/\(server)/\(id)"
        }
    }

    init?(identifier: String) {
        let parts = identifier.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        switch parts[0] {
        case "live": self = .channel(parts[1], parts[2])
        case "guide":
            guard let id = Int(parts[2]), id > 0 else { return nil }
            self = .programme(parts[1], id)
        case "dvr": self = .recording(parts[1], parts[2])
        default: return nil
        }
    }

    init?(url: URL) {
        guard url.scheme == "tunerfenster", url.host == "watch", url.user == nil,
              url.query == nil, url.fragment == nil, url.port == nil,
              let value = Self(identifier: "live" + url.path), case .channel = value else { return nil }
        self = value
    }
}

@MainActor
enum DesktopIntegration {
    private static let domain = "de.local.Tunerfenster.catalogue"

    static func updateWidget(_ selection: String, fleet: ServerFleet) async {
        guard let file = WidgetGuide.file else { return }
        guard let target = DesktopTarget(identifier: selection), case .channel(let server, let id) = target,
              let monitor = fleet.nodes.first(where: { $0.id == server })?.monitor else {
            if FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.removeItem(at: file)
                WidgetCenter.shared.reloadTimelines(ofKind: "TunerfensterGuide")
            }
            return
        }
        guard monitor.connected, let api = monitor.programmeAPI,
              let channel = monitor.channels.first(where: { $0.uuid == id }),
              let schedule = try? await api.programmeSchedule(channelID: id, language: L10n.language),
              !Task.isCancelled else { return }
        let guide = WidgetGuide(server: server, channel: id, name: channel.name,
                                programmes: schedule.events.map {
            WidgetProgramme(title: $0.title ?? L10n.text("globalSearchUntitledProgramme"),
                            start: $0.startDate, stop: $0.stopDate)
        })
        if let data = try? JSONEncoder().encode(guide), data != (try? Data(contentsOf: file)) {
            do {
                try data.write(to: file, options: .atomic)
                WidgetCenter.shared.reloadTimelines(ofKind: "TunerfensterGuide")
            } catch { monitor.error = .wrapping(error) }
        }
    }

    static func index(_ fleet: ServerFleet, enabled: Bool) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let index = CSSearchableIndex.default()
        guard enabled else {
            try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            return
        }
        var entries = [CSSearchableItem]()
        func append(_ target: DesktopTarget, title: String, detail: String?, expires: Date? = nil) {
            let attributes = CSSearchableItemAttributeSet(contentType: .movie)
            attributes.title = title
            attributes.contentDescription = detail
            let item = CSSearchableItem(uniqueIdentifier: target.identifier, domainIdentifier: domain, attributeSet: attributes)
            item.expirationDate = expires ?? Date().addingTimeInterval(86400)
            entries.append(item)
        }
        for node in fleet.nodes {
            let monitor = node.monitor
            guard monitor.connected, let api = monitor.programmeAPI else { continue }
            let visible = monitor.tvChannelRows(group: "").map(\.channel)
            let ids = Set(visible.map(\.uuid))
            for channel in visible {
                append(.channel(node.id, channel.uuid), title: channel.name, detail: L10n.text("tvMode"))
            }
            if !api.connection.isRemote, let recordings = try? await api.savedRecordings() {
                for item in recordings where item.canPlay {
                    append(.recording(node.id, item.id), title: item.name, detail: item.channelname)
                }
            }
            guard !Task.isCancelled else { return }
            let now = Date().timeIntervalSince1970
            let query = [GuideQuery.timeFilter(now..<(now + 86400)),
                         URLQueryItem(name: "lang", value: L10n.language.guideCode),
                         URLQueryItem(name: "list", value: "eventId,channelUuid,channelName,title,start,stop")]
            if let events: [Programme] = try? await api.all("epg/events/grid", query: query) {
                for event in events where ids.contains(event.channelUuid) && event.stop > now {
                    guard let title = event.title else { continue }
                    append(.programme(node.id, event.id), title: title,
                           detail: [event.channelName, L10n.dateTime(event.startDate, zone: node.profile.timerTimeZone)].compactMap { $0 }.joined(separator: " · "),
                           expires: event.stopDate)
                }
            }
        }
        guard !Task.isCancelled else { return }
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            for start in stride(from: 0, to: entries.count, by: 400) {
                try Task.checkCancellation()
                try await index.indexSearchableItems(Array(entries[start..<min(start + 400, entries.count)]))
            }
        } catch { if !Task.isCancelled { fleet.active.error = .wrapping(error) } }
    }
}

struct DesktopIntegrationTasks: ViewModifier {
    @ObservedObject var fleet: ServerFleet
    @ObservedObject private var requests = DesktopRequests.shared
    @AppStorage("spotlightTV") private var index = false
    @AppStorage("widgetTV") private var choice = ""
    let route: (DesktopRequests.Request.Action) async -> Void

    func body(content: Content) -> some View {
        let servers = fleet.nodes.map { "\($0.id)/\($0.monitor.connected)/\($0.monitor.channelIconRevision)" }.joined()
        return content
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { requests.send(.item(id)) }
            }
            .onOpenURL { url in
                if let target = DesktopTarget(url: url) { requests.send(.item(target.identifier)) }
            }
            .task {
                while !Task.isCancelled {
                    await SettingsTransfer.shared.synchronize(fleet)
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                }
            }
            .task(id: requests.current) {
                guard let request = requests.current else { return }
                await route(request.action)
                if requests.current == request { requests.current = nil }
            }
            .task(id: "\(servers)/\(index)/\(fleet.ready)") {
                guard fleet.ready else { return }
                repeat {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    await DesktopIntegration.index(fleet, enabled: index)
                    if !index { return }
                    do { try await Task.sleep(for: .seconds(900)) } catch { return }
                } while !Task.isCancelled
            }
            .task(id: "\(choice)/\(servers)/\(fleet.ready)") {
                guard fleet.ready else { return }
                repeat {
                    await DesktopIntegration.updateWidget(choice, fleet: fleet)
                    if choice.isEmpty { return }
                    do { try await Task.sleep(for: .seconds(600)) } catch { return }
                } while !Task.isCancelled
            }
    }
}

struct DesktopSettings: View {
    @ObservedObject var fleet: ServerFleet
    @AppStorage("spotlightTV") private var index = false
    @AppStorage("widgetTV") private var choice = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("macIntegration")).font(.headline)
            Toggle(L10n.text("spotlightEnabled"), isOn: $index)
            Picker(L10n.text("widgetChannel"), selection: $choice) {
                Text(L10n.text("widgetOff")).tag("")
                ForEach(fleet.nodes) { node in
                    ForEach(node.monitor.tvChannelRows(group: "")) { row in
                        Text((fleet.hasMultipleServers ? node.profile.label + " · " : "") + row.channel.name)
                            .tag(DesktopTarget.channel(node.id, row.id).identifier)
                    }
                }
            }
            SettingsTransferView(fleet: fleet)
        }
    }
}
