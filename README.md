<p align="center">
  <img src="docs/images/icon.png" width="104" alt="">
</p>
<h1 align="center">LaTeX Desk</h1>
<p align="center">
  <strong>在 Mac 上写论文，源码、PDF 和 AI 助手同屏。</strong><br>
  本地项目库 · 自动保存 · 版本对比 · 内置 AI 写作助手 · MCP 服务
</p>
<p align="center">
  <a href="https://gewu-insight.com/latexdesk/"><strong>LaTeX Desk 官网 ↗</strong></a>　·　<strong>简体中文</strong>　·　<a href="README.en.md">English</a>
</p>
<p align="center">
  <a href="https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-0.6.8-arm64.dmg"><strong>↓ 下载 Mac 版 0.6.8</strong></a>　·
  <a href="https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-Examples-0.6.8.zip">三个示例项目</a>　·
  <a href="https://github.com/zenranwu/latex-desk/releases/tag/v0.6.8">更新说明</a>　·
  <a href="https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/SHA256SUMS.txt">SHA-256</a>
</p>
<p align="center">
  Apple Silicon　·　macOS 12+　·　MacTeX　·　Node.js 22+
</p>

![在 LaTeX Desk 里编辑光学示例，右侧 PDF 显示透射曲线。](docs/images/writing.png)

<p align="center">
  <a href="https://gewu-insight.com/latexdesk/#example">交互演示</a>　·
  <a href="https://gewu-insight.com/latexdesk/USER_GUIDE.html">在线图文手册</a>　·
  <a href="examples/README.md">示例操作说明</a>
</p>

## 在哪里用 AI

