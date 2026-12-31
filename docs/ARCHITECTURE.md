# 维护设计

## 0.6.9 PDF 跳转历史与选区编辑

- 每个 `ManuscriptPDFView` 单独记录 PDF 内部链接跳转前的页码、页内坐标和缩放状态。后退和前进由当前 PDF 响应，普通滚动、翻页和 SyncTeX 定位不写入历史。换入新文档时清空历史并恢复阅读位置。
- 聊天面板的选区操作按用户选择生成指令。翻译会标明目标语言，精简会显示修改前后的字符数。自定义编辑保留原聊天草稿，审阅时默认显示 `Changes`。

## 0.6.8 预览分屏与项目目录

- `WritingWindow` 右栏内嵌 `PreviewSplit`。PDFKit 的视图始终留在上方，聊天和选区工具共用下方区域。分隔线比例按稿件保存在偏好设置中，缩小窗口时为输入框和预览保留空间。关闭面板后移除下方区域，编辑器宽度和 PDF 文档保持不变。
- `ProjectBrowser` 用 `folder == nil` 表示跨目录的稿件视图，`Library root` 绑定库顶层的实际 URL。浏览目录时，把当前层的 `folderRows` 排在稿件索引 `indices` 前面。行操作统一通过 `recentIndex` 换算。搜索、收藏、标签和废纸篓仍按稿件筛选。定位已打开的稿件时先切到项目的父目录，再选中对应行。
- `ProjectDrag` 只接受当前窗口表格发起的本地拖放。粘贴板仅写入一次性标识。悬停时校验来源和位置，放下时复查库目录，并复用 `Move Project` 的清单、确认、保存和迁移流程。侧栏的同级排序按库和父目录分别记忆，只写入用户偏好。
- 侧栏目录更名先检查各级目录及文件身份，使用 `ProjectRootMove` 在同一个父目录内独占改名。项目库顶层偏好保持原值。迁移会保留现有稿件的历史、稳定标识、MCP 授权和子目录排序，并修改受影响的废纸篓还原路径。目标路径有遗留项目数据时拒绝合并。

## 0.6.7 项目助手和项目库

