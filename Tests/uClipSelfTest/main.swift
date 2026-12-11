import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import uClipCore

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String = "", line: Int = #line) throws {
    if a != b {
        throw TestFailure(description: "Line \(line): Expected \(a) == \(b) \(msg)")
    }
}

func assertTrue(_ cond: Bool, _ msg: String = "", line: Int = #line) throws {
    if !cond {
        throw TestFailure(description: "Line \(line): Assertion failed \(msg)")
    }
}

func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("uClipSelfTest_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeSamplePNG(width: Int = 64, height: Int = 48) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw TestFailure(description: "Failed to create CGContext")
    }
    ctx.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let cgImage = ctx.makeImage()!

    let mutable = NSMutableData()
    let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImage, nil)
    CGImageDestinationFinalize(dest)
    return mutable as Data
}

func runTest(_ name: String, _ body: () throws -> Void) -> Bool {
    do {
        try body()
        print("  [PASS] \(name)")
        return true
    } catch {
        print("  [FAIL] \(name): \(error)")
        return false
    }
}

print("Running uClipCore self-tests...")
var passed = 0
var failed = 0

@MainActor
func record(_ ok: Bool) {
    if ok { passed += 1 } else { failed += 1 }
}

record(runTest("ContentAnalyzer color & URL parsing") {
    let hex6 = ContentAnalyzer.parseColor(from: "#3B82F6")
    try assertTrue(hex6 != nil, "hex6")
    try assertTrue(abs((hex6?.red ?? 0) - 0x3B / 255.0) < 0.001, "hex6 red")

    let hex3 = ContentAnalyzer.parseColor(from: "#fff")
    try assertEqual(hex3, RGBAValue(red: 1, green: 1, blue: 1, alpha: 1), "hex3")

    let rgba = ContentAnalyzer.parseColor(from: "rgba(255, 0, 128, 0.5)")
    try assertTrue(rgba != nil, "rgba")
    try assertTrue(abs((rgba?.alpha ?? 0) - 0.5) < 0.001, "rgba alpha")

    try assertTrue(ContentAnalyzer.parseColor(from: "not a color") == nil)
    try assertEqual(ContentAnalyzer.parseURL(from: "https://github.com/apple/swift")?.host, "github.com")
    try assertTrue(ContentAnalyzer.parseURL(from: "hello https://github.com") == nil)
    try assertTrue(ContentAnalyzer.parseURL(from: "file:///tmp/a.txt") == nil)
})

record(runTest("SQLiteStore upsert deduplication, pin ordering, and CJK search") {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = try SQLiteStore(dbURL: dir.appendingPathComponent("test.db"))
    let t1 = Date(timeIntervalSince1970: 1_700_000_000)
    let t2 = Date(timeIntervalSince1970: 1_700_000_100)
    let t3 = Date(timeIntervalSince1970: 1_700_000_200)

    let first = try store.upsert(
        NewClipDraft(
            type: .text,
            contentHash: ContentAnalyzer.sha256Hex("text:你好世界 Swift 原生剪贴板"),
            plainText: "你好世界 Swift 原生剪贴板",
            sourceAppName: "Notes"
        ),
        timestamp: t1
    )
    try assertTrue(first.isNew)

    let second = try store.upsert(
        NewClipDraft(
            type: .file,
            contentHash: ContentAnalyzer.sha256Hex("file:/tmp/report_2026.pdf"),
            plainText: "/tmp/report_2026.pdf",
            filePaths: ["/tmp/report_2026.pdf"],
            sourceAppName: "Finder"
        ),
        timestamp: t2
    )
    try assertTrue(second.isNew)

    let dup = try store.upsert(
        NewClipDraft(
            type: .text,
            contentHash: ContentAnalyzer.sha256Hex("text:你好世界 Swift 原生剪贴板"),
            plainText: "你好世界 Swift 原生剪贴板",
            sourceAppName: "Safari"
        ),
        timestamp: t3
    )
    try assertTrue(!dup.isNew)
    try assertEqual(dup.item.id, first.item.id)
    try assertEqual(try store.countItems(filter: .all), 2)

    let all = try store.fetchItems(filter: .all)
    try assertEqual(all.first?.id, first.item.id)

    try store.setPinned(id: second.item.id, isPinned: true)
    let pinnedOrder = try store.fetchItems(filter: .all)
    try assertEqual(pinnedOrder.first?.id, second.item.id)

    let cjkHits = try store.fetchItems(filter: .all, query: "原生 Swift")
    try assertEqual(cjkHits.count, 1)
    try assertEqual(cjkHits.first?.id, first.item.id)

    let fileHits = try store.fetchItems(filter: .file, query: "report")
    try assertEqual(fileHits.count, 1)
})

