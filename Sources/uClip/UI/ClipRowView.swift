import AppKit
import SwiftUI
import uClipCore

struct ClipRowView: View {
    let item: ClipItem
    let index: Int
    let isFocused: Bool
    let isExplicitSelection: Bool
    let showCheckboxes: Bool
    let showMultiSummary: Bool
    let multiSelectOrder: Int?
    let appState: AppState

    @State private var isHovered = false
    @State private var lastTapTime: Date = .distantPast

    private var isChecked: Bool { multiSelectOrder != nil }
    private var showSolidHighlight: Bool { isFocused && isExplicitSelection && !showMultiSummary }
    private var showOutlineHighlight: Bool { isFocused && !isExplicitSelection && !showMultiSummary }

    private var parsedColor: RGBAValue? {
        item.type == .text ? ContentAnalyzer.parseColor(from: item.plainText) : nil
    }

    private var parsedURL: URL? {
        item.type == .text ? ContentAnalyzer.parseURL(from: item.plainText) : nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if showCheckboxes {
                multiSelectBadge
            }

            leadingVisual

            VStack(alignment: .leading, spacing: 3) {
                titleContent
                subtitleRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingMeta
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderLineWidth)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { handleClick() }
        .contextMenu { contextMenuContent }
    }

    private func handleClick() {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.shift) {
            appState.rangeSelect(to: item.id)
            return
        }
        if flags.contains(.command) || appState.isMultiSelectMode {
            appState.toggleMultiSelection(for: item.id)
            return
        }

        let now = Date()
        if appState.selectedItemId == item.id && appState.hasExplicitSelection && now.timeIntervalSince(lastTapTime) < 0.34 {
            lastTapTime = .distantPast
            appState.paste(item: item, plainTextOnly: false)
        } else {
            appState.cancelEditing()
            appState.selectedItemId = item.id
            appState.hasExplicitSelection = true
            lastTapTime = now
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        if showSolidHighlight {
            Color.accentColor
        } else if isChecked {
            Color.accentColor.opacity(isFocused ? 0.22 : 0.13)
        } else if showOutlineHighlight {
            Color.accentColor.opacity(isHovered ? 0.09 : 0.045)
        } else if isFocused {
            Color.primary.opacity(0.09)
        } else if isHovered {
            Color.primary.opacity(0.055)
        } else {
            Color.clear
        }
    }

    private var borderColor: Color {
        if showOutlineHighlight {
            return Color.accentColor.opacity(0.75)
        }
        if isChecked && !showSolidHighlight {
            return Color.accentColor.opacity(0.45)
        }
        return .clear
    }

    private var borderLineWidth: CGFloat {
        if showOutlineHighlight { return 1.25 }
        if isChecked && !showSolidHighlight { return 1 }
        return 0
    }

    private var primaryColor: Color { showSolidHighlight ? .white : .primary }
    private var secondaryColor: Color { showSolidHighlight ? .white.opacity(0.78) : .secondary }

