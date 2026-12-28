import SwiftUI

struct RecordingWeek: View {
    let slots: [RecordingForecast.Slot]
    let conflicts: Set<String>
    let start: Date
    let calendar: Calendar
    let select: (String) -> Void

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Color.clear.frame(width: 56)
                ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                    if hour > 0 { Spacer() }
                    if ClockFormat.current == .twelveHour {
                        let time = Date(timeIntervalSince1970: Double(hour * 3600))
                        Text(time.formatted(Date.FormatStyle(locale: ClockFormat.current.locale(L10n.language.locale), timeZone: .gmt).hour()))
                    } else { Text(String(format: "%02d", hour)) }
                }
            }
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { index in
                        if let day = calendar.date(byAdding: .day, value: index, to: start),
                           let range = calendar.dateInterval(of: .day, for: day) {
                            dayRow(range)
                        }
                    }
                }
            }.frame(height: 130)
        }.font(.caption.monospacedDigit())
    }

    private func dayRow(_ range: DateInterval) -> some View {
        let jobs = slots.filter { $0.interval.start < range.end && $0.interval.end > range.start }
        var ends = [Date]()
        var lanes = [String: Int]()
        for job in jobs {
            let lane = ends.firstIndex(where: { $0 <= job.interval.start }) ?? ends.count
            if lane == ends.count { ends.append(job.interval.end) } else { ends[lane] = job.interval.end }
            lanes[job.id] = lane
        }
        return HStack {
            Text(range.start.formatted(Date.FormatStyle(locale: L10n.language.locale, timeZone: calendar.timeZone).weekday(.abbreviated).day()))
                .frame(width: 56, alignment: .leading)
            GeometryReader { proxy in
                let scale = proxy.size.width / range.duration
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(.quaternary)
                    ForEach(jobs) { job in
                        let from = max(range.start, job.interval.start)
                        let duration = min(range.end, job.interval.end).timeIntervalSince(from)
                        Button { select(job.id) } label: {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(conflicts.contains(job.id) ? ThemeColors.warning : Color.accentColor)
                                .frame(width: max(2, scale * duration), height: 13)
                        }
                        .buttonStyle(.plain)
                        .offset(x: scale * from.timeIntervalSince(range.start), y: CGFloat(lanes[job.id] ?? 0) * 15)
                        .help(job.item.name + " · " + L10n.dateTime(job.interval.start, zone: calendar.timeZone) + " – " + L10n.dateTime(job.interval.end, zone: calendar.timeZone))
                        .accessibilityLabel(job.item.name)
                    }
                }
            }.frame(height: CGFloat(max(1, ends.count)) * 15)
        }
    }
}

struct GuideConflictWarning: View {
    let event: Programme
    let api: API
    @ObservedObject var monitor: Monitor
    let refresh: UUID
    @State private var warning: String?

    var body: some View {
        VStack(alignment: .leading) {
            if let warning {
                Label(L10n.text(warning), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(ThemeColors.warning)
            }
        }
        .task(id: "\(event.id)-\(refresh)") {
            warning = nil
            do {
                try await Task.sleep(for: .milliseconds(200))
                let jobs = try await api.plannedRecordings()
                guard !Task.isCancelled, !jobs.contains(where: { $0.broadcast == event.id }) else { return }
                let config = api.recordingDefaults
                let candidate = SavedRecording(uuid: "proposed", channel: event.channelUuid, start: event.start, stop: event.stop,
                                               start_extra: config.before, stop_extra: config.after)
                let routes = PlanReception(inputs: monitor.tuners.map(\.input), channels: monitor.channels,
                                           choices: monitor.choices).routes()
                let trial = RecordingForecast(jobs + [candidate], routes: routes, now: Date(), megabits: 0)
                if trial.conflicts.contains(candidate.id) { warning = "forecastConflict" }
                else if trial.unknown.contains(candidate.id) { warning = "forecastUnknown" }
            } catch { if !Task.isCancelled { warning = "forecastUnknown" } }
        }
    }
}
