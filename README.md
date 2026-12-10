# uClip

轻量、极速、纯原生 macOS 剪贴板管理工具（Swift + SwiftUI + AppKit，零外部依赖，无需 Xcode）。

## 界面预览

### 简洁单栏列表模式
![uClip 简洁单栏列表模式](docs/images/screenshot-compact2.png)

### 双栏实时预览与图片离线 OCR
![uClip 双栏实时预览与图片离线 OCR](docs/images/screenshot-preview-ocr2.png)

## 核心特性

- **极简原生质感**：纯 Swift + SQLite3 (FTS5) + AppKit/SwiftUI，Apple Spotlight 风格双栏毛玻璃界面，支持自由缩放窗口、拖拽调整左右分栏与 OCR 区域高度、一键开关右侧预览（`⌘\`），通用安装包仅 **~1.8 MB**
- **经典高效交互**：
  - 全局快捷键呼出（默认 `⌥ + V`，偏好设置中可自定义），跟随鼠标所在屏幕弹出，支持全屏应用上方浮现
  - 顶部满宽分类筛选：`全部` / `文本` / `图片` / `文件` / `收藏`（`Tab` 快速切换）
  - 键盘流操作：`↑/↓`（或 `⌘J/K`）选择、`Enter` 自动粘贴到原光标处、`Shift + Enter` 纯文本粘贴、`⌘1~9` 快贴、`⌘E` 原地编辑并粘贴、`⌘P` 收藏、`⌘⌫` 删除、`Esc` 退出/关闭
- **多选合并复制 / 粘贴**：
  - 支持 `⌘ + 点击`、`⇧ + 点击`、`⇧ + ↑/↓` 或点击工具栏多选按钮按顺序勾选多条记录
  - 实时预览合并结果，支持切换拼接分隔符（换行 / 空行 / 空格 / 逗号 / 直接拼接）；多选文件时支持一次性合并粘贴多个文件
- **智能识别与离线 OCR**：
  - 自动识别色值（HEX / RGB / RGBA）展示色卡并支持一键复制、自动识别链接一键打开
  - 内置苹果原生 `Vision` 框架，后台离线识别截图中的中英文文字，搜索框可直接搜到图片里的文字
- **隐私与持久化**：
  - 自动跳过密码管理器隐蔽标记，支持自定义忽略应用黑名单
  - 本地 SQLite 存储于 `~/Library/Application Support/uClip/`，收藏与置顶项永不被自动清理

## 下载与安装（macOS 15+）

1. 前往仓库右侧 **Releases** 页面下载最新的 `uClip-*-macos-universal.dmg`（同时支持 Apple Silicon 与 Intel Mac）。
2. 双击打开 `.dmg`，将 **uClip.app** 拖入 **Applications** 文件夹。
3. 开源版本使用本地自签名（未经 Apple 公证），首次打开若提示「已损坏」或「无法验证开发者」，在终端执行以下命令即可：
   ```bash
   xattr -cr /Applications/uClip.app
   ```
4. 首次使用回车自动粘贴功能时，请在 `系统设置 → 隐私与安全性 → 辅助功能` 中勾选 `uClip`。

## 本地构建与打包

仅需安装 macOS Command Line Tools（无需完整版 Xcode）：

```bash
# 运行核心单元测试
swift run -c release uClipSelfTest

# 构建本机架构 .app 并直接运行
./Scripts/build_app.sh --release --run

# 构建并安装到 /Applications 且运行
./Scripts/build_app.sh --install --run

# 构建 Universal (arm64 + x86_64) 通用 .dmg 安装包及 SHA-256 校验文件
./Scripts/build_dmg.sh --universal --version v1.0.0
```


## License

[MIT](LICENSE)
