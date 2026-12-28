import SwiftUI

enum BrowserListStyle: String, CaseIterable {
    case automatic = "browserAutomatic", compact = "browserCompact", detailed = "browserDetailed"
    static let key = "browserListStyle"

    func compact(width: CGFloat, height: CGFloat, minimumWidth: CGFloat = 340) -> Bool {
        switch self {
        case .automatic: return width < minimumWidth || height < 400
        case .compact: return true
        case .detailed: return false
        }
    }
}

enum TitlePictureStyle: String, CaseIterable {
    case card = "pictureCard", wide = "pictureWide"
    static let key = "titlePictureStyle"
}

struct BrowserAppearanceSettings: View {
    @AppStorage(BrowserListStyle.key) private var rows = BrowserListStyle.automatic
    @AppStorage(TitlePictureStyle.key) private var pictures = TitlePictureStyle.card

    var body: some View {
        Form {
            Picker(L10n.text("browserListStyle"), selection: $rows) {
                ForEach(BrowserListStyle.allCases, id: \.self) { Text(L10n.text($0.rawValue)).tag($0) }
            }
            Picker(L10n.text("titlePictureStyle"), selection: $pictures) {
                ForEach(TitlePictureStyle.allCases, id: \.self) { Text(L10n.text($0.rawValue)).tag($0) }
            }
        }
    }
}

private struct ArtworkRequest: Equatable {
    let api: API?
    let references: [String]
}

private struct LoadedPicture<Content: View>: View {
    let api: API?
    let references: [String]
    @ViewBuilder let content: (CGImage?) -> Content
    @State private var result: (request: ArtworkRequest, image: CGImage)?

    var body: some View {
        let request = ArtworkRequest(api: api, references: references)
        content(result?.request == request ? result?.image : nil)
            .task(id: request) {
                guard let api, !references.isEmpty else { result = nil; return }
                let image = await api.programmeImage(for: references)
                guard !Task.isCancelled else { return }
                result = image.map { (request, $0) }
            }
    }
}

struct ProgrammeThumbnail: View {
    let api: API?
    let references: [String]
    var width: CGFloat = 72

    var body: some View {
        LoadedPicture(api: api, references: references) { image in
            ZStack {
                Rectangle().fill(.secondary.opacity(0.09))
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "tv").foregroundStyle(.secondary)
                }
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }.accessibilityHidden(true)
    }
}

/// The caption determines the minimum height even in a very narrow inspector.
struct ProgrammeHeading<Content: View>: View {
    let api: API?
    let references: [String]
    @ViewBuilder let content: () -> Content
    @AppStorage(TitlePictureStyle.key) private var style = TitlePictureStyle.card

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if style == .wide, !references.isEmpty {
            LoadedPicture(api: api, references: references) { image in
                if let image {
                    PictureCaption(image: image, separate: reduceTransparency || contrast == .increased, content: content)
                } else { content() }
            }
        } else { content() }
    }
}

struct PictureCaption<Content: View>: View {
    let image: CGImage
    let separate: Bool
    @ViewBuilder let content: () -> Content

    private var picture: some View {
        GeometryReader { proxy in
            Image(decorative: image, scale: 1).resizable().scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if separate {
                picture.frame(height: 130)
                content().fixedSize(horizontal: false, vertical: true)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(WorkspacePalette.chrome)
            } else {
                content()
                    .environment(\.colorScheme, .dark)
                    .foregroundStyle(.white, .white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background { VideoControlsBackground(edge: .bottom) }
                    .frame(minHeight: 178, alignment: .bottomLeading)
                    .background { picture }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct RecordingRowPicture: View {
    let monitor: Monitor?
    let item: SavedRecording
    let compact: Bool
    var body: some View {
        if !compact && !item.imageReferences.isEmpty {
            ProgrammeThumbnail(api: monitor?.connected == true ? monitor?.programmeAPI : nil, references: item.imageReferences)
        } else if let monitor, let channel = RecordingChannel.resolve(item, channels: monitor.channels) {
            WorkspaceChannelLogo(monitor: monitor, channel: channel, fallbackSymbol: "tv")
                .frame(width: compact ? 33 : 72, height: compact ? 20 : 40).accessibilityHidden(true)
        } else {
            Image(systemName: "film").foregroundStyle(.secondary)
                .frame(width: compact ? 33 : 72, height: compact ? 20 : 40).accessibilityHidden(true)
        }
    }
}

/// Only visible channel lists request live metadata. All rows share the
/// server's now query, including in an auxiliary TV window or drawer.
extension View {
    func liveListings(api: API?, language: AppLanguage, events: Binding<[String: Programme]>) -> some View {
        task(id: LiveListingRequest(api: api, language: language)) {
            events.wrappedValue = [:]
            guard let api else { return }
            while !Task.isCancelled {
                let query = GuideQuery(day: Date(), nowOnly: true)
                if let result = try? await api.guideEvents(query: query, language: language) {
                    guard !Task.isCancelled else { return }
                    events.wrappedValue = Programme.currentByChannel(result, at: Date())
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}

private struct LiveListingRequest: Equatable {
    let api: API?
    let language: AppLanguage
}
