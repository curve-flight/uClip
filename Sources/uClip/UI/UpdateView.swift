import AppKit
import SwiftUI
import uClipCore

struct UpdateView: View {
    let appState: AppState
    let onClose: () -> Void

    private var updateService: UpdateService { appState.updateService }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider().opacity(0.35)
            contentSection
            Divider().opacity(0.35)
            footerActions
        }
        .frame(width: 460, height: 340)
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(headerTitle)
                    .font(.system(size: 14.5, weight: .semibold))
                Text(headerSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var headerTitle: String {
        switch updateService.status {
        case .checking:
            return "正在检查更新..."
        case .upToDate:
            return "当前已是最新版本"
        case .available(let release):
            return "发现新版本 \(release.tagName)"
        case .downloading(let release, _, _):
            return "正在下载 \(release.tagName)..."
        case .verifying(let release):
            return "正在校验安装包 \(release.tagName)..."
        case .installing(let release):
            return "正在安装 \(release.tagName)..."
        case .downloaded(let release, _, _):
            return "安装包已就绪（\(release.tagName)）"
        case .failed:
            return "检查或下载更新失败"
        case .idle:
            return "检查 uClip 更新"
        }
    }

    private var headerSubtitle: String {
        switch updateService.status {
        case .available(let release), .downloading(let release, _, _), .verifying(let release), .installing(let release), .downloaded(let release, _, _):
            let arch = UpdateChecker.currentArchitecture
            return "当前版本 v\(updateService.currentVersion)  →  最新版本 v\(release.version)（\(arch)）"
        default:
            return "当前版本 v\(updateService.currentVersion)（\(UpdateChecker.currentArchitecture)）"
        }
    }

    @ViewBuilder
    private var contentSection: some View {
        switch updateService.status {
        case .idle, .checking:
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在从 GitHub Releases 获取最新版本信息...")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .upToDate(let version):
            VStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.green)
                Text("uClip v\(version) 已经是最新正式版本")
                    .font(.system(size: 13, weight: .medium))
                Text("感谢使用小而美的原生剪贴板工具。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .available(let release):
            releaseNotesBody(release)

        case .downloading(let release, let written, let total):
            VStack(spacing: 14) {
                releaseNotesBody(release)

                VStack(alignment: .leading, spacing: 6) {
                    if total > 0 {
                        ProgressView(value: Double(written), total: Double(total))
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }

                    HStack {
                        Text(release.dmgAsset?.name ?? "正在下载 DMG...")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text(progressLabel(written: written, total: total))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }

        case .verifying(let release):
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在进行 SHA-256 完整性校验...")
                    .font(.system(size: 12.5, weight: .medium))
                Text(release.dmgAsset?.name ?? "")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .installing(let release):
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("正在自动替换并重启 uClip \(release.tagName)...")
                    .font(.system(size: 12.5, weight: .medium))
                Text("完成后将自动重新打开新版本，无需手动拖拽。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .downloaded(_, let fileURL, let sha256Verified):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: sha256Verified ? "checkmark.shield.fill" : "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sha256Verified ? "已下载并通过 SHA-256 校验，正在打开安装包" : "已下载完成，正在打开安装包")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(fileURL.path)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("安装步骤：")
                        .font(.system(size: 12, weight: .semibold))
                    Text("1. 在弹出的 DMG 窗口中，将 uClip.app 拖入 Applications 替换旧版。")
                    Text("2. 退出当前 uClip 并重新打开新版即可完成升级。")
                    Text("3. 若首次覆盖后回车粘贴未生效，请在「系统设置 → 辅助功能」中重新勾选 uClip。")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        case .failed(let message):
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func releaseNotesBody(_ release: ReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("更新说明")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let asset = release.dmgAsset, asset.size > 0 {
                    Text("安装包：\(ContentAnalyzer.formatByteSize(asset.size))")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)

            ThinScrollView {
                Text(release.notes.isEmpty ? "此版本包含功能改进与问题修复。" : release.notes)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(.primary.opacity(0.9))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerActions: some View {
        HStack(spacing: 8) {
            switch updateService.status {
            case .available(let release):
                Button("跳过此版本") {
                    appState.skipUpdateVersion(release.version)
                    onClose()
                }
                .controlSize(.small)

                Button("前往 GitHub") {
                    updateService.openReleasePage(release)
                }
                .controlSize(.small)

                Spacer()

                Button("稍后") {
                    onClose()
                }
                .controlSize(.small)

                Button(
                    release.dmgAsset != nil
                        ? (updateService.canInstallInPlace ? "下载并安装更新" : "下载安装包 (DMG)")
                        : "前往下载"
                ) {
                    updateService.downloadUpdate(release)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            case .downloading:
                Spacer()
                Button("取消下载") {
                    updateService.cancelDownload()
                }
                .controlSize(.small)

            case .verifying, .installing, .checking:
                Spacer()
                Button("关闭") {
                    onClose()
                }
                .controlSize(.small)
                .disabled(updateService.status != .checking)

            case .downloaded(_, let fileURL, _):
                Button("在访达中显示") {
                    updateService.revealInFinder(fileURL)
                }
                .controlSize(.small)

                Spacer()

                Button("打开安装包") {
                    updateService.openDownloadedDMG(fileURL)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("关闭") {
                    onClose()
                }
                .controlSize(.small)

            case .failed:
                Button("前往 GitHub") {
                    updateService.openReleasePage(updateService.availableRelease)
                }
                .controlSize(.small)

                Spacer()

                Button("重试") {
                    appState.checkForUpdates(userInitiated: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("关闭") {
                    onClose()
                }
                .controlSize(.small)

            case .upToDate, .idle:
                Button("查看 Releases") {
                    updateService.openReleasePage(nil)
                }
                .controlSize(.small)

                Spacer()

                Button("重新检查") {
                    appState.checkForUpdates(userInitiated: true)
                }
                .controlSize(.small)

                Button("好的") {
                    onClose()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func progressLabel(written: Int64, total: Int64) -> String {
        if total > 0 {
            let pct = Int(min(100, round(Double(written) * 100.0 / Double(total))))
            return "\(ContentAnalyzer.formatByteSize(written)) / \(ContentAnalyzer.formatByteSize(total)) (\(pct)%)"
        }
        return ContentAnalyzer.formatByteSize(written)
    }
}