- 每个编辑标签保留一个 `ManuscriptChat`。首次发送项目任务前确认目录、服务、协议和模型，偏好中按项目路径、卷和目录身份、服务与模型的摘要记录权限。每次继续、应用或回传工具结果前复核权限和设置。跨服务切换会清除会话。取消后丢弃延迟的回调。
- `ManuscriptChat` 在内存中保留被打断的模型输入。用户点 Continue 后重新核对目标服务、项目授权、已读文件版本和 PDF 构建状态，只重发尚未拿到结果的请求。写作请求的计时器只显示当前步骤耗时，不设应用层截止时间。网络阶段来自 URLSession 上传和接收事件。HTTP 200 返回空内容、网页、事件流或无效 JSON 时保留断点，不自动重发，不向界面传递错误正文。手动停止、关闭标签和退出应用清除进度。
- 聊天模型和推理强度按标签选择。选择 Default 时省略强度。显式选择时按 Chat Completions、Responses、Messages 三种协议分别发送 `reasoning_effort`、`reasoning.effort`、`output_config.effort`。不支持强度时提示检查设置，不自动重发。
- `WritingDictation` 仅在用户点麦克风后申请音频权限。AVAudioConverter 将输入转换为单声道 16 kHz Float32，计算短时音量驱动波形，通过匿名管道送给本机 `DictationWorker`。每次听写独立启动 whisper.cpp，默认自动识别，按停顿分段。识别跟不上时可跳过预览，分段检查仍处理每一帧。`P` 只更新当前段，`S` 固定该段，`F` 收尾。`WritingDictation.Transcript` 保留已确认的前文和最新的临时文字，按录音顺序合并，重复口述相同句子也会保留。预览时保留原始草稿，最终文本可编辑，取消时结束子进程。
- 模型读到文件末尾后，读取结果中的 `boundaries` 记录行数及结束位置。其他文件的有效区间按原流程授权。越界不占用纠错次数，重复无进展仍可暂停和继续。
- Multi-agent 默认关闭，仅在 OpenAI API 的 GPT-6.3 Astra 项目任务中可选。使用 [Responses 多智能体测试协议](https://developers.openai.com/api/docs/guides/responses-multi-agent)，随请求发送 `OpenAI-Beta: responses_multi_agent=v1` 和 `multi_agent.enabled`，允许最多 3 个并发子助手。每步为独立请求，不依赖服务端会话。应用不提供外部工具，保留 `store: false`，只解析唯一一条来自 `/root` 的 `final_answer`。子助手答复和中间消息不能触发应用操作。选区、Codex 和自定义 API 中均不发送多智能体参数。
- `ManuscriptChatTurn` 用单一 JSON 约定驱动 Codex、Responses、Chat Completions 和 Messages。主文件前 60 行与相对路径作为起点，模型可请求 read、search、edit、build、pdf 或 done。一次可请求最多六个相关文件。大批次里暂未发送的片段只报告路径和位置，不能用于编辑。已读取的区间按稿件版本复用，活动记录带行号。连续两次重复读取或连续 14 步没有新增读取或写入时暂停。仍保留每轮 3 批写入和 4 次编译的防护。上下文保留最近四轮的简短问答，输入按字节限制。最终回复不再受 32,000 字节限制。超过 180,000 字节的动作只解码为只读的最终回答，API 响应上限仍为 4 MiB。模型无法指定终端命令。
- `ManuscriptWorkspace` 对本地目录逐级打开，拒绝隐藏路径、链接、敏感内容等，仅读取支持的项目文本。写入只限已读取且版本一致的 .tex 和 .bib 精确片段。每批上限 40 处，每轮 12 个文件。预览和应用分别校验。写入前保存历史，按文件交换并核验，出错时尝试回滚。多文件操作不保证断电时整体原子性。撤销检查最新内容，并只恢复本轮触及的文件。
- `runtime/build.cjs` 用独立工作目录和固定的 latexmk 参数编译，清理上一次的临时 PDF，禁用自定义配方、rc 和 shell escape。常规手工编译使用原有的信任流程。只对受信任项目启用编译，这些限制不构成通用 TeX 沙箱。`ManuscriptChatPDF` 校验成功状态、文件和当前任务，再提取文字并分类警告。失败后保留旧预览但不回传旧 PDF。
- 自定义 API 可通过应用启动参数 `--configure-custom-api` 一次性配置。只接受管道送入的 JSON，字段为 address、format、model、apiKey。仅接受 HTTPS，保留默认服务，拒绝覆盖其他自定义设置和已有钥匙串条目。不要把密钥放入命令行或仓库。
- 编辑标签支持直接入库和定位。移动与重命名沿用迁移流程。复制建立独立目录和稿件身份，不继承对话权限和 MCP 共享。移动、复制前核对项目清单并保存涉及的编辑器。

## 0.5.4 原生历史与 AI 写作

### 历史与比较

`native/DeskHistory.swift` 在当前稿件标签内显示 **History**。进入前保存编辑，退出时恢复编辑器和焦点。**All history** 按本地日期列出版本，**Labels** 只列有标签的版本。标签单独存放，增删标签不改变快照。原生保存按项目串行入队，暂存本次写入的字节，避免后一次保存抢先覆盖。底层仍使用 `runtime/history.cjs` 的不可变对象和版本清单。

- `runtime/history-timeline.cjs` 只合并同一天、连续修改同一文件且无标签的自动保存。相邻间隔最多 5 分钟，整组跨度最多 30 分钟。折叠时比较组前版本和组内最新版，展开后每条记录都能与前一版比较。分组只影响显示，手动保存、外部编辑、MCP 和 AI 修改各自保留。
- **Changes** 默认显示相对前一版的改动，**Compare…** 可指定两个版本，按版本 ID 从早到晚比较。**Source** 可查看所选版本的全部源码文件。`runtime/history-inline.cjs` 先按行定位，再细分到词、LaTeX 命令和 Unicode 字符簇。计算超限时保留整段增删。标记位置使用 UTF-16，与 AppKit 的 `NSRange` 一致。
- **Restore file…** 仅在所选版本包含当前编辑文件且未手动比较时提供。确认后只恢复这一个文件。还原使用历史对象校验后的纯文本，标绿和划线仅供显示。其他文件、标签和旧快照不变。

### 写作助手

**Manuscript → Edit Selection…** 在 PDF 一侧打开 `native/ManuscriptAssistant.swift`。打开面板时固定选区或插入点，可用定位按钮重新选择。点 **Generate** 才发起写作请求。除固定写作提示外，应用只附用户指令和选中文本，UTF-8 上限分别为 16,000 和 65,536 字节。无选区时可在光标处起草。应用不附带周边源码、项目路径、PDF 或历史。**Suggestion** 可编辑和复制，**Changes** 通过本地标准输入调用同一行内比较器。取消请求或关闭面板后丢弃迟到的响应。

`native/WritingAISettings.swift` 管理 **Settings → AI Writing…** 和面板齿轮共用的设置。`native/CodexWriter.swift` 按用户选定的服务发送单次请求，失败时不切换服务。此功能独立于 **Connect Codex** 和稿件的 MCP 授权。

| 服务 | 请求与凭据 |
| --- | --- |
| Codex（默认） | 检查 `codex login status`，仅接受 ChatGPT 登录。在空临时目录运行只读、临时的 `codex exec`，通过标准输入传入请求，跳过用户配置并请求关闭命令、MCP 和搜索工具，系统或组织级配置仍可能生效。使用 Codex 额度，不继承 API 密钥环境变量。 |
| OpenAI API | 打开该设置页时用已保存的密钥查询官方 `GET /v1/models`。新输入的密钥只在点 Models 或 Save 后用于查询。选择模型后点 Save 才会保存改动。写作走官方 Responses 端点，发送 `store: false`。单助手请求禁用工具，多助手请求允许服务端助手协作。 |
| DeepSeek | 直连 https://api.deepseek.com/chat/completions，模型默认为 deepseek-flash。使用该端点专用的 API 密钥。 |
| Custom API | 支持 Chat Completions、Responses 和 Anthropic Messages。可填完整端点或以 `/v1` 结尾的基础地址。密钥可选，Messages 使用 `x-api-key` 和 `anthropic-version`，其余协议使用 Bearer。 |

API 使用临时 URLSession，拒绝重定向。自定义地址要求 HTTPS，仅回环地址允许 HTTP，拒绝内嵌凭据、查询参数和片段。偏好设置只记录服务、模型、地址和协议。密钥保存在本机钥匙串，官方服务与自定义端点分开，自定义密钥按解析后的完整端点区分。外部服务的计费和数据处理取决于对应服务。

### 确认写入

`native/ManuscriptReview.swift` 共用恢复和 **Apply** 的写入逻辑。应用前核对当前文件、编辑器原文、输入法状态和磁盘保存基线，AI 写入还须匹配原选区或光标。冲突时保留现稿。通过检查后记录修改前的源码，按原有协调写入流程保存，更新原生撤销栈。用户可按 ⌘Z 撤销，按 ⌘S 编译。生成建议和查看差异本身不改稿。

## 0.5.3 项目库、位置与自动保存

- 启动器和写作窗口默认使用当前屏幕的 visibleFrame。ProjectTabs 仅将稿件放入原生 NSWindowTabGroup。Home 使用编辑器标题栏的固定宽度按钮。独立的 ProjectBrowser 按标签顺序列出仍然打开的稿件，切换时保留每个主稿独立的编辑、对话、编译和 MCP 会话。搬迁等待已经发出的索引任务和历史写入全部结束，直到元数据提交完毕才重新索引。主表由 library-index 从已选目录发现稿件，按真实主文件路径与 recents.json 里的用户元数据合并，过滤外部条目。Recent 单独查询打开日期，清除历史只清空 opened。分组和收藏只修改本库范围内的有效记录。
- ProjectRootMove 对整库做同卷排他移动。应用先保护已选空目录，迁移本地元数据成功后才写入新的总目录偏好。遇到非空目标，在其下使用原库名。Trash 使用库内 .Trash 下的独立 UUID 子目录，恢复时解析原项目边界。移入时撤销 MCP 授权。
- `native/ProjectArchive.swift` 调用系统 libarchive，验证 ZIP32、数量和大小。在所选目标内的临时目录中展开，拒绝特殊文件、链接及路径穿越，用独占重命名发布。文件列表支持实际文件复制，独立于 MCP 的静态源码范围。
- `native/ProjectRelocation.swift` 在同卷检查源目录身份、权限与库内目标。保存并关闭相关窗口，等待写入历史，用独占重命名搬迁。随后 `runtime/relocate.cjs` 迁移库记录、编辑位置、历史和已选择延续的授权。新位置重审编译信任。普通写入错误逆序回滚。目录移动与应用数据更新跨两处，强制终止或断电无法保证自动恢复，旧缓存保存在应用数据目录的 .relocation-* 下。
- MCP 的 projectId 随应用内 Move 保持，documentId 在重开后变化。旧路径只作定位提示，不能拿旧编号继续写入。通过 `latex-desk://location/<projectId>` 读取、订阅位置时仍核对窗口共享状态。更新通知只携带 URI。资源只在稿件仍打开且允许 MCP 时可读。参考 [MCP 资源订阅](https://modelcontextprotocol.io/specification/2025-06-18/server/resources)。
- 原生自动保存由编辑事件延时 1 秒触发，输入法候选期间等待。写入前仍比较保存基线，冲突暂停且保留编辑器内容。切换和关闭时尝试同步保存。自动保存不触发编译。手动保存并编译、MCP 写入及编译队列沿用原有逻辑。

## 0.5.1 一键配置 Codex

用户点击 **Connect Codex** 后，`native/CodexConnection.swift` 在后台检查应用是否位于临时挂载路径，启动随包提供的 stdio 命令并验证 initialize 和 tools/list。此步骤不读取任何稿件。启动应用和打开稿件不会自动注册服务器。

`native/CodexSetup.swift` 查找 ChatGPT 和 Codex 应用中的命令行工具，随后检查常见 CLI 安装路径。通过独立参数执行 `codex mcp get --json latex-desk`，确认缺项时调用 `codex mcp add`，再读回校验。配置写入全部由 Codex 执行。现有同名项已停用、存在自定义参数或与预期不符时不覆盖。仅当原路径已失效、原项是标准设置且用户确认时，才允许修复路径。进程输出有大小与时间上限，错误消息不包含配置内容。

注册操作和窗口内的稿件授权相互独立。已在运行的客户端有时需要在设置里重启 MCP 服务。应用不会重启 Codex 或关闭当前会话。

## 0.5.0 原生写作窗口

AppKit 启动器和写作窗口在同一个应用进程里。DeskApp 按主文件的真实路径保留 Manuscript，每个窗口管理一个可编辑的 UTF-8 源文件、PDFKit 预览和编译子进程。切换源文件、关窗和退出都会检查未保存修改。退出前等待历史队列。原生写作模式优先运行本机 Node，不创建 VS Code workspace，也不启动它的图形界面。没有独立 Node 时用 ELECTRON_RUN_AS_NODE 作为备用。选择兼容模式才进入下文的 Workshop 路径。

- `native/ProjectBrowser.swift` 提供筛选、按主文件路径恢复选择、项目别名和兼容模式入口。
- `native/Writing*.swift` 负责排版、着色、查找、页码缩放和双向定位。PDF 页码从 1 开始，坐标转换为以左上为原点的 bp。位置和缩放按主文件保存。
- `native/Manuscript*.swift` 管理保存、冲突检查、窗口标识和状态。保存使用 NSFileCoordinator，在写入前核对旧字节，原子替换。当前源文件的 MCP 修改放进原生撤销栈。非当前文件通过磁盘和历史快照更新。
- `runtime/window.cjs` 运行原有编译事务、监控外部变化、转发 MCP。编译中再次请求编译会排队一次，失败保留旧预览。窗口退出时关闭管道并停止编译。
- `runtime/native-tools.cjs` 和 `native/DeskHistory.swift` 提供历史与 SyncTeX。完整历史和源码快照留在本机，不作为 MCP 工具返回。
- 原生编辑与 MCP 的文件列表来自 `runtime/manuscript.cjs`。从主文件跟随字面量 input、include、subfile、bibliography 和 addbibresource，限制在当前项目内的普通 .tex、.bib 文件，跳过隐藏目录、输出目录和符号链接。单个文件最多 2 MB，图遍历最多 2,000 个文件、24 MB。此静态列表无法代替 TeX 的宏展开。历史快照仍按原有项目目录规则记录。

## 本地 MCP

Codex 启动 `runtime/latex-desk-mcp`，通过标准输入输出交换逐行 JSON-RPC 消息。无需 TCP 端口、外网连接或令牌。每个共享窗口在当前账户专用的 0700 目录中监听随机命名的 Unix socket。只有用户在窗口开启 MCP 才创建端点。项目的 `mcp-access` 保存明确授权的主文件路径，授权和编译信任互相独立。撤销时清除标记并关闭连接。切换开关和重新开窗都会更新 documentId。客户端无法通过此服务自行打开未共享或已关闭的项目。

| 工具 | 用途 |
| --- | --- |
| list_documents | 查当前共享窗口、主文件完整路径、别名、活动源文件、焦点时间和选区长度。lastActive 会考虑未共享的其他写作窗口 |
| read_source | 按相对路径读源码，可指定 startLine、maxLines。省略路径读取当前文件。返回 revision 和活动选区的 selectionId |
| edit_selection | 只改当前选区，核对 documentId、path、revision、selectionId 后写入 newText |
| edit_source | 对一个文件提交一批互不相交且各自唯一匹配的 oldText、newText 替换，整批验证后保存 |
| show_source | 定位到 path 指定的源文件及行，可用 select 高亮行内唯一文本 |
| build_pdf | 使用当前受信任的编译配置启动构建，复用窗口中的编译队列 |
| pdf_status | 查询 building、success、failed、outdated、unsaved 等状态和错误位置 |
| read_pdf | 提取当前预览指定页文字。编译失败时预览仍可能属于旧稿 |

修改默认自动编译，可传 build=false 合并多次保存，最后调用 build_pdf。等待 pdf_status 返回 upToDate=true 才能确认本次成功。版本与路径、窗口和源码字节绑定，选区标识还绑定 UTF-16 区间。仅凭文件名或上次打开记录无法写入。编辑器内未保存修改和磁盘冲突会阻止写入。

共享范围是当前 macOS 账户，服务不对同一账户内不同客户端做身份认证。操作记录与源码可能交给客户端所用的模型。没有任意路径的文件 API 或运行任意终端指令的工具。LaTeX 本身可以引用其他文件、调用项目脚本，静态文件列表不构成 TeX 沙箱，务必只对可信项目和客户端开启。详见 [MCP 标准传输](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports) 和 [Codex MCP 配置](https://developers.openai.com/codex/mcp/)。

## VS Code 兼容模式及共用编译组件

LaTeX Desk 0.4.0 采用原生 Swift/AppKit 启动器、现有 VS Code 可执行文件、固定版本 Workshop 和轻量写作扩展的组合。没有复制或修改 VS Code 安装包，也没有更改普通 VS Code 环境。

## 进程与状态

主文件的 canonical path SHA-256 前 16 位作为项目会话标识。同目录不同主文件也有不同的 VS Code `--user-data-dir`。每次构建的扩展复制到应用数据目录下独立的 `extension-bundles/<build-id>/`，内含 Workshop 10.19.0 和 LaTeX Desk 0.4.0；旧构建的扩展目录保留给仍在运行的写作窗口。

- `~/Library/Application Support/LaTeX Desk/recents.json`：最近主文件。
- `projects/<id>/project.json`：所选根文件、作者设置快照、输出模式、recipe 和项目确认。
- 同目录 `.code-workspace`：应用生成的工作区；作者工作区不被改写。
- `projects/<id>/vscode/`：编辑器设置、信任、热退出和窗口状态。
- `projects/<id>/build.log` / `status.json`：独立日志与编译结果。
- `projects/<id>/texmf-var/`：LuaTeX 字体等可写缓存，避免与其他环境相互影响。

macOS Unix socket 路径最多约 103 bytes。过长时，通过 `/private/tmp/latex-desk-<uid>-<home-hash>/<id>` 的 owner-only symlink 传入 VS Code；数据仍真实存于 Application Support。验证目录所有者、权限及 symlink 目标，不使用公共可写别名；重启后可重新建立。

`LATEX_DESK_HOME` 仅用于测试/自选应用数据目录；`LATEX_DESK_CODE` 可指定另一处官方 VS Code `.app`。成品没有测试目录、论文名称或用户账户的硬编码依赖。

原生启动器与 JS 编译入口均从 VS Code 的 `Contents/Info.plist` 读取 `CFBundleExecutable`，再检查 `Contents/MacOS/<名称>` 可执行；兼容 XML 和二进制 plist。不假设 `Electron` 或 `Code` 名称、不修改 VS Code 包、不补建软链接。依赖检查成功后再加载最近项目，避免同一启动故障连续弹窗。重新打开旧项目会重新生成其专用 workspace，替换过时的编译入口；user-data-dir 及窗口状态保留。

## 编译事务

原生启动器只做静态读取，不执行项目配置。用户首次确认项目后才启动；扩展同时检查 `workspace.isTrusted` 和项目确认。正常 Workspace Trust 全程启用。

主文件识别优先递归 `% !TeX root`，检查循环与不存在路径；随后使用 `documentclass` 和 `input/include/subfile` 关系。目录扫描有数量/深度边界，跳过输出、隐藏目录及符号链接目录。复杂动态 TeX 宏不能可靠静态解析，需用户选根文件。

隔离模式使用 Application Support 下的 `projects/<id>/cache/work` 保存编译缓存，通过无空格临时别名调用原有 latexmk，加载作者 rc，以参数覆盖 out/aux/jobname 和成功/失败发布 hook。主文件旁 `output/` 保留平铺的预览 PDF、SyncTeX 及辅助导出。显式 `% !TeX program` 优先于默认引擎；rc 中的 Xe/Lua 模式保持。没有自动开启 unrestricted shell escape。

使用文件锁防止同一主文件并发编译。输出通过 argv 数组传递，不拼接 shell 命令。成功后复制 PDF 和 gzip SyncTeX 到稳定 preview 目录，再原子替换主文件同级 PDF。SyncTeX 的相对 Input 路径规范化为绝对路径，以支持预览快照及空格目录。失败保留旧预览，并恢复 custom recipe 可能覆盖的成品；取消会终止该 build 的进程组。强制杀进程/掉电时不承诺跨多个文件的完全事务恢复；正常失败/取消由 wrapper 处理。

Existing 模式保留作者定义的 recipe、工具 argv/env、根声明、rc 和输出位置；识别常见 Workshop placeholders 与 `% !LW recipe`。未知 placeholder 或找不到输出时清晰报错，不猜测发布哪个 PDF。该模式不能同时保证作者的自定义缓存布局与应用强制缓存隔离，因此在选择界面明确说明；需要隔离时选 Isolated Output。

## LaTeX Workshop 小适配层

`extension/workshop.cjs` 在激活后检查固定版本 **10.19.0**，使用少量内部接口：编译 executor 转发到 Desk 编译事务；`getPdfPath` 指向所选主文件的成功快照；显式 PDF 的 SyncTeX、refresh 和本地 server 的静态资源 override。正常预览通过公开 `vscode.openWith` + `latex-workshop-pdf-hook` 创建，保存/恢复由 VS Code 与 Workshop 自身完成。

为了让系统语言为中文的 Mac 仍显示英文 PDF 工具栏，应用数据目录存放两个派生 viewer 文件：设置 PDF.js `localeProperties` 为 `en-US`，以及 Workshop 自身的四条工具提示语言。这两个文件由固定版本源文件的精确片段生成，服务器只 override 这两个 URL；内置和普通安装的 Workshop 文件不被改写。版权与许可保留。

这层内部接口依赖是维护成本，不是稳定公共 API。升级 Workshop 必须检查对象形状、替换片段，并重做：新建预览、原生编译入口、两向定位、保存、错误保留、正常关窗重开。版本不符时明确失败，禁止静默降级。扩展自动升级在专用环境中关闭。

## 桌面边界

独立入口、最近项目、文件选择、App/Dock 安装由 Swift 实现；编辑器菜单与图标仍归 VS Code。没有 rebrand/re-sign 官方 VS Code，也不分发其二进制。使用自己的 AppKit 图标和仅含 arm64 的原生二进制；构建脚本验证架构并清理旧版 Intel 构建产物。构建在临时目录签名，以避免 Finder 为工作区 `.app` 添加 FinderInfo 而干扰 codesign；签名后的成品使用普通深度验证，临时签名包通过 strict 验证。

## 0.4.0 历史、显示名与 PDF 外部更新

`runtime/history.cjs` 在每个主文件的 `projects/<id>/history/` 保存不可变源码快照。`objects/<sha256>` 保存 UTF-8 字节，`revisions/<time>-<random>.json` 保存路径映射与变更列表，`labels.json` 独立保存版本名。相同内容去重，单个扩展主机串行记录，保存事件在回调内读取文件字节，避免连续保存丢失中间版本。快照最后原子发布；扫描失败、源文件超限或变化时不发布残缺版本。没有 Git 操作或自动清理。读取检查内容哈希，历史 URI 提供器只读，拒绝其他项目身份与非法版本 ID。

`extension/history.cjs` / `history.html` 提供时间列表、命名筛选、任意版本对比和逐文件只读浏览；通过 VS Code 原生 diff 显示增删。比较双方按单调递增的版本 ID 排序，始终较早 → 较新，不受点击顺序或系统时钟回拨影响。Webview 使用 nonce CSP、禁用本地资源、以 textContent 输出文件名。历史虚拟文档不会成为源码定位目标。原有 Workspace Trust 和原生项目同意仍是激活前置条件。

Recent Projects 别名使用主文件 canonical path 为键，单独保存在 `project-names.json`，不修改 recents 的路径/时间/配置字段或稿件文件。重开及从列表移除后重新加入均保留别名；空别名表示恢复默认目录名。

`runtime/pdf-refresh.cjs` 比较成品与预览 PDF 的 inode/大小/mtime/ctime，`extension/pdf-refresh.cjs` 每 1.2 秒和窗口重新获得焦点时检查。主文件旁 PDF 外部保存后原子同步到预览副本；直接编辑预览只触发刷新，不反向覆盖成品。检查 PDF 头尾与 180 ms 稳定窗口，检查编译状态及 build.lock，避免导入未完成的写入或干扰编译。通过原有 Workshop refresh 通知已打开的 viewer，保留标签和其阅读状态，不重新编译，不更改源码或 SyncTeX。外部编辑增加/删除页面后，旧 SyncTeX 可能不再精确，重新编译后恢复对应关系。
