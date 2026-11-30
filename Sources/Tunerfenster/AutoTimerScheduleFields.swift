import SwiftUI

struct AutoTimerScheduleFields: View {
    @Binding var weekdays: Set<Int>
    @Binding var window: AutoTimerTimeWindow
    let timeZone: TimeZone
    @State private var lastWindow = AutoTimerTimeWindow.between(start: 0, end: 1439)
    @AppStorage(ClockFormat.preferenceKey) private var clockFormat = ClockFormat.twentyFourHour

    var body: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = L10n.language.locale
        let shortNames = calendar.shortWeekdaySymbols
        let names = calendar.weekdaySymbols
        return VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("ruleWeekdays")).font(.callout.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 37, maximum: 52), spacing: 4)],
                      alignment: .leading, spacing: 4) {
                ForEach(1...7, id: \.self) { day in
                    Toggle(isOn: Binding(get: { weekdays.contains(day) }, set: { selected in
                        if selected { weekdays.insert(day) } else { weekdays.remove(day) }
                    })) {
                        Text(shortNames[day % 7]).frame(maxWidth: .infinity)
                    }
                    .toggleStyle(.button).controlSize(.small)
                    .accessibilityLabel(names[day % 7]).help(names[day % 7])
                }
            }.frame(maxWidth: 370, alignment: .leading)
            if weekdays.isEmpty {
                Text(L10n.text("ruleChooseWeekday")).font(.caption).foregroundStyle(ThemeColors.warning)
            }
            Toggle(L10n.text("ruleTimeWindow"), isOn: Binding(get: { window != .anyTime }, set: { enabled in
                if enabled { window = lastWindow }
                else { lastWindow = window; window = .anyTime }
            }))
            if case .between = window {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { timeFields }
                    VStack(alignment: .leading, spacing: 6) { timeFields }
                }
                Text(L10n.text("ruleWindowZone", timeZone.identifier)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var timeFields: some View {
        timeField("ruleWindowFrom", startField: true)
        timeField("ruleWindowTo", startField: false)
    }

    private func timeField(_ label: String, startField: Bool) -> some View {
        // A fixed day without a clock change keeps the native field and VoiceOver
        // on the same wall time, regardless of the server's offset or today's DST.
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 14 * 86_400))
        let date = Binding<Date>(get: {
            guard case let .between(start, end) = window else { return midnight }
            return midnight.addingTimeInterval(Double((startField ? start : end) * 60))
        }, set: { value in
            guard case let .between(start, end) = window else { return }
            let minutes = calendar.component(.hour, from: value) * 60 + calendar.component(.minute, from: value)
            window = .between(start: startField ? minutes : start, end: startField ? end : minutes)
        })
        return DatePicker(L10n.text(label), selection: date, displayedComponents: .hourAndMinute)
            .datePickerStyle(.field).fixedSize()
            .environment(\.locale, clockFormat.locale(L10n.language.locale)).environment(\.timeZone, calendar.timeZone)
    }
}
