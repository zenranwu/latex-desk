# LaTeX Desk

<img src="docs/images/icon.png" alt="LaTeX Desk icon" width="112">

可双击运行的 macOS 本地 LaTeX 写作应用。原生启动窗口 + 隔离的 VS Code + LaTeX Workshop，复用本机 MacTeX；不维护 VS Code 分叉。

**[下载 macOS 安装包](https://github.com/zenranwu/latex-desk/releases/latest)** · [使用指南](docs/USER_GUIDE.html) · [反馈问题](https://github.com/zenranwu/latex-desk/issues) · [MIT 许可证](LICENSE)

- 左侧源码、右侧 PDF，保存编译，支持源码与 PDF 双向定位。
- 本地源码历史、命名版本和只读对比；删除红底、新增绿底，始终按旧版本 → 新版本比较。
- 各主文件独立的窗口状态、编译缓存与信任设置，支持最近项目显示名。
- 外部 PDF 保存后自动刷新预览，兼容 pdfLaTeX、XeLaTeX、LuaLaTeX 及参考文献工具。

## 安装

| 项目 | 要求 |
| --- | --- |
| Mac | Apple Silicon（M 系列），暂不提供 Intel / Windows / Linux 版本 |
| macOS | 本版本在 14.8.3 实测；还需满足所安装 VS Code、MacTeX 版本的系统要求 |
| 编辑器 | 官方 [Visual Studio Code](https://code.visualstudio.com/docs/setup/mac)，1.114 或更新版本，放入“应用程序” |
| TeX 环境 | 完整 [MacTeX](https://tug.org/mactex/)，包含 latexmk、三种引擎、BibTeX、Biber 和 SyncTeX |

1. 安装 VS Code 和 MacTeX。应用会检查缺失工具，不会自动下载依赖。
2. 从 [Releases](https://github.com/zenranwu/latex-desk/releases/latest) 下载 `LaTeX-Desk-0.4.0-arm64.dmg`。GitHub 自动生成的 Source code ZIP 是源码，不是安装包。
3. 打开 DMG，将 **LaTeX Desk.app** 拖到 **Applications**，然后从“应用程序”启动。
4. 点击 **Open .tex…** 选择主文件。也可下载源码后使用 [示例 main.tex](examples/hello/main.tex) 试用。

安装包已包含固定版本 LaTeX Workshop 10.19.0。普通用户无需安装 Node.js、Python 或另行安装 Workshop；本软件不要求付费账号。

当前发布包使用 ad-hoc 签名，尚未做 Apple Developer ID 签名和公证。若首次打开提示无法验证开发者，在确认下载来源及校验值后，按 [Apple 官方说明](https://support.apple.com/en-us/102445)，到“系统设置 → 隐私与安全”选择“仍要打开”。

Release 附带 `SHA256SUMS.txt`，可在下载目录检查：

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## 直接使用

1. 双击 **LaTeX Desk.app**。可将整个 `.app` 拖进“应用程序”或 Dock。
2. 点击 **Open .tex… / Open Project…**，或双击最近项目。主文件不确定时会提供选择。
3. 首次确认 **Trust Project and Open**；VS Code 若再询问信任，只信任当前项目。随后自动编译、打开白色左右双栏。
4. **⌘S** 保存并编译。左下 **Build PDF** 手动编译，**Show in PDF / ⌥⌘J** 正向定位；**双击 PDF 正文**反向定位。**Files / ⌘B** 展开文件树。
5. 保留源码和 PDF 标签并关闭写作窗口；从 LaTeX Desk 重开，恢复文件、双栏及阅读位置。

详细说明：[使用指南](docs/USER_GUIDE.html)（启动器内 **User Guide**；下载 HTML 后用浏览器打开）。构建与验证：[TESTING.md](docs/TESTING.md)。

## 历史与显示名

- 点击写作窗口左下 **History** 或源码右上时钟查看历史。选择两个版本，再点 **Compare changes** 查看文件增删；无论选择顺序，比较始终按较早快照 → 较新快照排列，红色背景 / − 表示删除，绿色背景 / + 表示新增。正文文字仍保留 LaTeX 语法颜色。**Open read-only** 阅读所选版本，比较双方均只读。
- **Save named version…** 记录当前已保存源码并命名；**Name version…** 为旧版本命名，**Named only** 筛选命名版本。未保存编辑请先按 ⌘S。
- 新版首次打开项目开始记录；打开项目、保存源码、检测到外部源码变化时自动快照。记录项目目录内的 UTF-8 LaTeX、BibTeX、样式和文本，不包含 PDF、图片、隐藏文件、符号链接、output/build/dist/node_modules 或目录外的引用。单个文件限 2 MB、快照限 20 MB / 2,000 个源码；读取失败或超限时提示并保留旧历史，不保存残缺快照。暂不提供自动覆盖源码的恢复操作。
- 快照按主文件保存在应用数据目录 `projects/<id>/history/`，相同内容复用存储，不上传、不依赖 Git、不自动清理旧版本。
- Recent Projects 选中一项，点击 **Rename…** 或右键设置显示名。**Use Folder Name** 恢复目录名。别名重开后保留，不改变文件名、目录、正文、项目路径或作者配置。
- 外部保存主文件旁的 PDF 或 `output/` 中的预览 PDF 后，右侧约 1–2 秒内刷新；切回窗口时也检查。等待写入稳定、避开编译，不因此重新编译。外部修改不回写 TeX；下一次编译会按源码重新生成 PDF，SyncTeX 仍对应上次编译。

## 输出与已有项目

- 默认成品：主 `.tex` 同目录、同名 `.pdf`。
- 成功预览与 SyncTeX：`output/<主文件名>.pdf` / `.synctex.gz`；编译缓存位于应用数据目录，各主文件独立。
- 失败时保留上一次成功的成品 PDF 与预览，错误可通过 **Show Problems** 定位源码。
- `.latexmkrc`、`.vscode/settings.json`、已有 `.code-workspace` 都先检查，不改写论文和作者配置。
- **Keep Project Settings** 使用作者 recipe / latexmk 路径；作者若共享缓存，这个模式也会共享。**Use Isolated Output** 保留 latexmk 引擎与宏包设置，但显式覆盖输出/aux/jobname 并停用发布 hook，使用隔离的 latexmk 流程。
- 常见 pdfLaTeX / XeLaTeX / LuaLaTeX、BibTeX / Biber 和交叉引用由本地 latexmk 处理。动态生成的 root、非常规外部输出、多目录 `.code-workspace` 等，需要选择主文件或调整作者 recipe；不会猜测后修改论文。

## 独立体验的边界

启动器是独立原生 App。编辑窗口仍是 VS Code，其菜单与 Dock 图标保留 VS Code 身份；关闭启动器不会退出编辑器。每个主文件有独立 VS Code 进程，因此并开论文会增加内存使用。所有状态在 `~/Library/Application Support/LaTeX Desk/`，普通 VS Code 的配置、扩展不变。

编译不上传论文，也不自动提交、推送、拉取 Git。专用环境禁用 Git、AI 功能与遥测，保留 Workspace Trust；信任后的作者编译脚本仍有普通本机程序权限。首次缺依赖仅显示安装指引，不自动下载 MacTeX。

App 0.4.0 为 **Apple Silicon 原生 arm64** 二进制，不包含 Intel 启动器，不需要 Rosetta。已在本机验证签名与包完整性，跨电脑首次安装尚未验证。

0.1.1 修复了旧版“找不到 Electron”错误：从 VS Code 的 `Info.plist` 读取实际可执行文件名，不再假定它叫 Electron。重新打开项目时会自动更新应用生成的编译入口，保留对应的编辑器状态。

## 维护

结构：`native/` 原生启动器；`runtime/` 根文件发现、环境、编译与安全发布；`extension/` 写作命令、预览和 Workshop 适配；`tests/` 全部独立测试数据。

构建需 Apple Silicon Mac、Xcode Command Line Tools，以及 LaTeX Workshop **10.19.0** 的本地扩展目录。可以用 VS Code CLI 将该版本安装到独立构建目录：

```bash
"/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" \
  --extensions-dir "$PWD/build/workshop" \
  --install-extension James-Yu.latex-workshop@10.19.0
LATEX_DESK_WORKSHOP="$PWD/build/workshop/james-yu.latex-workshop-10.19.0" ./build.sh
./package-dmg.sh
```

若已在默认位置安装固定版本，也可直接运行：

```bash
./build.sh
# 扩展位于其他位置时：
LATEX_DESK_WORKSHOP=/path/to/james-yu.latex-workshop-10.19.0 ./build.sh
```

日常使用不需要单独安装 Node.js / Python：运行时复用 VS Code 内置的 Node。源码测试使用 Node 22+：

```bash
node tests/integration.cjs
node tests/edge-cases.cjs
node tests/launcher.cjs
node tests/history.cjs
node tests/history-direction.cjs
node tests/pdf-refresh.cjs
```

测试只使用 `tests/fixtures/` 与 `tests/state/` / `tests/edge-state/`。桌面集成探针位于 `tests/qa-extension/`，不打包进产品。运行自动化测试前关闭测试论文窗口，避免与保存编译同时写同一测试缓存。

升级应用前先保存并关闭 LaTeX Desk 的写作窗口，再替换 `.app` 并重开。不要单独升级应用内的 Workshop；升级固定版本时须重测适配层，见 [ARCHITECTURE.md](docs/ARCHITECTURE.md)。测试、构建缓存和应用数据不提交进源码仓库。

源码采用 [MIT License](LICENSE)。安装包中的第三方组件及其许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。VS Code 和 MacTeX 由使用者自行安装，不包含在安装包中。

技术依据：[VS Code 独立目录](https://code.visualstudio.com/docs/configure/command-line)、[Workspace Trust](https://code.visualstudio.com/api/extension-guides/workspace-trust)、[LaTeX Workshop 编译](https://github.com/James-Yu/LaTeX-Workshop/wiki/Compile)、[PDF 与 SyncTeX](https://github.com/James-Yu/LaTeX-Workshop/wiki/View)。
