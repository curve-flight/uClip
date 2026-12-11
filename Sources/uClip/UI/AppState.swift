import AppKit
import Foundation
import ImageIO
import Observation
import uClipCore

@MainActor
@Observable
final class AppState {
    // Public UI State
    var items: [ClipItem] = []
    var totalCount: Int = 0
    var selectedTab: FilterTab = .all
    var searchQuery: String = ""
    var selectedItemId: Int64?
    var hasExplicitSelection: Bool = false

    // Multi-selection state (ordered by selection sequence)
    var isMultiSelectMode: Bool = false
    var multiSelectedIds: [Int64] = []
    var mergeSeparator: MergeSeparator = .newline
    private var selectionAnchorId: Int64?

    // Inline editing state in right preview pane
    var isEditingSelected: Bool = false
    var editingText: String = ""

    // Window & system state
    var isPinnedWindow: Bool = false
    var isMonitoringPaused: Bool = false
    var accessibilityTrusted: Bool = false
    var hideAccessibilityBanner: Bool = false
    var settings: AppSettings
    var toastMessage: String?
    var focusSearchTrigger: Int = 0
    var keyboardScrollTrigger: Int = 0

    // Core dependencies
    let store: SQLiteStore
    let blobStorage: BlobStorage
    let settingsStore: SettingsStore
    let pasteService: PasteService
    let ocrService: OCRService
    let hotKeyManager: HotKeyManager
    let updateService: UpdateService
    private(set) var monitor: ClipboardMonitor!

    // Panel coordination callbacks
    var onRequestHidePanel: (() -> Void)?
    var onRequestResignKey: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onRequestOpenUpdateWindow: (() -> Void)?
    var onPreviewPaneToggled: ((Bool) -> Void)?
    var onMenuBarVisibilityChanged: ((Bool) -> Void)?
    var previousFrontmostApp: NSRunningApplication?
    @ObservationIgnored var isPanelVisible: Bool = false

    // Caches
    private let thumbCache = NSCache<NSString, NSImage>()
    private let fullImageCache = NSCache<NSString, NSImage>()
    private let appIconCache = NSCache<NSString, NSImage>()
    private let fileIconCache = NSCache<NSString, NSImage>()
    private var toastTask: Task<Void, Never>?

    init() throws {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = appSupport.appendingPathComponent("uClip", isDirectory: true)
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        self.blobStorage = try BlobStorage(baseDirectory: baseDir)
        self.store = try SQLiteStore(dbURL: baseDir.appendingPathComponent("history.db"))
        self.settingsStore = SettingsStore()
        self.settings = settingsStore.load()
        self.pasteService = PasteService(blobStorage: blobStorage, store: store)
        self.ocrService = OCRService()
        self.hotKeyManager = HotKeyManager()
        self.updateService = UpdateService()
        self.accessibilityTrusted = PasteService.isAccessibilityTrusted(prompt: false)

        thumbCache.countLimit = 80
        thumbCache.totalCostLimit = 6 * 1024 * 1024       // 6 MB
        fullImageCache.countLimit = 4
        fullImageCache.totalCostLimit = 12 * 1024 * 1024  // 12 MB
        appIconCache.countLimit = 48
        appIconCache.totalCostLimit = 2 * 1024 * 1024     // 2 MB
        fileIconCache.countLimit = 48
        fileIconCache.totalCostLimit = 2 * 1024 * 1024    // 2 MB

        self.monitor = ClipboardMonitor(blobStorage: blobStorage) { [weak self] draft in
            self?.handleCapturedDraft(draft)
        }
        self.monitor.updateIgnoredBundleIds(settings.ignoredBundleIds)
        self.monitor.start()
    }

    // MARK: - Computed Selection Helpers

    var selectedItem: ClipItem? {
        guard let id = selectedItemId else { return items.first }
        return items.first(where: { $0.id == id }) ?? items.first
    }