| 写作方式 | 如何开始 |
| --- | --- |
| [在编辑器里用内置 AI 助手](https://gewu-insight.com/latexdesk/#ai) | 点 **AI**，选择 Codex 或兼容的 API。选中一段润色，或让助手通读项目。默认先在 **Review** 里核对多处修改，确认后再写入、编译。无需开启 MCP。 |
| [从外部对话通过 MCP 操作稿件](https://gewu-insight.com/latexdesk/#mcp) | 在首页点 **Connect Codex**，再为目标稿件开启 **MCP**。外部客户端可读取和修改已共享的源码、编译并核对 PDF 文字。外部写入不经过内置 **Review**，请只授权给可信客户端。 |

## 打开第一篇稿件

需要一台运行 **macOS 12 或更高版本的 Apple Silicon Mac**，并安装完整的 [MacTeX](https://tug.org/mactex/) 和 [Node.js 22 或更高版本](https://nodejs.org/)。原生编辑器支持离线写作、编译和查看历史，无需 AI 账号。

1. 打开 [0.6.8 安装包（build 23）](https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-0.6.8-arm64.dmg)，把 **LaTeX Desk** 拖入“应用程序”。升级前先保存稿件并退出旧版。首次使用默认项目库时，允许应用访问“文稿”文件夹。
2. 在首页点击 **Import ZIP**，直接选择[示例项目包](https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/LaTeX-Desk-Examples-0.6.8.zip)，无需解压。已有项目可点 **Open .tex…** 打开主文件。
3. 打开 **Cavity optics** 的 `main.tex`，核对来源并确认信任。修改图注，停笔约一秒会自动保存。按 **⌘S** 重新编译，看到 **PDF up to date** 后双击 PDF 中的图注，即可跳回源码。

可跟着[三个示例的操作说明](examples/README.md)练习。应用内的 **Help → User Guide** 提供中文图文手册，按 **⌘F** 可以查找英文按钮名。

<details>
<summary>安装包校验、运行环境与兼容模式</summary>

安装包采用 ad hoc 签名，尚未经过 Apple 公证。将 DMG、示例 ZIP 和 [SHA256SUMS.txt](https://github.com/zenranwu/latex-desk/releases/download/v0.6.8/SHA256SUMS.txt) 下载到同一文件夹，在该目录运行 `shasum -a 256 -c SHA256SUMS.txt` 即可校验两个下载文件。

应用会在 `/opt/homebrew/bin/node` 或 `/usr/local/bin/node` 查找 Node.js，也可使用本机 VS Code 的后台 Node 运行时。安装包不包含 MacTeX、Node.js 或 VS Code。

原生编辑器支持 UTF-8 的 LaTeX 和 BibTeX 源文件，单个文件上限 2 MB。依赖 LaTeX Workshop 的项目可安装 [VS Code](https://code.visualstudio.com/docs/setup/mac) 1.114+，选择 **File → Open next project in VS Code**。此选项只影响下一次打开，兼容窗口不提供原生稿件的 MCP 共享。

</details>

## 在本地项目库里查找和整理稿件

**All projects** 汇总所有文件夹中的稿件。按 **⌘F** 搜索标题、标签或文件名，点击标题即可打开。给常用稿件加星，下次直接从 **Favorites** 进入。切到 **Library root** 可以按磁盘目录浏览和整理项目。

按 **⌘0** 回到首页，再打开其他稿件。每个标签都保留光标和 PDF 位置。点标签上的 **×** 可关闭稿件，包括最后一篇。点击 Dock 图标会回到离开时的页面。

<p align="center">
  <img src="docs/images/library-all.png" width="49%" alt="All projects 把项目库中各层文件夹的稿件合在一张表里。">
  <img src="docs/images/library.png" width="49%" alt="Library root 按磁盘目录逐层浏览，先显示子文件夹，再列出当前层的稿件。">
</p>

| 想做什么 | 在哪里操作 |
| --- | --- |
| 从 Overleaf 迁入 | 下载源码，在目标文件夹点 **Import ZIP**。支持单个项目、多个 ZIP 和批量导出包。重名时新建独立目录。 |
| 给正文和补充材料分别取名 | 右键稿件，选 **Rename Manuscript…**。改名后，标签只显示新标题。要一起改名可勾选 **Apply to all**。源文件名及引用保持不变。 |
| 给磁盘上的文件夹改名 | 在侧栏或列表中右键文件夹，选 **Rename Folder…**。应用会保存并关闭受影响的标签，保留目录内各项目的历史、自定义标题和 MCP 授权。要改某个项目自身的文件夹名，可右键稿件选同一命令。 |
| 查看修改时间 | **Last modified** 最近七天按分钟、小时或天显示，悬停可查看完整时间。 |
| 把已有项目加入库 | 在 **Recent…** 中右键项目，选 **Add to Library**，或在编辑器点 **Add to Library…**。确认后会移动**整个项目文件夹**，请先核对目录。仅打开外部稿件不会移动它。 |
| 浏览文件夹 | 点 **Folders → Library root** 进入项目库根目录。列表先显示子文件夹，再列出当前目录的稿件。点标题旁的箭头返回上一级。**⌘F** 可搜索当前目录及子目录。 |
| 拖动项目 | 把稿件拖到列表或侧栏的文件夹，拖到 **Library root** 可移回顶层。确认前请核对目标路径。正文和补充材料若共用项目文件夹，会一起移动。 |
| 调整顺序 | 在左侧上下拖动同级文件夹或标签。顺序会自动保存，主列表里的文件夹也会跟着排序。 |
| 创建、整理和复制 | 点 **Folders** 旁的 **+** 新建目录，点 **New project** 新建稿件。右键项目可移动、复制、打标签或移入 **Trash**。副本有独立的历史和授权。从废纸篓恢复项目后，MCP 共享保持关闭。 |
| 管理项目里的文件 | **⇧⌘B** 打开 **Project Files**，可新建文件、创建子目录、复制和粘贴。 |
| 更改库的位置 | 默认目录是 `~/Documents/LaTeX Projects`。在 **Settings** 确认后，整个库连同目录和废纸篓一起移动。项目和整库移动限同一磁盘卷。 |

## 看完图表，回到刚才读的那一行

> `main` 分支的 0.6.8 构建 26 新增了 PDF 跳转历史。上方的 0.6.8 安装包仍为构建 23。

在 PDF 里点击图号、公式编号或文献引用链接。看完后按 <kbd>⌘[</kbd> 返回原来的页内位置和缩放比例，按 <kbd>⌘]</kbd> 再次前进。也可以用 **Manuscript** 菜单里的 **Back in PDF** 和 **Forward in PDF**。

这两个快捷键只在 PDF 获得焦点时生效。每个标签独立记录跳转，连续点击多个引用后可以逐步返回。普通滚动不计入历史。重新编译生成的 PDF 替换预览时，应用会保留当前阅读位置并清空旧的跳转历史。

## 在编辑器里用内置 AI 助手改稿

点 **AI** 或按 **⌥⌘A**，左侧继续写源码，右上看 PDF，右下与助手对话。拖动中间的横线调整高度。聊天时仍能翻页、缩放和双击 PDF 定位源码。再点 **AI** 收起聊天，PDF 会铺满右侧。

![示例稿件和模拟对话。左边的公式、右上的 PDF 和右下的解释可以同时核对。](docs/images/writing-split.png)

### 修改选中的一句或几段

> 以下选区操作适用于 0.6.8 构建 25 及以上版本。构建 23 的 **Translate** 固定译成英语，查看差异需手动切到 **Changes**。

在左侧选中一段或连续几段源码，右侧输入框上方会出现四个按钮。即使底部显示 **Project**，这些按钮也只发送选区和相应指令。点前三个按钮会立即发送，点 **Custom…** 可以先输入要求。

| 操作 | 效果 |
| --- | --- |
| **Polish** | 用原语言润色，保留原意。 |
| **Shorten** | 以精简约 25%–35% 为目标，优先保留科学细节。预览会显示修改前后的字符数。 |
| **Translate** | 英文译成简体中文，中文等其他语言译成学术英语。聊天记录会标明目标语言。 |
| **Custom…** | 在 **Custom edit** 下输入自己的要求，按 Return 发送。按 Esc 或点 **Cancel** 可以回到原来的聊天草稿。 |

<p align="center">
  <img src="docs/images/quick-edit.png" width="48%" alt="选中源码后，输入框上方出现四个快捷操作">
  <img src="docs/images/custom-edit.png" width="48%" alt="点 Custom 后，输入框显示自定义编辑提示和取消按钮">
</p>

建议默认打开 **Changes**，红色删除线标出删去的内容，绿色标出新增。想微调措辞，切到 **Suggestion** 编辑，再切回来核对。点 **Apply** 才会替换并保存选区。点 **Discard** 保留原文。

<p align="center">
  <img src="docs/images/selection-review.png" width="540" alt="在同一对话里核对两段文字的删改并决定是否应用">
</p>

### 在输入框里选模型、听写和继续任务

<p align="center">
  <img src="docs/images/chat-models.png" width="47%" alt="项目聊天中的模型、强度、麦克风和已开启的 Multi-agent 开关">
  <img src="docs/images/chat-continue.png" width="47%" alt="连接中断后，阅读进度仍在，右下角显示 Continue">
</p>

- **模型与强度**　使用 OpenAI API 时，点输入框下方的模型名获取列表。切换模型会为当前标签新建对话，输入草稿保留。使用 **Custom API** 或支持推理的 OpenAI 模型时，点 **Default** 选择当前标签的推理强度。Default 不附加强度参数。自定义服务若拒绝某一档位，切回 Default 后重试。
- **语音输入**　点麦克风，保持 **Auto**，即可在同一句中混说中文和英语。波形跟随音量变化，绿色文字实时预览。停顿后，已确认的句子会保留，只有正在说的部分会继续修正。向上滚动可回看前文。点红色停止按钮写入草稿，再点麦克风可接着说。按 **Esc** 取消本次听写。首次使用需允许麦克风权限。录音留在本机，核对草稿后再发送。
- **暂停与继续**　助手会复用已读片段，一次最多读六个相关文件。状态栏显示当前步骤、请求阶段和用时。应用不会因为等待 150 秒而结束写作。等待时可手动暂停。断网、服务超时或收到无法解析的 API 回复时，点 **Continue** 只重试中断的那一步，可能产生额外用量。已完成的写入和编译不会重放。进度只保存在当前打开的标签中，关闭标签或退出应用后清除。

<p align="center">
  <img src="docs/images/chat-dictation.png" width="610" alt="离线听写示例，英文术语保留在中文指令中，底部显示实时音量波形、取消与停止按钮">
</p>

### 用多智能体核对正文和补充材料

选择 **OpenAI API → gpt-6.3-astra → Project**，点击 **Multi-agent**（窄窗口显示双人图标）。开关默认关闭，绿色代表开启。试着输入下面的要求。

> 请分别核对正文和补充材料的变量名与单位，合并成一张表，列出文件名、原文和建议，先不要改稿。

**Max** 控制推理强度。**Multi-agent** 单独启用 [OpenAI Responses 多智能体测试接口](https://developers.openai.com/api/docs/guides/responses-multi-agent)，由主助手按需分工，最多同时运行 3 个子助手。应用只处理主助手的最终答复。保留 **Review** 可在写入前审阅所有修改。选区润色保持单助手。能否使用取决于 API 项目权限，开启后可能增加费用。

### 同时改摘要和结论

打开示例 **Revision practice**，不选文字，在右侧 **Project** 对话里输入这句话。

> 把摘要里的 “maximum” 和结论里的 “signal” 统一为 “transmission peak”。只修改这两处，保留公式和其他句子。

![项目助手把 main.tex 与 chapter.tex 的修改放在一次预览里，红色表示删除，绿色表示新增。](docs/images/project-chat.png)

默认的 **Review** 模式把多个文件的差异放在一起。核对后点 **Apply all**，助手会写入本批修改、重新编译主稿，并检查日志和 PDF 中能提取的文字。图表和分页仍需目视核对。点 **Discard** 放弃本批修改，或用对话顶部的撤销按钮恢复最近一轮项目修改。

<details>
<summary>选择模型、授权范围与自动写入</summary>

在 **Settings → AI Writing…** 或对话顶部选择服务。上图使用演示模型展示操作，实际措辞由所选模型决定。

| 方式 | 准备工作 |
| --- | --- |
| **Codex**（默认） | 在本机安装 Codex 并[使用 ChatGPT 登录](https://developers.openai.com/codex/auth)。使用 Codex 额度，无需填写 API 密钥。 |
| **OpenAI API** | 输入密钥，点 **Models… → Choose…** 选择支持 Responses 的模型并保存。已有密钥时，打开该页会自动加载模型列表。查询不发送稿件。OpenAI API 单独计费。 |
| **DeepSeek** | 填写该服务的密钥和模型名。应用直接请求所选 API。 |
| **Custom API** | 填写受信任的端点、协议、模型名和服务要求的密钥。支持 Chat Completions、Responses 和 Anthropic Messages。服务支持模型列表时可点 **Models…**。 |

- API 模式无需安装 Codex 或启用 MCP。密钥保存在 macOS 钥匙串。一次项目任务可能发起多次请求，费用与用量取决于所选服务。
- 打开面板不会发送稿件。选区操作只发送指令和选区。项目对话按项目、服务和模型分别确认授权，可按需发送相对文件名、项目源码和文本、编译诊断及 PDF 文字。在 **… → Forget Project Access** 撤销授权。
- **Automatic** 允许项目助手直接写入并编译。选区建议仍需点击 **Apply**。助手编译时禁用项目脚本和 shell escape。依赖自定义编译流程的稿件请再按 **⌘S** 核对。

</details>

## 查看一个版本究竟改了什么

点 **History**，在右边选择时间，左边会标出相对上一版的增删。用上下箭头逐处跳转，点 **Compare…** 自选比较版本。投稿前可用 **Label…** 标记版本，之后在 **Labels** 找回。

![历史记录右侧按日期排列，左侧显示行号和句内增删，可在修改之间跳转。](docs/images/history.png)

连续自动保存会合并显示，展开后仍可逐次查看。**Restore file…** 只恢复当前文件。恢复后可按 **⌘Z** 撤销，按 **⌘S** 更新 PDF。历史保存在本机，图片等二进制文件不进入快照，请另行备份项目。

## 通过 MCP 从外部 Codex 对话操作稿件

LaTeX Desk 内置本地 [MCP 服务](https://gewu-insight.com/latexdesk/USER_GUIDE.html#mcp)。已有的 Codex 对话可以直接操作编辑器中已打开并授权的稿件。

1. 从“应用程序”启动 LaTeX Desk，点击首页左下角的 **Connect Codex** 完成注册。
2. 打开目标稿件，开启右下角的 **MCP**。多篇同时打开时，按 **⇧⌘C** 复制当前稿件标识，粘贴到 Codex 对话中。
3. 试着说“请检查这篇稿件的引用，编译后告诉我 PDF 中是否还有未解析的引用”。在库内移动项目后，右键 **Copy Location for AI** 可复制新旧路径说明。

> **共享权限**　只向可信客户端开启 MCP。当前 macOS 账户下能连接该服务的客户端可读取已共享稿件的未保存内容、修改已保存的源码、编译并读取 PDF 文字。外部写入不经过内置 Review。关闭标签后访问停止，重新打开会记住该稿件的授权。切回 **MCP Off** 可撤销授权。

## 写作时常用的快捷键

| 操作 | 快捷键 |
| --- | --- |
| 保存并编译 / 编译或取消 | **⌘S** / **⌥⌘B** |
| 从源码定位 PDF / 返回源码 | **⌥⌘J** / 双击 PDF 正文 |
| 在 PDF 跳转历史中后退 / 前进（构建 26 起） | <kbd>⌘[</kbd> / <kbd>⌘]</kbd> |
| 切到上一个 / 下一个稿件标签 | <kbd>⇧⌘[</kbd> / <kbd>⇧⌘]</kbd> |
| 在 Finder 显示源文件 / 成品 PDF | **⌘R** / **⇧⌘R** |
| 章节大纲 / 搜索稿件源码 | **⌥⌘O** / **⇧⌘F** |
| 回到项目库 / 选择另一篇 / 关闭当前稿件 | **⌘0** / **⌘T** / **⌘W** |

默认成品 PDF 与主文件同名、同目录。编译失败时保留上次成功的 PDF，点击 **Log** 查看原因。若其他程序也修改了源文件，自动保存会暂停，请先核对磁盘上的版本。编译可能运行项目自带的配置与脚本，请只信任了解来源的项目。

## 从源码构建

需要 Apple Silicon Mac、Xcode Command Line Tools、Python 3（含 pip）和本地的 LaTeX Workshop **10.19.0**。首次构建会在 `build/speech/` 下载并缓存 CMake、whisper.cpp 及约 574 MB 的多语言 Whisper Turbo 模型。构建脚本校验源码包和模型的 SHA-256，生成的应用可离线听写。

如果默认扩展目录已安装该版本，依次运行 `./build.sh` 和 `./package-dmg.sh` 即可。也可用 VS Code CLI 安装到独立目录。

```bash
"/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" \
  --extensions-dir "$PWD/build/workshop" \
  --install-extension James-Yu.latex-workshop@10.19.0
LATEX_DESK_WORKSHOP="$PWD/build/workshop/james-yu.latex-workshop-10.19.0" ./build.sh
./package-dmg.sh
```

[架构与 MCP 工具](docs/ARCHITECTURE.md) · [测试与验收](docs/TESTING.md) · [离线手册源码](docs/USER_GUIDE.html) · [MIT 许可证](LICENSE) · [第三方组件许可](THIRD_PARTY_NOTICES.md)
