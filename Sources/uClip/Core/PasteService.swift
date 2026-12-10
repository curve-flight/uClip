import AppKit
import ApplicationServices
import Carbon
import Foundation
import uClipCore

@MainActor
final class PasteService {
    private let blobStorage: BlobStorage
    private let store: SQLiteStore

    init(blobStorage: BlobStorage, store: SQLiteStore) {
        self.blobStorage = blobStorage
        self.store = store
    }

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func writeToPasteboard(item: ClipItem, plainTextOnly: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents()

        switch item.type {
        case .text:
            autoreleasepool {
                let pbItem = NSPasteboardItem()
                pbItem.setString(item.plainText, forType: .string)
                if !plainTextOnly {
                    var rtf = item.rtfData
                    var html = item.htmlData
                    if rtf == nil && html == nil && item.hasRichFormatting,
                       let payload = try? store.fetchRichPayload(id: item.id) {
                        rtf = payload.rtfData
                        html = payload.htmlData
                    }
                    if let rtf {
                        pbItem.setData(rtf, forType: .rtf)
                    }
                    if let html {
                        pbItem.setData(html, forType: .html)
                    }
                }
                pbItem.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
                pb.writeObjects([pbItem])
            }

        case .image:
            if plainTextOnly {
                let text = item.ocrText.isEmpty ? item.displaySummary : item.ocrText
                let pbItem = NSPasteboardItem()
                pbItem.setString(text, forType: .string)
                pbItem.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
                pb.writeObjects([pbItem])
            } else if let blobPath = item.blobPath {
                autoreleasepool {
                    let url = blobStorage.fullURL(for: blobPath)
                    if let pngData = try? Data(contentsOf: url) {
                        let pbItem = NSPasteboardItem()
                        pbItem.setData(pngData, forType: .png)
                        if let nsImage = NSImage(data: pngData), let tiff = nsImage.tiffRepresentation {
                            pbItem.setData(tiff, forType: .tiff)
                        }
                        pbItem.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
                        pb.writeObjects([pbItem])
                    }
                }
            }

        case .file:
            if plainTextOnly {
                let joined = item.filePaths.joined(separator: "\n")
                let pbItem = NSPasteboardItem()
                pbItem.setString(joined, forType: .string)
                pbItem.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
                pb.writeObjects([pbItem])
            } else {
                let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
                pb.writeObjects(urls)
                pb.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
            }
        }
    }

    func writeCustomText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let pbItem = NSPasteboardItem()
        pbItem.setString(text, forType: .string)
        pbItem.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
        pb.writeObjects([pbItem])
    }

    /// Writes multiple selected clipboard records in selection order.
    /// If all selected items are files (and plainTextOnly == false), writes all file URLs together.
    /// Otherwise merges textual representations with the chosen separator.
    func writeMergedItems(_ items: [ClipItem], separator: MergeSeparator, plainTextOnly: Bool = false) {
        guard !items.isEmpty else { return }

        if !plainTextOnly && items.allSatisfy({ $0.type == .file }) {
            var seen = Set<String>()
            var urls: [NSURL] = []
            for item in items {
                for path in item.filePaths where seen.insert(path).inserted {
                    urls.append(URL(fileURLWithPath: path) as NSURL)
                }
            }
            if !urls.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects(urls)
                pb.setData(Data(), forType: ClipboardMonitor.internalMarkerType)
                return
            }
        }

        let merged = Self.mergedPreviewText(for: items, separator: separator)
        writeCustomText(merged)
    }

    static func mergedPreviewText(for items: [ClipItem], separator: MergeSeparator) -> String {
        let parts: [String] = items.compactMap { item in
            switch item.type {
            case .text:
                return item.plainText
            case .file:
                return item.filePaths.joined(separator: "\n")
            case .image:
                return item.ocrText.isEmpty ? nil : item.ocrText
            }
        }
        return parts.joined(separator: separator.value)
    }

    /// Simulates Cmd+V into the target application after panel hides / resigns key.
    func triggerSimulatedPaste(targetApp: NSRunningApplication?) {
        guard Self.isAccessibilityTrusted(prompt: false) else { return }

        if let targetApp, !targetApp.isTerminated {
            targetApp.activate()
        }

        // Wait briefly so Chrome address bar / Electron / native inputs fully reclaim focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            Self.postCommandV()
        }
    }

    private static func postCommandV() {
        // Use .privateState so physically held modifiers (like Shift during Shift+Enter)
        // never leak into and corrupt the synthetic Cmd+V event.
        guard let source = CGEventSource(stateID: .privateState) else { return }
        let cmdKeyCode = CGKeyCode(kVK_Command)
        let vKeyCode = CGKeyCode(kVK_ANSI_V)

        guard let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: cmdKeyCode, keyDown: true),
              let vDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false),
              let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: cmdKeyCode, keyDown: false) else {
            return
        }

        cmdDown.flags = .maskCommand
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand
        cmdUp.flags = []

        cmdDown.post(tap: .cghidEventTap)
        vDown.post(tap: .cghidEventTap)
        vUp.post(tap: .cghidEventTap)
        cmdUp.post(tap: .cghidEventTap)
    }
}
