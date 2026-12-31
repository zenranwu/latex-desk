import Cocoa
import PDFKit

enum WritingLocation { case source, pdf, project, data }

// PDFKit's built-in history also records page turns, SyncTeX and initial positioning.
// A link visit should take just one Back, even after scrolling around the figure.
final class ManuscriptPDFView: PDFView, NSMenuItemValidation {
    private struct Visit {
        let pageIndex: Int
        let point: NSPoint
        let zoom: CGFloat?
    }

    private var past = [Visit]()
    private var future = [Visit]()

    override var document: PDFDocument? {
        didSet {
            past.removeAll()
            future.removeAll()
        }
    }

    private var visit: Visit? {
        guard let document, let destination = currentDestination, let page = destination.page,
              page.document === document else { return nil }
        return Visit(pageIndex: document.index(for: page), point: destination.point,
                     zoom: autoScales ? nil : scaleFactor)
    }

    override func perform(_ action: PDFAction) {
        if let link = action as? PDFActionGoTo, let document,
           link.destination.page?.document === document, let origin = visit {
            past.append(origin)
            future.removeAll()
            window?.makeFirstResponder(self)
        }
        super.perform(action)
    }

    // These actions live on the PDF responder, not the window. A text field or
    // the editor in the same tab must keep its own keyboard shortcuts.
    private var hasPDFFocus: Bool {
        guard let window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor,
              let responder = window.firstResponder as? NSView else { return false }
        return responder === self || responder.isDescendant(of: self)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(backInPDF(_:)): return hasPDFFocus && !past.isEmpty
        case #selector(forwardInPDF(_:)): return hasPDFFocus && !future.isEmpty
        default: return true
        }
    }

    @objc func backInPDF(_ sender: Any?) {
        guard hasPDFFocus, let here = visit, let previous = past.popLast() else { return }
        future.append(here)
        restore(previous)
    }

    @objc func forwardInPDF(_ sender: Any?) {
        guard hasPDFFocus, let here = visit, let next = future.popLast() else { return }
        past.append(here)
        restore(next)
    }

    private func restore(_ visit: Visit) {
        guard let page = document?.page(at: visit.pageIndex) else { return }
        autoScales = visit.zoom == nil
        if let zoom = visit.zoom { scaleFactor = zoom }
        restorePosition(on: page, at: visit.point)
    }

    func restorePosition(on page: PDFPage, at point: NSPoint) {
        go(to: PDFDestination(page: page, at: point))
        // PDFKit clamps destinations to the page, even if the top left of the
        // viewport was in a margin. Restore that inset in document coordinates.
        guard let view = documentView, let scroll = view.enclosingScrollView else { return }
        let clip = scroll.contentView
        var origin = view.convert(convert(point, from: page), from: self)
        if !view.isFlipped { origin.y -= clip.bounds.height }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }
}

// Keep the PDF view in place when chat opens. The horizontal divider lives
// inside the preview column and never participates in the editor width split.
private final class PreviewSplit: NSSplitView, NSSplitViewDelegate {
    let preview = NSView()
    private let assistant = NSView()
    private var fraction: CGFloat = 0.52
    private var resizing = false
    private var preference = ""

