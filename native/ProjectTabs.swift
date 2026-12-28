import Cocoa

// Only manuscripts belong to the native tab group. AppKit continues to own
// the tabs, including their appearance, width, reordering, closing and "+".
extension DeskApp: NSWindowDelegate {
    func configureHome(_ browser: ProjectBrowser) {
        NSWindow.allowsAutomaticWindowTabbing = false
        browser.tabbingMode = .disallowed
        browser.delegate = self
        let picker = browser.openPapers, host = browser.contentView!
        picker.trackingMode = .selectOne
        picker.segmentDistribution = .fillEqually
        picker.segmentStyle = .texturedSquare
        picker.font = NSFont.systemFont(ofSize: 12)
        picker.target = self
        picker.action = #selector(switchFromLibrary(_:))
        picker.setAccessibilityLabel("Open manuscripts")
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        picker.isHidden = true
        host.addSubview(picker)
        browser.papersHeight = picker.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: host.topAnchor),
            picker.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            browser.papersHeight
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(editorFront(_:)),
            name: NSWindow.didBecomeKeyNotification, object: nil)
    }

    func attachManuscript(_ paper: Manuscript) {
        guard let editor = paper.ui.window, let browser = window as? ProjectBrowser else { return }
        editor.tabbingIdentifier = "LaTeXDesk.Manuscripts"
        editor.tab.title = paper.info.name + "  ·  " + (paper.info.master as NSString).lastPathComponent
        editor.tab.toolTip = paper.info.root
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .left
        let home = NSButton(image: NSImage(systemSymbolName: "house", accessibilityDescription: "Home")!,
                            target: self, action: #selector(showProjects))
        home.frame = NSRect(x: 0, y: 0, width: 32, height: 22)
        home.identifier = .init("libraryHome")
        home.isBordered = false
        home.imagePosition = .imageOnly
        home.contentTintColor = .secondaryLabelColor
        home.toolTip = "Project Library (⌘0)"
        home.setAccessibilityLabel("Home")
        accessory.view = home
        editor.addTitlebarAccessoryViewController(accessory)

        let previous = frontPaper(excluding: editor)
        browser.paperRoots.append(paper.info.root)
        if let previous, let group = previous.tabGroup {
            group.addWindow(editor)
            group.selectedWindow = editor
        } else if browser.isVisible {
            editor.setFrame(browser.frame, display: false)
        }
        editor.makeKeyAndOrderFront(nil)
        if editor.tabGroup?.isTabBarVisible == false { editor.toggleTabBar(nil) }
        browser.orderOut(nil)
    }

    private func frontPaper(excluding editor: NSWindow? = nil) -> NSWindow? {
        let open = documents.values.filter { !$0.closed && $0.ui.window !== editor }
        return open.first(where: { $0.ui.window?.isKeyWindow == true })?.ui.window
            ?? open.max { $0.lastFocused < $1.lastFocused }?.ui.window
    }

    // The library is not a manuscript. It offers the same open documents in
    // their actual tab order without consuming a tab or displaying Home twice.
    func prepareLibrary() {
        guard let browser = window as? ProjectBrowser else { return }
        let current = frontPaper()
        if !browser.isVisible, let current, !current.styleMask.contains(.fullScreen) {
            browser.setFrame(current.frame, display: false)
        }
        var roots = browser.paperRoots.filter { documents[$0] != nil }
        if let group = current?.tabGroup {
            let order = group.windows.compactMap { tab in documents.values.first { $0.ui.window === tab }?.info.root }
            roots = order + roots.filter { !order.contains($0) }
        }
        browser.paperRoots = roots
        let picker = browser.openPapers
        picker.segmentCount = roots.count
        picker.selectedSegment = -1
        for (i, path) in roots.enumerated() {
            picker.setLabel(documents[path]?.ui.window?.tab.title ?? (path as NSString).lastPathComponent, forSegment: i)
            picker.setToolTip(path, forSegment: i)
        }
        picker.isHidden = roots.isEmpty
        browser.papersHeight.constant = roots.isEmpty ? 0 : 28
    }

    @objc private func switchFromLibrary(_ picker: NSSegmentedControl) {
        guard let browser = window as? ProjectBrowser, browser.paperRoots.indices.contains(picker.selectedSegment),
              let editor = documents[browser.paperRoots[picker.selectedSegment]]?.ui.window else { return }
        activateEditor(editor)
    }

    func activateEditor(_ editor: NSWindow) {
        if editor.isMiniaturized { editor.deminiaturize(nil) }
        if let group = editor.tabGroup, group.windows.contains(editor) { group.selectedWindow = editor }
        editor.makeKeyAndOrderFront(nil)
        if window?.attachedSheet == nil { window?.orderOut(nil) }
    }

    @objc private func editorFront(_ notification: Notification) {
        guard let editor = notification.object as? NSWindow, let browser = window as? ProjectBrowser,
              browser.isVisible, browser.attachedSheet == nil, !quitting, !movingProject,
              documents.values.contains(where: { $0.ui.window === editor }) else { return }
        browser.orderOut(nil)
    }

    @objc func newWindowForTab(_ sender: Any?) {
        showProjects()
        guard let browser = window as? ProjectBrowser, browser.attachedSheet == nil else { return }
        browser.makeFirstResponder(browser.search)
        browser.search.selectText(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let focused = notification.object as? NSWindow, focused === window, !busy,
              !movingProject, !quitting, focused.attachedSheet == nil, !documents.isEmpty else { return }
        prepareLibrary()
        refreshRecents()
    }
}
