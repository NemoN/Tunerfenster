import SwiftUI

struct PictureSettings: View {
    var playback: Playback?
    var close: (() -> Void)? = nil
    @State private var draft = PicturePreferences()
    @State private var individual = false

    var body: some View {
        Group {
            if let close {
                playerSettings(close: close)
            } else {
                generalSettings
            }
        }
        .onAppear {
            draft = playback?.picture ?? .read(nil, in: .standard)
            individual = playback?.hasPictureOverride ?? false
        }
        .onChange(of: draft) { _, value in
            if let playback {
                if playback.picture != value { playback.savePicture(value, individual: individual) }
            } else if PicturePreferences.read(nil, in: .standard) != value {
                value.save(nil, in: .standard)
            }
        }
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("pictureSettings")).font(.headline)
            Form {
                Picker(L10n.text("pictureDeinterlace"), selection: $draft.deinterlacing) {
                    ForEach(PicturePreferences.Deinterlacing.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker(L10n.text("pictureDecode"), selection: $draft.hardware) {
                    Text(L10n.text("pictureHardware")).tag(true)
                    Text(verbatim: "Software").tag(false)
                }
                ratio("pictureAspect", $draft.aspect)
                ratio("pictureCrop", $draft.crop)
                Stepper(value: $draft.delay, in: -5000...5000, step: 25) {
                    Text(L10n.text("pictureDelay", String(draft.delay))).monospacedDigit()
                }
            }
            Text(L10n.text("pictureHint")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(L10n.text("pictureReset")) { draft = .init() }
        }
    }

    private func ratio(_ title: String, _ selection: Binding<PicturePreferences.Ratio>) -> some View {
        Picker(L10n.text(title), selection: selection) {
            ForEach(PicturePreferences.Ratio.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }

    private func playerSettings(close: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PlayerDialogHeader(title: L10n.text("pictureSettings"), icon: "slider.horizontal.3", close: close)
            if let playback, playback.canSavePicture {
                Toggle(L10n.text("pictureChannel"), isOn: $individual)
                    .toggleStyle(.checkbox)
                    .padding(.top, 11)
                    .onChange(of: individual) { _, value in
                        if value {
                            playback.savePicture(draft, individual: true)
                        } else {
                            playback.clearPictureOverride()
                            draft = playback.picture
                        }
                    }
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 7) {
                field("pictureDeinterlace", $draft.deinterlacing, PicturePreferences.Deinterlacing.allCases) { $0.title }
                field("pictureDecode", $draft.hardware, [true, false]) { $0 ? L10n.text("pictureHardware") : "Software" }
                field("pictureAspect", $draft.aspect, PicturePreferences.Ratio.allCases) { $0.title }
                field("pictureCrop", $draft.crop, PicturePreferences.Ratio.allCases) { $0.title }
            }
            .padding(.top, 13)
            separator.padding(.top, 12)
            HStack {
                Text(L10n.text("pictureDelayTitle"))
                Spacer()
                delayStepper
            }
            .padding(.top, 11)
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("pictureDelayHint"))
                if !draft.hardware { Text(L10n.text("pictureDecoderHint")) }
                if draft.crop != .original { Text(L10n.text("pictureCropHint")) }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(PlayerDialogStyle.note)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
            separator.padding(.vertical, 11)
            Button { draft = .init() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                    Text(L10n.text("pictureReset"))
                }
                .fontWeight(.medium)
                .foregroundStyle(PlayerDialogStyle.accent)
                .frame(minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 14)
        .padding(.top, 12).padding(.bottom, 13)
    }

    private var separator: some View {
        Rectangle().fill(PlayerDialogStyle.rule).frame(height: 1)
    }

    private func field<Value: Hashable>(_ key: String, _ selection: Binding<Value>, _ values: [Value],
                                        title: @escaping (Value) -> String) -> some View {
        GridRow {
            Text(L10n.text(key))
                .frame(minWidth: 104, alignment: .leading)
            Menu {
                Picker(L10n.text(key), selection: selection) {
                    ForEach(values, id: \.self) { value in Text(title(value)).tag(value) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Text(title(selection.wrappedValue))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PlayerDialogStyle.note)
                }
                .padding(.leading, 8).padding(.trailing, 6)
                .frame(maxWidth: .infinity, minHeight: 26)
                .contentShape(Rectangle())
                .background(fieldBackground)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            .accessibilityLabel(L10n.text(key))
            .accessibilityValue(title(selection.wrappedValue))
            .help(title(selection.wrappedValue))
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(PlayerDialogStyle.field)
            .stroke(PlayerDialogStyle.fieldBorder, lineWidth: 1)
    }

    private var delayStepper: some View {
        HStack(spacing: 0) {
            delayButton(-50)
            Text(verbatim: String(format: draft.delay > 0 ? "+%d ms" : "%d ms", draft.delay))
                .monospacedDigit()
                .frame(minWidth: 70)
                .accessibilityLabel(L10n.text("pictureDelay", String(draft.delay)))
                .overlay(alignment: .leading) { Rectangle().fill(PlayerDialogStyle.rule).frame(width: 1) }
                .overlay(alignment: .trailing) { Rectangle().fill(PlayerDialogStyle.rule).frame(width: 1) }
            delayButton(50)
        }
        .background(fieldBackground)
    }

    private func delayButton(_ delta: Int) -> some View {
        Button {
            draft.delay = min(5000, max(-5000, draft.delay + delta))
        } label: {
            Image(systemName: delta < 0 ? "minus" : "plus")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 27, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(delta < 0 ? draft.delay <= -5000 : draft.delay >= 5000)
        .accessibilityLabel(L10n.text(delta < 0 ? "pictureDelayLess" : "pictureDelayMore"))
    }
}
