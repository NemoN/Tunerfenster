import Foundation

@MainActor
protocol LiveTeletextTarget: AnyObject {
    var teletext: TeletextNavigation? { get }
    func teletextDigit(_ digit: UInt8)
    func closeTeletext()
}

enum TeletextInput: Equatable {
    case close, digit(UInt8)

    init?(keyCode: UInt16, characters: String?) {
        if keyCode == 53 { self = .close; return }
        guard let characters, characters.utf8.count == 1, let byte = characters.utf8.first,
              (48...57).contains(byte) else { return nil }
        self = .digit(byte - 48)
    }
}

enum TeletextLink: String, CaseIterable {
    case red, green, yellow, blue

    // libvlc_teletext_key_t, separate from numeric page requests.
    var key: Int32 {
        switch self {
        case .red: return 0x72 << 16
        case .green: return 0x67 << 16
        case .yellow: return 0x79 << 16
        case .blue: return 0x62 << 16
        }
    }
}

struct TeletextNavigation: Equatable {
    private(set) var digits = ""
    var opaque = true

    var entry: String { digits + String(repeating: "–", count: 3 - digits.count) }

    mutating func enter(_ digit: UInt8) -> Int32? {
        guard digit <= 9, !digits.isEmpty || (1...8).contains(digit) else { return nil }
        digits += String(digit)
        guard digits.count == 3 else { return nil }
        let page = Int32(digits)
        digits = ""
        return page
    }

    mutating func clearEntry() { digits = "" }
}

// All calls run on the player's serial queue, including the deferred decoder
// lookup. VLC creates the subtitle decoder asynchronously after selecting 100.
final class TeletextDecoder: @unchecked Sendable {
    struct SubtitleSelection: Equatable {
        let track: Int32
        let page: Int32
    }

    private let queue: DispatchQueue
    private let readSubtitle: () -> SubtitleSelection
    private let select: (Int32) -> Void
    private let applyOpacity: (Bool) -> Bool
    private let clearCrop: () -> Void
    private let restoreSubtitle: (SubtitleSelection) -> Void
    private var previousSubtitle: SubtitleSelection?
    private var pending = [Int32]()
    private var generation = 0
    private var ready = false

    init(queue: DispatchQueue, readSubtitle: @escaping () -> SubtitleSelection, select: @escaping (Int32) -> Void,
         applyOpacity: @escaping (Bool) -> Bool, clearCrop: @escaping () -> Void,
         restoreSubtitle: @escaping (SubtitleSelection) -> Void) {
        self.queue = queue
        self.readSubtitle = readSubtitle
        self.select = select
        self.applyOpacity = applyOpacity
        self.clearCrop = clearCrop
        self.restoreSubtitle = restoreSubtitle
    }

    func open() {
        guard previousSubtitle == nil else { return }
        previousSubtitle = readSubtitle()
        clearCrop()
        select(100)
        setOpaque(true)
    }

    func setOpaque(_ opaque: Bool) {
        guard previousSubtitle != nil else { return }
        generation += 1
        apply(opaque, generation: generation)
    }

    private func apply(_ opaque: Bool, generation: Int) {
        guard generation == self.generation, previousSubtitle != nil else { return }
        ready = applyOpacity(opaque)
        if ready {
            pending.forEach(select)
            pending.removeAll()
        } else {
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                self?.apply(opaque, generation: generation)
            }
        }
    }

    func navigate(_ pageOrKey: Int32) {
        guard previousSubtitle != nil else { return }
        if ready { select(pageOrKey) } else { pending.append(pageOrKey) }
    }

    func close() {
        guard let previousSubtitle else { return }
        generation += 1
        self.previousSubtitle = nil
        pending.removeAll()
        ready = false
        select(0)
        restoreSubtitle(previousSubtitle)
    }
}
