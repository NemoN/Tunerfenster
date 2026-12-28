import SwiftUI

enum TrackMenuKind {
    case audio, subtitles

    // A menu command outside the range of VLC track identifiers.
    static let settingsID = Int32.min

    @MainActor func options(_ playback: Playback) -> [PlaybackTrack] {
        let items = self == .audio ? playback.audioTracks : playback.subtitleTracks
        return items + [PlaybackTrack(id: Self.settingsID, name: L10n.text("useSubtitleSettings"))]
    }

    @MainActor func choose(_ track: PlaybackTrack, in playback: Playback) {
        if track.id == Self.settingsID {
            if self == .audio { playback.useAudioSettings() } else { playback.useSubtitleSettings() }
        } else { playback.chooseTrack(track, subtitles: self == .subtitles) }
    }
}

struct TrackMenuList: View {
    @ObservedObject var playback: Playback
    let kind: TrackMenuKind
    let dismiss: () -> Void
    @State private var focused: Int32?
    private var selected: Int32 { kind == .audio ? playback.selectedAudioTrack : playback.selectedSubtitleTrack }

    var body: some View {
        let tracks = kind.options(playback)
        let labels = PlaybackTrackLabels.labels(tracks, subtitles: kind == .subtitles, language: L10n.language)
        VStack(spacing: 0) {
            PlayerDialogHeader(title: L10n.text(kind == .audio ? "audioTrackTitle" : "subtitleTracks"),
                               icon: kind == .audio ? "waveform" : "captions.bubble", close: dismiss)
                .padding(.horizontal, 7).padding(.top, 4).padding(.bottom, 9)
            VStack(spacing: 1) {
                ForEach(tracks) { track in
                    let global = track.id == TrackMenuKind.settingsID
                    if global {
                        Rectangle().fill(PlayerDialogStyle.rule).frame(height: 1)
                            .padding(.horizontal, 7).padding(.vertical, 5)
                    }
                    TrackMenuRow(label: labels[track.id] ?? .init(title: track.name), global: global,
                                 selected: selected == track.id, highlighted: focused == track.id) {
                        kind.choose(track, in: playback)
                        dismiss()
                    }
                    .id(track.id)
                }
            }
        }
        .padding(8)
        .onAppear { focused = tracks.first(where: { $0.id == selected })?.id ?? tracks.first?.id }
        .preference(key: PlayerDialogScrollTarget.self, value: focused)
        .background(WindowAnchor { ($0.window as? PlayerDialogPanel)?.handleKey = handleKey })
    }

    // Arrow keys also work when macOS keyboard navigation between buttons is off.
    private func handleKey(_ event: NSEvent) -> Bool {
        let tracks = kind.options(playback)
        let current = tracks.firstIndex(where: { $0.id == focused }) ?? 0
        guard tracks.indices.contains(current) else { return false }
        switch event.keyCode {
        case 125, 126:
            let next = max(0, min(tracks.count - 1, current + (event.keyCode == 125 ? 1 : -1)))
            focused = tracks[next].id
        case 36, 76, 49:
            kind.choose(tracks[current], in: playback)
            dismiss()
        default: return false
        }
        return true
    }
}

