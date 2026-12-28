import AppIntents
import Combine
import Foundation

@MainActor
final class DesktopRequests: ObservableObject {
    static let shared = DesktopRequests()

    struct Request: Equatable {
        enum Action: Equatable {
            case tune(String), guide, search(String), item(String)
        }
        let action: Action
        let id = UUID()
    }

    @Published var current: Request?
    func send(_ action: Request.Action) { current = Request(action: action) }
}

struct WatchChannelIntent: AppIntent {
    static let title: LocalizedStringResource = "Watch a TV channel"
    static let openAppWhenRun = true

    @Parameter(title: "Channel name or number") var channel: String

    @MainActor func perform() async throws -> some IntentResult {
        DesktopRequests.shared.send(.tune(channel))
        return .result()
    }
}

struct OpenGuideIntent: AppIntent {
    static let title: LocalizedStringResource = "Open the programme guide"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        DesktopRequests.shared.send(.guide)
        return .result()
    }
}

struct FindProgrammeIntent: AppIntent {
    static let title: LocalizedStringResource = "Search TV and recordings"
    static let openAppWhenRun = true
    @Parameter(title: "Search term") var term: String
    @MainActor func perform() async throws -> some IntentResult {
        DesktopRequests.shared.send(.search(term))
        return .result()
    }
}