    override var dividerThickness: CGFloat { 9 }
    override func drawDivider(in rect: NSRect) {
        NSColor(srgbRed: 0.93, green: 0.95, blue: 0.96, alpha: 1).setFill()
        rect.fill()
        NSColor(srgbRed: 0.55, green: 0.63, blue: 0.69, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: floor(rect.midX) - 18, y: rect.midY - 1.5,
                                         width: 36, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
    }

    func configure(in parent: NSView, preference: String) {
        self.preference = preference
        let saved = UserDefaults.standard.double(forKey: preference)
        if saved > 0 && saved < 1 { fraction = saved }
        isVertical = false
        dividerStyle = .thin
        frame = parent.bounds
        autoresizingMask = [.width, .height]
        parent.addSubview(self)
        preview.frame = bounds
        addArrangedSubview(preview)
        delegate = self
    }

    private var available: CGFloat { max(0, bounds.height - dividerThickness) }
    private var upperLimit: CGFloat { max(0, available - min(290, max(256, available - 132))) }
    private var lowerLimit: CGFloat { min(155, upperLimit) }

    func show(_ panel: NSView?) {
        resizing = true
        defer { resizing = false }
        assistant.subviews.forEach { $0.removeFromSuperview() }
        if let panel {
            if assistant.superview == nil {
                assistant.frame = bounds
                addArrangedSubview(assistant)
            }
            arrange()
            panel.frame = assistant.bounds
            panel.autoresizingMask = [.width, .height]
            assistant.addSubview(panel)
            panel.isHidden = false
        } else {
            assistant.removeFromSuperview()
            arrange()
        }
        needsDisplay = true
    }

    private func arrange() {
        guard assistant.superview != nil else { preview.frame = bounds; return }
        let top = min(upperLimit, max(lowerLimit, round(available * fraction)))
        preview.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
        assistant.frame = NSRect(x: 0, y: top + dividerThickness, width: bounds.width, height: available - top)
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        let wasResizing = resizing
        resizing = true
        arrange()
        resizing = wasResizing
    }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat,
                   ofSubviewAt index: Int) -> CGFloat { max(lowerLimit, proposed) }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat,
                   ofSubviewAt index: Int) -> CGFloat { min(upperLimit, proposed) }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !resizing, !inLiveResize, assistant.superview != nil, available > 0,
              upperLimit > lowerLimit, preview.frame.height >= lowerLimit, preview.frame.height <= upperLimit,
              abs(preview.frame.height + assistant.frame.height - available) < 1 else { return }
        fraction = preview.frame.height / available
        UserDefaults.standard.set(Double(fraction), forKey: preference)
    }
}

