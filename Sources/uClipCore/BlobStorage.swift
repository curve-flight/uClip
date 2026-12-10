import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct SavedImageBlob: Sendable {
    public let blobRelPath: String
    public let thumbRelPath: String?
    public let width: Int
    public let height: Int
    public let byteSize: Int
}

public final class BlobStorage: @unchecked Sendable {
    public let baseDirectory: URL
    private let blobsDirectory: URL
    private let thumbsDirectory: URL
    private let fileManager = FileManager.default
    private let lock = NSLock()

    public init(baseDirectory: URL) throws {
        self.baseDirectory = baseDirectory
        self.blobsDirectory = baseDirectory.appendingPathComponent("blobs", isDirectory: true)
        self.thumbsDirectory = baseDirectory.appendingPathComponent("thumbs", isDirectory: true)
        try fileManager.createDirectory(at: blobsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: thumbsDirectory, withIntermediateDirectories: true)
    }

    public func fullURL(for relativePath: String) -> URL {
        baseDirectory.appendingPathComponent(relativePath)
    }

    /// Saves normalized PNG data and generates a lightweight thumbnail using ImageIO (thread-safe).
    public func saveImage(rawImageData: Data, contentHash: String, maxThumbDimension: Int = 240) throws -> SavedImageBlob {
        lock.lock()
        defer { lock.unlock() }

        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(rawImageData as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw NSError(domain: "uClip.BlobStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid image data"])
            }

            let width = cgImage.width
            let height = cgImage.height

            let prefix = String(contentHash.prefix(24))
            let blobRel = "blobs/\(prefix).png"
            let thumbRel = "thumbs/\(prefix)_thumb.png"
            let blobURL = baseDirectory.appendingPathComponent(blobRel)
            let thumbURL = baseDirectory.appendingPathComponent(thumbRel)

            let pngData: Data
            if let encoded = encodePNG(cgImage) {
                pngData = encoded
            } else {
                pngData = rawImageData
            }

            if !fileManager.fileExists(atPath: blobURL.path) {
                try pngData.write(to: blobURL, options: .atomic)
            }

            var finalThumbRel: String? = nil
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxThumbDimension,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let thumbImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary),
               let thumbData = encodePNG(thumbImage) {
                if !fileManager.fileExists(atPath: thumbURL.path) {
                    try? thumbData.write(to: thumbURL, options: .atomic)
                }
                finalThumbRel = thumbRel
            }

            return SavedImageBlob(
                blobRelPath: blobRel,
                thumbRelPath: finalThumbRel,
                width: width,
                height: height,
                byteSize: pngData.count
            )
        }
    }

    public func removeFiles(blobPath: String?, thumbPath: String?) {
        lock.lock()
        defer { lock.unlock() }

        if let blobPath {
            try? fileManager.removeItem(at: baseDirectory.appendingPathComponent(blobPath))
        }
        if let thumbPath {
            try? fileManager.removeItem(at: baseDirectory.appendingPathComponent(thumbPath))
        }
    }

    public func removeFiles(_ list: [RemovedBlobPaths]) {
        for entry in list {
            removeFiles(blobPath: entry.blobPath, thumbPath: entry.thumbPath)
        }
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }

        for dir in [blobsDirectory, thumbsDirectory] {
            if let contents = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for url in contents {
                    try? fileManager.removeItem(at: url)
                }
            }
        }
    }

    public func totalDiskUsageBytes() -> Int64 {
        lock.lock()
        defer { lock.unlock() }

        var total: Int64 = 0
        for dir in [blobsDirectory, thumbsDirectory] {
            if let enumerator = fileManager.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let url as URL in enumerator {
                    if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                       let size = values.fileSize {
                        total += Int64(size)
                    }
                }
            }
        }
        return total
    }

    private func encodePNG(_ image: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }
}