    /// Ordered ClipItems corresponding to multiSelectedIds.
    var multiSelectedItems: [ClipItem] {
        let map = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return multiSelectedIds.compactMap { map[$0] }
    }

    var isShowingMultiSelectSummary: Bool {
        multiSelectedIds.count > 1 || (isMultiSelectMode && !multiSelectedIds.isEmpty)
    }

    func multiSelectOrder(for id: Int64) -> Int? {
        multiSelectedIds.firstIndex(of: id).map { $0 + 1 }
    }

    // MARK: - Lifecycle & Capture

    func refreshAccessibilityStatus() {
        accessibilityTrusted = PasteService.isAccessibilityTrusted(prompt: false)
    }

    func prepareForShow() {
        refreshAccessibilityStatus()
        cancelEditing()
        exitMultiSelect()
        hasExplicitSelection = false
        refreshItems(preserveSelection: false)
        focusSearchTrigger &+= 1
    }

    /// Drops heavy preview bitmaps immediately when panel hides while keeping list warm for rapid re-open.
    func releaseTransientCachesOnHide() {
        fullImageCache.removeAllObjects()
    }

    /// Releases in-memory list data, icon/thumbnail caches, and SQLite page cache after idle timeout.
    func releaseIdleMemory() {
        toastTask?.cancel()
        toastTask = nil
        toastMessage = nil
        cancelEditing()
        exitMultiSelect()
        selectedItemId = nil
        hasExplicitSelection = false
        items.removeAll(keepingCapacity: false)
        thumbCache.removeAllObjects()
        fullImageCache.removeAllObjects()
        appIconCache.removeAllObjects()
        fileIconCache.removeAllObjects()
        store.releaseMemory()
    }

    func togglePauseMonitoring() {
        isMonitoringPaused.toggle()
        monitor.setPaused(isMonitoringPaused)
        showToast(isMonitoringPaused ? "已暂停剪贴板监听" : "已恢复剪贴板监听")
    }

    private func handleCapturedDraft(_ draft: NewClipDraft) {
        do {
            let (item, isNew) = try store.upsert(draft)
            let pruned = try store.pruneIfNeeded(
                maxCount: settings.maxHistoryCount,
                retentionDays: settings.retentionDays
            )
            if !pruned.isEmpty {
                blobStorage.removeFiles(pruned)
            }
            if isPanelVisible {
                refreshItems(preserveSelection: true)
            }

            if isNew, item.type == .image, settings.enableOCR, let blobPath = item.blobPath {
                scheduleOCR(for: item.id, blobPath: blobPath)
            }
        } catch {
            NSLog("[uClip] Failed to save clip item: %@", error.localizedDescription)
        }
    }

