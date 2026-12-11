import AppKit
import Foundation
import Observation
import uClipCore

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(ReleaseInfo)
    case downloading(ReleaseInfo, writtenBytes: Int64, totalBytes: Int64)
    case verifying(ReleaseInfo)
    case installing(ReleaseInfo)
    case downloaded(ReleaseInfo, fileURL: URL, sha256Verified: Bool)
    case failed(String)
}

@MainActor
@Observable
final class UpdateService {
    private static let lastCheckKey = "uClip.lastUpdateCheckTimestamp"
    private static let autoCheckInterval: TimeInterval = 24 * 60 * 60

    var status: UpdateStatus = .idle
    var availableRelease: ReleaseInfo?
    var isBannerDismissed: Bool = false

    @ObservationIgnored private var activeDownloadDelegate: DownloadSessionDelegate?
    @ObservationIgnored private var activeDownloadSession: URLSession?
    @ObservationIgnored private var activeDownloadTask: URLSessionDownloadTask?
    @ObservationIgnored private var autoCheckTask: Task<Void, Never>?

    let currentVersion: String

    init() {
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        self.currentVersion = UpdateChecker.normalizeVersion(bundleVersion ?? "1.0.0")
    }

    var isBusy: Bool {
        switch status {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    var canInstallInPlace: Bool {
        UpdateChecker.resolveInstallDestination(currentBundleURL: Bundle.main.bundleURL) != nil
    }

    /// Delays background check after launch so cold-start latency & idle memory stay untouched.
    func scheduleAutomaticCheckIfNeeded(autoCheckEnabled: Bool, skippedVersion: String?) {
        autoCheckTask?.cancel()
        guard autoCheckEnabled else { return }

        let lastTs = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        if lastTs > 0 && Date().timeIntervalSince1970 - lastTs < Self.autoCheckInterval {
            return
        }

        autoCheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, !Task.isCancelled else { return }
            await self.checkForUpdates(userInitiated: false, skippedVersion: skippedVersion)
        }
    }

    func checkForUpdates(userInitiated: Bool, skippedVersion: String?) async {
        guard !isBusy else { return }
        if userInitiated {
            status = .checking
        }

        let session = makeEphemeralSession(timeout: 15)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: UpdateChecker.latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("uClip/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw UpdateCheckError.invalidResponse
            }

            if http.statusCode == 404 {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
                availableRelease = nil
                if userInitiated {
                    status = .upToDate(currentVersion: currentVersion)
                }
                return
            }

            guard (200...299).contains(http.statusCode) else {
                if http.statusCode == 403 {
                    throw NSError(
                        domain: "uClip.Update",
                        code: 403,
                        userInfo: [NSLocalizedDescriptionKey: "GitHub API 请求频率受限，请稍后再试或前往 Releases 页面查看"]
                    )
                }
                throw NSError(
                    domain: "uClip.Update",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "检查更新失败（HTTP \(http.statusCode)）"]
                )
            }

            let release = try UpdateChecker.parseGitHubRelease(data: data)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)

