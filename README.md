<div align="center">
  <img src="docs/images/icon.png" width="96" height="96" alt="uClip Icon" />
  <h1>uClip</h1>
  <p><strong>轻量、极速、原生体验的 macOS 剪贴板管理工具</strong></p>

  <p>
    <a href="https://github.com/curve-flight/uClip/releases/latest">
      <img src="https://img.shields.io/github/v/release/curve-flight/uClip?style=flat-square&color=007AFF&label=Release" alt="Release" />
    </a>
    <img src="https://img.shields.io/badge/macOS-15%2B-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="macOS 15+" />
    <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" alt="MIT License" />
    </a>
  </p>

  <p>
    <a href="https://uclip.sophonlock.com">官方网站</a> ·
    <a href="#界面预览">界面预览</a> ·
    <a href="#核心特性">核心特性</a> ·
    <a href="#快捷键">快捷键</a> ·
    <a href="#下载安装">下载安装</a> ·
    <a href="#从源码构建">从源码构建</a>
  </p>
</div>

---

## 界面预览

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/screenshot-compact2.png" alt="简洁单栏列表模式" />
      <br />
      <sub><strong>单栏列表模式</strong> — 聚焦搜索与极速键盘直贴</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/screenshot-preview-ocr2.png" alt="双栏实时预览与图片离线 OCR" />
      <br />
      <sub><strong>双栏预览与实况文本</strong> — 高清预览、离线 OCR 与原地编辑</sub>
    </td>
  </tr>
</table>

---

## 核心特性

- **极致轻量与低内存架构**
  基于 Swift、SwiftUI、AppKit 与原生 SQLite3 (FTS5) 构建，无第三方运行时依赖；支持富文本懒加载、空闲自动回收界面与缓存资源，并通过独立短生命周期子进程执行 Vision OCR，保持极低常驻内存。
- **原生 macOS 视觉与流畅交互**
  遵循 Apple 设计规范的悬浮毛玻璃面板，跟随当前显示器弹出并兼容全屏空间；支持自由缩放窗口、120fps 原生拖拽调整左右分栏及 OCR 区域高度、一键显隐右侧预览与顶部菜单栏图标。
- **多选按序合并**
  支持 `⌘ + 点击`、`⇧ + 点击` 或 `⇧ + ↑/↓` 按勾选顺序多选记录，实时预览合并结果并灵活切换分隔符（换行 / 空行 / 空格 / 逗号 / 直接拼接）；多选文件时支持一次性批量粘贴。
- **离线实况文本 (OCR) 与智能识别**
  自动在后台识别截图中的中英文文字并建入全文索引，搜索框可直接检索图片中的文本；自动识别 HEX / RGB 色值展示色卡、识别链接支持一键打开。
- **本地优先与隐私保护**
  全部数据仅存储于本地 `~/Library/Application Support/uClip/`，无云端上传；自动跳过密码管理器敏感内容，支持自定义忽略应用黑名单，收藏与置顶记录不受历史保留上限清理影响。

---

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ + V` | 全局呼出 / 隐藏面板（可在设置中自定义） |
| `↑` / `↓` 或 `⌘J` / `⌘K` | 上下移动选中条目 |
| `Enter` / 双击 | 粘贴选中项（或多选合并粘贴）到当前光标处 |
| `Shift + Enter` | 粘贴为纯文本（文件条目粘贴路径） |
| `⌘ + 1` ~ `⌘ + 9` | 快速粘贴前 9 条记录（加 `⇧` 为纯文本） |
| `⌘ + 点击` / `⇧ + ↑↓` | 多选 / 连续区间选择 |
| `⌘ + C` | 仅复制选中项（或多选合并复制） |
| `Tab` / `⇧ + Tab` | 切换分类（全部 / 文本 / 图片 / 文件 / 收藏） |
| `⌘ + \` | 显示 / 隐藏右侧预览面板 |
| `⌘ + E` | 原地编辑当前文本（编辑态 `⌘ + Enter` 保存并粘贴） |
| `⌘ + P` | 收藏 / 取消收藏 |
| `⌘ + Backspace` | 删除当前选中项（或批量删除） |
| `⌘ + ,` / `⌘ + Q` | 打开偏好设置 / 退出应用 |
| `Esc` | 依次退出编辑 → 退出多选 → 清空搜索 → 隐藏面板 |

---

## 下载安装

### 方式一：终端一键安装 / 更新（推荐，免浏览器隔离拦截）

```bash
curl -fsSL https://uclip.sophonlock.com/install.sh | bash
```

脚本会自动识别当前 Mac 芯片架构（Apple Silicon / Intel），从 GitHub Releases 下载最新版本并校验 SHA-256，安装到 `/Applications/uClip.app` 后自动启动。安装完成后，后续可通过应用内「检查更新」一键自动替换并重启，无需再次手动拖拽。

### 方式二：手动下载 DMG 安装包

前往 [官方网站](https://uclip.sophonlock.com) 或 [Releases](https://github.com/curve-flight/uClip/releases/latest) 页面，根据 Mac 芯片架构下载对应版本（要求 **macOS 15.0+**）：

| 芯片架构 | 安装包 |
| :--- | :--- |
| **Apple Silicon** (M1 / M2 / M3 / M4) | `uClip-*-macos-arm64.dmg` |
| **Intel** | `uClip-*-macos-x86_64.dmg` |

1. 双击打开 `.dmg`，将 **uClip.app** 拖入 **Applications（应用程序）** 文件夹。
2. 首次启动若触发 macOS 未公证应用拦截，可在 **系统设置 → 隐私与安全性** 中点击 **仍要打开**，或执行：
   ```bash
   xattr -cr /Applications/uClip.app
   ```
3. 首次使用回车自动粘贴功能时，请在 **系统设置 → 隐私与安全性 → 辅助功能** 中勾选 **uClip**。

---

## 从源码构建

```bash
# 运行核心自测
swift run -c release uClipSelfTest

# 构建本机架构并启动
./Scripts/build_app.sh --release --run

# 构建并安装到 /Applications
./Scripts/build_app.sh --install --run

# 分别构建 Apple Silicon 与 Intel 独立 DMG 安装包
./Scripts/build_dmg.sh --arch arm64 --version v1.0.2
./Scripts/build_dmg.sh --arch x86_64 --version v1.0.2
```

---

## 社区与致谢

感谢 [LINUX DO](https://linux.do) 社区的交流与分享，欢迎在社区内一起讨论与反馈使用体验。

---

## License

基于 [MIT License](LICENSE) 开源。
