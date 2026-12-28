import Cocoa
import PDFKit
import CryptoKit

final class WritingWindow: NSWindowController, NSWindowDelegate, NSTextViewDelegate, NSSplitViewDelegate {
    var onFile: ((String) -> Void)?
    var onChange: (() -> Void)?
    var onSave: (() -> Void)?
    var onBuild: (() -> Void)?
    var onHistory: (() -> Void)?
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
    private let split = NSSplitView()
    private let pdf = PDFView()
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

    init(title: String, root: String) {
        key = "Desk." + SHA256.hash(data: Data(root.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let size = NSSize(width: min(1480, max(850, screen.width - 76)),
                          height: min(1060, max(480, screen.height - 86)))
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.appearance = NSAppearance(named: .aqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Self.paper
        window.title = title
        window.representedURL = URL(fileURLWithPath: root)
        window.contentMinSize = NSSize(width: 850, height: 440)
        window.center()
        window.setFrameAutosaveName(key + ".window")
        window.delegate = self
        configure(window.contentView!)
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
                  self.reverse(at: event.locationInWindow) else { return event }
            return nil
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(title:root:)") }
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
        let sourceHeader = row([
            files, NSView(),
            icon("magnifyingglass", "Find in source (⌘F)", #selector(findInSource(_:))),
            icon("clock.arrow.circlepath", "Source history", #selector(openHistory(_:)), title: "History"),
            icon("scope", "Show in PDF (⌥⌘J)", #selector(syncPDF(_:)), title: "Show in PDF")
        ])
        fill(left, [sourceHeader, line(), scroll])
        configurePreview(right)
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.frame = content.bounds
        split.addArrangedSubview(left)
        split.addArrangedSubview(right)
        split.autosaveName = key + ".split"
        fill(content, [split, line(), footer()])
        content.layoutSubtreeIfNeeded()
        updatePreview()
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
        saveState.isHidden = true
        saveState.textColor = NSColor(srgbRed: 0.64, green: 0.32, blue: 0.07, alpha: 1)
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
        let save = icon("square.and.arrow.down", "Save and build (⌘S)", #selector(saveDocument(_:)), title: "Save")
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
        files.selectItem(withTitle: selected)
        files.toolTip = selected
    }
    @objc private func sourceChanged() {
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
    }
    func textDidChange(_ notification: Notification) {
        guard !loading else { return }
        source.updateSyntax()
        updatePosition()
        onChange?()
    }
    func textViewDidChangeSelection(_ notification: Notification) { if !loading { updatePosition() } }
    private func updatePosition() {
        let here = source.position(at: editor.selectedRange().location)
        position.stringValue = "Ln \(here.line), Col \(here.column)"
        editor.enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }
    func setDirty(_ dirty: Bool) {
        window?.isDocumentEdited = dirty
        saveState.isHidden = !dirty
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
    @objc func saveDocument(_ sender: Any?) { onSave?() }
    @objc func buildPDF(_ sender: Any?) { onBuild?() }
    @objc func syncPDF(_ sender: Any?) { onSync?() }
    @objc func openHistory(_ sender: Any?) { onHistory?() }
    @objc func showBuildLog(_ sender: Any?) { onLog?() }
    @objc func chooseSource(_ sender: Any?) { files.performClick(sender) }
    @objc private func toggleMCP() { onMCP?(access.state == .on); access.state = mcpEnabled ? .on : .off }
    @objc func findInSource(_ sender: Any?) { find(.showFindInterface) }
    @objc func replaceInSource(_ sender: Any?) { find(.showReplaceInterface) }
    private func find(_ action: NSTextFinder.Action) {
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
        for control in [previous!, pageNumber, pageCount, next!, NSView(), smaller!, scale, larger!, fit] {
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
            pdf.go(to: PDFDestination(page: page, at: NSPoint(x: x, y: y)))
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
        pageControls.arrangedSubviews.compactMap { $0 as? NSControl }.forEach { $0.isEnabled = count > 0 }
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
