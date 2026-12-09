import SwiftUI

struct AutoTimerPreviewView: View {
    let rule: AutoRecordingRule
    let requiresTitle: Bool
    let api: API?
    let channels: [Channel]
    let timeZone: TimeZone
    @ObservedObject private var language = LanguageStore.shared
    @State private var retry = 0
    @State private var loadedSearch: AutoTimerPreviewSearch?
    @State private var candidates = [Programme]()
    @State private var error: AppError?

    private var search: AutoTimerPreviewSearch { .init(rule: rule, language: language.language) }

    private var hint: String? {
        if requiresTitle && (rule.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "rulePreviewEnterTitle" }
        if rule.brand?.isEmpty == false || rule.season?.isEmpty == false { return "rulePreviewMissingMetadata" }
        if let type = rule.btype, !(0...3).contains(type) { return "rulePreviewUnknownBroadcast" }
        if !search.title.isEmpty && (try? NSRegularExpression(pattern: search.title, options: .caseInsensitive)) == nil {
            return "rulePreviewInvalidPattern"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.text("rulePreviewTitle")).font(.headline)
            Text(L10n.text("rulePreviewPeriod")).font(.caption).foregroundStyle(.secondary)
            Text(L10n.text("rulePreviewRecordingHistory")).font(.caption).foregroundStyle(.secondary)
            if let hint {
                Text(L10n.text(hint)).font(.callout).foregroundStyle(.secondary)
            } else if api == nil {
                Text(L10n.text("managementDisconnected")).font(.callout).foregroundStyle(.secondary)
            } else if rule.weekdays?.isEmpty == true {
                Text(L10n.text("rulePreviewEmpty")).font(.callout).foregroundStyle(.secondary)
            } else if loadedSearch != search {
                ProgressView().controlSize(.small).accessibilityLabel(L10n.text("rulePreviewTitle"))
            } else if let error {
                Text(error.localizedDescription).font(.callout).foregroundStyle(ThemeColors.warning)
                Button(L10n.text("retryRecordings")) { retry += 1 }.buttonStyle(WorkspaceButtonStyle())
            } else {
                AutoTimerPreviewList(events: candidates, filter: .init(rule: rule, channels: channels, timeZone: timeZone))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .task(id: LoadID(search: search, hint: hint, timeZone: timeZone, retry: retry)) {
            loadedSearch = nil
            error = nil
            guard let api, hint == nil else { return }
            let requested = search
            do {
                try await Task.sleep(for: .milliseconds(250))
                let events = try await requested.load(from: api, timeZone: timeZone)
                try Task.checkCancellation()
                candidates = events
            } catch {
                guard !Task.isCancelled else { return }
                self.error = .wrapping(error)
            }
            loadedSearch = requested
        }
    }

    private struct LoadID: Equatable {
        let search: AutoTimerPreviewSearch
        let hint: String?
        let timeZone: TimeZone
        let retry: Int
    }
}

private struct AutoTimerPreviewList: View {
    let events: [Programme]
    let filter: AutoTimerPreviewFilter
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour
    @State private var evaluated: AutoTimerPreviewFilter?
    @State private var matches = [Programme]()
    @State private var page = 0
    private let pageSize = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if evaluated != filter {
                ProgressView().controlSize(.small).accessibilityLabel(L10n.text("rulePreviewTitle"))
            } else if matches.isEmpty {
                Text(L10n.text("rulePreviewEmpty")).font(.callout).foregroundStyle(.secondary)
            } else {
                let first = min(page * pageSize, matches.count)
                let end = min(first + pageSize, matches.count)
                ForEach(matches[first..<end]) { event in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.title ?? L10n.text("programmeUntitled")).font(.callout.weight(.medium)).lineLimit(2)
                        Text(metadata(for: event)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }.accessibilityElement(children: .combine)
                        .help([event.title, metadata(for: event)].compactMap { $0 }.joined(separator: "\n"))
                }
                if matches.count > pageSize {
                    HStack(spacing: 8) {
                        Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel(L10n.text("rulePreviewPrevious")).disabled(first == 0)
                        Text("\(first + 1)–\(end) / \(matches.count)").font(.caption).monospacedDigit()
                        Button { page += 1 } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel(L10n.text("rulePreviewNext")).disabled(end == matches.count)
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        .task(id: filter) {
            do {
                let result = try await filter.matches(in: events)
                try Task.checkCancellation()
                matches = result
                page = 0
                evaluated = filter
            } catch { /* A new draft supersedes the cancelled filter. */ }
        }
    }

    private func metadata(for event: Programme) -> String {
        let style = Date.FormatStyle(timeZone: filter.timeZone).weekday(.abbreviated).day().month(.abbreviated)
            .hour().minute().locale(clockFormat.locale(L10n.language.locale))
        let channel = filter.channels.first { $0.uuid == event.channelUuid }?.name ?? event.channelName ?? L10n.text("managementUnknownChannel")
        return event.startDate.formatted(style) + " · " + channel
    }
}
