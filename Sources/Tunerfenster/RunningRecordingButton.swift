import SwiftUI

private struct PlayRunningRecordingKey: EnvironmentKey {
    static let defaultValue: @MainActor (SavedRecording, API) -> Bool = { _, _ in false }
}

extension EnvironmentValues {
    var playRunningRecording: @MainActor (SavedRecording, API) -> Bool {
        get { self[PlayRunningRecordingKey.self] }
        set { self[PlayRunningRecordingKey.self] = newValue }
    }
}

struct RunningRecordingButton: View {
    let api: API
    let target: RunningRecordingTarget
    var didPlay: () -> Void = {}

    var body: some View {
        Control(api: api, target: target, didPlay: didPlay)
            .id(target)
            .id(ObjectIdentifier(api))
    }

    private struct Control: View {
        let api: API
        let target: RunningRecordingTarget
        let didPlay: () -> Void
        @Environment(\.playRunningRecording) private var play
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
