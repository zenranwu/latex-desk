# 维护设计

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