            if UpdateChecker.isVersion(release.version, newerThan: currentVersion) {
                if !userInitiated,
                   let skipped = skippedVersion,
                   UpdateChecker.normalizeVersion(skipped) == release.version {
                    return
                }
                availableRelease = release
                isBannerDismissed = false
                status = .available(release)
            } else {
                availableRelease = nil
                if userInitiated {
                    status = .upToDate(currentVersion: currentVersion)
                }
            }
        } catch {
            if userInitiated {
                status = .failed(error.localizedDescription)
            }
        }
    }

    func downloadUpdate(_ release: ReleaseInfo) {
        guard let dmgAsset = release.dmgAsset else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }
        cancelDownload(resetStatus: false)

        status = .downloading(release, writtenBytes: 0, totalBytes: dmgAsset.size)

        let delegate = DownloadSessionDelegate(
            onProgress: { [weak self] written, expected in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let total = expected > 0 ? expected : dmgAsset.size
                    self.status = .downloading(release, writtenBytes: written, totalBytes: total)
                }
            },
            onFinished: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.handleDownloadFinished(release: release, asset: dmgAsset, result: result)
                }
            }
        )

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil

        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: dmgAsset.downloadURL)
        request.setValue("uClip/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let task = session.downloadTask(with: request)
        self.activeDownloadDelegate = delegate
        self.activeDownloadSession = session
        self.activeDownloadTask = task
        task.resume()
    }

    func cancelDownload(resetStatus: Bool = true) {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadSession = nil
        activeDownloadDelegate = nil

        if resetStatus {
            if let release = availableRelease {
                status = .available(release)
            } else {
                status = .idle
            }
        }
    }

    func openDownloadedDMG(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openReleasePage(_ release: ReleaseInfo?) {
        NSWorkspace.shared.open(release?.htmlURL ?? UpdateChecker.releasesPageURL)
    }

    // MARK: - Private Helpers

    private func handleDownloadFinished(
        release: ReleaseInfo,
        asset: ReleaseAsset,
        result: Result<URL, Error>
    ) async {
        activeDownloadTask = nil
        activeDownloadSession?.finishTasksAndInvalidate()
        activeDownloadSession = nil
        activeDownloadDelegate = nil

        switch result {
        case .failure(let error):
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                status = .available(release)
            } else {
                status = .failed("下载失败：\(error.localizedDescription)")
            }

        case .success(let stagedFileURL):
            var shouldKeepStagedFile = false
            defer {
                if !shouldKeepStagedFile && FileManager.default.fileExists(atPath: stagedFileURL.path) {
                    try? FileManager.default.removeItem(at: stagedFileURL)
                }
            }

            var sha256Verified = false
            if let shaAsset = release.sha256Asset {
                status = .verifying(release)
                do {
                    let expectedHex = try await fetchExpectedSHA256(from: shaAsset.downloadURL)
                    if let expectedHex {
                        try await Task.detached(priority: .userInitiated) {
                            try UpdateChecker.verifyFileSHA256(at: stagedFileURL, expectedHex: expectedHex)
                        }.value
                        sha256Verified = true
                    }
                } catch {
                    status = .failed(error.localizedDescription)
                    return
                }
            }

            // Prefer seamless in-place replacement when running from a writable .app bundle
            // (avoids browser quarantine re-triggering on every update).
            if let targetAppURL = UpdateChecker.resolveInstallDestination(currentBundleURL: Bundle.main.bundleURL) {
                status = .installing(release)
                let currentPID = ProcessInfo.processInfo.processIdentifier
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try Self.stageAndLaunchInPlaceInstall(
                            dmgURL: stagedFileURL,
                            targetAppURL: targetAppURL,
                            currentPID: currentPID,
                            removeDMGAfterInstall: true
                        )
                    }.value
                    shouldKeepStagedFile = true
                    NSApp.terminate(nil)
                    return
                } catch {
                    // Fall back to saving the verified DMG into ~/Downloads so the user never has to re-download.
                }
            }

            do {
                let destURL = try moveIntoDownloads(from: stagedFileURL, fileName: asset.name)
                status = .downloaded(release, fileURL: destURL, sha256Verified: sha256Verified)
                NSWorkspace.shared.open(destURL)
            } catch {
                status = .failed("保存安装包失败：\(error.localizedDescription)")
            }
        }
    }

    /// Mounts the verified DMG, copies uClip.app alongside `targetAppURL`, verifies its signature,
    /// and spawns a detached swap-and-relaunch script before the caller terminates.
    private nonisolated static func stageAndLaunchInPlaceInstall(
        dmgURL: URL,
        targetAppURL: URL,
        currentPID: Int32,
        removeDMGAfterInstall: Bool
    ) throws {
        let attachResult = try runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noverify", "-plist"]
        )
        guard attachResult.status == 0,
              let mountPoint = UpdateChecker.parseMountPoint(fromHdiutilPlistData: attachResult.stdout) else {
            throw NSError(
                domain: "uClip.Update",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "无法挂载更新镜像"]
            )
        }

        defer {
            _ = try? runProcess(
                executable: "/usr/bin/hdiutil",
                arguments: ["detach", mountPoint.path, "-force"]
            )
        }

        let sourceAppURL = mountPoint.appendingPathComponent("uClip.app", isDirectory: true)
        let executableURL = sourceAppURL.appendingPathComponent("Contents/MacOS/uClip")
        let infoPlistURL = sourceAppURL.appendingPathComponent("Contents/Info.plist")

        guard FileManager.default.isExecutableFile(atPath: executableURL.path),
              let plistData = try? Data(contentsOf: infoPlistURL),
              let info = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              (info["CFBundleIdentifier"] as? String) == "com.uclip.app" else {
            throw NSError(
                domain: "uClip.Update",
                code: 1002,
                userInfo: [NSLocalizedDescriptionKey: "更新镜像中未找到有效的 uClip.app"]
            )
        }

        let parentDir = targetAppURL.deletingLastPathComponent()
        let stagingAppURL = parentDir.appendingPathComponent(".uClip-update-\(UUID().uuidString).app", isDirectory: true)
        var handoffSucceeded = false
        defer {
            if !handoffSucceeded {
                try? FileManager.default.removeItem(at: stagingAppURL)
            }
        }

        let copyResult = try runProcess(
            executable: "/usr/bin/ditto",
            arguments: [sourceAppURL.path, stagingAppURL.path]
        )
        guard copyResult.status == 0 else {
            throw NSError(
                domain: "uClip.Update",
                code: 1003,
                userInfo: [NSLocalizedDescriptionKey: "复制新版本文件失败"]
            )
        }

        let verifyResult = try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", stagingAppURL.path]
        )
        guard verifyResult.status == 0 else {
            throw NSError(
                domain: "uClip.Update",
                code: 1004,
                userInfo: [NSLocalizedDescriptionKey: "新版本签名校验失败"]
            )
        }

        let cleanupPaths = removeDMGAfterInstall ? [dmgURL] : []
        let scriptText = UpdateChecker.buildRelaunchInstallScript(
            oldPID: currentPID,
            stagedAppURL: stagingAppURL,
            targetAppURL: targetAppURL,
            cleanupPaths: cleanupPaths
        )
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("uclip-apply-update-\(UUID().uuidString).sh")
        try Data(scriptText.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()

        handoffSucceeded = true
    }

    private nonisolated static func runProcess(
        executable: String,
        arguments: [String]
    ) throws -> (status: Int32, stdout: Data, stderr: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        let stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, stdout, stderr)
    }

    private func fetchExpectedSHA256(from url: URL) async throws -> String? {
        let session = makeEphemeralSession(timeout: 15)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue("uClip/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return UpdateChecker.parseExpectedSHA256(from: text)
    }

    private func moveIntoDownloads(from tempURL: URL, fileName: String) throws -> URL {
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let destURL = downloadsDir.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: destURL)
        return destURL
    }

    private func makeEphemeralSession(timeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }
}

private final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let onFinished: @Sendable (Result<URL, Error>) -> Void
    private var completed = false
    private let lock = NSLock()

    init(
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onFinished: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.onProgress = onProgress
        self.onFinished = onFinished
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Move out of URLSession's transient temp location before returning from this delegate method.
        let stagingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("uClip_update_\(UUID().uuidString).dmg")
        do {
            if FileManager.default.fileExists(atPath: stagingURL.path) {
                try FileManager.default.removeItem(at: stagingURL)
            }
            try FileManager.default.moveItem(at: location, to: stagingURL)
            complete(with: .success(stagingURL))
        } catch {
            complete(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            complete(with: .failure(error))
        }
    }

    private func complete(with result: Result<URL, Error>) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        lock.unlock()
        onFinished(result)
    }
}
