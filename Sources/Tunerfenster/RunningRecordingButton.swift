import SwiftUI

private struct PlayGuideRecordingKey: EnvironmentKey {
    static let defaultValue: @MainActor (SavedRecording, API) -> Bool = { _, _ in false }
}

extension EnvironmentValues {
    var playGuideRecording: @MainActor (SavedRecording, API) -> Bool {
        get { self[PlayGuideRecordingKey.self] }
        set { self[PlayGuideRecordingKey.self] = newValue }
    }
}

struct RunningRecordingButton: View {
    let api: API
    let target: RunningRecordingTarget
    var bottomSpacing: CGFloat = 0
    var didPlay: () -> Void = {}

    var body: some View {
        Control(api: api, target: target, bottomSpacing: bottomSpacing, didPlay: didPlay)
            .id(target)
            .id(ObjectIdentifier(api))
    }

    private struct Control: View {
        let api: API
        let target: RunningRecordingTarget
        let bottomSpacing: CGFloat
        let didPlay: () -> Void
        @Environment(\.playGuideRecording) private var play
        @State private var availableID: String?
        @State private var requestedID: String?
        @State private var unavailable = false

        var body: some View {
            HStack(spacing: 0) {
                if let availableID {
                    Button { requestedID = availableID } label: {
                        Label(L10n.text("watchRecordingFromStart"), systemImage: "backward.end.fill")
                    }
                    .accessibilityIdentifier("watchRecordingFromStart")
                    .disabled(requestedID != nil)
                    .padding(.bottom, bottomSpacing)
                }
            }
            .task(id: requestedID) {
                do {
                    if let requestedID {
                        let fresh = try await target.resolve(on: api)
                        try Task.checkCancellation()
                        if let fresh, fresh.id == requestedID, play(fresh, api) { didPlay() }
                        else { unavailable = true }
                        self.requestedID = nil
                        return
                    }
                    while !Task.isCancelled {
                        let match = try? await target.resolve(on: api)
                        try Task.checkCancellation()
                        availableID = match?.id
                        try await Task.sleep(for: .seconds(10))
                    }
                } catch {
                    if !Task.isCancelled, requestedID != nil {
                        unavailable = true
                        requestedID = nil
                    }
                }
            }
            .alert(L10n.text("runningRecordingUnavailable"), isPresented: $unavailable) {}
        }
    }
}
