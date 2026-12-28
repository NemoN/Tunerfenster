import SwiftUI

struct RecordingForecastButton: View {
    let source: RecordingServerSource
    let items: [SavedRecording]
    let refresh: () -> Void
    let select: (String) -> Void
    @State private var open = false

    var body: some View {
        Button { open = true } label: { Image(systemName: "calendar.badge.clock") }
            .help(L10n.text("forecastTitle")).accessibilityLabel(L10n.text("forecastTitle"))
            .sheet(isPresented: $open) {
                RecordingForecastView(source: source, items: items, refresh: refresh) { id in
                    select(id)
                    open = false
                }
            }
    }
}

private struct RecordingForecastView: View {
    let source: RecordingServerSource
    let items: [SavedRecording]
    let refresh: () -> Void
    let select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()
    @State private var days = 7
    @AppStorage("forecastMbps") private var rate = 8.0
    @State private var free: Int64?
    @State private var history = [SavedRecording]()
    @State private var replacement: (SavedRecording, Programme)?
    @State private var replacing = false
    @State private var result: AppError?
    @State private var busy = false
    @State private var alternatives = [String: [Programme]]()
    @State private var failed = Set<String>()
    @State private var loading = Set<String>()

    private var calendar: Calendar {
        var result = Calendar.current
        result.timeZone = source.timeZone
        return result
    }

    var body: some View {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start
        let plan = RecordingForecast(items, routes: source.reception.routes(), now: Date(), megabits: rate, history: history)
        let slots = plan.slots.filter { $0.interval.end > start && $0.interval.start < end }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.text("forecastTitle")).font(.headline)
                Text(source.name).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("close")) { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(WorkspaceButtonStyle(compact: true))
            }
            HStack {
                DatePicker(L10n.text("forecastFrom"), selection: $day, displayedComponents: .date)
                Picker("", selection: $days) {
                    Text(L10n.text("forecastDay")).tag(1)
                    Text(L10n.text("forecastWeek")).tag(7)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Stepper("\(Int(rate)) Mbit/s", value: $rate, in: 1...100)
            }
            Text(L10n.text("forecastHelp")).font(.caption).foregroundStyle(.secondary)
            HStack {
                let bytes = plan.bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(L10n.language.locale))
                Label(L10n.text("forecastSize", bytes), systemImage: "internaldrive")
                if let free, free < plan.bytes {
                    Label(L10n.text("forecastSpace"), systemImage: "exclamationmark.triangle").foregroundStyle(ThemeColors.warning)
                }
            }
            Text(L10n.text("forecastCounts", String(plan.conflicts.count), String(plan.unknown.count)))
            if days == 7 {
                RecordingWeek(slots: slots, conflicts: plan.conflicts, start: start, calendar: calendar, select: select)
            }
            if let result { Text(result.localizedDescription).foregroundStyle(ThemeColors.warning) }
            List {
                ForEach(Array(Set(slots.map { calendar.startOfDay(for: max(start, $0.interval.start)) })).sorted(), id: \.self) { date in
                    Section(date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: L10n.language.locale, timeZone: source.timeZone))) {
                        ForEach(slots.filter { calendar.isDate(max(start, $0.interval.start), inSameDayAs: date) }) { slot in
                            row(slot, plan: plan)
                        }
                    }
                }
            }
            .overlay { if slots.isEmpty { Text(L10n.text("forecastEmpty")).foregroundStyle(.secondary) } }
        }
        .environment(\.timeZone, source.timeZone)
        .environment(\.locale, ClockFormat.current.locale(L10n.language.locale))
        .padding(20).frame(width: 710, height: 525)
        .background(Color(nsColor: WorkspacePalette.panel))
        .task(id: source.id) {
            free = await source.api?.freeRecordingBytes()
            history = (try? await source.api?.savedRecordings()) ?? []
        }
        .disabled(busy)
        .confirmationDialog(L10n.text("forecastReplaceConfirm"), isPresented: $replacing) {
            Button(L10n.text("forecastReplace")) {
                guard let api = source.api, let (item, event) = replacement else { return }
                busy = true
                Task {
                    defer { busy = false; refresh() }
                    do {
                        try await api.replaceTimer(item, by: event, reception: source.reception)
                        dismiss()
                    } catch { result = .wrapping(error) }
                }
            }
        } message: {
            if let (item, event) = replacement {
                Text(item.name + " → " + L10n.dateTime(event.startDate, zone: source.timeZone) + " · " + (event.channelName ?? ""))
            }
        }
    }

    private func row(_ slot: RecordingForecast.Slot, plan: RecordingForecast) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { select(slot.id) } label: {
                HStack {
                    Text(slot.interval.start, style: .time).monospacedDigit()
                    Text("–")
                    Text(slot.interval.end, style: .time).monospacedDigit()
                    Text(slot.item.name).lineLimit(1)
                    Spacer()
                    Text(slot.item.channelname ?? "").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if plan.unknown.contains(slot.id) { Text(L10n.text("forecastUnknown")).font(.caption) }
            if plan.conflicts.contains(slot.id) {
                HStack {
                    Label(L10n.text("forecastConflict"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(ThemeColors.warning)
                    if let api = source.api, let eventID = slot.item.broadcast, eventID > 0 {
                        Button(L10n.text("guideAlternativeAirings")) {
                            Task {
                                loading.insert(slot.id)
                                defer { loading.remove(slot.id) }
                                do {
                                    guard let event = try await api.guideEvent(id: eventID, language: L10n.language)
                                    else { throw AppError.message("retryProgramme") }
                                    let matches = try await api.alternativeAirings(for: event, language: L10n.language)
                                    failed.remove(slot.id)
                                    let routes = source.reception.routes()
                                    alternatives[slot.id] = matches.filter { match in
                                        guard !match.hasRecording, let originalStart = slot.item.start,
                                              let originalEnd = slot.item.stop else { return false }
                                        var updated = slot.item
                                        updated.channel = match.channelUuid
                                        updated.start_real = match.start - (originalStart - slot.interval.start.timeIntervalSince1970)
                                        updated.stop_real = match.stop + (slot.interval.end.timeIntervalSince1970 - originalEnd)
                                        updated.start = match.start
                                        updated.stop = match.stop
                                        let trial = RecordingForecast(items.filter { $0.id != slot.id } + [updated],
                                                                      routes: routes, now: Date(), megabits: rate)
                                        return !trial.conflicts.contains(slot.id) && !trial.unknown.contains(slot.id)
                                    }
                                } catch { failed.insert(slot.id) }
                            }
                        }.disabled(loading.contains(slot.id)).controlSize(.small)
                    }
                }
                if failed.contains(slot.id) { Text(L10n.text("retryProgramme")) }
                if let matches = alternatives[slot.id] {
                    if matches.isEmpty { Text(L10n.text("forecastNoAlternative")) }
                    ForEach(matches.prefix(5)) { match in
                        HStack {
                            Text("\(L10n.dateTime(match.startDate, zone: source.timeZone)) · \(match.channelName ?? match.title ?? "")")
                            if slot.item.sched_status == "scheduled" && !slot.item.isRunning {
                                Button(L10n.text("forecastReplace")) {
                                    replacement = (slot.item, match)
                                    replacing = true
                                }.buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                }
            }
        }.padding(.vertical, 4)
    }
}
