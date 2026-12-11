import AppKit
import Carbon
import Darwin
import SwiftUI
import uClipCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var appState: AppState!
    private var floatingPanel: FloatingPanel?
    private var statusBar: StatusBarController!
    private var settingsWindow: NSWindow?
    private var updateWindow: NSWindow?
    private var keyMonitor: Any?
    private var idleReclaimWorkItem: DispatchWorkItem?

    /// Keep the panel warm briefly after hide so rapid back-to-back pastes open in 0ms,
    /// then tear down CoreAnimation surfaces & SwiftUI view graph for ultra-low idle RAM.
    private let idleReclaimDelay: TimeInterval = 20

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleId = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)

        do {
            self.appState = try AppState()
        } catch {
            let alert = NSAlert()
            alert.messageText = "uClip 初始化失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        setupStatusBar()
        registerGlobalHotKey()
        installLocalKeyMonitor()

        appState.onRequestHidePanel = { [weak self] in
            self?.floatingPanel?.hidePanel()
        }
        appState.onRequestResignKey = { [weak self] in
            self?.floatingPanel?.resignKey()
        }
        appState.onRequestOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        appState.onRequestOpenUpdateWindow = { [weak self] in
            self?.openUpdateWindow(checkNow: false)
        }
        appState.onPreviewPaneToggled = { [weak self] showPreview in
            self?.adjustPanelWidthForPreviewToggle(showPreview: showPreview)
        }
        appState.onMenuBarVisibilityChanged = { [weak self] visible in
            self?.statusBar.setVisible(visible)
        }
        statusBar.setVisible(!appState.settings.hideMenuBarIcon)
        appState.scheduleAutomaticUpdateCheck()
    }

    func applicationWillTerminate(_ notification: Notification) {
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        appState?.hotKeyManager.unregister()
        appState?.monitor.stop()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    // MARK: - Setup & Lazy Panel Lifecycle

    private func ensureFloatingPanel() -> FloatingPanel {
        if let existing = floatingPanel {
            return existing
        }
        let initialWidth = max(380, appState.settings.windowWidth)
        let initialHeight = max(360, appState.settings.windowHeight)
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight))
        panel.minSize = NSSize(width: appState.settings.showPreviewPane ? 560 : 360, height: 360)
        panel.delegate = self
        let rootView = MainClipboardView(appState: appState)
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = hostingView

        panel.shouldHideOnResignKey = { [weak self] in
            guard let self else { return true }
            if self.appState.isPinnedWindow { return false }
            if self.appState.isEditingSelected { return false }
            return true
        }
        panel.onHide = { [weak self] in
            self?.handlePanelDidHide()
        }

        self.floatingPanel = panel
        return panel
    }

    private func handlePanelDidHide() {
        appState.isPanelVisible = false
        appState.releaseTransientCachesOnHide()
        scheduleIdleMemoryReclaim()
    }

    private func scheduleIdleMemoryReclaim() {
        idleReclaimWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.reclaimIdleMemoryIfHidden()
            }
        }
        idleReclaimWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + idleReclaimDelay, execute: workItem)
    }

    private func reclaimIdleMemoryIfHidden() {
        idleReclaimWorkItem = nil
        guard !appState.isPanelVisible,
              !appState.isPinnedWindow,
              floatingPanel?.isVisible != true else {
            return
        }

        if let panel = floatingPanel {
            panel.delegate = nil
            panel.onHide = nil
            panel.shouldHideOnResignKey = nil
            panel.contentView = nil
            panel.close()
            floatingPanel = nil
        }

        if settingsWindow?.isVisible != true && updateWindow?.isVisible != true {
            appState.releaseIdleMemory()
        }

        // Return freed empty heap pages back to the macOS kernel on the next runloop turn.
        DispatchQueue.main.async {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === floatingPanel else { return }
        appState.saveWindowSize(width: window.frame.width, height: window.frame.height)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            window.delegate = nil
            window.contentView = nil
            settingsWindow = nil
            if !appState.isPanelVisible && floatingPanel == nil && updateWindow == nil {
                appState.releaseIdleMemory()
            }
            DispatchQueue.main.async {
                malloc_zone_pressure_relief(nil, 0)
            }
        } else if window === updateWindow {
            appState.updateService.cancelDownload(resetStatus: false)
            window.delegate = nil
            window.contentView = nil
            updateWindow = nil
            if !appState.isPanelVisible && floatingPanel == nil && settingsWindow == nil {
                appState.releaseIdleMemory()
            }
            DispatchQueue.main.async {
                malloc_zone_pressure_relief(nil, 0)
            }
        }
    }

    private func adjustPanelWidthForPreviewToggle(showPreview: Bool) {
        guard let floatingPanel else { return }
        var frame = floatingPanel.frame
        if showPreview {
            floatingPanel.minSize = NSSize(width: 560, height: 360)
            if frame.width < 660 {
                let targetWidth: CGFloat = 780
                let delta = targetWidth - frame.width
                frame.origin.x -= delta * 0.5
                frame.size.width = targetWidth
                floatingPanel.setFrame(frame, display: true, animate: true)
                appState.saveWindowSize(width: frame.width, height: frame.height)
            }
        } else {
            floatingPanel.minSize = NSSize(width: 360, height: 360)
        }
    }

    private func setupStatusBar() {
        self.statusBar = StatusBarController(
            onTogglePanel: { [weak self] in self?.togglePanel() },
            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
            onCheckUpdates: { [weak self] in
                guard let self else { return }
                let hasKnown = self.appState.updateService.availableRelease != nil
                self.openUpdateWindow(checkNow: !hasKnown)
            },
            onTogglePause: { [weak self] in
                guard let self else { return }
                self.appState.togglePauseMonitoring()
                self.statusBar.updateIcon(paused: self.appState.isMonitoringPaused)
            },
            onClearUnfavorited: { [weak self] in
                self?.appState.clearUnfavorited()
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            isPausedProvider: { [weak self] in
                self?.appState.isMonitoringPaused ?? false
            },
            hotKeyLabelProvider: { [weak self] in
                guard let s = self?.appState.settings else { return "⌥ V" }
                return HotKeyManager.displayString(keyCode: s.hotKeyCode, modifiers: s.hotKeyModifiers)
            },
            availableUpdateVersionProvider: { [weak self] in
                self?.appState.availableBannerRelease?.tagName
            }
        )
    }

    private func registerGlobalHotKey() {
        appState.hotKeyManager.register(
            keyCode: appState.settings.hotKeyCode,
            modifiers: appState.settings.hotKeyModifiers
        ) { [weak self] in
            self?.togglePanel()
        }
    }

    // MARK: - Window Control

    func togglePanel() {
        if let panel = floatingPanel, panel.isVisible {
            panel.hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil

        let currentFront = NSWorkspace.shared.frontmostApplication
        if currentFront?.bundleIdentifier != Bundle.main.bundleIdentifier {
            appState.previousFrontmostApp = currentFront
        }
        let panel = ensureFloatingPanel()
        appState.isPanelVisible = true
        appState.prepareForShow()
        panel.showCenteredOnActiveScreen()
    }

    func openSettingsWindow() {
        if !appState.isPinnedWindow {
            floatingPanel?.hidePanel()
        }

        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = SettingsView(appState: appState) { [weak self] in
            self?.registerGlobalHotKey()
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "uClip 偏好设置"
        window.delegate = self
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openUpdateWindow(checkNow: Bool) {
        if !appState.isPinnedWindow {
            floatingPanel?.hidePanel()
        }

        if let updateWindow {
            updateWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if checkNow {
                appState.checkForUpdates(userInitiated: true)
            }
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "uClip 软件更新"
        window.delegate = self
        window.isReleasedWhenClosed = false
        let view = UpdateView(appState: appState) { [weak window] in
            window?.close()
        }
        window.contentView = NSHostingView(rootView: view)
        window.center()
        self.updateWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if checkNow {
            appState.checkForUpdates(userInitiated: true)
        }
    }

    // MARK: - Keyboard-First Navigation Monitor

    private func installLocalKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let floatingPanel, floatingPanel.isVisible, floatingPanel.isKeyWindow else {
            return event
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = Int(event.keyCode)

        // When editing text inline in the right preview pane:
        if appState.isEditingSelected {
            if keyCode == kVK_Escape {
                appState.cancelEditing()
                return nil
            }
            if flags == .command && (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) {
                appState.commitInlineEdit(pasteAfter: true)
                return nil
            }
            return event
        }

        // Respect active IME composition (Chinese Pinyin candidate window)
        if let textView = floatingPanel.firstResponder as? NSTextView, textView.hasMarkedText() {
            return event
        }

        // Cmd shortcuts
        if flags == .command {
            switch keyCode {
            case kVK_ANSI_1: appState.pasteQuickSlot(1); return nil
            case kVK_ANSI_2: appState.pasteQuickSlot(2); return nil
            case kVK_ANSI_3: appState.pasteQuickSlot(3); return nil
            case kVK_ANSI_4: appState.pasteQuickSlot(4); return nil
            case kVK_ANSI_5: appState.pasteQuickSlot(5); return nil
            case kVK_ANSI_6: appState.pasteQuickSlot(6); return nil
            case kVK_ANSI_7: appState.pasteQuickSlot(7); return nil
            case kVK_ANSI_8: appState.pasteQuickSlot(8); return nil
            case kVK_ANSI_9: appState.pasteQuickSlot(9); return nil
            case kVK_ANSI_J: appState.moveSelection(delta: 1); return nil
            case kVK_ANSI_K: appState.moveSelection(delta: -1); return nil
            case kVK_ANSI_P:
                if let item = appState.selectedItem {
                    appState.toggleFavorite(item)
                }
                return nil
            case kVK_ANSI_E:
                appState.beginEditingSelected()
                return nil
            case kVK_ANSI_Backslash:
                appState.togglePreviewPane()
                return nil
            case kVK_ANSI_C:
                // Copy selected/merged item(s) unless user highlighted text inside a TextView/search field
                if let tv = floatingPanel.firstResponder as? NSTextView, tv.selectedRange().length > 0 {
                    return event
                }
                appState.copySelectedOrMerged(plainTextOnly: false)
                return nil
            case kVK_ANSI_A:
                if appState.isMultiSelectMode || !appState.multiSelectedIds.isEmpty || appState.searchQuery.isEmpty {
                    appState.selectAllVisibleForMultiSelect()
                    return nil
                }
                return event
            case kVK_Delete:
                appState.deleteSelectedOrMerged()
                return nil
            case kVK_ANSI_Comma:
                openSettingsWindow()
                return nil
            case kVK_ANSI_Q:
                NSApp.terminate(nil)
                return nil
            default:
                break
            }
        }

        // Cmd + Shift + 1..9 -> plain text quick paste
        if flags == [.command, .shift] {
            let slotMap: [Int: Int] = [
                kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3,
                kVK_ANSI_4: 4, kVK_ANSI_5: 5, kVK_ANSI_6: 6,
                kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9
            ]
            if let slot = slotMap[keyCode] {
                appState.pasteQuickSlot(slot, plainTextOnly: true)
                return nil
            }
        }

        // Navigation & action keys
        switch keyCode {
        case kVK_DownArrow:
            appState.moveSelection(delta: 1, extendMultiSelection: flags.contains(.shift))
            return nil
        case kVK_UpArrow:
            appState.moveSelection(delta: -1, extendMultiSelection: flags.contains(.shift))
            return nil
        case kVK_Return, kVK_ANSI_KeypadEnter:
            let plainOnly = flags.contains(.shift)
            appState.pasteSelectedOrMerged(plainTextOnly: plainOnly)
            return nil
        case kVK_Tab:
            appState.cycleTab(reverse: flags.contains(.shift))
            return nil
        case kVK_Escape:
            if appState.isMultiSelectMode || !appState.multiSelectedIds.isEmpty {
                appState.exitMultiSelect()
            } else if !appState.searchQuery.isEmpty {
                appState.updateSearchQuery("")
            } else {
                floatingPanel.hidePanel()
            }
            return nil
        default:
            return event
        }
    }
}
