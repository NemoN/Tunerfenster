import Foundation
import ImageIO

/// Each TVHeadend connection keeps its own decoded thumbnails.
final class ProgrammeImages {
    private let thumbnails = NSCache<NSURL, CGImage>()
    private static let providerSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 12
        return URLSession(configuration: configuration)
    }()

    init() {
        thumbnails.totalCostLimit = 16 * 1024 * 1024
    }

    static func references(_ candidates: String?...) -> [String] {
        var seen = Set<String>()
        return candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func providerURL(for reference: String) -> URL? {
        guard let url = URL(string: reference), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    func load(_ references: [String], serverURL: (String) -> URL?,
              serverDownload: (URL) async throws -> (URL, URLResponse)) async -> CGImage? {
        for reference in references {
            guard !Task.isCancelled else { return nil }
            let local = serverURL(reference)
            guard let url = local ?? Self.providerURL(for: reference) else { continue }
            if let cached = thumbnails.object(forKey: url as NSURL) { return cached }
            do {
                let (file, response): (URL, URLResponse)
                if local != nil {
                    (file, response) = try await serverDownload(url)
                } else {
                    (file, response) = try await Self.providerSession.download(from: url)
                }
                defer { try? FileManager.default.removeItem(at: file) }
                guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200,
                      let image = Self.thumbnail(at: file) else { continue }
                thumbnails.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
                return image
            } catch { continue }
        }
        return nil
    }

    static func thumbnail(at file: URL) -> CGImage? {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...10_000_000).contains(size),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 960,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
