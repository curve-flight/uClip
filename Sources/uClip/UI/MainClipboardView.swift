import AppKit
import SwiftUI
import uClipCore

struct MainClipboardView: View {
    @Bindable var appState: AppState

    // Local transient split ratio during live drag — avoids mutating @Observable AppState per frame
    @State private var liveLeftRatio: CGFloat?
    @State private var dragStartRatio: CGFloat = 0.43

    var body: some View {
        ZStack(alignment: .bottom) {
            if appState.settings.enableGlassEffect {
                VisualEffectBackground(material: .popover, blendingMode: .behindWindow)
            } else {
                Color(nsColor: .windowBackgroundColor)
            }

            VStack(spacing: 0) {
                WindowDragHandle()
                    .frame(maxWidth: .infinity, minHeight: 7, maxHeight: 7)

                searchHeader
                Divider().opacity(0.35)

                if !appState.accessibilityTrusted && !appState.hideAccessibilityBanner {
                    accessibilityBanner
                    Divider().opacity(0.28)
                }

                if let release = appState.availableBannerRelease {
                    updateAvailableBanner(release)
                    Divider().opacity(0.28)
                }

                filterBar
                Divider().opacity(0.32)

                splitContentArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().opacity(0.3)
                footerHintBar
            }

            if let toast = appState.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.76), in: Capsule())
                    .padding(.bottom, 38)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: appState.settings.enableGlassEffect
                            ? [Color.white.opacity(0.34), Color.primary.opacity(0.10)]
                            : [Color.primary.opacity(0.16), Color.primary.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
        )
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(.secondary)

            SearchTextField(
                text: Binding(
                    get: { appState.searchQuery },
                    set: { appState.updateSearchQuery($0) }
                ),
                placeholder: "搜索剪贴板（文本、文件名、图片文字）",
                focusTrigger: appState.focusSearchTrigger
            )
            .frame(height: 26)