record(runTest("OCR search, favorite pruning protection, text editing, and blob cleanup") {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let blobs = try BlobStorage(baseDirectory: dir)
    let store = try SQLiteStore(dbURL: dir.appendingPathComponent("test.db"))

    let png = try makeSamplePNG(width: 64, height: 48)
    let saved = try blobs.saveImage(rawImageData: png, contentHash: ContentAnalyzer.sha256Hex(png))
    try assertEqual(saved.width, 64)
    try assertEqual(saved.height, 48)
    try assertTrue(FileManager.default.fileExists(atPath: blobs.fullURL(for: saved.blobRelPath).path))

    let imgRecord = try store.upsert(
        NewClipDraft(
            type: .image,
            contentHash: "img:1",
            plainText: "",
            blobPath: saved.blobRelPath,
            thumbPath: saved.thumbRelPath,
            imageWidth: saved.width,
            imageHeight: saved.height,
            byteSize: saved.byteSize
        ),
        timestamp: Date(timeIntervalSince1970: 1_700_000_000)
    ).item

    try store.updateOCRText(id: imgRecord.id, ocrText: "架构设计评审会议纪要")
    let ocrHits = try store.fetchItems(filter: .image, query: "评审会议")
    try assertEqual(ocrHits.count, 1)
    try assertEqual(ocrHits.first?.id, imgRecord.id)

    let fav = try store.upsert(
        NewClipDraft(type: .text, contentHash: "fav", plainText: "重要收藏"),
        timestamp: Date(timeIntervalSince1970: 1_600_000_000)
    ).item
    try store.setFavorite(id: fav.id, isFavorite: true)

    try store.updatePlainText(id: fav.id, newText: "修改后的重要收藏")
    let edited = try store.fetchItem(id: fav.id)
    try assertEqual(edited?.plainText, "修改后的重要收藏")

    for i in 1...3 {
        _ = try store.upsert(
            NewClipDraft(type: .text, contentHash: "t\(i)", plainText: "文本 \(i)"),
            timestamp: Date(timeIntervalSince1970: 1_700_000_100 + Double(i * 10))
        )
    }

    let removedBlobs = try store.pruneIfNeeded(maxCount: 2, retentionDays: 0)
    try assertEqual(removedBlobs.count, 1)
    blobs.removeFiles(removedBlobs)
    try assertTrue(!FileManager.default.fileExists(atPath: blobs.fullURL(for: saved.blobRelPath).path))

    let remaining = try store.fetchItems(filter: .all)
    try assertEqual(remaining.count, 3)
    try assertTrue(remaining.contains(where: { $0.id == fav.id }))
})

record(runTest("Lazy rich-text payload loading and SQLite memory release") {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = try SQLiteStore(dbURL: dir.appendingPathComponent("rich.db"))
    let rtf = Data("{\\rtf1\\ansi Hello}".utf8)
    let html = Data("<b>Hello</b>".utf8)

    let inserted = try store.upsert(
        NewClipDraft(
            type: .text,
            contentHash: ContentAnalyzer.sha256Hex("text:Hello"),
            plainText: "Hello",
            rtfData: rtf,
            htmlData: html,
            byteSize: 5
        )
    ).item

    let listItems = try store.fetchItems(filter: .text)
    try assertEqual(listItems.count, 1)
    try assertTrue(listItems[0].hasRichFormatting, "hasRichFormatting should stay true")
    try assertTrue(listItems[0].rtfData == nil, "list fetch should omit rtfData blob")
    try assertTrue(listItems[0].htmlData == nil, "list fetch should omit htmlData blob")

    let payload = try store.fetchRichPayload(id: inserted.id)
    try assertEqual(payload.rtfData, rtf)
    try assertEqual(payload.htmlData, html)

    store.releaseMemory()
})

