import AppKit
import SwiftUI

struct AboutView: View {
    @ObservedObject private var language = LanguageStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tunerfenster").font(.title.bold())
                    Text(AppInfo.build.map { L10n.text("aboutVersion", AppInfo.version, $0) }
                         ?? L10n.text("installedVersion", AppInfo.version))
                        .font(.callout).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18).background(WorkspacePalette.chrome)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.text("aboutDescription")).fixedSize(horizontal: false, vertical: true)
                Text(L10n.text("aboutComponents"))
                    .font(.callout).foregroundStyle(Color(nsColor: WorkspacePalette.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Link(destination: AppInfo.repositoryURL) {
                        Label(L10n.text("aboutGitHub"), systemImage: "arrow.up.right.square")
                    }.buttonStyle(WorkspaceButtonStyle(prominent: true))
                    if let notices = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt", subdirectory: "Licenses") {
                        Button(L10n.text("aboutLicenses")) {
                            NSWorkspace.shared.activateFileViewerSelecting([notices])
                        }.buttonStyle(WorkspaceButtonStyle())
                    }
                }
            }.padding(18)
        }
        .frame(width: 410, alignment: .leading)
        .foregroundStyle(Color(nsColor: WorkspacePalette.ink))
        .background(Color(nsColor: WorkspacePalette.canvas))
    }
}
