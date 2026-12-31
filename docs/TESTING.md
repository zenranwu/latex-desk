# 构建与验证

测试使用人工编写的示例内容；生成的稿件、PDF、应用状态和报告均留在忽略目录中。运行编译测试前，请关闭测试项目的写作窗口。

## 无需 VS Code 或 MacTeX 的检查

需要 Node.js 22 或更新版本；原生窗口优先用本机 Node，兼容模式用 VS Code 内置的 Node。

```bash
node tests/history-direction.cjs
node tests/history-timeline.cjs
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

## 0.5.3 项目库与位置

构建后在本机运行以下隔离测试。ZIP 测试构造临时源码包，搬迁测试只在各自的临时根目录内进行。

```bash
node tests/library.cjs
node tests/library-storage.cjs
tests/project-recents.sh
tests/project-settings.sh --ui
node tests/relocate.cjs
tests/archive.sh
tests/project-files.sh
tests/project-folders.sh
tests/relocation.sh
tests/library-window.sh
node tests/mcp-relocation.cjs
tests/finder.sh
tests/native-edit.sh
tests/word-count.sh
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 native/ManuscriptNavigator.swift tests/ManuscriptNavigatorProbe.swift -o build/outline-test
build/outline-test
```

覆盖独立 Recent、库内标签、整库迁移与回滚、回收与恢复、同名和多主文件、收藏与分组、跨项目隔离、文件面板私有剪贴板、拒绝链接和覆盖、历史迁移与回退、订阅位置变化和旧窗口编号失效。Finder 测试拦截选择动作以验证目标路径，避免打开真实项目。原生编辑测试覆盖输入法、延后保存、撤销、外部冲突和手动编译。未模拟断电。

## 0.5.4 原生历史与 AI 写作

在 Apple Silicon Mac 上从仓库根目录运行。以下测试使用临时稿件、独立偏好设置或模拟服务，无需提供真实 API 密钥。最后一项需要 MacTeX。

```bash
node tests/history-timeline.cjs
tests/history-view.sh
tests/codex-writer.sh
tests/ai-settings.sh
tests/assistant.sh
```

- `history-timeline.cjs` 检查跨日、停顿、切换文件和标签对自动保存分组的影响。对调两个版本仍应得到相同的比较结果。用中英文、组合字符、表情和大段改写验证 UTF-16 标记能还原两端原文，并检查损坏的历史对象会被拒绝。
- `history-view.sh` 在独立 AppKit 窗口调用真实历史命令，验证行内增删、上下一处改动、展开和折叠、标签筛选、任意两版比较、完整源码和退出后焦点恢复。检查恢复回调只收到当前文件的纯文本，删除文件和手动比较时隐藏恢复按钮。界面预览写入 `build/history-preview.png`。
- `codex-writer.sh` 用模拟 CLI 和 URLProtocol 检查 ChatGPT 登录识别、临时工作目录和工具限制。核对 Responses、Chat Completions、Anthropic Messages 的请求体和认证头，覆盖非法地址、重定向、截断响应、超时与取消。
- `ai-settings.sh` 先检查设置与实际客户端的接口，再以模拟钥匙串验证切换服务、模型与协议、密钥按端点隔离、取消和删除。检查偏好设置不含密钥，密码框不回填已存密钥。
- `assistant.sh` 在原生窗口打开临时稿件，关闭 MCP，在内存中拦截模拟的自定义 API 请求，核对只传指令与选区，验证切换服务后必须再次确认，检查差异预览、**Apply** 保存、撤销和从历史恢复。原文或选区变化后，旧建议应无法写入。

这些检查不验证真实账号的额度、远端模型可用性、服务商的存储策略或 macOS 钥匙串授权弹窗。

## 0.6.0 项目对话与项目副本

在 Apple Silicon Mac 上安装 MacTeX 后，用临时样稿和模拟服务检查以下路径。测试不应请求真实模型或读取个人稿件。

```bash
bash tests/writing-chat.sh
bash tests/manuscript-workspace.sh
bash tests/chat-project.sh
bash tests/chat-project.sh --responses
bash tests/chat-pdf.sh
node tests/chat-build.cjs
node tests/library-copy.cjs
bash tests/library-window.sh
bash tests/ai-settings.sh
bash tests/codex-writer.sh
```

重点检查跨文件预览与整批确认、并发修改冲突、整轮撤销、撤销授权、取消后迟到的响应以及当前 PDF。失败后须保留上次成功预览，模型不得拿到旧 PDF 作为本次编译结果。测试也应覆盖修复失败稿件、停止和切换服务、多个主稿、编辑标签入库、重命名和创建独立副本。

## 0.6.1 应用内使用手册

运行 `bash tests/guide.sh` 验证本地手册，或运行 `bash tests/guide.sh "LaTeX Desk.app/Contents/Resources"` 验证随包手册及插图。该测试在独立临时用户目录内调用 Help 菜单与项目库问号，检查重复打开、章节导航、中文搜索、命中标注、图片放大、窄窗口与资源缺失时的文字说明。

## 0.6.2 选区快捷操作

运行 `bash tests/writing-chat.sh` 检查窄窗口、焦点、输入草稿和审核状态，选区工具条和自定义输入预览保存在 `build/quick-edit.png` 和 `build/custom-edit.png`。运行 `bash tests/assistant.sh` 检查先框选和先打开 AI 两种顺序。模拟服务根据收到的指令返回不同结果，逐项核对原语言润色、精简目标和字符数、中英翻译方向、自定义要求。打开 Custom、取消或本地校验失败均不发请求。每次有效提交只发送一次指令和选区，默认在 Changes 审核，验证手动编辑、Apply、撤销和原聊天草稿恢复。

## 0.6.3 原生稿件标签与对话内审核

用 `bash tests/library-window.sh` 核对原生标签组只包括稿件、标题栏的 Home 按钮宽度固定、项目库可以切回任一稿件、选区和未发出的输入保留。用 `bash tests/writing-chat.sh` 和 `bash tests/assistant.sh` 验证自定义指令、长建议、对话内编辑与比较、放弃、应用和撤销。Project 模式即使设为 Automatic，选区快捷操作也须先审核。

## 0.6.4 窗口恢复、稿件名与修改时间

- 运行 `bash tests/library-window.sh` 验证 Dock 激活不切换页面，Home 和编辑窗口的标签顺序、选中项及名称一致，关闭后台或最后一个标签时保存编辑并尊重取消。用 `DESK_TAB_PREVIEW=1` 可在 `build/` 留下测试窗口顶部的截图。
- 在同一项目打开两份主稿，单独改名、统一改名和恢复默认。自定义标题即使与文件夹同名也不追加文件名。移动后重新打开，核对标题、共享状态与稳定编号。目录范围、失效记录和写入失败由 `node tests/library-storage.cjs` 覆盖。
- 运行 `bash tests/project-dates.sh` 验证从分钟到天的时间边界、完整时间提示，以及刷新后选中行和滚动位置不变。

## 0.6.5 模型、听写与断点继续

- `bash tests/codex-writer.sh` 和 `bash tests/ai-settings.sh` 验证模型列表、密钥隔离、推理强度、取消、错误脱敏和中断信号。测试只使用模拟 CLI、模拟凭据和 URLProtocol。
- `bash tests/chat-turn.sh` 核对部分重叠、缓存、长行、上下文裁剪和版本变更。`bash tests/manuscript-workspace.sh` 验证修改范围、冲突和撤销。
- `bash tests/chat-project.sh --resume` 和 `bash tests/chat-project.sh --responses --resume` 在读完文件及编译后分别模拟断线，核对续接时请求一致，源码变化时拒绝重发，已完成的修改和编译不会重复。需要本机 TeX 环境。
- `bash tests/chat-project.sh --responses --resume --multi-agent` 检查多助手请求与续接，混入子助手和主助手的中间消息，验证应用只采用主助手的最终操作。关闭开关后应恢复普通请求。
- `bash tests/dictation.sh` 和 `bash tests/writing-chat.sh` 使用模拟听写，检查语言、拒绝权限、草稿、宽窄布局和 Multi-agent 开关状态。不会访问真实麦克风。后者生成两张聊天示例图，位于 `build/chat-models.png` 和 `build/chat-continue.png`。
- 构建后运行 `bash tests/guide.sh "LaTeX Desk.app/Contents/Resources"`，确认手册内两张图可离线加载、缩放。

## 0.6.6 离线中英听写与文件边界

- 构建后运行 `bash tests/dictation-audio.sh`。该测试以本机 Tingting 和 Samantha 合成中英混说、普通话及英文音频，再附一段静音。它使用应用的采样率转换、音量检测、匿名管道及本地模型，检查草稿、预览与静音。测试不会使用麦克风。首次加载可能较慢。
- `bash tests/writing-chat.sh` 验证语言偏好、输入控件、即时波形及取消操作，生成 `build/chat-dictation.png` 和 `build/chat-models.png`。
- `bash tests/codex-writer.sh` 核对三种自定义协议、默认省略强度、明确设置与拒绝提示。`bash tests/chat-turn.sh` 和 `bash tests/chat-project.sh --responses --resume` 覆盖越界行、有效文件共存、重复读取后继续和编译回传。

## 0.6.7 连续听写与项目审阅

- `bash tests/dictation.sh` 模拟已确认的前文、末句修订、原句重复、空结果和中断。`bash tests/writing-chat.sh` 覆盖停止后继续、全选保护、局部替换和向上回看预览。
- 构建后运行 `bash tests/dictation-audio.sh`。自动模式按实时速度听写“中文、英文、中文”，再快速送入六段合成语音，验证暂停、重复、积压和录音末尾静音时的顺序与次数。
- `bash tests/codex-writer.sh` 模拟各类 HTTP 200 无效回复，验证仅显示本地诊断，等待用户决定是否重发。`bash tests/chat-turn.sh` 核对六文件批次、延后读取的权限与中文长报告。
- `bash tests/chat-project.sh --responses --resume` 模拟 HTTP 200 返回网页，核对手动继续、外部改稿保护、计时及长回复完整性。再运行 `bash tests/chat-project.sh --resume` 和 `bash tests/chat-project.sh --responses --resume --multi-agent`，验证其他协议和多智能体的回复。测试只使用模拟服务与本机 TeX。

## 0.6.8 分屏与目录浏览

- `bash tests/writing-split.sh` 编译一份双页示例，检查分屏、翻页与缩放、拖动比例、收起再展开、草稿和工具栏间距。输出 `build/writing-split.png` 和窄版预览。离屏截图缺少 PDFKit 的异步图层，因此按预览坐标绘制同一份编译后的 PDF 页面。对话为本地示例。
- `bash tests/writing-chat.sh` 检查最低 256 点高的聊天区内的输入、口述、选区操作、暂停和审核。另用 `bash tests/assistant.sh` 检查独立选区工具。
- `DESK_LIBRARY_PREVIEW=1 bash tests/library-window.sh` 用独立的临时项目覆盖全部稿件平铺、目录浏览、文件夹改名、上一级、递归搜索、侧栏排序、稿件行定位、取消和确认移动、恢复与共享权限。截图写入 `build/library-folders.png` 和 `build/library-all.png`。手工复核时把示例项目分别拖到列表中的子目录、左侧文件夹和 Library root，查看目标提示并核对确认框。
- 构建后运行 `bash tests/guide.sh "LaTeX Desk.app/Contents/Resources"` 核对应用内手册的离线图片、搜索、缩放与窄窗口。

## 0.6.9 PDF 导航与选区编辑

- `bash tests/pdf-navigation.sh` 在临时四页 PDF 中点击交叉引用，用菜单快捷键检查连续后退和前进、分支跳转、滚动、缩放、适合窗口和页边距。切换到源码、页码框、聊天框及另一篇稿件，确认快捷键只作用于当前获得焦点的 PDF。刷新失败应保留历史，换入新 PDF 后应保留阅读位置并清空历史。
- `bash tests/writing-chat.sh` 和 `bash tests/assistant.sh` 检查选区操作、默认差异视图、翻译方向、自定义编辑草稿和应用前的确认。用 `bash tests/guide.sh` 核对内置手册。