final class WritingWindow: NSWindowController, NSWindowDelegate, NSTextViewDelegate, NSSplitViewDelegate {
    var onFile: ((String) -> Void)?
    var onNavigate: ((Bool) -> Void)?
    var onWordCount: (() -> Void)?
    var onProjectFiles: (() -> Void)?
    var onShowInFinder: ((WritingLocation) -> Void)?
    var onChange: (() -> Void)?
    var onSave: (() -> Void)?
    var onBuild: (() -> Void)?
    var onHistory: (() -> Void)?
    var onAssistant: (() -> Void)?
    var onSelectionTools: (() -> Void)?
    var onSelectionChange: (() -> Void)?
    var onLibrary: (() -> Void)?
    var libraryActionTitle = "Add to Library…" {
        didSet { refreshLibraryAction() }
    }
    private lazy var libraryButton = icon("books.vertical", libraryActionTitle, #selector(showInLibrary(_:)))
    private func refreshLibraryAction() {
        libraryButton.toolTip = libraryActionTitle
        libraryButton.setAccessibilityLabel(libraryActionTitle)
        let symbol = libraryActionTitle.hasPrefix("Add") ? "folder.badge.plus" : "books.vertical"
        libraryButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        files.menu?.item(withTag: 2)?.title = libraryActionTitle
        fitSourceTools()
    }
    var onHistoryFind: (() -> Bool)?
    private let previewSplit = PreviewSplit()
    private var sourceHeader: NSStackView!
    private(set) var assistantVisible = false
    private var syncButton: NSButton!
    private var historyButton: NSButton!
    private var assistantButton: NSButton!
    var onSync: (() -> Void)?
    var onReverse: ((Int, Double, Double) -> Void)?
    var onMCP: ((Bool) -> Void)?
    var onCopyReference: (() -> Void)?
    var onClose: (() -> Void)?
    var shouldClose: (() -> Bool)?
    var onFocus: (() -> Void)?
    var onLog: (() -> Void)?
    private(set) var reverseContext: (before: String, after: String, word: String)?

    private static let navy = NSColor(srgbRed: 32/255, green: 60/255, blue: 84/255, alpha: 1)
    static let teal = NSColor(srgbRed: 23/255, green: 111/255, blue: 111/255, alpha: 1)
    private static let secondary = NSColor(srgbRed: 83/255, green: 104/255, blue: 117/255, alpha: 1)
    private static let paper = NSColor(srgbRed: 0.975, green: 0.981, blue: 0.985, alpha: 1)
    private let source = WritingSource()
    var editor: NSTextView { source }
    private let files = NSPopUpButton()
    private let sourceDirectory: URL
    private lazy var sourceFolder = folderButton(
        "Show Source in Finder", #selector(showSourceInFinder(_:)), id: "showSourceInFinder")
    private lazy var pdfFolder = folderButton(
        "Show PDF in Finder", #selector(showPDFInFinder(_:)), id: "showPDFInFinder")
    private let split = NSSplitView()
    private let pdf = ManuscriptPDFView()
    private let pageNumber = NSTextField(string: "1")
    private let pageCount = NSTextField(labelWithString: "/ 1")
    private let scale = NSTextField(labelWithString: "100%")
    private let emptyPreview = NSStackView()
    private let pageControls = NSStackView()
    private let position = NSTextField(labelWithString: "Ln 1, Col 1")
    private let saveState = NSTextField(labelWithString: "Unsaved")
    private let access = NSSwitch()
    private let accessLabel = NSTextField(labelWithString: "MCP Off")
    private let build = NSButton()
    private let progress = NSProgressIndicator()
    private let key: String
    private var loading = false
    private var selectedFile = ""
    private var doubleClick: Any?
    private var previous: NSButton!
    private var next: NSButton!
    private var smaller: NSButton!
    private var larger: NSButton!

    var mcpEnabled = false {
        didSet {
            access.state = mcpEnabled ? .on : .off
            accessLabel.stringValue = mcpEnabled ? "MCP On" : "MCP Off"
            accessLabel.textColor = mcpEnabled ? Self.teal : Self.secondary
        }
    }

    init(project: Project) {
        let root = project.root
        sourceDirectory = URL(fileURLWithPath: project.project, isDirectory: true)
        key = "Desk." + (project.stableId ?? project.id)
        // Start each new manuscript in the usable desktop area. Include the
        // title bar in the frame and keep the divider's own saved position.
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let content = NSWindow.contentRect(forFrameRect: frame, styleMask: style)
        let window = NSWindow(contentRect: content, styleMask: style, backing: .buffered, defer: false)
        super.init(window: window)
        shouldCascadeWindows = false
        window.isReleasedWhenClosed = false
        window.tabbingMode = .automatic
        window.appearance = NSAppearance(named: .aqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Self.paper
        window.title = project.name + "  —  " + project.master
        window.representedURL = URL(fileURLWithPath: root)
        window.contentMinSize = NSSize(width: min(850, content.width), height: min(440, content.height))
        window.setFrame(frame, display: false)
        window.delegate = self
        configure(window.contentView!)
        pdfFolder.toolTip = "Show PDF in Finder (⇧⌘R)\n" + project.final
        window.initialFirstResponder = editor
        window.makeFirstResponder(editor)

        let center = NotificationCenter.default
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
            center.addObserver(self, selector: #selector(updatePreview), name: name, object: pdf)
        }
        // PDFKit owns the descendants that process clicks and text selection. Intercept
        // just double-clicks inside a page, leaving scroll, select, copy and links native.
        doubleClick = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.window, event.clickCount == 2,
                  !self.pdf.isHiddenOrHasHiddenAncestor,
                  self.reverse(at: event.locationInWindow) else { return event }
            return nil
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(project:)") }
    deinit {
        if let doubleClick { NSEvent.removeMonitor(doubleClick) }
        NotificationCenter.default.removeObserver(self)
    }

    func windowDidBecomeKey(_ notification: Notification) { onFocus?() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { shouldClose?() ?? true }
    func windowWillClose(_ notification: Notification) {
        if let place = readingPosition() { UserDefaults.standard.set(place, forKey: key + ".pdf") }
        onClose?()
    }

    // MARK: - Layout

    private func icon(_ name: String, _ help: String, _ action: Selector, title: String = "") -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.isBordered = false
        button.contentTintColor = Self.navy
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.toolTip = help
        button.setAccessibilityLabel(title.isEmpty ? help : title)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 25).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return button
    }

    private func folderButton(_ label: String, _ action: Selector, id: String) -> NSButton {
        let button = icon("folder", label, action)
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.contentTintColor = Self.teal
        return button
    }

    private func row(_ items: [NSView], height: CGFloat = 42) -> NSStackView {
        let stack = NSStackView(views: items)
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 13, bottom: 0, right: 13)
        stack.heightAnchor.constraint(equalToConstant: height).isActive = true
        return stack
    }

    private func line() -> NSView {
        let rule = NSView()
        rule.wantsLayer = true
        rule.layer?.backgroundColor = NSColor(srgbRed: 0.83, green: 0.87, blue: 0.89, alpha: 1).cgColor
        rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return rule
    }

    private func fill(_ parent: NSView, _ children: [NSView]) {
        var top = parent.topAnchor
        for view in children {
            parent.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
                view.topAnchor.constraint(equalTo: top)
            ])
            top = view.bottomAnchor
        }
        top.constraint(equalTo: parent.bottomAnchor).isActive = true
    }

    private func configure(_ content: NSView) {
        let left = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 600))
        let right = NSView(frame: left.frame)
        let scroll = NSScrollView(frame: left.frame)
        source.install(in: scroll)
        editor.delegate = self
        files.isBordered = false
        files.font = .systemFont(ofSize: 13, weight: .semibold)
        files.target = self
        files.action = #selector(sourceChanged)
        files.cell?.lineBreakMode = .byTruncatingMiddle
        files.setAccessibilityLabel("Source file")
        files.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        files.setContentHuggingPriority(.defaultLow, for: .horizontal)
        files.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        syncButton = icon("scope", "Show in PDF (⌥⌘J)", #selector(syncPDF(_:)), title: "Show in PDF")
        historyButton = icon("clock.arrow.circlepath", "History", #selector(openHistory(_:)), title: "History")
        assistantButton = icon("sparkles", "Project chat and selection tools (⌥⌘A)", #selector(openAssistant(_:)), title: "AI")
        assistantButton.contentTintColor = Self.teal
        assistantButton.setAccessibilityLabel("AI writing assistant")
        sourceHeader = row([
            sourceFolder, files, libraryButton,
            icon("list.bullet.indent", "Outline and manuscript search (⌥⌘O)", #selector(outline(_:))),
            icon("magnifyingglass", "Find in source (⌘F)", #selector(findInSource(_:))),
            historyButton, assistantButton, syncButton
        ])
        refreshLibraryAction()
        for view in sourceHeader.arrangedSubviews {
            sourceHeader.setVisibilityPriority(.mustHold, for: view)
            if view !== files { view.setContentCompressionResistancePriority(.required, for: .horizontal) }
        }
        fill(left, [sourceHeader, line(), scroll])
        previewSplit.configure(in: right, preference: key + ".previewFraction")
        configurePreview(previewSplit.preview)
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.frame = content.bounds
        split.addArrangedSubview(left)
        split.addArrangedSubview(right)
        split.autosaveName = key + ".split"
        fill(content, [split, line(), footer()])
        content.layoutSubtreeIfNeeded()
        fitSourceTools()
        updatePreview()
    }

    func splitViewDidResizeSubviews(_ notification: Notification) { fitSourceTools() }

    private func fitSourceTools() {
        guard let width = split.arrangedSubviews.first?.bounds.width, let syncButton, let historyButton else { return }
        func adapt(_ button: NSButton, _ text: String, _ show: Bool) {
            let title = show ? text : ""
            if button.title == title { return }
            button.title = title
            button.imagePosition = show ? .imageLeading : .imageOnly
        }
        // Leave space for the file name and separate navigation from writing
        // actions. At narrow widths keep all controls, shortening labels first.
        let gap: CGFloat = width < 430 ? 9 : width < 560 ? 12 : 16
        if sourceHeader.spacing != gap {
            sourceHeader.spacing = gap
            sourceHeader.setCustomSpacing(gap + 5, after: files)
        }
        adapt(syncButton, "Show in PDF", width >= 615)
        adapt(historyButton, "History", width >= 475)
        adapt(libraryButton, libraryActionTitle.replacingOccurrences(of: "…", with: ""), width >= 730)
    }

    func showAssistant(_ panel: NSView?) {
        assistantVisible = panel != nil
        assistantButton.state = assistantVisible ? .on : .off
        previewSplit.show(panel)
        window?.contentView?.layoutSubtreeIfNeeded()
        updatePreview()
        if !assistantVisible { window?.makeFirstResponder(editor) }
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat,
                   ofSubviewAt index: Int) -> CGFloat { max(380, proposed) }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat,
                   ofSubviewAt index: Int) -> CGFloat { min(splitView.bounds.width - 370, proposed) }

    private func footer() -> NSView {
        access.target = self
        access.action = #selector(toggleMCP)
        access.controlSize = .small
        access.setAccessibilityLabel("Allow MCP for this manuscript")
        access.toolTip = "Allow local MCP clients to read, edit and build this manuscript while it’s open. Remembered for this project."
        accessLabel.toolTip = access.toolTip
        for label in [accessLabel, position, saveState] {
            label.textColor = Self.secondary
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        position.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setDirty(false)
        build.target = self
        build.action = #selector(buildPDF(_:))
        build.isBordered = false
        build.imagePosition = .imageLeading
        build.heightAnchor.constraint(equalToConstant: 28).isActive = true
        build.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
        build.cell?.lineBreakMode = .byTruncatingTail
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        setStatus("Build PDF", detail: "", busy: false, failed: false)
        let log = icon("list.bullet.rectangle", "Build log and problems", #selector(showBuildLog(_:)), title: "Log")
        let save = icon("square.and.arrow.down", "Save and build (⌘S)", #selector(saveDocument(_:)), title: "Save & Build")
        let leading = NSView(), trailing = NSView()
        let controls = row([save, saveState, position, leading, progress, build, log, trailing, accessLabel, access])
        leading.widthAnchor.constraint(equalTo: trailing.widthAnchor).isActive = true
        controls.spacing = 12
        return controls
    }

    // MARK: - Source

    func setFiles(_ paths: [String], selected: String) {
        selectedFile = selected
        files.removeAllItems()
        for path in paths {
            let item = NSMenuItem(title: path, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
            item.toolTip = path
            files.menu?.addItem(item)
        }
        files.menu?.addItem(.separator())
        let project = NSMenuItem(title: "Project Files…", action: nil, keyEquivalent: "")
        project.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        project.tag = 1
        files.menu?.addItem(project)
        let library = NSMenuItem(title: libraryActionTitle, action: nil, keyEquivalent: "")
        library.image = NSImage(systemSymbolName: "books.vertical", accessibilityDescription: nil)
        library.tag = 2
        files.menu?.addItem(library)
        files.selectItem(withTitle: selected)
        let path = sourceDirectory.appendingPathComponent(selected, isDirectory: false).path
        files.toolTip = path
        sourceFolder.toolTip = "Show Source in Finder (⌘R)\n" + path
    }
    @objc private func sourceChanged() {
        if files.selectedItem?.tag == 2 {
            files.selectItem(withTitle: selectedFile)
            onLibrary?()
            return
        }
        if files.selectedItem?.tag == 1 {
            files.selectItem(withTitle: selectedFile)
            onProjectFiles?()
            return
        }
        guard let path = files.titleOfSelectedItem, path != selectedFile else { return }
        files.selectItem(withTitle: selectedFile) // A prompt to save might be cancelled.
        onFile?(path)
    }
    func setSource(_ text: String, selection: NSRange) {
        loading = true
        editor.string = text
        editor.undoManager?.removeAllActions()
        source.updateSyntax(all: true)
        let length = (text as NSString).length
        let start = min(length, max(0, selection.location))
        let safe = NSRange(location: start, length: min(length - start, max(0, selection.length)))
        editor.setSelectedRange(safe)
        editor.scrollRangeToVisible(safe)
        loading = false
        updatePosition()
        onSelectionChange?()
    }
    func textDidChange(_ notification: Notification) {
        guard !loading else { return }
        source.updateSyntax()
        updatePosition()
        onSelectionChange?()
        onChange?()
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        guard !loading else { return }
        updatePosition()
        onSelectionChange?()
    }
    private func updatePosition() {
        let here = source.position(at: editor.selectedRange().location)
        position.stringValue = "Ln \(here.line), Col \(here.column)"
        editor.enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }
    func setDirty(_ dirty: Bool, issue: String? = nil) {
        window?.isDocumentEdited = dirty
        if let issue {
            saveState.stringValue = "Autosave paused"
            saveState.textColor = .systemRed
            saveState.toolTip = issue + "\nYour edits are still in this window. Press ⌘S to retry."
        } else {
            saveState.stringValue = dirty ? "Unsaved" : "Saved"
            saveState.textColor = dirty ? NSColor(srgbRed: 0.64, green: 0.32, blue: 0.07, alpha: 1) : Self.teal
            saveState.toolTip = "Source edits save automatically after one second. Press ⌘S to build the PDF."
        }
    }
    func setStatus(_ text: String, detail: String, busy: Bool, failed: Bool) {
        let symbol = failed ? "exclamationmark.triangle.fill" :
            (text == "PDF up to date" ? "checkmark.circle.fill" : "play.fill")
        let color = failed ? NSColor.systemRed : Self.teal
        build.image = NSImage(systemSymbolName: busy ? "stop.fill" : symbol, accessibilityDescription: nil)
        build.contentTintColor = color
        build.attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: color, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
        build.setAccessibilityLabel(text)
        build.toolTip = ([detail, busy ? "Stop building" : "Build PDF"].filter { !$0.isEmpty }).joined(separator: "\n")
        busy ? progress.startAnimation(nil) : progress.stopAnimation(nil)
    }

    @objc func copyMCPReference(_ sender: Any?) { onCopyReference?() }
    @objc func showSourceInFinder(_ sender: Any?) { onShowInFinder?(.source) }
    @objc func showPDFInFinder(_ sender: Any?) { onShowInFinder?(.pdf) }
    @objc func openProjectFolder(_ sender: Any?) { onShowInFinder?(.project) }
    @objc func openProjectDataFolder(_ sender: Any?) { onShowInFinder?(.data) }
    @objc func saveDocument(_ sender: Any?) { onSave?() }
    @objc func buildPDF(_ sender: Any?) { onBuild?() }
    @objc func syncPDF(_ sender: Any?) { onSync?() }
    @objc func openHistory(_ sender: Any?) { onHistory?() }
    @objc func showInLibrary(_ sender: Any?) { onLibrary?() }
    @objc func selectionTools(_ sender: Any?) { onSelectionTools?() }
    @objc func openAssistant(_ sender: Any?) { onAssistant?() }
    @objc func showBuildLog(_ sender: Any?) { onLog?() }
    @objc func chooseSource(_ sender: Any?) { files.performClick(sender) }
    @objc func openFiles(_ sender: Any?) { onProjectFiles?() }
    @objc func outline(_ sender: Any?) { onNavigate?(false) }
    @objc func searchManuscript(_ sender: Any?) { onNavigate?(true) }
    @objc func wordCount(_ sender: Any?) { onWordCount?() }
    @objc private func toggleMCP() { onMCP?(access.state == .on); access.state = mcpEnabled ? .on : .off }
    @objc func findInSource(_ sender: Any?) { find(.showFindInterface) }
    @objc func replaceInSource(_ sender: Any?) { find(.showReplaceInterface) }
    private func find(_ action: NSTextFinder.Action) {
        if onHistoryFind?() == true { return }
        window?.makeFirstResponder(editor)
        let item = NSMenuItem()
        item.tag = action.rawValue
        editor.performTextFinderAction(item)
    }
}

// MARK: - PDF preview and SyncTeX coordinates

extension WritingWindow {
    private func configurePreview(_ pane: NSView) {
        pdf.displayMode = .singlePageContinuous
        pdf.displayDirection = .vertical
        pdf.pageBreakMargins = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        pdf.backgroundColor = NSColor(srgbRed: 0.89, green: 0.92, blue: 0.94, alpha: 1)
        pdf.autoScales = true
        pdf.toolTip = "Double-click the PDF to jump to its source"

        previous = icon("chevron.left", "Previous page", #selector(previousPage))
        next = icon("chevron.right", "Next page", #selector(nextPage))
        smaller = icon("minus", "Zoom out", #selector(shrinkPDF))
        larger = icon("plus", "Zoom in", #selector(enlargePDF))
        let fit = icon("arrow.left.and.right", "Fit page width", #selector(fitPDF), title: "Fit")
        pageNumber.target = self
        pageNumber.action = #selector(jump)
        pageNumber.alignment = .center
        pageNumber.bezelStyle = .roundedBezel
        pageNumber.setAccessibilityLabel("Page number")
        pageNumber.widthAnchor.constraint(equalToConstant: 44).isActive = true
        scale.widthAnchor.constraint(equalToConstant: 43).isActive = true
        scale.alignment = .center
        for field in [pageCount, scale, pageNumber] {
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            field.textColor = Self.secondary
        }
        pageControls.spacing = 6
        pageControls.edgeInsets = NSEdgeInsets(top: 0, left: 13, bottom: 0, right: 13)
        pageControls.heightAnchor.constraint(equalToConstant: 42).isActive = true
        for control in [previous!, pageNumber, pageCount, next!, NSView(), smaller!, scale, larger!, fit, pdfFolder] {
            pageControls.addArrangedSubview(control)
        }
        fill(pane, [pageControls, line(), pdf])
        let emptyIcon = NSImageView()
        emptyIcon.image = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 35, weight: .light))
        emptyIcon.contentTintColor = Self.secondary
        let emptyTitle = NSTextField(labelWithString: "PDF preview")
        emptyTitle.textColor = Self.navy
        emptyTitle.font = .systemFont(ofSize: 16, weight: .semibold)
        let hint = NSTextField(labelWithString: "Save to build your manuscript.")
        hint.textColor = Self.secondary
        emptyPreview.orientation = .vertical
        emptyPreview.spacing = 10
        [emptyIcon, emptyTitle, hint].forEach { emptyPreview.addArrangedSubview($0) }
        pane.addSubview(emptyPreview)
        emptyPreview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyPreview.centerXAnchor.constraint(equalTo: pdf.centerXAnchor),
            emptyPreview.centerYAnchor.constraint(equalTo: pdf.centerYAnchor)
        ])
    }

    private func readingPosition() -> [String: Double]? {
        guard let document = pdf.document, let target = pdf.currentDestination, let page = target.page else { return nil }
        let index = document.index(for: page)
        guard index < document.pageCount else { return nil }
        return ["page": Double(index), "x": target.point.x, "y": target.point.y,
                "zoom": pdf.autoScales ? 0 : pdf.scaleFactor]
    }

    @discardableResult func showPDF(_ path: String) -> Bool {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)), document.pageCount > 0 else { return false }
        let place = readingPosition() ?? UserDefaults.standard.dictionary(forKey: key + ".pdf") as? [String: Double]
        pdf.document = document
        if let zoom = place?["zoom"], zoom > 0 {
            pdf.autoScales = false
            pdf.scaleFactor = zoom
        } else {
            pdf.autoScales = true
        }
        if let place, let index = place["page"], let x = place["x"], let y = place["y"],
           let page = document.page(at: min(document.pageCount - 1, max(0, Int(index)))) {
            pdf.restorePosition(on: page, at: NSPoint(x: x, y: y))
        }
        updatePreview()
        return true
    }
    func pdfText(page: Int) -> (text: String, pages: Int)? {
        guard let document = pdf.document, page > 0, page <= document.pageCount,
              let p = document.page(at: page - 1) else { return nil }
        return (p.string ?? "", document.pageCount)
    }
    @objc private func updatePreview() {
        let count = pdf.document?.pageCount ?? 0
        let index = pdf.currentPage.flatMap { pdf.document?.index(for: $0) } ?? NSNotFound
        let current = index < count ? index + 1 : 0
        emptyPreview.isHidden = count != 0
        // Finder can locate an existing final PDF even while PDFKit has no preview.
        for case let control as NSControl in pageControls.arrangedSubviews where control !== pdfFolder {
            control.isEnabled = count > 0
        }
        previous.isEnabled = current > 1
        next.isEnabled = current < count
        smaller.isEnabled = count > 0 && pdf.canZoomOut
        larger.isEnabled = count > 0 && pdf.canZoomIn
        pageNumber.integerValue = current
        pageCount.stringValue = "/ \(count)"
        scale.stringValue = count > 0 ? "\(Int((pdf.scaleFactor * 100).rounded()))%" : "—"
    }
    @objc private func previousPage() { pdf.goToPreviousPage(nil) }
    @objc private func nextPage() { pdf.goToNextPage(nil) }
    @objc private func shrinkPDF() { pdf.autoScales = false; pdf.zoomOut(nil) }
    @objc private func enlargePDF() { pdf.autoScales = false; pdf.zoomIn(nil) }
    @objc private func fitPDF() { pdf.autoScales = true; updatePreview() }
    @objc private func jump() {
        let page = pageNumber.integerValue
        guard let document = pdf.document, page > 0, page <= document.pageCount,
              let target = document.page(at: page - 1) else { updatePreview(); return }
        pdf.go(to: target)
        updatePreview()
    }
    func goToPDF(page: Int, x: Double, y: Double) {
        guard let document = pdf.document, page > 0, page <= document.pageCount,
              let target = document.page(at: page - 1) else { return }
        let box = target.bounds(for: .mediaBox)
        let point = NSPoint(x: box.minX + x, y: box.maxY - y)
        pdf.go(to: NSRect(x: point.x - 20, y: point.y - 60, width: 40, height: 120), on: target)
        if let line = target.selectionForLine(at: point) {
            pdf.setCurrentSelection(line, animate: true)
        }
    }
    private func reverse(at windowPoint: NSPoint) -> Bool {
        let cursor = pdf.convert(windowPoint, from: nil)
        guard pdf.bounds.contains(cursor), let document = pdf.document, let onReverse,
              let page = pdf.page(for: cursor, nearest: false) else { return false }
        let point = pdf.convert(cursor, to: page)
        let box = page.bounds(for: .mediaBox)
        reverseContext = nil
        if let word = page.selectionForWord(at: point), word.numberOfTextRanges(on: page) > 0,
           let text = page.string as NSString? {
            let i = word.range(at: 0, on: page).location
            if i <= text.length {
                let start = max(0, i - 96)
                reverseContext = (text.substring(with: NSRange(location: start, length: i - start)),
                                  text.substring(with: NSRange(location: i, length: min(96, text.length - i))),
                                  word.string ?? "")
            }
        }
        onReverse(document.index(for: page) + 1, point.x - box.minX, box.maxY - point.y)
        return true
    }
}
