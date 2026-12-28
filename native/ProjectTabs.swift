import Cocoa

// Only manuscripts belong to the native tab group. AppKit continues to own
// the tabs, including their appearance, width, reordering, closing and "+".
extension DeskApp: NSWindowDelegate {
    func configureHome(_ browser: ProjectBrowser) {
        // Disabling this globally also suppresses AppKit's single-paper tab
        // (and its close button). Only keep Home out of the tab group.
        NSWindow.allowsAutomaticWindowTabbing = true
        browser.tabbingMode = .disallowed
        browser.delegate = self
        let picker = browser.openPapers, host = browser.contentView!
        picker.plus.target = self
        picker.plus.action = #selector(newWindowForTab(_:))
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
        paper.setDisplayName(paper.info.name, custom: paper.info.hasDisplayName == true)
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
            if !group.windows.contains(editor) { group.addWindow(editor) }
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
        let front = frontPaper()
        // A hidden tab can receive a focus callback during a group change.
        // The group's actual selection determines which title stays highlighted.
        let current = front?.tabGroup?.selectedWindow ?? front
        if !browser.isVisible, let current, !current.styleMask.contains(.fullScreen) {
            browser.setFrame(current.frame, display: false)
        }
        var roots = browser.paperRoots.filter { documents[$0] != nil }
        if let group = current?.tabGroup {
            let order = group.windows.compactMap { tab in documents.values.first { $0.ui.window === tab }?.info.root }
            roots = order + roots.filter { !order.contains($0) }
        }
        browser.paperRoots = roots
        browser.openPapers.update(windows: roots.compactMap { documents[$0]?.ui.window },
                                  current: current, desk: self)
        browser.papersHeight.constant = roots.isEmpty ? 0 : 28
    }

    // Only called when AppKit has no visible window to bring forwards.
    // A minimized library takes precedence over the editors underneath it.
    func restoreWorkspace() {
        guard let browser = window as? ProjectBrowser, !quitting else { return }
        if browser.isMiniaturized || browser.isVisible {
            if browser.isMiniaturized { browser.deminiaturize(nil) }
            browser.makeKeyAndOrderFront(nil)
        } else if let editor = frontPaper() {
            activateEditor(editor.tabGroup?.selectedWindow ?? editor)
        } else {
            showProjects()
        }
    }

    func closeFromLibrary(_ editor: NSWindow) {
        guard let browser = window as? ProjectBrowser, browser.attachedSheet == nil,
              !quitting, !movingProject, let paper = documents.values.first(where: { $0.ui.window === editor }),
              !paper.closed else { return }
        if editor.attachedSheet != nil {
            activateEditor(editor)
            return
        }
        // Let the same delegate handle autosave, conflicts and cancellation as
        // the native tab's close button. Do not select the paper just to close it.
        editor.performClose(nil)
        if paper.closed && !documents.isEmpty {
            prepareLibrary()
            browser.makeKeyAndOrderFront(nil)
        }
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
