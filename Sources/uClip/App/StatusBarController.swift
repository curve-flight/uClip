import AppKit
import Foundation

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let onTogglePanel: () -> Void
    private let onOpenSettings: () -> Void
    private let onCheckUpdates: () -> Void
    private let onTogglePause: () -> Void
    private let onClearUnfavorited: () -> Void
    private let onQuit: () -> Void
    private let isPausedProvider: () -> Bool
    private let hotKeyLabelProvider: () -> String
    private let availableUpdateVersionProvider: () -> String?

    init(
        onTogglePanel: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onCheckUpdates: @escaping () -> Void,
        onTogglePause: @escaping () -> Void,
        onClearUnfavorited: @escaping () -> Void,
        onQuit: @escaping () -> Void,
        isPausedProvider: @escaping () -> Bool,
        hotKeyLabelProvider: @escaping () -> String,
        availableUpdateVersionProvider: @escaping () -> String?
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.onTogglePanel = onTogglePanel
        self.onOpenSettings = onOpenSettings
        self.onCheckUpdates = onCheckUpdates
        self.onTogglePause = onTogglePause
        self.onClearUnfavorited = onClearUnfavorited
        self.onQuit = onQuit
        self.isPausedProvider = isPausedProvider
        self.hotKeyLabelProvider = hotKeyLabelProvider
        self.availableUpdateVersionProvider = availableUpdateVersionProvider
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            updateIcon(paused: false)
        }
    }

    func setVisible(_ visible: Bool) {
        statusItem.isVisible = visible
    }

    func updateIcon(paused: Bool) {
        guard let button = statusItem.button else { return }
        let symbol = paused ? "pause.circle" : "doc.on.clipboard"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "uClip")
        img?.isTemplate = true
        button.image = img
        button.toolTip = paused ? "uClip（已暂停监听）" : "uClip 剪贴板（左键呼出，右键菜单）"
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            onTogglePanel()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu()
        } else {
            onTogglePanel()
        }
    }

    private func showMenu() {
        let menu = NSMenu()

        let openItem = NSMenuItem(
            title: "打开剪贴板 (\(hotKeyLabelProvider()))",
            action: #selector(menuTogglePanel),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let pauseTitle = isPausedProvider() ? "恢复剪贴板监听" : "暂停剪贴板监听"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(menuTogglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())

        let updateTitle: String
        if let newTag = availableUpdateVersionProvider() {
            updateTitle = "发现新版本 \(newTag)..."
        } else {
            updateTitle = "检查更新..."
        }
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(menuCheckUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let settingsItem = NSMenuItem(title: "偏好设置...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let clearItem = NSMenuItem(title: "清理非收藏记录", action: #selector(menuClearUnfavorited), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 uClip", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuTogglePanel() { onTogglePanel() }
    @objc private func menuTogglePause() { onTogglePause() }
    @objc private func menuCheckUpdates() { onCheckUpdates() }
    @objc private func menuOpenSettings() { onOpenSettings() }
    @objc private func menuClearUnfavorited() { onClearUnfavorited() }
    @objc private func menuQuit() { onQuit() }
}