    private var multiSelectBadge: some View {
        ZStack {
            if let order = multiSelectOrder {
                Circle()
                    .fill(showSolidHighlight ? Color.white : Color.accentColor)
                    .frame(width: 19, height: 19)
                Text("\(order)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(showSolidHighlight ? Color.accentColor : Color.white)
            } else {
                Circle()
                    .strokeBorder(
                        showSolidHighlight ? Color.white.opacity(0.65) : Color.secondary.opacity(0.45),
                        lineWidth: 1.3
                    )
                    .frame(width: 19, height: 19)
            }
        }
    }

    @ViewBuilder
    private var leadingVisual: some View {
        switch item.type {
        case .text:
            if let rgba = parsedColor {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha))
                    .frame(width: 24, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(showSolidHighlight ? Color.white.opacity(0.6) : Color.primary.opacity(0.18), lineWidth: 0.8)
                    )
            } else if parsedURL != nil {
                Image(systemName: "globe")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(showSolidHighlight ? Color.white : Color.accentColor)
                    .frame(width: 24, height: 24)
                    .background(
                        showSolidHighlight ? Color.white.opacity(0.18) : Color.accentColor.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }

        case .image:
            if let thumb = appState.thumbnailImage(for: item) {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 40, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(showSolidHighlight ? Color.white.opacity(0.45) : Color.primary.opacity(0.14), lineWidth: 0.6)
                    )
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 14))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 40, height: 30)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }

        case .file:
            if let firstPath = item.filePaths.first {
                Image(nsImage: appState.fileIcon(for: firstPath))
                    .resizable()
                    .frame(width: 26, height: 26)
            } else {
                Image(systemName: "doc.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 26, height: 26)
            }
        }
    }

    @ViewBuilder
    private var titleContent: some View {
        switch item.type {
        case .text:
            Text(cleanSingleLine(item.plainText))
                .font(.system(size: 12.8, weight: showSolidHighlight ? .medium : .regular))
                .foregroundStyle(primaryColor)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

        case .image:
            Text(item.ocrText.isEmpty ? "图片 \(item.imageWidth) × \(item.imageHeight)" : cleanSingleLine(item.ocrText))
                .font(.system(size: 12.8, weight: showSolidHighlight ? .medium : .regular))
                .foregroundStyle(primaryColor)
                .lineLimit(1)

        case .file:
            Text(item.displaySummary)
                .font(.system(size: 12.8, weight: .medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
        }
    }

    private var subtitleRow: some View {
        HStack(spacing: 5) {
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(showSolidHighlight ? Color.white : Color.orange)
            }
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 8.5))
                    .foregroundStyle(showSolidHighlight ? Color.white : Color.yellow)
            }

            Text(ContentAnalyzer.formatRelativeTime(item.updatedAt))
                .font(.system(size: 10.5))
                .foregroundStyle(secondaryColor)

            if item.type == .image {
                Text("· \(item.imageWidth)×\(item.imageHeight)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryColor)
                    .monospacedDigit()
            } else if item.type == .text && item.hasRichFormatting {
                Text("· 富文本")
                    .font(.system(size: 10))
                    .foregroundStyle(secondaryColor)
            } else if item.type == .file && item.filePaths.count > 1 {
                Text("· \(item.filePaths.count) 项")
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryColor)
            }
        }
    }

    private var trailingMeta: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let icon = appState.sourceAppIcon(bundleId: item.sourceBundleId) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 15, height: 15)
                    .opacity(showSolidHighlight ? 0.95 : 0.82)
            }
            if index < 9 && !showCheckboxes {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(showSolidHighlight ? Color.white.opacity(0.75) : Color.secondary.opacity(0.55))
                    .monospacedDigit()
            }
        }
        .frame(minWidth: 24, alignment: .trailing)
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        if showMultiSummary && isChecked {
            Button("合并粘贴已选 \(appState.multiSelectedIds.count) 项 (↵)") {
                appState.pasteMultiSelected()
            }
            Button("合并复制已选 \(appState.multiSelectedIds.count) 项 (⌘C)") {
                appState.copyMultiSelected()
            }
            Divider()
        }

        Button("粘贴到原窗口 (↵)") { appState.paste(item: item) }
        Button("粘贴为纯文本 (⇧↵)") { appState.paste(item: item, plainTextOnly: true) }
        Button("仅复制到剪贴板") { appState.copyOnly(item: item) }

        Divider()

        Button(isChecked ? "移出多选" : "加入多选 (⌘点击)") {
            appState.toggleMultiSelection(for: item.id)
        }

        if item.type == .text {
            Button("编辑文本 (⌘E)") {
                appState.selectedItemId = item.id
                appState.beginEditingSelected()
            }
        }

        if let url = parsedURL {
            Button("在浏览器中打开链接") { NSWorkspace.shared.open(url) }
        }

        if item.type == .image {
            if !item.ocrText.isEmpty {
                Button("复制图片识别文字 (OCR)") { appState.copyOCRText(of: item) }
            }
            Button("保存图片为 PNG...") { appState.saveImageToDesktop(item) }
            if let blobPath = item.blobPath {
                Button("重新识别图片文字") {
                    appState.scheduleOCR(for: item.id, blobPath: blobPath)
                    appState.showToast("正在后台识别文字...")
                }
            }
        }

        if item.type == .file {
            Button("在访达中显示") { appState.revealInFinder(item) }
            Button("复制文件路径") { appState.copyOnly(item: item, plainTextOnly: true) }
        }

        Divider()

        Button(item.isFavorite ? "取消收藏" : "加入收藏") { appState.toggleFavorite(item) }
        Button(item.isPinned ? "取消置顶" : "置顶条目") { appState.togglePinned(item) }

        Divider()

        Button("删除", role: .destructive) { appState.deleteItem(item) }
    }

    private func cleanSingleLine(_ raw: String) -> String {
        // Fast prefix slice so 100KB pasted logs never get fully transformed per render
        let prefix = raw.prefix(240)
        return String(prefix)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
