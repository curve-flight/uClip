import CryptoKit
import Foundation

public struct ReleaseAsset: Sendable, Equatable {
    public let name: String
    public let downloadURL: URL
    public let size: Int64

    public init(name: String, downloadURL: URL, size: Int64) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
    }
}

public struct ReleaseInfo: Sendable, Equatable {
    public let tagName: String
    public let version: String
    public let releaseName: String
    public let notes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let dmgAsset: ReleaseAsset?
    public let sha256Asset: ReleaseAsset?

    public init(
        tagName: String,
        version: String,
        releaseName: String,
        notes: String,
        htmlURL: URL,
        publishedAt: Date?,
        dmgAsset: ReleaseAsset?,
        sha256Asset: ReleaseAsset?
    ) {
        self.tagName = tagName
        self.version = version
        self.releaseName = releaseName
        self.notes = notes
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.dmgAsset = dmgAsset
        self.sha256Asset = sha256Asset
    }
}

public enum UpdateCheckError: Error, LocalizedError, Sendable {
    case invalidResponse
    case invalidReleasePayload
    case noStableRelease
    case checksumMismatch(expected: String, actual: String)
    case unreadableFile

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "无法解析版本更新响应"
        case .invalidReleasePayload:
            return "发布信息格式无效"
        case .noStableRelease:
            return "暂未找到正式发布版本"
        case .checksumMismatch:
            return "安装包 SHA-256 校验失败，文件可能已损坏或被篡改"
        case .unreadableFile:
            return "无法读取已下载的安装包文件"
        }
    }
}

public enum UpdateChecker {
    public static let defaultRepoOwner = "curve-flight"
    public static let defaultRepoName = "uClip"

    public static var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(defaultRepoOwner)/\(defaultRepoName)/releases/latest")!
    }

    public static var releasesPageURL: URL {
        URL(string: "https://github.com/\(defaultRepoOwner)/\(defaultRepoName)/releases")!
    }

    public static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "universal"
        #endif
    }

    /// Normalizes a version/tag string such as "v1.2.3" -> "1.2.3".
    public static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        return s
    }

    /// Compares semantic versions (e.g. "1.10.0" > "1.2.0", "1.1.0" > "1.1.0-beta.1").
    public static func isVersion(_ latest: String, newerThan current: String) -> Bool {
        let a = parseVersion(latest)
        let b = parseVersion(current)

        let maxCount = max(a.numbers.count, b.numbers.count)
        for i in 0..<maxCount {
            let av = i < a.numbers.count ? a.numbers[i] : 0
            let bv = i < b.numbers.count ? b.numbers[i] : 0
            if av != bv {
                return av > bv
            }
        }

        // Same numeric core: stable (no prerelease) is newer than prerelease.
        switch (a.prerelease, b.prerelease) {
        case (nil, .some):
            return true
        case (.some, nil), (nil, nil):
            return false
        case (.some(let ap), .some(let bp)):
            return ap.localizedStandardCompare(bp) == .orderedDescending
        }
    }

    /// Parses GitHub `/releases/latest` JSON payload and picks the best DMG + SHA-256 asset for `arch`.
    public static func parseGitHubRelease(data: Data, arch: String = currentArchitecture) throws -> ReleaseInfo {
        struct RawAsset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64
        }
        struct RawRelease: Decodable {
            let tag_name: String
            let name: String?
            let body: String?
            let html_url: String
            let published_at: String?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [RawAsset]?
        }

        let decoder = JSONDecoder()
        guard let raw = try? decoder.decode(RawRelease.self, from: data) else {
            throw UpdateCheckError.invalidReleasePayload
        }
        if raw.draft == true || raw.prerelease == true {
            throw UpdateCheckError.noStableRelease
        }
        guard let htmlURL = URL(string: raw.html_url) else {
            throw UpdateCheckError.invalidReleasePayload
        }

        let assets: [ReleaseAsset] = (raw.assets ?? []).compactMap { asset in
            guard let url = URL(string: asset.browser_download_url) else { return nil }
            return ReleaseAsset(name: asset.name, downloadURL: url, size: asset.size)
        }
        let picked = selectAssets(from: assets, arch: arch)

        let version = normalizeVersion(raw.tag_name)
        let releaseName = (raw.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "uClip \(raw.tag_name)"
        let notes = (raw.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let iso = ISO8601DateFormatter()
        let publishedAt = raw.published_at.flatMap { iso.date(from: $0) }

        return ReleaseInfo(
            tagName: raw.tag_name,
            version: version,
            releaseName: releaseName,
            notes: notes,
            htmlURL: htmlURL,
            publishedAt: publishedAt,
            dmgAsset: picked.dmg,
            sha256Asset: picked.sha256
        )
    }

    /// Picks the best macOS DMG asset for the given architecture (exact arch -> universal -> any .dmg)
    /// along with its matching `.sha256` sidecar file if published.
    public static func selectAssets(
        from assets: [ReleaseAsset],
        arch: String = currentArchitecture
    ) -> (dmg: ReleaseAsset?, sha256: ReleaseAsset?) {
        let dmgAssets = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        let archLower = arch.lowercased()

        let preferredDMG =
            dmgAssets.first(where: { $0.name.lowercased().contains("macos-\(archLower).dmg") })
            ?? dmgAssets.first(where: { $0.name.lowercased().contains(archLower) })
            ?? dmgAssets.first(where: { $0.name.lowercased().contains("universal") })
            ?? dmgAssets.first

        guard let dmg = preferredDMG else {
            return (nil, nil)
        }

        let expectedShaName = "\(dmg.name).sha256".lowercased()
        let shaAsset = assets.first(where: { $0.name.lowercased() == expectedShaName })
        return (dmg, shaAsset)
    }

    /// Parses standard `shasum -a 256` text ("<64-hex>  filename.dmg") into lowercase 64-char hex.
    public static func parseExpectedSHA256(from text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let token = line
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isWhitespace)
                .first
                .map(String.init)?
                .lowercased()
            if let token,
               token.count == 64,
               token.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) {
                return token
            }
        }
        return nil
    }

    /// Computes a streaming SHA-256 digest of a file without loading it all into memory.
    public static func computeFileSHA256(at fileURL: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            throw UpdateCheckError.unreadableFile
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1024 * 1024 // 1 MB
        while true {
            let chunk: Data? = autoreleasepool {
                try? handle.read(upToCount: chunkSize)
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Verifies that the file at `fileURL` matches `expectedHex` (case-insensitive).
    public static func verifyFileSHA256(at fileURL: URL, expectedHex: String) throws {
        let normalizedExpected = expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let actual = try computeFileSHA256(at: fileURL)
        if actual != normalizedExpected {
            throw UpdateCheckError.checksumMismatch(expected: normalizedExpected, actual: actual)
        }
    }

    private static func parseVersion(_ raw: String) -> (numbers: [Int], prerelease: String?) {
        let clean = normalizeVersion(raw)
        let parts = clean.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = String(parts[0])
        let pre = parts.count > 1 ? String(parts[1]) : nil

        let nums = core.split(separator: ".").map { segment -> Int in
            let digits = segment.prefix(while: \.isNumber)
            return Int(digits) ?? 0
        }
        return (nums, pre)
    }
}