            if !appState.searchQuery.isEmpty {
                Button {
                    appState.updateSearchQuery("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("清空搜索 (Esc)")
            }

            HStack(spacing: 3) {
                IconActionButton(
                    systemName: "checklist",
                    help: appState.isMultiSelectMode ? "退出多选模式 (Esc)" : "多选合并复制（也可 ⌘+点击 或 ⇧+点击）",
                    isActive: appState.isMultiSelectMode || !appState.multiSelectedIds.isEmpty
                ) {
                    appState.toggleMultiSelectMode()
                }

                IconActionButton(
                    systemName: "sidebar.right",
                    help: appState.settings.showPreviewPane ? "隐藏右侧预览面板 (⌘\\)" : "显示右侧预览面板 (⌘\\)",
                    isActive: appState.settings.showPreviewPane
                ) {
                    appState.togglePreviewPane()
                }

                IconActionButton(
                    systemName: appState.isPinnedWindow ? "pin.fill" : "pin",
                    help: appState.isPinnedWindow ? "取消窗口置顶" : "固定窗口置顶",
                    isActive: appState.isPinnedWindow,
                    activeColor: .orange
                ) {
                    appState.isPinnedWindow.toggle()
                    appState.showToast(appState.isPinnedWindow ? "已固定窗口置顶" : "已取消固定")
                }

                IconActionButton(
                    systemName: "gearshape",
                    help: "偏好设置 (⌘,)"
                ) {
                    appState.onRequestOpenSettings?()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 5)
        .padding(.bottom, 11)
    }

    // MARK: - Accessibility Banner

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
            Text("开启「辅助功能」权限后，按回车可直接粘贴到原窗口")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("前往开启") {
                _ = PasteService.isAccessibilityTrusted(prompt: true)
                PasteService.openAccessibilitySettings()
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button {
                appState.hideAccessibilityBanner = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.07))
    }

    private func updateAvailableBanner(_ release: ReleaseInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
            Text("发现新版本 \(release.tagName) 可供下载")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("查看更新") {
                appState.onRequestOpenUpdateWindow?()
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button {
                appState.updateService.isBannerDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.07))
    }

    // MARK: - Full-Width Segmented Filter Bar

    private var filterBar: some View {
        HStack(spacing: 2) {
            ForEach(FilterTab.allCases) { tab in
                let active = appState.selectedTab == tab
                Button {
                    appState.selectTab(tab)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(0.85))
                        Text(tab.title)
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(
                        active ? Color(nsColor: .controlBackgroundColor).opacity(0.96) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - 120fps Native Resizable Split Area

    private var splitContentArea: some View {
        GeometryReader { geo in
            let totalWidth = max(1, geo.size.width)
            let activeRatio = liveLeftRatio ?? CGFloat(appState.settings.leftPaneRatio)

            if appState.settings.showPreviewPane {
                let minLeft: CGFloat = 220
                let minRight: CGFloat = 250
                let clampedLeft = min(
                    max(minLeft, totalWidth * activeRatio),
                    max(minLeft, totalWidth - minRight)
                )

                HStack(spacing: 0) {
                    ClipListPane(appState: appState)
                        .frame(width: clampedLeft)
                        .frame(maxHeight: .infinity)

                    NativeSplitHandle(
                        axis: .horizontal,
                        onDragBegin: {
                            dragStartRatio = clampedLeft / totalWidth
                            liveLeftRatio = dragStartRatio
                        },
                        onDragDelta: { dx in
                            let raw = dragStartRatio + dx / totalWidth
                            let minR = minLeft / totalWidth
                            let maxR = max(minR, (totalWidth - minRight) / totalWidth)
                            var t = Transaction()
                            t.disablesAnimations = true
                            withTransaction(t) {
                                liveLeftRatio = min(max(raw, minR), maxR)
                            }
                        },
                        onDragEnd: { dx in
                            let raw = dragStartRatio + dx / totalWidth
                            let minR = minLeft / totalWidth
                            let maxR = max(minR, (totalWidth - minRight) / totalWidth)
                            let finalRatio = min(max(raw, minR), maxR)
                            liveLeftRatio = nil
                            appState.setLeftPaneRatio(Double(finalRatio))
                        },
                        onDoubleClick: {
                            liveLeftRatio = nil
                            appState.setLeftPaneRatio(AppSettings.default.leftPaneRatio)
                        }
                    )
                    .frame(width: 9)
                    .frame(maxHeight: .infinity)

                    DetailPreviewPane(appState: appState)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    ClipListPane(appState: appState)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if appState.isShowingMultiSelectSummary {
                        Divider().opacity(0.32)
                        compactMultiSelectActionBar
                    }
                }
            }
        }
    }

    private var compactMultiSelectActionBar: some View {
        HStack(spacing: 8) {
            Text("已选 \(appState.multiSelectedIds.count) 项")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            Picker("", selection: $appState.mergeSeparator) {
                ForEach(MergeSeparator.allCases) { sep in
                    Text(sep.title).tag(sep)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 84)

            Spacer()

            Button("取消") { appState.exitMultiSelect() }
                .controlSize(.small)
            Button("合并复制") { appState.copyMultiSelected() }
                .controlSize(.small)
            Button("合并粘贴") { appState.pasteMultiSelected() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.06))
    }

    // MARK: - Footer Bar

    private var footerHintBar: some View {
        HStack(spacing: 12) {
            if appState.isEditingSelected {
                FooterHint(key: "⌘↵", text: "保存并粘贴")
                FooterHint(key: "Esc", text: "取消编辑")
            } else if appState.isShowingMultiSelectSummary || appState.isMultiSelectMode {
                FooterHint(key: "↵", text: "合并粘贴")
                FooterHint(key: "⌘C", text: "合并复制")
                FooterHint(key: "⌘A", text: "全选")
                FooterHint(key: "Esc", text: "退出")
            } else {
                FooterHint(key: "↵", text: "粘贴")
                FooterHint(key: "⇧↵", text: "纯文本")
                FooterHint(key: "⌘点击", text: "多选")
                FooterHint(key: "⌘\\", text: "预览")
            }

            WindowDragHandle()
                .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16)

            if appState.isMonitoringPaused {
                Button {
                    appState.togglePauseMonitoring()
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text("已暂停")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Text(appState.searchQuery.isEmpty ? "\(appState.totalCount) 项" : "匹配 \(appState.items.count) 项")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6.5)
        .background(Color.primary.opacity(0.02))
    }
}

/// Isolated list pane so parent split drags do not re-evaluate list rows unnecessarily.
private struct ClipListPane: View {
    let appState: AppState

    var body: some View {
        if appState.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: appState.searchQuery.isEmpty ? "tray" : "magnifyingglass")
                    .font(.system(size: 26, weight: .ultraLight))
                    .foregroundStyle(.tertiary)
                Text(appState.searchQuery.isEmpty ? "暂无记录" : "无匹配结果")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                if appState.searchQuery.isEmpty {
                    Text("复制文字、截图或文件将自动记录")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ThinScrollView {
                    LazyVStack(spacing: 0) {
                        let multiMode = appState.isMultiSelectMode || !appState.multiSelectedIds.isEmpty
                        let showSummary = appState.isShowingMultiSelectSummary
                        let items = appState.items
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            let isFocused = appState.selectedItemId == item.id
                            let order = appState.multiSelectOrder(for: item.id)

                            ClipRowView(
                                item: item,
                                index: idx,
                                isFocused: isFocused,
                                isExplicitSelection: appState.hasExplicitSelection,
                                showCheckboxes: multiMode,
                                showMultiSummary: showSummary,
                                multiSelectOrder: order,
                                appState: appState
                            )
                            .id(item.id)

                            if idx < items.count - 1 {
                                let nextItem = items[idx + 1]
                                let nextFocused = appState.selectedItemId == nextItem.id
                                let nextChecked = appState.multiSelectOrder(for: nextItem.id) != nil
                                let hideDivider = isFocused || nextFocused || order != nil || nextChecked

                                Rectangle()
                                    .fill(Color(nsColor: .separatorColor).opacity(hideDivider ? 0 : 0.6))
                                    .frame(height: 0.5)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 1.5)
                            }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: appState.keyboardScrollTrigger) { _, _ in
                    guard let id = appState.selectedItemId else { return }
                    proxy.scrollTo(id, anchor: nil)
                }
            }
        }
    }
}
