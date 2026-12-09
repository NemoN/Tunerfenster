import AppKit
import SwiftUI

enum ChannelNumberMatch: Equatable {
    case channel(Channel), unavailable, ambiguous

    static func find(_ number: Int, in channels: [Channel], playable: (Channel) -> Bool) -> Self {
        var match: Channel?
        for channel in channels where channel.enabled != false &&
            channel.number.flatMap(Int.init(exactly:)) == number && playable(channel) {
            if match != nil { return .ambiguous }
            match = channel
        }
        return match.map(Self.channel) ?? .unavailable
    }
}

@MainActor
final class ChannelNumberEntry: ObservableObject {
    @Published private(set) var label: String?
    private var digits = ""
    private var timer: Task<Void, Never>?
    private let delay: Duration

    init(delay: Duration = .seconds(1)) { self.delay = delay }

    func cancel() {
        timer?.cancel()
        timer = nil
        digits = ""
        if label != nil { label = nil }
    }

    func handle(_ event: NSEvent, select: @escaping (Int) -> ChannelNumberMatch?) -> Bool {
        if !digits.isEmpty {
            switch event.keyCode {
            case 36, 76: // Return or keypad Enter
                if !event.isARepeat { submit(select) }
                return true
            case 53:
                cancel()
                return true
            default: break
            }
        }
        guard let key = event.charactersIgnoringModifiers, key.utf8.count == 1,
              let digit = key.utf8.first, (48...57).contains(digit),
              !(digits.isEmpty && key == "0") else {
            cancel()
            return false
        }
        guard !event.isARepeat else { return true }
        digits += key
        label = digits
        timer?.cancel()
        timer = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.submit(select)
        }
        return true
    }

    private func submit(_ select: (Int) -> ChannelNumberMatch?) {
        let input = digits
        cancel()
        let result: ChannelNumberMatch?
        if let number = Int(input) { result = select(number) }
        else { result = .unavailable }
        switch result {
        case .unavailable: label = L10n.text("channelNumberUnavailable", input)
        case .ambiguous: label = L10n.text("channelNumberAmbiguous", input)
        case .channel, nil: return
        }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.cancel()
        }
    }
}

struct ChannelNumberBadge: View {
    @ObservedObject var entry: ChannelNumberEntry

    var body: some View {
        if let label = entry.label {
            Text(verbatim: label)
                .font(.headline.monospacedDigit())
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(10)
                .allowsHitTesting(false)
        }
    }
}
