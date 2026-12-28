# LaTeX Desk

<img src="docs/images/icon.png" alt="LaTeX Desk icon" width="112">

macOS 上的本地 LaTeX 写作工具。0.5.1 默认使用 AppKit 编辑源码、PDFKit 预览排版，写作和项目列表共用 LaTeX Desk 的菜单和 Dock 图标。可单独选择 VS Code 兼容模式。

![左侧编辑源码，右侧查看排版，底部为编译状态和 MCP 开关](docs/images/writing.png)

**[下载 0.5.1 安装包（Apple Silicon）](https://github.com/zenranwu/latex-desk/releases/download/v0.5.1/LaTeX-Desk-0.5.1-arm64.dmg)** · [使用指南](docs/USER_GUIDE.html) · [构建与验证](docs/TESTING.md) · [已发布版本](https://github.com/zenranwu/latex-desk/releases) · [MIT 许可证](LICENSE)

## 安装

需要 Apple Silicon Mac、完整 [MacTeX](https://tug.org/mactex/) 和 Node.js 22+（安装于 `/opt/homebrew/bin/node` 或 `/usr/local/bin/node`）。没有独立 Node 时也可使用本机 VS Code 的后台 Node 运行时。兼容模式额外需要官方 [VS Code](https://code.visualstudio.com/docs/setup/mac) 1.114+。应用不自动安装依赖。

打开 DMG，将 **LaTeX Desk.app** 拖入“应用程序”。升级前先保存稿件并关闭旧写作窗口。安装包使用 ad-hoc 签名，尚未做 Apple 公证。可从 [Release 页面](https://github.com/zenranwu/latex-desk/releases/tag/v0.5.1) 下载 `SHA256SUMS.txt`，与 DMG 放在同一目录后运行 `shasum -a 256 -c SHA256SUMS.txt`。

1. 点击 **Open .tex…**，或拖入文件。可用 [示例稿](examples/hello/main.tex) 试写。在 **Recent Projects** 中按名称或路径筛选，回车打开。
2. 选择主文件，确认信任后自动编译。仅在需要 Workshop 功能时勾选 **Use VS Code for this project**，该选项只用于本次打开。
3. **⌘S** 保存并编译，**⌥⌘B** 编译或取消，**⌥⌘J** 从源码跳到 PDF，双击 PDF 正文返回源码。**⌘B** 切换章节，**⌘0** 回到项目列表。
4. 原生模式支持 UTF-8 主文件及常见静态引用的 .tex、.bib。单个文件最多 2 MB。动态宏、外部引用、复杂项目树或依赖扩展补全时可用兼容模式。切换模式前请保存并关闭这一稿件的旧窗口。

## 用 Codex 修改当前稿件

日常写作、编译和预览无需 Codex。要让 Codex 操作正在编辑的稿件，首次安装后按以下步骤连接，整个过程不需要打开终端。

1. 把 **LaTeX Desk.app** 拖到“应用程序”，从那里打开。请先安装带 Codex 的 ChatGPT 桌面版、Codex 应用或 [Codex CLI](https://developers.openai.com/codex/cli/)。
2. 点击项目列表左下角的 **Connect Codex**，也可以从 **Help** 菜单进入。程序会验证本地服务的八个工具并注册到 Codex。看到 **Codex is configured** 就完成了。若当前对话仍找不到工具，可在客户端的 [MCP 设置](https://developers.openai.com/codex/mcp/) 中重启该服务。
3. 打开目标稿件，在右下角打开 **MCP**。选中一段文字，告诉 Codex 想怎么修改。

<img src="docs/images/connect-codex.png" alt="项目列表左下角的 Connect Codex 按钮" width="620">

从 0.5.0 原位置升级无需重新配置。再次点击可以检查已有注册，已停用或自定义的同名服务会保留。如果旧应用已移走且原注册为标准配置，点击 **Update Location** 可更新路径。

原生窗口右下角 **MCP** 默认关闭。打开一次后按主文件的真实路径记住授权，关闭窗口即停止访问，重新打开会使用新的窗口编号。关闭开关可撤销并清除记忆。开启后，同一 macOS 账户下能连接该本地服务的客户端可以读取未保存的内容、编辑已保存的源码、触发本地编译和读取 PDF 文字。请只向你信任的客户端共享，AI 服务会按自身的数据规则处理你发给它的内容。

- “用 LaTeX Desk MCP 把我选中的这段英文改得简洁些，保留公式和引用，编译后检查 PDF。”
- 同时打开多稿时可说项目别名、主文件完整路径，或按 **⇧⌘C** 复制当前窗口的 MCP 标识，粘贴到对话里。复制标识不会复制正文。
- 有未保存修改时先按 **⌘S**。读后发生外部变化、原文重复、选区变化等情况会拒绝不确定的写入。当前文件的 MCP 修改可在编辑器中 **⌘Z** 撤销，保存后生成新快照。编译失败保留上一版 PDF，源码修改仍保留，点 **Log** 查看原因。
- [工具协议与访问范围](docs/ARCHITECTURE.md) · [本机验收](docs/TESTING.md)。兼容模式和关窗稿件不提供 MCP 访问。移除 Codex 配置可执行 `codex mcp remove latex-desk`。

## 历史与显示名

- 原生窗口点 **History**，按时间浏览源文件和已命名版本。选择一个版本后点 **Compare…** 并选另一个版本，按较早到较新查看差异。历史只读。
- 历史按项目目录记录已保存的 UTF-8 LaTeX、BibTeX、样式和文本。隐藏文件、链接、输出目录和二进制文件不参与。每份快照上限 20 MB、2,000 个文件，每个文件最多 2 MB。相同内容去重，无自动清理。
- **Recent Projects** 中右键可设显示名、复制主文件路径或在 Finder 打开。移除最近记录不删除论文、历史或授权。
- 外部保存成品或预览 PDF 后，等待文件写入完成再刷新右侧视图。外部改动不回写源码，重新编译会更新 PDF 和 SyncTeX。

## 输出与已有项目

- 默认成品：主 `.tex` 同目录、同名 `.pdf`。
- 成功预览与 SyncTeX：`output/<主文件名>.pdf` / `.synctex.gz`；编译缓存位于应用数据目录，各主文件独立。
- 失败时保留上一次成功的成品 PDF 与预览，原生窗口点击 **Log** 查看错误，兼容模式使用 **Show Problems** 定位源码。
- `.latexmkrc`、`.vscode/settings.json`、已有 `.code-workspace` 都先检查，不改写论文和作者配置。
- **Keep Project Settings** 使用作者 recipe / latexmk 路径；作者若共享缓存，这个模式也会共享。**Use Isolated Output** 保留 latexmk 引擎与宏包设置，但显式覆盖输出/aux/jobname 并停用发布 hook，使用隔离的 latexmk 流程。
- 常见 pdfLaTeX / XeLaTeX / LuaLaTeX、BibTeX / Biber 和交叉引用由本地 latexmk 处理。动态生成的 root、非常规外部输出、多目录 `.code-workspace` 等，需要选择主文件或调整作者 recipe；不会猜测后修改论文。

## 本机数据

配置、缓存、信任记录和历史位于 `~/Library/Application Support/LaTeX Desk/`。应用不上传稿件或自动操作 Git。编译可能运行项目自身的脚本与 latexmk 配置，请只信任熟悉的稿件。手动选择兼容模式才启动独立的 VS Code 图形界面，普通 VS Code 配置不变。

## 维护

结构包括 `native/` 原生启动器与写作窗口、`runtime/` 根文件发现、环境、编译与安全发布；`extension/` 写作命令、预览和 Workshop 适配；`tests/` 全部独立测试数据。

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

源码测试使用 Node 22+，完整命令见 [TESTING.md](docs/TESTING.md)。

```bash
node tests/integration.cjs
node tests/edge-cases.cjs
node tests/launcher.cjs
node tests/history.cjs
node tests/history-direction.cjs
node tests/pdf-refresh.cjs
node tests/mcp.cjs
node tests/native-tools.cjs
node tests/mcp-window.cjs
tests/native-edit.sh
tests/codex-setup.sh
tests/connect-button.sh
```

测试使用独立的临时目录或 `tests/fixtures/`、`tests/state/` 和 `tests/edge-state/`。桌面集成探针位于 `tests/qa-extension/`，不打包进产品。运行自动化测试前关闭测试论文窗口，避免与保存编译同时写同一测试缓存。

升级应用前先保存并关闭 LaTeX Desk 的写作窗口，再替换 `.app` 并重开。不要单独升级应用内的 Workshop；升级固定版本时须重测适配层，见 [ARCHITECTURE.md](docs/ARCHITECTURE.md)。测试、构建缓存和应用数据不提交进源码仓库。

源码采用 [MIT License](LICENSE)。安装包中的第三方组件及其许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。VS Code 和 MacTeX 由使用者自行安装，不包含在安装包中。

技术依据：[VS Code 独立目录](https://code.visualstudio.com/docs/configure/command-line)、[Workspace Trust](https://code.visualstudio.com/api/extension-guides/workspace-trust)、[LaTeX Workshop 编译](https://github.com/James-Yu/LaTeX-Workshop/wiki/Compile)、[PDF 与 SyncTeX](https://github.com/James-Yu/LaTeX-Workshop/wiki/View)。