record(runTest("UpdateChecker semver, GitHub release asset selection, and SHA-256 verification") {
    try assertTrue(UpdateChecker.isVersion("v1.0.1", newerThan: "1.0.0"))
    try assertTrue(UpdateChecker.isVersion("1.10.0", newerThan: "1.2.0"))
    try assertTrue(UpdateChecker.isVersion("1.1.0", newerThan: "1.1.0-beta.1"))
    try assertTrue(!UpdateChecker.isVersion("1.0.0", newerThan: "1.0"))
    try assertTrue(!UpdateChecker.isVersion("1.0.0-rc.1", newerThan: "1.0.0"))

    let releaseJSON = """
    {
      "tag_name": "v1.2.0",
      "name": "uClip v1.2.0",
      "body": "- Ultra-thin scrollbar\\n- Glass effect toggle",
      "html_url": "https://github.com/curve-flight/uClip/releases/tag/v1.2.0",
      "published_at": "2026-12-11T02:00:00Z",
      "draft": false,
      "prerelease": false,
      "assets": [
        {
          "name": "uClip-v1.2.0-macos-arm64.dmg",
          "browser_download_url": "https://example.com/uClip-v1.2.0-macos-arm64.dmg",
          "size": 3145728
        },
        {
          "name": "uClip-v1.2.0-macos-arm64.dmg.sha256",
          "browser_download_url": "https://example.com/uClip-v1.2.0-macos-arm64.dmg.sha256",
          "size": 96
        },
        {
          "name": "uClip-v1.2.0-macos-x86_64.dmg",
          "browser_download_url": "https://example.com/uClip-v1.2.0-macos-x86_64.dmg",
          "size": 3245728
        },
        {
          "name": "uClip-v1.2.0-macos-x86_64.dmg.sha256",
          "browser_download_url": "https://example.com/uClip-v1.2.0-macos-x86_64.dmg.sha256",
          "size": 97
        }
      ]
    }
    """

    let armRelease = try UpdateChecker.parseGitHubRelease(data: Data(releaseJSON.utf8), arch: "arm64")
    try assertEqual(armRelease.version, "1.2.0")
    try assertEqual(armRelease.dmgAsset?.name, "uClip-v1.2.0-macos-arm64.dmg")
    try assertEqual(armRelease.sha256Asset?.name, "uClip-v1.2.0-macos-arm64.dmg.sha256")

    let x86Release = try UpdateChecker.parseGitHubRelease(data: Data(releaseJSON.utf8), arch: "x86_64")
    try assertEqual(x86Release.dmgAsset?.name, "uClip-v1.2.0-macos-x86_64.dmg")
    try assertEqual(x86Release.sha256Asset?.name, "uClip-v1.2.0-macos-x86_64.dmg.sha256")

    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sampleFile = dir.appendingPathComponent("sample.dmg")
    try Data("uClip release binary payload".utf8).write(to: sampleFile)

    let digest = try UpdateChecker.computeFileSHA256(at: sampleFile)
    let shasumText = "\(digest)  uClip-v1.2.0-macos-arm64.dmg\n"
    let parsedHex = UpdateChecker.parseExpectedSHA256(from: shasumText)
    try assertEqual(parsedHex, digest)
    try UpdateChecker.verifyFileSHA256(at: sampleFile, expectedHex: digest)

    var mismatchCaught = false
    do {
        try UpdateChecker.verifyFileSHA256(at: sampleFile, expectedHex: String(repeating: "0", count: 64))
    } catch {
        mismatchCaught = true
    }
    try assertTrue(mismatchCaught, "Expected checksum mismatch error")

    // Verify legacy settings JSON still decodes with new defaults intact
    let legacySettings = try JSONDecoder().decode(AppSettings.self, from: Data("{\"maxHistoryCount\": 500}".utf8))
    try assertEqual(legacySettings.maxHistoryCount, 500)
    try assertEqual(legacySettings.enableGlassEffect, true)
    try assertEqual(legacySettings.autoCheckUpdates, true)
    try assertTrue(legacySettings.skippedUpdateVersion == nil)

    // Verify hdiutil plist mount point parsing
    let samplePlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>system-entities</key>
        <array>
            <dict>
                <key>dev-entry</key>
                <string>/dev/disk4</string>
            </dict>
            <dict>
                <key>dev-entry</key>
                <string>/dev/disk4s1</string>
                <key>mount-point</key>
                <string>/Volumes/uClip 1.0.4</string>
            </dict>
        </array>
    </dict>
    </plist>
    """
    let parsedMount = UpdateChecker.parseMountPoint(fromHdiutilPlistData: Data(samplePlist.utf8))
    try assertEqual(parsedMount?.path, "/Volumes/uClip 1.0.4")

    // Verify in-place install destination validation
    let validDest = UpdateChecker.resolveInstallDestination(
        currentBundleURL: URL(fileURLWithPath: "/Applications/uClip.app"),
        isWritable: { _ in true }
    )
    try assertEqual(validDest?.path, "/Applications/uClip.app")
    try assertTrue(
        UpdateChecker.resolveInstallDestination(
            currentBundleURL: URL(fileURLWithPath: "/Volumes/uClip/uClip.app"),
            isWritable: { _ in true }
        ) == nil,
        "DMG volume app should not be eligible for in-place replacement"
    )
    try assertTrue(
        UpdateChecker.resolveInstallDestination(
            currentBundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/abc/d/uClip.app"),
            isWritable: { _ in true }
        ) == nil,
        "Translocated app should not be eligible for in-place replacement"
    )
    try assertTrue(
        UpdateChecker.resolveInstallDestination(
            currentBundleURL: URL(fileURLWithPath: "/usr/local/bin/uClip"),
            isWritable: { _ in true }
        ) == nil,
        "Non-.app binary should not be eligible for in-place replacement"
    )

    // Verify relaunch swap script escapes special characters and cleans up
    let script = UpdateChecker.buildRelaunchInstallScript(
        oldPID: 4242,
        stagedAppURL: URL(fileURLWithPath: "/Applications/.uClip-update.app"),
        targetAppURL: URL(fileURLWithPath: "/Applications/uClip's.app"),
        cleanupPaths: [URL(fileURLWithPath: "/tmp/uClip-v1.0.4.dmg")]
    )
    try assertTrue(script.contains("OLD_PID=4242"))
    try assertTrue(script.contains("'/Applications/uClip'\\''s.app'"))
    try assertTrue(script.contains("/usr/bin/open \"$TARGET\""))
})

print("Done: \(passed) passed, \(failed) failed.")
if failed > 0 {
    exit(1)
}
