# uClip 开发与发布协作约束（AGENTS.md）

本文件用于约束所有在本仓库工作的 Agent 及协作者的代码质量、Git 提交规范与默认发版流程。

---

## 1. 项目原则（小而美 & 极致轻量）

- **原生优先**：纯 Swift + AppKit / SwiftUI，不引入 Electron、重型第三方框架或无必要的系统框架链接。
- **低内存红线**：
  - 主进程 `uClip` 不直接链接 `Vision` / `CoreML`；OCR 必须保留在独立的短生命周期子进程 `uClipOCR` 中执行。
  - 浮动面板与设置/更新窗口保持懒加载与关闭/闲置回收机制，避免后台常驻不必要的图层与大图缓存。
  - 列表查询避免预加载 `rtf_data` / `html_data` 等大 BLOB，保持按需读取。
- **流畅体验优先**：任何内存或存储优化都不得引入可感知的界面卡顿或滚动掉帧。

---

## 2. 提交前必检项

每次 `git commit` 前必须完成以下验证：

1. Release 编译通过，无新增错误：
   ```bash
   swift build -c release
   ```
2. 全部核心自测通过：
   ```bash
   swift run -c release uClipSelfTest
   ```
3. 检查 `git status`，禁止提交编译产物、临时文件与系统文件（如 `dist/`、`.build/`、`.DS_Store`）。

---

## 3. Git 提交规范（Conventional Commits）

所有提交信息必须遵循 `<type>: <summary>` 或 `<type>(<scope>): <summary>` 格式，首行简洁明确（英文为主，必要时附中文正文）：

| Type | 说明 |
| :--- | :--- |
| `feat` | 新增用户可见功能 |
| `fix` | 修复 Bug |
| `perf` | 性能或内存优化 |
| `refactor` | 代码重构（不改变外部行为） |
| `ui` / `style` | 界面样式与交互细节调整 |
| `docs` | 文档变更（如 `README.md`、`AGENTS.md`） |
| `test` | 新增或完善测试 |
| `chore` | 构建脚本、CI 配置、版本维护等杂项 |

示例：
- `feat: add GitHub Releases online updater with SHA-256 verification`
- `perf: isolate Vision OCR worker and reclaim idle panel memory`
- `fix: hide native legacy scrollbar gutter on macOS 15`

---

## 4. `main` / `master` 分支默认发布与打 Tag 规范

**核心约束**：每次向 `main` 或 `master` 分支提交并推送代码时，除非用户明确要求「仅提交代码、暂不发版/不打 tag」，否则**默认执行以下完整发布流程**：

1. **确定新版本号（SemVer `vX.Y.Z`）**：
   - 查看最新 tag：`git tag --sort=-v:refname | head -n 1`
   - 若用户指定了版本号，按用户指定值；否则默认按语义化版本递增：
     - 常规修复 / 优化 / 样式调整 / 文档同步：Patch +1（例如 `v1.0.2` → `v1.0.3`）
     - 较大功能里程碑（用户明确要求时）：Minor +1（例如 `v1.0.3` → `v1.1.0`）
   - 同步更新 `Resources/Info.plist` 中的 `CFBundleShortVersionString`（去掉前缀 `v`，如 `1.0.3`）并递增 `CFBundleVersion`。

2. **本地 Release 构建与验收**：
   - 运行核心自测：`swift run -c release uClipSelfTest`
   - 执行本地 Release 打包（验证 `.app` 与 `uClipOCR` 签名无误）：
     ```bash
     ./Scripts/build_app.sh --release --version <X.Y.Z>
     ```
   - 如需同步更新本机正在运行的版本，可追加 `--run`（或 `--install --run`）。

3. **提交代码、创建 Tag 并推送到远程**：
   ```bash
   git add <changed-files>
   git commit -m "<type>: <summary>"
   git tag -a v<X.Y.Z> -m "Release v<X.Y.Z>"
   git push origin <main|master>
   git push origin v<X.Y.Z>
   ```

4. **CI 自动发布衔接**：
   - 推送 `v*` tag 后，`.github/workflows/release.yml` 将自动构建 `arm64` 与 `x86_64` DMG 及 `.sha256` 校验文件，并发布为正式 GitHub Release（`make_latest: true`），供客户端「检查更新」自动发现。
