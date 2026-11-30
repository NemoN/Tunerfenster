import Foundation

enum AppInfo {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    static let userAgent = "Tunerfenster/\(version)"
    static let repositoryURL = URL(string: "https://github.com/NemoN/Tunerfenster")!
}
