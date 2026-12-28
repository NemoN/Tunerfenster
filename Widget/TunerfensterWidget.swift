import SwiftUI
import WidgetKit

private struct GuideEntry: TimelineEntry {
    let date: Date
    let guide: WidgetGuide?
}

private struct GuideProvider: TimelineProvider {
    func placeholder(in context: Context) -> GuideEntry { .init(date: Date(), guide: nil) }

    private func read() -> WidgetGuide? {
        guard let file = WidgetGuide.file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WidgetGuide.self, from: data)
    }

    func getSnapshot(in context: Context, completion: @escaping (GuideEntry) -> Void) {
        completion(.init(date: Date(), guide: read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GuideEntry>) -> Void) {
        let now = Date()
        let guide = read()
        let changes = (guide?.programmes ?? []).flatMap { [$0.start, $0.stop] }.filter { $0 > now }
        let entries = Set([now] + changes).sorted().map { GuideEntry(date: $0, guide: guide) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
    }
}

private struct GuideWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GuideEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(entry.guide?.name ?? "Tunerfenster", systemImage: "tv").font(.caption.bold()).lineLimit(1)
            if let guide = entry.guide, !guide.visible(at: entry.date).isEmpty {
                ForEach(guide.visible(at: entry.date).prefix(family == .systemSmall ? 2 : 3), id: \.self) { event in
                    let current = event.start <= entry.date
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(event.start, style: .time).monospacedDigit().foregroundStyle(.secondary)
                        Text(event.title).fontWeight(current ? .semibold : .regular).lineLimit(current ? 2 : 1)
                    }.font(.caption)
                    if current {
                        ProgressView(timerInterval: event.start...event.stop, countsDown: false)
                            .labelsHidden().progressViewStyle(.linear)
                    }
                }
            } else {
                Text("Choose a channel in Tunerfenster settings.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.background, for: .widget)
        .widgetURL(entry.guide?.url)
    }
}

@main
struct TunerfensterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TunerfensterGuide", provider: GuideProvider()) { entry in
            GuideWidgetView(entry: entry)
        }
        .configurationDisplayName("Now and next")
        .description("Shows the current programme and what follows.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
