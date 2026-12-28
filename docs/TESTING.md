# 构建与验证

测试使用人工编写的示例内容；生成的稿件、PDF、应用状态和报告均留在忽略目录中。运行编译测试前，请关闭测试项目的写作窗口。

## 无需 VS Code 或 MacTeX 的检查

需要 Node.js 22 或更新版本；原生窗口优先用本机 Node，兼容模式用 VS Code 内置的 Node。

```bash
node tests/history-direction.cjs
node tests/word-sync.cjs
node tests/pdf-refresh.cjs
node tests/mcp.cjs
```

GitHub Actions 运行以上检查及 JavaScript / shell 语法检查。它们不代表原生 macOS 窗口或跨电脑安装验收。

## 本机完整验证

在 Apple Silicon Mac 上安装 Xcode Command Line Tools、VS Code 和完整 MacTeX，按 README 构建应用后执行：

```bash
node tests/integration.cjs
node tests/edge-cases.cjs
node tests/launcher.cjs
node tests/history.cjs
node tests/history-direction.cjs
node tests/word-sync.cjs
node tests/pdf-refresh.cjs
node tests/mcp.cjs
```

`integration.cjs` 先生成 `tests/fixtures/` 的基础稿件，供 launcher 等测试使用。测试报告写入 `tests/` 或 `tests/state/`，不提交到仓库。其他测试脚本覆盖新建文档、输出迁移、版本升级及人工桌面验收辅助流程。

## v0.4.0 的验证范围

2026-09-27 在 Apple Silicon / macOS 14.8.3 上验证了历史方向回归 23 项、历史和命名 24 项、编译集成 40 项、边界情况 13 项。历史方向回归执行真实 webview 脚本与扩展处理器，并用测试桥接检查原生 diff 的旧版 / 新版参数；此轮不宣称完成真实编辑器像素级验收。

同日为首次公开发布，重新构建后完成启动器 / 打包 14 项、升级 / RevTeX 4 项、词级定位 21 项和 PDF 刷新 12 项检查，并重跑历史方向检查；JavaScript、shell 语法和待提交文件空白检查通过。

发布前还核对 arm64 架构、应用签名、DMG 校验与分发文件中的许可声明。跨电脑首次安装及 Apple 公证不在本机测试覆盖范围内。

## 开发边界

- 保留 Workspace Trust 和按项目确认，不自动编译未信任项目。
- 不把真实稿件、作者配置、应用数据、个人路径或凭据放入测试与提交。
- LaTeX Workshop 固定为 10.19.0；升级时重新验证内部适配接口和源码 / PDF 双向定位。
- 测试探针只用于测试，不包含在发布应用中。
- 应用状态留在 Application Support；不向稿件目录写入启动器或修改作者配置。

## 0.5.0 原生编辑和 MCP

先运行 `./build.sh`。以下测试会在本机用临时项目启动桌面窗口，无需授权真实稿件。

```bash
node tests/native-tools.cjs
node tests/mcp-window.cjs
tests/native-edit.sh
```

第二项启动真实应用、打包的 stdio 服务和 MacTeX。覆盖同名主文件、关闭共享、跨目录路径、版本冲突、重复段落选区、章节修改、排版结果提取、编译失败与恢复、外部写入、关窗及重开。可传入已安装的应用路径。第三项在独立 AppKit 测试宿主内验证未保存手改、拒绝写入、保存、撤销和撤销授权。两项均使用独立数据目录。测试不会替用户配置客户端。

## 0.5.1 一键注册和图标

在安装有 ChatGPT 或 Codex 命令行工具的 Mac 上构建应用后运行以下测试。

```bash
tests/codex-setup.sh
tests/connect-button.sh
```

两项测试仅向独立临时的 HOME 和 CODEX_HOME 写入。第一项验证注册、重复检查、路径修复、冲突和超时。第二项操作真正的 AppKit 按钮并核对配置结果、停用项及其他用户设置。使用 macOS 的 iconutil 打包 16 到 1024 像素的图标，包含标准和 Retina 表示。仓库里的图标预览取自 `build/AppIcon.iconset/icon_256x256.png`。
