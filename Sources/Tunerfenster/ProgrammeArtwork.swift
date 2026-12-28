import SwiftUI

struct ProgrammeArtwork: View {
    let api: API?
    let references: [String]
    var detail: String? = nil
    var hasHeading = false
    @AppStorage(TitlePictureStyle.key) private var style = TitlePictureStyle.card
    @State private var loaded: (request: Request, image: CGImage)?

    private struct Request: Equatable {
        let api: API
        let references: [String]
    }

    var body: some View {
        let request = api.flatMap { references.isEmpty || (hasHeading && style == .wide) ? nil : Request(api: $0, references: references) }
        let image = loaded?.request == request ? loaded?.image : nil
        ZStack(alignment: .leading) {
            if let image, let detail, !detail.isEmpty {
                IllustratedProgrammeText(image: image, text: detail)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let image {
                Image(image, scale: 1, label: Text(L10n.text("programmeImage")))
                    .resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: 440, maxHeight: 200, alignment: .leading)
            } else if let detail {
                Text(detail).font(.system(size: 14)).lineSpacing(2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: request) {
            guard let request else { loaded = nil; return }
            let image = await request.api.programmeImage(for: request.references)
            guard !Task.isCancelled else { return }
            loaded = image.map { (request, $0) }
        }
    }
}
