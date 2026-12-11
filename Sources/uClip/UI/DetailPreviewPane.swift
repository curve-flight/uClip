import AppKit
import SwiftUI
import uClipCore

struct DetailPreviewPane: View {
    @Bindable var appState: AppState

    // Local transient OCR height during live drag — zero @Observable AppState invalidation per frame
    @State private var liveOCRHeight: CGFloat?
    @State private var dragStartOCRHeight: CGFloat = 110

    var body: some View {
        Group {
            if appState.isShowingMultiSelectSummary {
                multiSelectMergeView
            } else if let item = appState.selectedItem {
                singleItemDetailView(item)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 32, weight: .ultraLight))
                        .foregroundStyle(.quaternary)
                    Text("选择一条记录以预览详情")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.018))
    }

    // MARK: - Multi-Select Merge Preview

    private var multiSelectMergeView: some View {
        let selected = appState.multiSelectedItems
        let allFiles = !selected.isEmpty && selected.allSatisfy { $0.type == .file }
        let mergedText = PasteService.mergedPreviewText(for: selected, separator: appState.mergeSeparator)

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.accentColor)
                Text("已选择 \(selected.count) 项")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("按勾选顺序合并")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("全选") { appState.selectAllVisibleForMultiSelect() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())

                Button("取消") { appState.exitMultiSelect() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.35)

            if !allFiles {
                HStack(spacing: 6) {
                    Text("拼接方式")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(MergeSeparator.allCases) { sep in
                            let active = appState.mergeSeparator == sep
                            Button {
                                appState.mergeSeparator = sep
                            } label: {
                                Text(sep.title)
                                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        active ? Color(nsColor: .controlBackgroundColor) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)

                Divider().opacity(0.25)
            }

            if allFiles {
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(selected.enumerated()), id: \.element.id) { idx, item in
                            ForEach(item.filePaths, id: \.self) { path in
                                HStack(spacing: 8) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(Color.accentColor, in: Circle())
                                    Image(nsImage: appState.fileIcon(for: path))
                                        .resizable()
                                        .frame(width: 20, height: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(URL(fileURLWithPath: path).lastPathComponent)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        Text(path)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                }
                                .padding(8)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                    .padding(14)
                }
            } else {
                ThinScrollView {
                    if mergedText.isEmpty {
                        Text("所选图片暂无可合并的 OCR 文字")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                    } else {
                        Text(mergedText)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                }
                .background(Color.primary.opacity(0.025))
            }

            Divider().opacity(0.35)

            HStack(spacing: 6) {
                IconActionButton(systemName: "star", help: "批量收藏", compact: true) {
                    appState.batchFavoriteMultiSelected()
                }
                IconActionButton(systemName: "trash", help: "批量删除 (⌘⌫)", tint: .red.opacity(0.85), compact: true) {
                    appState.batchDeleteMultiSelected()
                }

                Spacer()

                if !allFiles {
                    Text("\(mergedText.count) 字符")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }

                Button("合并复制") { appState.copyMultiSelected() }
                    .controlSize(.small)
                Button("合并粘贴") { appState.pasteMultiSelected() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Single Item Detail View

    private func singleItemDetailView(_ item: ClipItem) -> some View {
        VStack(spacing: 0) {
            Group {
                switch item.type {
                case .text: textDetailBody(item)
                case .image: imageDetailBody(item)
                case .file: fileDetailBody(item)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().opacity(0.32)
            metadataFooter(item)
            Divider().opacity(0.32)
            singleActionBar(item)
        }
    }

    @ViewBuilder
    private func textDetailBody(_ item: ClipItem) -> some View {
        if appState.isEditingSelected {
            VStack(spacing: 0) {
                HStack {
                    Label("正在编辑文本", systemImage: "pencil")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Text("⌘↵ 保存并粘贴 · Esc 取消")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.06))

                TextEditor(text: $appState.editingText)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
            }
        } else if let rgba = ContentAnalyzer.parseColor(from: item.plainText) {
            colorDetailCard(item: item, rgba: rgba)
        } else {
            VStack(spacing: 0) {
                if let url = ContentAnalyzer.parseURL(from: item.plainText) {
                    HStack(spacing: 8) {
                        Image(systemName: "safari")
                            .foregroundStyle(Color.accentColor)
                        Text(url.host ?? url.absoluteString)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button("打开链接") { NSWorkspace.shared.open(url) }
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.06))
                    Divider().opacity(0.25)
                }

                ThinScrollView {
                    Text(item.plainText)
                        .font(.system(size: 13))
                        .lineSpacing(3.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
            }
        }
    }

    private func colorDetailCard(item: ClipItem, rgba: RGBAValue) -> some View {
        let rInt = Int(round(rgba.red * 255))
        let gInt = Int(round(rgba.green * 255))
        let bInt = Int(round(rgba.blue * 255))
        let hexString = String(format: "#%02X%02X%02X", rInt, gInt, bInt)
        let rgbString = rgba.alpha < 0.999
            ? String(format: "rgba(%d, %d, %d, %.2f)", rInt, gInt, bInt, rgba.alpha)
            : "rgb(\(rInt), \(gInt), \(bInt))"

        return VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha))
                .frame(width: 168, height: 112)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
                )

            Text(item.plainText.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))

            HStack(spacing: 8) {
                Button { appState.copyCustomString(hexString, toast: "已复制 \(hexString)") } label: {
                    Label(hexString, systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, design: .monospaced))
                }
                .controlSize(.small)

                Button { appState.copyCustomString(rgbString, toast: "已复制 \(rgbString)") } label: {
                    Label(rgbString, systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, design: .monospaced))
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private func imageDetailBody(_ item: ClipItem) -> some View {
        GeometryReader { geo in
            let totalHeight = max(1, geo.size.height)
            let minImageHeight: CGFloat = 96
            let minOCRHeight: CGFloat = 68
            let maxOCRHeight = max(minOCRHeight, totalHeight - minImageHeight)
            let activeOCRHeight = liveOCRHeight ?? CGFloat(appState.settings.ocrPaneHeight)
            let clampedOCRHeight = min(max(minOCRHeight, activeOCRHeight), maxOCRHeight)

            VStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let fullImage = appState.fullImage(for: item) {
                            // No expensive live blur shadow during resize for silky 120fps scaling
                            Image(nsImage: fullImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
                                )
                                .padding(12)
                        } else {
                            VStack(spacing: 6) {
                                Image(systemName: "photo")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.tertiary)
                                Text("图片文件不可用")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    HStack(spacing: 4) {
                        if let blobPath = item.blobPath {
                            IconActionButton(
                                systemName: "text.viewfinder",
                                help: "重新识别文字 (OCR)",
                                circularMaterial: true
                            ) {
                                appState.scheduleOCR(for: item.id, blobPath: blobPath)
                                appState.showToast("正在识别图片文字...")
                            }
                        }
                        IconActionButton(
                            systemName: "square.and.arrow.down",
                            help: "保存图片为 PNG",
                            circularMaterial: true
                        ) {
                            appState.saveImageToDesktop(item)
                        }
                    }
                    .padding(10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !item.ocrText.isEmpty {
                    NativeSplitHandle(
                        axis: .vertical,
                        onDragBegin: {
                            dragStartOCRHeight = clampedOCRHeight
                            liveOCRHeight = dragStartOCRHeight
                        },
                        onDragDelta: { dy in
                            // Dragging up (negative dy) expands OCR height
                            let raw = dragStartOCRHeight - dy
                            var t = Transaction()
                            t.disablesAnimations = true
                            withTransaction(t) {
                                liveOCRHeight = min(max(raw, minOCRHeight), maxOCRHeight)
                            }
                        },
                        onDragEnd: { dy in
                            let raw = dragStartOCRHeight - dy
                            let finalHeight = min(max(raw, minOCRHeight), maxOCRHeight)
                            liveOCRHeight = nil
                            appState.setOCRPaneHeight(Double(finalHeight))
                        },
                        onDoubleClick: {
                            liveOCRHeight = nil
                            appState.setOCRPaneHeight(AppSettings.default.ocrPaneHeight)
                        }
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 9)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label("实况文本 (OCR)", systemImage: "text.viewfinder")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("复制文字") { appState.copyOCRText(of: item) }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .contentShape(Rectangle())
                        }
                        ThinScrollView {
                            Text(item.ocrText)
                                .font(.system(size: 12))
                                .lineSpacing(2.5)
                                .foregroundStyle(.primary.opacity(0.92))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .frame(height: clampedOCRHeight)
                    .background(Color.primary.opacity(0.025))
                }
            }
        }
    }

    private func fileDetailBody(_ item: ClipItem) -> some View {
        Group {
            if item.filePaths.count == 1, let path = item.filePaths.first {
                let exists = FileManager.default.fileExists(atPath: path)
                let url = URL(fileURLWithPath: path)
                VStack(spacing: 12) {
                    Image(nsImage: appState.fileIcon(for: path))
                        .resizable()
                        .frame(width: 64, height: 64)
                    Text(url.lastPathComponent)
                        .font(.system(size: 15, weight: .semibold))
                        .multilineTextAlignment(.center)
                    Text(path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(exists ? Color.secondary : Color.red)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding(.horizontal, 20)

                    HStack(spacing: 8) {
                        if exists {
                            Button { appState.revealInFinder(item) } label: {
                                Label("在访达中显示", systemImage: "folder")
                            }
                            .controlSize(.small)
                        } else {
                            Label("原文件已移除", systemImage: "exclamationmark.triangle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.red)
                        }
                        Button { appState.copyOnly(item: item, plainTextOnly: true) } label: {
                            Label("复制路径", systemImage: "doc.on.doc")
                        }
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("共 \(item.filePaths.count) 个文件")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("在访达中显示") { appState.revealInFinder(item) }
                                .controlSize(.small)
                        }
                        .padding(.bottom, 4)

                        ForEach(item.filePaths, id: \.self) { path in
                            let exists = FileManager.default.fileExists(atPath: path)
                            HStack(spacing: 9) {
                                Image(nsImage: appState.fileIcon(for: path))
                                    .resizable()
                                    .frame(width: 24, height: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(URL(fileURLWithPath: path).lastPathComponent)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .lineLimit(1)
                                    Text(path)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(exists ? Color.secondary : Color.red)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    // MARK: - Metadata & Actions

    private func metadataFooter(_ item: ClipItem) -> some View {
        VStack(spacing: 5) {
            metaRow(label: "来源") {
                HStack(spacing: 5) {
                    if let icon = appState.sourceAppIcon(bundleId: item.sourceBundleId) {
                        Image(nsImage: icon).resizable().frame(width: 13, height: 13)
                    }
                    Text(item.sourceAppName ?? "未知应用")
                }
            }
            metaRow(label: "规格") {
                Text(specSummary(item)).monospacedDigit()
            }
            metaRow(label: "时间") {
                Text(ContentAnalyzer.formatExactTime(item.updatedAt)).monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func metaRow<Content: View>(label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundStyle(.tertiary)
            Spacer()
            value().font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
    }

    private func singleActionBar(_ item: ClipItem) -> some View {
        HStack(spacing: 4) {
            if appState.isEditingSelected {
                Spacer()
                Button("取消") { appState.cancelEditing() }
                    .controlSize(.small)
                Button("仅保存") { appState.commitInlineEdit(pasteAfter: false) }
                    .controlSize(.small)
                Button("保存并粘贴") { appState.commitInlineEdit(pasteAfter: true) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                IconActionButton(
                    systemName: item.isFavorite ? "star.fill" : "star",
                    help: item.isFavorite ? "取消收藏 (⌘P)" : "收藏 (⌘P)",
                    tint: item.isFavorite ? .yellow : .secondary,
                    compact: true
                ) { appState.toggleFavorite(item) }

                IconActionButton(
                    systemName: item.isPinned ? "pin.fill" : "pin",
                    help: item.isPinned ? "取消置顶" : "置顶",
                    tint: item.isPinned ? .orange : .secondary,
                    compact: true
                ) { appState.togglePinned(item) }

                if item.type == .text {
                    IconActionButton(systemName: "pencil", help: "编辑文本 (⌘E)", compact: true) {
                        appState.beginEditingSelected()
                    }
                }

                IconActionButton(systemName: "trash", help: "删除 (⌘⌫)", compact: true) {
                    appState.deleteItem(item)
                }

                Spacer()

                if item.type == .text || item.type == .file {
                    Button(item.type == .file ? "粘贴路径" : "纯文本") {
                        appState.paste(item: item, plainTextOnly: true)
                    }
                    .controlSize(.small)
                }

                Button("粘贴") {
                    appState.paste(item: item, plainTextOnly: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func specSummary(_ item: ClipItem) -> String {
        switch item.type {
        case .text:
            let format = item.hasRichFormatting ? "富文本" : "纯文本"
            let lines = item.plainText.utf8.reduce(1) { $0 + ($1 == 10 ? 1 : 0) }
            return "\(format) · \(item.plainText.count) 字符 · \(lines) 行"
        case .image:
            return "PNG · \(item.imageWidth) × \(item.imageHeight) · \(ContentAnalyzer.formatByteSize(item.byteSize))"
        case .file:
            return "文件 · 共 \(item.filePaths.count) 项"
        }
    }
}