    func scheduleOCR(for itemId: Int64, blobPath: String) {
        let imageURL = blobStorage.fullURL(for: blobPath)
        let ocr = self.ocrService
        let db = self.store
        Task { [weak self] in
            let cleaned = await Task.detached(priority: .utility) { () -> String in
                let text = await ocr.recognizeText(at: imageURL)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    try? db.updateOCRText(id: itemId, ocrText: trimmed)
                }
                return trimmed
            }.value

            guard !cleaned.isEmpty, let self else { return }
            if self.isPanelVisible {
                self.refreshItems(preserveSelection: true)
            }
        }
    }

    // MARK: - Query & Selection

    func refreshItems(preserveSelection: Bool = true) {
        do {
            let fetched = try store.fetchItems(filter: selectedTab, query: searchQuery, limit: 300)
            self.items = fetched
            self.totalCount = (try? store.countItems(filter: selectedTab)) ?? fetched.count

            let validIds = Set(fetched.map(\.id))
            multiSelectedIds.removeAll { !validIds.contains($0) }

            if preserveSelection, let current = selectedItemId, validIds.contains(current) {
                return
            }
            self.selectedItemId = fetched.first?.id
        } catch {
            NSLog("[uClip] Failed to fetch items: %@", error.localizedDescription)
        }
    }

    func selectTab(_ tab: FilterTab) {
        guard selectedTab != tab else { return }
        cancelEditing()
        selectedTab = tab
        hasExplicitSelection = false
        refreshItems(preserveSelection: false)
    }

    func cycleTab(reverse: Bool = false) {
        let tabs = FilterTab.allCases
        guard let idx = tabs.firstIndex(of: selectedTab) else { return }
        let nextIdx = reverse ? (idx - 1 + tabs.count) % tabs.count : (idx + 1) % tabs.count
        selectTab(tabs[nextIdx])
    }

    func updateSearchQuery(_ query: String) {
        cancelEditing()
        searchQuery = query
        hasExplicitSelection = false
        refreshItems(preserveSelection: false)
    }

    func moveSelection(delta: Int, extendMultiSelection: Bool = false) {
        guard !items.isEmpty else {
            selectedItemId = nil
            return
        }
        cancelEditing()

        let currentIdx: Int
        if let current = selectedItemId, let idx = items.firstIndex(where: { $0.id == current }) {
            currentIdx = idx
        } else {
            currentIdx = 0
        }

        let targetIdx = max(0, min(items.count - 1, currentIdx + delta))
        let targetId = items[targetIdx].id

        if extendMultiSelection {
            if multiSelectedIds.isEmpty {
                let currentId = items[currentIdx].id
                multiSelectedIds = [currentId]
                selectionAnchorId = currentId
            }
            isMultiSelectMode = true
            if let existing = multiSelectedIds.firstIndex(of: targetId) {
                if multiSelectedIds.count > 1 {
                    multiSelectedIds.remove(at: existing)
                }
            } else {
                multiSelectedIds.append(targetId)
            }
        }

        selectedItemId = targetId
        hasExplicitSelection = true
        keyboardScrollTrigger &+= 1
    }

    // MARK: - Multi-Selection Management

    func toggleMultiSelectMode() {
        cancelEditing()
        isMultiSelectMode.toggle()
        if !isMultiSelectMode {
            multiSelectedIds.removeAll()
            selectionAnchorId = nil
        } else if let current = selectedItemId, multiSelectedIds.isEmpty {
            selectionAnchorId = current
        }
    }

    func exitMultiSelect() {
        isMultiSelectMode = false
        multiSelectedIds.removeAll()
        selectionAnchorId = nil
    }

    func toggleMultiSelection(for id: Int64) {
        cancelEditing()
        if let idx = multiSelectedIds.firstIndex(of: id) {
            multiSelectedIds.remove(at: idx)
            if multiSelectedIds.isEmpty && !isMultiSelectMode {
                selectionAnchorId = nil
            }
        } else {
            // If user starts Cmd+Clicking from an already focused item, include that item first
            // only if multiSelectedIds is empty and they Cmd-clicked a different item.
            if multiSelectedIds.isEmpty, !isMultiSelectMode, let current = selectedItemId, current != id {
                multiSelectedIds.append(current)
            }
            multiSelectedIds.append(id)
            selectionAnchorId = id
        }
        selectedItemId = id
    }

    func rangeSelect(to id: Int64) {
        cancelEditing()
        guard let targetIdx = items.firstIndex(where: { $0.id == id }) else { return }
        let anchor = selectionAnchorId ?? selectedItemId ?? id
        guard let anchorIdx = items.firstIndex(where: { $0.id == anchor }) else {
            toggleMultiSelection(for: id)
            return
        }

        isMultiSelectMode = true
        let range = anchorIdx <= targetIdx ? Array(anchorIdx...targetIdx) : Array((targetIdx...anchorIdx).reversed())
        multiSelectedIds = range.map { items[$0].id }
        selectedItemId = id
    }

    func selectAllVisibleForMultiSelect() {
        guard !items.isEmpty else { return }
        cancelEditing()
        isMultiSelectMode = true
        multiSelectedIds = items.map(\.id)
    }

    // MARK: - Inline Editing

    func beginEditingSelected() {
        guard let item = selectedItem, item.type == .text else { return }
        if !settings.showPreviewPane {
            togglePreviewPane()
        }
        editingText = item.plainText
        isEditingSelected = true
    }

    func togglePreviewPane() {
        let next = !settings.showPreviewPane
        if !next {
            cancelEditing()
        }
        updateSettings { $0.showPreviewPane = next }
        onPreviewPaneToggled?(next)
    }

    func setLeftPaneRatio(_ ratio: Double) {
        let clamped = max(0.24, min(0.76, ratio))
        settings.leftPaneRatio = clamped
        settingsStore.save(settings)
    }

    func setOCRPaneHeight(_ height: Double) {
        let clamped = max(64, min(480, height))
        settings.ocrPaneHeight = clamped
        settingsStore.save(settings)
    }

    func saveWindowSize(width: Double, height: Double) {
        settings.windowWidth = max(360, width)
        settings.windowHeight = max(360, height)
        settingsStore.save(settings)
    }

    func cancelEditing() {
        isEditingSelected = false
        editingText = ""
    }

    func commitInlineEdit(pasteAfter: Bool) {
        guard let item = selectedItem, item.type == .text else { return }
        let trimmed = editingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancelEditing()
            return
        }
        try? store.updatePlainText(id: item.id, newText: editingText)
        let finalText = editingText
        cancelEditing()
        refreshItems(preserveSelection: true)

        if pasteAfter {
            pasteService.writeCustomText(finalText)
            monitor.syncChangeCount()
            finishPasteTransfer(plainTextOnly: false, fallbackMessage: "已保存并复制文本")
        } else {
            showToast("已保存修改")
        }
    }

    // MARK: - Actions (Single & Multi Paste / Copy / Favorite / Pin / Delete)

    func pasteSelectedOrMerged(plainTextOnly: Bool = false) {
        if isShowingMultiSelectSummary {
            pasteMultiSelected(plainTextOnly: plainTextOnly)
            return
        }
        guard let item = selectedItem else { return }
        paste(item: item, plainTextOnly: plainTextOnly)
    }

    func copySelectedOrMerged(plainTextOnly: Bool = false) {
        if isShowingMultiSelectSummary {
            copyMultiSelected(plainTextOnly: plainTextOnly)
            return
        }
        guard let item = selectedItem else { return }
        copyOnly(item: item, plainTextOnly: plainTextOnly)
    }

    func pasteMultiSelected(plainTextOnly: Bool = false) {
        let selected = multiSelectedItems
        guard !selected.isEmpty else { return }
        if selected.count == 1 {
            paste(item: selected[0], plainTextOnly: plainTextOnly)
            exitMultiSelect()
            return
        }

        pasteService.writeMergedItems(selected, separator: mergeSeparator, plainTextOnly: plainTextOnly)
        monitor.syncChangeCount()
        let count = selected.count
        exitMultiSelect()
        finishPasteTransfer(plainTextOnly: plainTextOnly, fallbackMessage: "已合并复制 \(count) 条记录")
    }

    func copyMultiSelected(plainTextOnly: Bool = false) {
        let selected = multiSelectedItems
        guard !selected.isEmpty else { return }
        if selected.count == 1 {
            copyOnly(item: selected[0], plainTextOnly: plainTextOnly)
            return
        }
        pasteService.writeMergedItems(selected, separator: mergeSeparator, plainTextOnly: plainTextOnly)
        monitor.syncChangeCount()
        showToast("已按顺序合并复制 \(selected.count) 条记录")
    }

    func batchFavoriteMultiSelected() {
        let selected = multiSelectedItems
        guard !selected.isEmpty else { return }
        let allFavorited = selected.allSatisfy(\.isFavorite)
        for item in selected {
            try? store.setFavorite(id: item.id, isFavorite: !allFavorited)
        }
        refreshItems(preserveSelection: true)
        showToast(allFavorited ? "已取消 \(selected.count) 项收藏" : "已收藏 \(selected.count) 项")
    }

    func batchDeleteMultiSelected() {
        let selected = multiSelectedItems
        guard !selected.isEmpty else { return }
        let count = selected.count
        for item in selected {
            if let removed = try? store.deleteItem(id: item.id) {
                blobStorage.removeFiles(blobPath: removed.blobPath, thumbPath: removed.thumbPath)
            }
        }
        exitMultiSelect()
        refreshItems(preserveSelection: false)
        showToast("已删除 \(count) 条记录")
    }

    func pasteQuickSlot(_ oneBasedIndex: Int, plainTextOnly: Bool = false) {
        let idx = oneBasedIndex - 1
        guard idx >= 0 && idx < items.count else { return }
        paste(item: items[idx], plainTextOnly: plainTextOnly)
    }

    func paste(item: ClipItem, plainTextOnly: Bool = false) {
        pasteService.writeToPasteboard(item: item, plainTextOnly: plainTextOnly)
        monitor.syncChangeCount()

        if settings.moveToTopOnPaste {
            try? store.touchItem(id: item.id)
            refreshItems(preserveSelection: false)
        }

        finishPasteTransfer(
            plainTextOnly: plainTextOnly,
            fallbackMessage: plainTextOnly ? "已复制纯文本" : "已复制到剪贴板"
        )
    }

    private func finishPasteTransfer(plainTextOnly: Bool, fallbackMessage: String) {
        let currentFront = NSWorkspace.shared.frontmostApplication
        let targetApp: NSRunningApplication? = {
            if let currentFront, currentFront.bundleIdentifier != Bundle.main.bundleIdentifier {
                return currentFront
            }
            return previousFrontmostApp
        }()

        refreshAccessibilityStatus()

        if !isPinnedWindow {
            onRequestHidePanel?()
        } else {
            onRequestResignKey?()
        }

        if accessibilityTrusted {
            pasteService.triggerSimulatedPaste(targetApp: targetApp)
        } else {
            hideAccessibilityBanner = false
            showToast("已复制到剪贴板（请在系统设置→辅助功能中勾选 uClip 以启用自动粘贴）")
        }
    }

    func copyOnly(item: ClipItem, plainTextOnly: Bool = false) {
        pasteService.writeToPasteboard(item: item, plainTextOnly: plainTextOnly)
        monitor.syncChangeCount()
        showToast(plainTextOnly ? "已复制纯文本" : "已复制到剪贴板")
    }

    func copyCustomString(_ text: String, toast: String = "已复制到剪贴板") {
        pasteService.writeCustomText(text)
        monitor.syncChangeCount()
        showToast(toast)
    }

    func copyOCRText(of item: ClipItem) {
        guard !item.ocrText.isEmpty else {
            showToast("该图片暂无识别文字")
            return
        }
        copyCustomString(item.ocrText, toast: "已复制图片识别文字")
    }

    func toggleFavorite(_ item: ClipItem) {
        let next = !item.isFavorite
        try? store.setFavorite(id: item.id, isFavorite: next)
        refreshItems(preserveSelection: true)
        showToast(next ? "已加入收藏" : "已取消收藏")
    }

    func togglePinned(_ item: ClipItem) {
        let next = !item.isPinned
        try? store.setPinned(id: item.id, isPinned: next)
        refreshItems(preserveSelection: true)
        showToast(next ? "已置顶" : "已取消置顶")
    }

    func deleteItem(_ item: ClipItem) {
        let currentIndex = items.firstIndex(where: { $0.id == item.id })
        if let removed = try? store.deleteItem(id: item.id) {
            blobStorage.removeFiles(blobPath: removed.blobPath, thumbPath: removed.thumbPath)
        }
        multiSelectedIds.removeAll { $0 == item.id }
        cancelEditing()
        refreshItems(preserveSelection: false)
        if let idx = currentIndex, !items.isEmpty {
            selectedItemId = items[min(idx, items.count - 1)].id
        }
    }

    func deleteSelectedOrMerged() {
        if isShowingMultiSelectSummary {
            batchDeleteMultiSelected()
            return
        }
        guard let item = selectedItem else { return }
        deleteItem(item)
    }

    func saveImageToDesktop(_ item: ClipItem) {
        guard let blobPath = item.blobPath else { return }
        let srcURL = blobStorage.fullURL(for: blobPath)
        guard FileManager.default.fileExists(atPath: srcURL.path) else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        panel.nameFieldStringValue = "uClip_\(formatter.string(from: item.createdAt)).png"
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first

        if panel.runModal() == .OK, let dst = panel.url {
            do {
                if FileManager.default.fileExists(atPath: dst.path) {
                    try FileManager.default.removeItem(at: dst)
                }
                try FileManager.default.copyItem(at: srcURL, to: dst)
                showToast("图片已保存")
            } catch {
                showToast("保存失败：\(error.localizedDescription)")
            }
        }
    }

    func revealInFinder(_ item: ClipItem) {
        let urls = item.filePaths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else {
            showToast("原文件已不存在或已移动")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func clearUnfavorited() {
        if let blobs = try? store.clearUnfavorited() {
            blobStorage.removeFiles(blobs)
        }
        thumbCache.removeAllObjects()
        fullImageCache.removeAllObjects()
        exitMultiSelect()
        if isPanelVisible {
            refreshItems(preserveSelection: false)
        } else {
            items.removeAll(keepingCapacity: false)
        }
        showToast("已清理非收藏记录")
    }

    func clearAllHistory() {
        _ = try? store.clearAll()
        blobStorage.clearAll()
        thumbCache.removeAllObjects()
        fullImageCache.removeAllObjects()
        exitMultiSelect()
        cancelEditing()
        if isPanelVisible {
            refreshItems(preserveSelection: false)
        } else {
            items.removeAll(keepingCapacity: false)
            totalCount = 0
        }
        showToast("已清空全部剪贴板记录")
    }

    // MARK: - Settings

    func updateSettings(_ transform: (inout AppSettings) -> Void, reregisterHotKey: @escaping () -> Void = {}) {
        let oldHotKey = (settings.hotKeyCode, settings.hotKeyModifiers)
        let oldHideMenuBar = settings.hideMenuBarIcon
        transform(&settings)
        settingsStore.save(settings)
        monitor.updateIgnoredBundleIds(settings.ignoredBundleIds)

        if oldHotKey.0 != settings.hotKeyCode || oldHotKey.1 != settings.hotKeyModifiers {
            reregisterHotKey()
        }
        if oldHideMenuBar != settings.hideMenuBarIcon {
            onMenuBarVisibilityChanged?(!settings.hideMenuBarIcon)
        }

        if let pruned = try? store.pruneIfNeeded(
            maxCount: settings.maxHistoryCount,
            retentionDays: settings.retentionDays
        ), !pruned.isEmpty {
            blobStorage.removeFiles(pruned)
            if isPanelVisible {
                refreshItems(preserveSelection: true)
            }
        }
    }

    func totalDiskUsageFormatted() -> String {
        let total = store.databaseFileSizeBytes() + blobStorage.totalDiskUsageBytes()
        return ContentAnalyzer.formatByteSize(total)
    }

    // MARK: - Online Updates

    var availableBannerRelease: ReleaseInfo? {
        guard !updateService.isBannerDismissed,
              let release = updateService.availableRelease else {
            return nil
        }
        if let skipped = settings.skippedUpdateVersion,
           UpdateChecker.normalizeVersion(skipped) == release.version {
            return nil
        }
        return release
    }

    func scheduleAutomaticUpdateCheck() {
        updateService.scheduleAutomaticCheckIfNeeded(
            autoCheckEnabled: settings.autoCheckUpdates,
            skippedVersion: settings.skippedUpdateVersion
        )
    }

    func checkForUpdates(userInitiated: Bool) {
        let skipped = settings.skippedUpdateVersion
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.updateService.checkForUpdates(userInitiated: userInitiated, skippedVersion: skipped)
        }
    }

    func skipUpdateVersion(_ version: String) {
        updateSettings { $0.skippedUpdateVersion = UpdateChecker.normalizeVersion(version) }
        updateService.isBannerDismissed = true
    }

    // MARK: - Image & Icon Helpers

    func thumbnailImage(for item: ClipItem) -> NSImage? {
        guard let rel = item.thumbPath ?? item.blobPath else { return nil }
        let key = rel as NSString
        if let cached = thumbCache.object(forKey: key) {
            return cached
        }
        let url = blobStorage.fullURL(for: rel)
        guard let (img, cost) = Self.downsampledImage(at: url, maxPixelSize: 160) else { return nil }
        thumbCache.setObject(img, forKey: key, cost: cost)
        return img
    }

    func fullImage(for item: ClipItem) -> NSImage? {
        guard let rel = item.blobPath else { return nil }
        let key = rel as NSString
        if let cached = fullImageCache.object(forKey: key) {
            return cached
        }
        let url = blobStorage.fullURL(for: rel)
        // Downsample for preview pane (Retina crisp up to 1400px) while pasting/saving always uses lossless original file.
        guard let (img, cost) = Self.downsampledImage(at: url, maxPixelSize: 1400) else { return nil }
        fullImageCache.setObject(img, forKey: key, cost: cost)
        return img
    }

    func sourceAppIcon(bundleId: String?) -> NSImage? {
        guard let bundleId, !bundleId.isEmpty else { return nil }
        let key = bundleId as NSString
        if let cached = appIconCache.object(forKey: key) {
            return cached
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            return nil
        }
        let rawIcon = NSWorkspace.shared.icon(forFile: appURL.path)
        let (icon, cost) = Self.rasterizedIcon(rawIcon, pointSize: 18, pixelSize: 36)
        appIconCache.setObject(icon, forKey: key, cost: cost)
        return icon
    }

    func fileIcon(for path: String) -> NSImage {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let cacheKey: String
        if !ext.isEmpty && ext != "app" && ext != "bundle" && ext != "prefpane" {
            cacheKey = "ext:\(ext)"
        } else {
            cacheKey = "path:\(path)"
        }

        let key = cacheKey as NSString
        if let cached = fileIconCache.object(forKey: key) {
            return cached
        }
        let rawIcon = NSWorkspace.shared.icon(forFile: path)
        let (icon, cost) = Self.rasterizedIcon(rawIcon, pointSize: 64, pixelSize: 128)
        fileIconCache.setObject(icon, forKey: key, cost: cost)
        return icon
    }

    private static func downsampledImage(at url: URL, maxPixelSize: Int) -> (NSImage, Int)? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let cost = max(1, cgImage.bytesPerRow * cgImage.height)
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            return (image, cost)
        }
    }

    /// Rasterizes a multi-representation .icns NSImage into a single compact bitmap
    /// so NSCache does not retain unused 1024x1024 icon representations in memory.
    private static func rasterizedIcon(_ source: NSImage, pointSize: CGFloat, pixelSize: Int) -> (NSImage, Int) {
        autoreleasepool {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            guard let ctx = CGContext(
                data: nil,
                width: pixelSize,
                height: pixelSize,
                bitsPerComponent: 8,
                bytesPerRow: pixelSize * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                source.size = NSSize(width: pointSize, height: pointSize)
                return (source, pixelSize * pixelSize * 4)
            }

            let graphicsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            source.draw(
                in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
            NSGraphicsContext.restoreGraphicsState()

            guard let cgImage = ctx.makeImage() else {
                source.size = NSSize(width: pointSize, height: pointSize)
                return (source, pixelSize * pixelSize * 4)
            }
            let compact = NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
            return (compact, cgImage.bytesPerRow * cgImage.height)
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled {
                self.toastMessage = nil
            }
        }
    }
}
