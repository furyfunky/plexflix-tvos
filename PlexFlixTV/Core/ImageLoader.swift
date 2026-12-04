import SwiftUI
import UIKit
import ImageIO

// MARK: - High-Performance Memory + Disk Image Cache for 60fps tvOS Scrolling

final class PFImageCache {
    static let shared = PFImageCache()

    private let memCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 450
        c.totalCostLimit = 140 * 1024 * 1024 // 140 MB decoded posters/backdrops on Apple TV 4K
        return c
    }()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 40 * 1024 * 1024, diskCapacity: 260 * 1024 * 1024)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.timeoutIntervalForRequest = 14
        return URLSession(configuration: cfg)
    }()

    func cachedImage(for key: String) -> UIImage? {
        memCache.object(forKey: key as NSString)
    }

    func loadImage(from url: URL, maxPixelSize: CGFloat = 0) async -> UIImage? {
        let key = maxPixelSize > 0 ? "\(url.absoluteString)#\(Int(maxPixelSize))" : url.absoluteString
        if let hit = memCache.object(forKey: key as NSString) {
            return hit
        }
        do {
            let (data, res) = try await session.data(from: url)
            if let http = res as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            let image: UIImage?
            if maxPixelSize > 0 {
                image = Self.downsample(data: data, maxPixelSize: maxPixelSize) ?? UIImage(data: data)
            } else {
                image = UIImage(data: data)
            }
            if let image {
                let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                memCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
            }
            return image
        } catch {
            return nil
        }
    }

    private static func downsample(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct CachedAsyncImage<Placeholder: View>: View {
    let urlString: String?
    var maxPixelSize: CGFloat = 0
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loadedKey: String = ""

    var body: some View {
        let resolvedURL = APIClient.shared.resolveURL(urlString)
        let key = resolvedURL.map { maxPixelSize > 0 ? "\($0.absoluteString)#\(Int(maxPixelSize))" : $0.absoluteString } ?? ""

        Group {
            if let img = image ?? (key.isEmpty ? nil : PFImageCache.shared.cachedImage(for: key)) {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: key) {
            guard !key.isEmpty, let url = resolvedURL else {
                image = nil
                return
            }
            if let cached = PFImageCache.shared.cachedImage(for: key) {
                image = cached
                loadedKey = key
                return
            }
            if loadedKey != key {
                image = nil
            }
            let fetched = await PFImageCache.shared.loadImage(from: url, maxPixelSize: maxPixelSize)
            if !Task.isCancelled {
                image = fetched
                loadedKey = key
            }
        }
    }
}
