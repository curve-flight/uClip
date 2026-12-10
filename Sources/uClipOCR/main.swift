import Foundation
import Vision

// Short-lived headless Vision OCR helper.
// Runs in a separate process so Vision / CoreML / Espresso model weights
// are 100% reclaimed by macOS as soon as recognition completes.
guard CommandLine.arguments.count >= 2 else {
    exit(0)
}

let imageURL = URL(fileURLWithPath: CommandLine.arguments[1])
guard FileManager.default.fileExists(atPath: imageURL.path) else {
    exit(0)
}

autoreleasepool {
    var recognizedLines: [String] = []
    let request = VNRecognizeTextRequest { req, error in
        guard error == nil,
              let observations = req.results as? [VNRecognizedTextObservation] else {
            return
        }
        recognizedLines = observations.compactMap { $0.topCandidates(1).first?.string }
    }
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    let handler = VNImageRequestHandler(url: imageURL, options: [:])
    do {
        try handler.perform([request])
    } catch {
        if let errData = "OCR error: \(error.localizedDescription)\n".data(using: .utf8) {
            FileHandle.standardError.write(errData)
        }
        exit(1)
    }

    let output = recognizedLines.joined(separator: "\n")
    if let data = output.data(using: .utf8), !data.isEmpty {
        FileHandle.standardOutput.write(data)
    }
}
