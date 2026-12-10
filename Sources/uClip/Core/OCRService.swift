import Darwin
import Foundation

/// Runs Apple Vision OCR inside an isolated, short-lived `uClipOCR` subprocess.
/// Serialized on a dedicated utility DispatchQueue so synchronous pipe I/O never
/// blocks Swift Concurrency's cooperative thread pool, and Vision / CoreML weights
/// are 100% reclaimed by macOS when the worker exits.
final class OCRService: Sendable {
    private let workerQueue = DispatchQueue(label: "com.uclip.ocr", qos: .utility)

    func recognizeText(at imageURL: URL) async -> String {
        guard FileManager.default.fileExists(atPath: imageURL.path) else {
            return ""
        }
        guard let helperURL = Self.resolveHelperURL() else {
            NSLog("[uClip] uClipOCR helper executable not found beside main binary")
            return ""
        }

        return await withCheckedContinuation { continuation in
            workerQueue.async {
                let result = Self.runWorker(helperURL: helperURL, imageURL: imageURL)
                continuation.resume(returning: result)
            }
        }
    }

    private static func resolveHelperURL() -> URL? {
        guard let mainExec = Bundle.main.executableURL else { return nil }
        let sibling = mainExec.deletingLastPathComponent().appendingPathComponent("uClipOCR")
        if FileManager.default.isExecutableFile(atPath: sibling.path) {
            return sibling
        }
        return nil
    }

    private static func runWorker(helperURL: URL, imageURL: URL) -> String {
        let process = Process()
        process.executableURL = helperURL
        process.arguments = [imageURL.path]

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        defer {
            try? stdoutPipe.fileHandleForReading.close()
        }

        do {
            try process.run()
        } catch {
            NSLog("[uClip] Failed to launch uClipOCR worker: %@", error.localizedDescription)
            return ""
        }

        // Guard against hung Vision workers: SIGTERM at 25s, escalate to SIGKILL 2s later.
        let pid = process.processIdentifier
        let timeoutWork = DispatchWorkItem {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                if process.isRunning {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 25, execute: timeoutWork)

        let data = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        timeoutWork.cancel()

        guard process.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text
    }
}
