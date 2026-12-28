import Cocoa
@preconcurrency import WebKit

/// An independent, reusable help window. Opening help never changes the selected
/// manuscript, creates an editor tab or asks Launch Services to open an HTML file.
final class WritingGuide: NSWindowController, WKNavigationDelegate {
    private let page: URL
    private let web: WKWebView
    private let message: NSTextField
    private var ready = false
    private var timer: Timer?

    init(resources: String) {
        page = URL(fileURLWithPath: resources).appendingPathComponent("USER_GUIDE.html")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: .zero, configuration: config)
        message = NSTextField(labelWithString: "正在打开使用手册…")
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: min(1080, area.width - 48), height: min(780, area.height - 64))
        let frame = NSRect(x: floor(area.midX - size.width / 2), y: floor(area.midY - size.height / 2),
                           width: size.width, height: size.height)
        let panel = GuideWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                backing: .buffered, defer: false)
        panel.title = "LaTeX Desk 使用手册 · User Guide"
        panel.tabbingMode = .disallowed
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 660, height: 420)
        panel.setFrameAutosaveName("LaTeXDesk.UserGuide")
        super.init(window: panel)
        panel.guide = self
        let content = panel.contentView!
        message.textColor = .secondaryLabelColor
        message.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        web.frame = content.bounds
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.isHidden = true
        content.addSubview(web)
        load()
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        guard let panel = window else { return }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if ready { panel.makeFirstResponder(web) }
    }

    private func load() {
        guard FileManager.default.isReadableFile(atPath: page.path) else { fallback(); return }
        timer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in self?.fallback() }
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.isFileURL, url.standardizedFileURL.path == page.standardizedFileURL.path,
           action.targetFrame?.isMainFrame == true {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, url.scheme == "https" {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        web.evaluateJavaScript("document.querySelector('main section h2')?.innerText.length > 0") { [weak self] result, _ in
            guard let self, self.web.superview != nil else { return }
            guard result as? Bool == true else { self.fallback(); return }
            self.timer?.invalidate()
            self.message.isHidden = true
            self.ready = true
            self.web.isHidden = false
            if self.window?.isKeyWindow == true { self.window?.makeFirstResponder(self.web) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fallback() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) { fallback() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fallback() }

    fileprivate func findTopic() {
        if ready { web.evaluateJavaScript("window.focusSearch()") }
    }

    // Keep the actual manual readable even if WebKit cannot launch. The
    // short built-in instructions also cover a damaged or missing resource.
    private func fallback() {
        guard web.superview != nil, let content = window?.contentView else { return }
        timer?.invalidate()
        ready = false
        web.navigationDelegate = nil
        web.stopLoading()
        web.removeFromSuperview()
        message.isHidden = true
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = content.bounds
        scroll.autoresizingMask = [.width, .height]
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.usesFindBar = true
        text.font = .systemFont(ofSize: 16)
        text.textContainerInset = NSSize(width: 32, height: 26)
        let manual = (try? String(contentsOf: page, encoding: .utf8)) ?? ""
        if let start = manual.range(of: "<main>"), let end = manual.range(of: "</main>"),
           start.upperBound < end.lowerBound, manual.contains("<h2>") {
            let body = String(manual[start.upperBound..<end.lowerBound])
                .replacingOccurrences(of: "</(p|li|h2|h3|tr|aside|blockquote)>", with: "\n", options: .regularExpression)
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
            text.string = "LaTeX Desk 使用手册 · 纯文字模式\n\n" + body
        } else {
            text.string = """
            LaTeX Desk 使用手册

            完整手册文件缺失或损坏。请从安装包重新安装 LaTeX Desk，保留你的项目文件夹。

            在 Home 里点 New project 新建项目，或点 Open .tex… 打开本地稿件。⌘0 回到 Home。

            停笔约一秒自动保存。⌘S 编译，PDF up to date 表示预览已更新。⇧⌘R 在 Finder 中定位 PDF。

            点 AI 打开右侧对话框，选 Project 和 Review。检查建议后点 Apply all。点 History 浏览或恢复旧版本。
            """
        }
        content.addSubview(scroll)
        text.scrollToBeginningOfDocument(nil)
        window?.makeFirstResponder(text)
    }
}

private final class GuideWindow: NSWindow {
    weak var guide: WritingGuide?
    @objc func findInSource(_ sender: Any?) { guide?.findTopic() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "f" {
            guide?.findTopic()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
