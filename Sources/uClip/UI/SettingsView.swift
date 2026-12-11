import AppKit
import Carbon
import SwiftUI
import uClipCore

struct SettingsView: View {
    @Bindable var appState: AppState
    let onReregisterHotKey: () -> Void

    @State private var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled
    @State private var newBundleId: String = ""
    @State private var showClearAllConfirm = false
    @State private var diskUsageText: String = ""

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }

            storageTab
                .tabItem {
                    Label("历史与存储", systemImage: "internaldrive")
                }

            privacyTab
                .tabItem {
                    Label("隐私过滤", systemImage: "hand.raised")
                }
        }
        .padding(18)
        .frame(width: 500, height: 500)
        .onAppear {
            launchAtLogin = LaunchAtLoginManager.isEnabled
            appState.refreshAccessibilityStatus()
            diskUsageText = appState.totalDiskUsageFormatted()
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("呼出快捷键") {
                HStack {
                    Text("全局呼出 / 隐藏")
                    Spacer()
                    HotKeyRecorderButton(
                        keyCode: appState.settings.hotKeyCode,
                        modifiers: appState.settings.hotKeyModifiers
                    ) { code, mods in
                        appState.updateSettings({ s in
                            s.hotKeyCode = code
                            s.hotKeyModifiers = mods
                        }, reregisterHotKey: onReregisterHotKey)
                    }
                    Button("重置默认") {
                        appState.updateSettings({ s in
                            s.hotKeyCode = AppSettings.default.hotKeyCode
                            s.hotKeyModifiers = AppSettings.default.hotKeyModifiers
                        }, reregisterHotKey: onReregisterHotKey)
                    }
                    .controlSize(.small)
                }
            }

            Section("行为偏好") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        if LaunchAtLoginManager.setEnabled(newValue) {
                            launchAtLogin = newValue
                        }
                    }
                ))

                Toggle("粘贴后将条目移至列表顶部", isOn: Binding(
                    get: { appState.settings.moveToTopOnPaste },
                    set: { val in
                        appState.updateSettings { $0.moveToTopOnPaste = val }
                    }
                ))

                Toggle("自动识别图片文字（原生离线 OCR，支持搜图文字）", isOn: Binding(
                    get: { appState.settings.enableOCR },
                    set: { val in
                        appState.updateSettings { $0.enableOCR = val }
                    }
                ))

                Toggle("启用毛玻璃背景特效（关闭后使用纯色背景）", isOn: Binding(
                    get: { appState.settings.enableGlassEffect },
                    set: { val in
                        appState.updateSettings { $0.enableGlassEffect = val }
                    }
                ))

                VStack(alignment: .leading, spacing: 3) {
                    Toggle("隐藏顶部菜单栏图标", isOn: Binding(
                        get: { appState.settings.hideMenuBarIcon },
                        set: { val in
                            appState.updateSettings { $0.hideMenuBarIcon = val }
                        }
                    ))
                    if appState.settings.hideMenuBarIcon {
                        let hk = HotKeyManager.displayString(
                            keyCode: appState.settings.hotKeyCode,
                            modifiers: appState.settings.hotKeyModifiers
                        )
                        Text("隐藏后可通过 \(hk) 呼出面板，按 ⌘, 打开设置或 ⌘Q 退出")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("系统权限") {
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(appState.accessibilityTrusted ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(appState.accessibilityTrusted ? "辅助功能权限已授予（支持自动粘贴）" : "未授予辅助功能权限（当前仅复制不自动粘贴）")
                            .font(.system(size: 12))
                    }
                    Spacer()
                    if !appState.accessibilityTrusted {
                        Button("前往授权") {
                            _ = PasteService.isAccessibilityTrusted(prompt: true)
                            PasteService.openAccessibilitySettings()
                        }
                        .controlSize(.small)
                    }
                    Button("刷新") {
                        appState.refreshAccessibilityStatus()
                    }
                    .controlSize(.small)
                }
            }

            Section("软件更新") {
                Toggle("自动检查更新（每日一次）", isOn: Binding(
                    get: { appState.settings.autoCheckUpdates },
                    set: { val in
                        appState.updateSettings { $0.autoCheckUpdates = val }
                    }
                ))

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前版本 v\(appState.updateService.currentVersion)")
                            .font(.system(size: 12.5))
                            .monospacedDigit()
                        Text(updateStatusSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(appState.updateService.availableRelease != nil ? Color.accentColor : Color.secondary)
                    }
                    Spacer()
                    if appState.updateService.availableRelease != nil {
                        Button("查看更新") {
                            appState.onRequestOpenUpdateWindow?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button(appState.updateService.isBusy ? "检查中..." : "检查更新") {
                            appState.checkForUpdates(userInitiated: true)
                            appState.onRequestOpenUpdateWindow?()
                        }
                        .disabled(appState.updateService.isBusy)
                        .controlSize(.small)
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("退出 uClip", role: .destructive) {
                        NSApp.terminate(nil)
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var updateStatusSummary: String {
        switch appState.updateService.status {
        case .checking:
            return "正在检查 GitHub Releases..."
        case .upToDate:
            return "已是最新正式版本"
        case .available(let release):
            return "发现新版本 \(release.tagName)"
        case .downloading(let release, _, _):
            return "正在下载 \(release.tagName)..."
        case .verifying:
            return "正在校验安装包 SHA-256..."
        case .installing(let release):
            return "正在安装 \(release.tagName) 并准备重启..."
        case .downloaded(let release, _, _):
            return "\(release.tagName) 安装包已就绪"
        case .failed(let msg):
            return msg
        case .idle:
            if let release = appState.updateService.availableRelease {
                return "发现新版本 \(release.tagName)"
            }
            return "通过 GitHub Releases 获取安全校验更新包"
        }
    }

    // MARK: - Storage Tab

    private var storageTab: some View {
        Form {
            Section("自动保留策略（收藏与置顶项永不自动清理）") {
                Picker("最大保存条数", selection: Binding(
                    get: { appState.settings.maxHistoryCount },
                    set: { val in
                        appState.updateSettings { $0.maxHistoryCount = val }
                        diskUsageText = appState.totalDiskUsageFormatted()
                    }
                )) {
                    Text("200 条").tag(200)
                    Text("500 条").tag(500)
                    Text("1,000 条").tag(1000)
                    Text("3,000 条").tag(3000)
                    Text("无限制").tag(0)
                }

                Picker("历史保留天数", selection: Binding(
                    get: { appState.settings.retentionDays },
                    set: { val in
                        appState.updateSettings { $0.retentionDays = val }
                        diskUsageText = appState.totalDiskUsageFormatted()
                    }
                )) {
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("永久保留").tag(0)
                }
            }

            Section("本地存储管理") {
                HStack {
                    Text("当前占用空间（数据库 + 图片缓存）")
                    Spacer()
                    Text(diskUsageText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack {
                    Button("清理非收藏记录") {
                        appState.clearUnfavorited()
                        diskUsageText = appState.totalDiskUsageFormatted()
                    }
                    Spacer()
                    Button("清空全部记录", role: .destructive) {
                        showClearAllConfirm = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .alert("确认清空全部剪贴板记录？", isPresented: $showClearAllConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认清空", role: .destructive) {
                appState.clearAllHistory()
                diskUsageText = appState.totalDiskUsageFormatted()
            }
        } message: {
            Text("此操作会删除包括收藏与图片在内的所有本地记录，且无法恢复。")
        }
    }

    // MARK: - Privacy Tab

    private var privacyTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("来自以下应用的复制操作将被自动忽略（系统密码管理器与敏感标记内容默认已跳过）：")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            List {
                ForEach(appState.settings.ignoredBundleIds, id: \.self) { bundleId in
                    HStack {
                        if let icon = appState.sourceAppIcon(bundleId: bundleId) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 16, height: 16)
                        }
                        Text(bundleId)
                            .font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Button {
                            appState.updateSettings { s in
                                s.ignoredBundleIds.removeAll { $0 == bundleId }
                            }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                TextField("输入 Bundle ID（如 com.example.app）", text: $newBundleId)
                    .textFieldStyle(.roundedBorder)

                Button("添加") {
                    let trimmed = newBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if !appState.settings.ignoredBundleIds.contains(trimmed) {
                        appState.updateSettings { $0.ignoredBundleIds.append(trimmed) }
                    }
                    newBundleId = ""
                }

                Menu("从运行中添加") {
                    let runningApps = NSWorkspace.shared.runningApplications
                        .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
                        .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }

                    ForEach(runningApps, id: \.processIdentifier) { app in
                        if let bid = app.bundleIdentifier {
                            Button("\(app.localizedName ?? bid) (\(bid))") {
                                if !appState.settings.ignoredBundleIds.contains(bid) {
                                    appState.updateSettings { $0.ignoredBundleIds.append(bid) }
                                }
                            }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }
}

/// Interactive hotkey recorder control using a temporary local NSEvent monitor.
private struct HotKeyRecorderButton: View {
    let keyCode: UInt32
    let modifiers: UInt32
    let onRecord: (UInt32, UInt32) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? "请按下组合键..." : HotKeyManager.displayString(keyCode: keyCode, modifiers: modifiers))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    isRecording ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = UInt32(event.keyCode)
            if code == UInt32(kVK_Escape) {
                stopRecording()
                return nil
            }
            let carbonMods = HotKeyManager.carbonModifiers(from: event.modifierFlags)
            guard carbonMods != 0 else {
                return nil
            }
            onRecord(code, carbonMods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}