private struct TrackMenuRow: View {
    let label: PlaybackTrackLabels.Label
    let global: Bool
    let selected: Bool
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if global {
                    Image(systemName: "globe").frame(width: 15).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label.title)
                        .font(.system(size: global ? 12 : 13, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? PlayerDialogStyle.selectedText : global ? PlayerDialogStyle.note : PlayerDialogStyle.ink)
                    if let detail = label.detail {
                        Text(detail).font(.system(size: 11.5))
                            .foregroundStyle(selected ? PlayerDialogStyle.selectedText : PlayerDialogStyle.note)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(PlayerDialogStyle.accent).frame(width: 15)
                }
            }
            .foregroundStyle(PlayerDialogStyle.note)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
            .background(selected ? PlayerDialogStyle.selection :
                            hovering || highlighted ? PlayerDialogStyle.hover : PlayerDialogStyle.surface,
                        in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label.fullTitle)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PlaybackTrackMenu: View {
    @ObservedObject var playback: Playback
    @ObservedObject private var language = LanguageStore.shared
    @EnvironmentObject private var window: PlaybackWindow
    @State private var showAudio = false
    @State private var showSubtitles = false
    @State private var showPicture = false
    var compact = false
    var live = false
    private var controlHeight: CGFloat { compact ? 18 : 28 }

    var body: some View {
        HStack(spacing: 4) {
            Button { showAudio.toggle() } label: {
                Image(systemName: "waveform")
                    .foregroundStyle(showAudio ? PlayerDialogStyle.activeIcon : playback.usesAlternateAudioTrack ? ThemeColors.active : Color.primary)
                    .frame(width: 24, height: controlHeight)
            }
            .frame(width: 28, height: controlHeight)
            .background { if showAudio { RoundedRectangle(cornerRadius: 6).fill(PlayerDialogStyle.activeButton) } }
            .playerDialog(isPresented: $showAudio, width: 268, controller: window) {
                TrackMenuList(playback: playback, kind: .audio) { showAudio = false }
            }
            .help(L10n.text("audioTracks"))
            .accessibilityLabel(L10n.text("audioTracks"))
            .accessibilityValue(PlaybackTrackLabels.titles(playback.audioTracks, subtitles: false, language: language.language)[playback.selectedAudioTrack] ?? "")
            .disabled(playback.audioTracks.isEmpty)

            Button { showSubtitles.toggle() } label: {
                Image(systemName: "captions.bubble")
                    .foregroundStyle(showSubtitles ? PlayerDialogStyle.activeIcon : playback.selectedSubtitleTrack >= 0 ? ThemeColors.active : Color.primary)
                    .frame(width: 24, height: controlHeight)
            }
            .frame(width: 28, height: controlHeight)
            .background { if showSubtitles { RoundedRectangle(cornerRadius: 6).fill(PlayerDialogStyle.activeButton) } }
            .playerDialog(isPresented: $showSubtitles, width: 283, controller: window) {
                TrackMenuList(playback: playback, kind: .subtitles) { showSubtitles = false }
            }
            .help(L10n.text("subtitleTracks"))
            .accessibilityLabel(L10n.text("subtitleTracks"))
            .accessibilityValue(PlaybackTrackLabels.titles(playback.subtitleTracks, subtitles: true, language: language.language)[playback.selectedSubtitleTrack] ?? "")
            .disabled(playback.subtitleTracks.isEmpty || playback.teletext != nil)

            Button { showPicture.toggle() } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 24, height: controlHeight)
                    .foregroundStyle(showPicture ? PlayerDialogStyle.activeIcon : Color.primary)
            }
            .help(L10n.text("pictureSettings"))
            .accessibilityLabel(L10n.text("pictureSettings"))
            .background { if showPicture { RoundedRectangle(cornerRadius: 6).fill(PlayerDialogStyle.activeButton) } }
            .playerDialog(isPresented: $showPicture, width: 352, controller: window) {
                PictureSettings(playback: playback, close: { showPicture = false })
            }

            if live && playback.hasTeletext {
                Button {
                    if playback.teletext == nil { window.focusVideoInput() }
                    playback.toggleTeletext()
                } label: {
                    Text(verbatim: "TXT").font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(playback.teletext != nil ? ThemeColors.active : Color.primary)
                        .frame(width: 28, height: controlHeight)
                }
                .help(L10n.text("trackTeletext"))
                .accessibilityLabel(L10n.text("trackTeletext"))
                .accessibilityAddTraits(playback.teletext != nil ? .isSelected : [])
            }
        }
        .fixedSize()
        .task(id: playback.streamRevision) {
            showAudio = false
            showSubtitles = false
            showPicture = false
            while !Task.isCancelled {
                if !playback.pollsTracks { await playback.updateTracks(live: live) }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }
}
