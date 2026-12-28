import Cocoa

private enum ChatStyle {
    static let ink = NSColor(srgbRed: 0.095, green: 0.14, blue: 0.17, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.33, green: 0.39, blue: 0.43, alpha: 1)
    static let accent = NSColor(srgbRed: 0.045, green: 0.42, blue: 0.36, alpha: 1)
    static let pale = NSColor(srgbRed: 0.91, green: 0.966, blue: 0.95, alpha: 1)
    static let cloud = NSColor(srgbRed: 0.952, green: 0.96, blue: 0.966, alpha: 1)
    static let line = NSColor(srgbRed: 0.878, green: 0.896, blue: 0.908, alpha: 1)
    static let red = NSColor(srgbRed: 0.66, green: 0.19, blue: 0.16, alpha: 1)

    static func label(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
                      _ color: NSColor = ink) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingMiddle
        return field
    }
    static func symbol(_ name: String, size: CGFloat = 14) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }
    static func icon(_ name: String, size: CGFloat = 14, tint: NSColor = accent) -> NSImageView {
        let image = NSImageView()
        image.image = symbol(name, size: size)
        image.contentTintColor = tint
        return image
    }
    static func button(_ control: NSButton, _ name: String, _ target: AnyObject, _ selector: Selector,
                       image: String? = nil, title: String = "", color: NSColor = secondary) {
        control.title = title
        control.isBordered = false
        control.font = .systemFont(ofSize: 13, weight: .medium)
        control.contentTintColor = color
        control.focusRingType = .none
        control.target = target
        control.action = selector
        control.toolTip = name
        control.setAccessibilityLabel(name)
        if let image {
            control.image = symbol(image)
            control.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
    }
    static func panel(_ view: NSView, fill: NSColor, radius: CGFloat, stroke: NSColor? = nil) {
        view.wantsLayer = true
        view.layer?.backgroundColor = fill.cgColor
        view.layer?.cornerRadius = radius
        if let stroke {
            view.layer?.borderColor = stroke.cgColor
            view.layer?.borderWidth = 1
        }
    }
    static func text(_ view: NSTextView, name: String, editable: Bool = false) {
        view.isEditable = editable
        view.isSelectable = true
        view.isRichText = !editable
        view.importsGraphics = false
        view.drawsBackground = false
        view.usesFontPanel = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.font = .systemFont(ofSize: 14)
        view.textColor = ink
        view.insertionPointColor = accent
        view.setAccessibilityLabel(name)
    }
    /// Use TextKit's actual wrapping for CJK, combining characters and long macros.
    static func measure(_ view: NSTextView, width: CGFloat) -> NSSize {
        guard let layout = view.layoutManager, let container = view.textContainer else { return .zero }
        let w = max(1, floor(width))
        if container.containerSize.width != w || container.containerSize.height < 100000 {
            container.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        return NSSize(width: min(w, ceil(used.width + 1)),
                      height: max(18, ceil(max(used.maxY, layout.extraLineFragmentRect.maxY)) + 2))
    }
}

private final class ChatPlane: NSView {
    override var isFlipped: Bool { true }
}

/// Starter prompts only populate the composer. Sending always requires a separate action.
private final class ChatStarter: NSButton {
    private let icon: NSImageView
    private let name: NSTextField
    private let arrow = ChatStyle.icon("arrow.up.right", size: 12, tint: ChatStyle.secondary)
    private var tracking: NSTrackingArea?
    let prompt: String
    init(_ symbol: String, _ title: String, _ prompt: String) {
        self.prompt = prompt
        icon = ChatStyle.icon(symbol, size: 15)
        name = ChatStyle.label(title, 14, .medium)
        super.init(frame: .zero)
        self.title = ""
        isBordered = false
        setAccessibilityLabel(title)
        toolTip = prompt
        ChatStyle.panel(self, fill: .white, radius: 10, stroke: ChatStyle.line)
        for view in [icon, name, arrow] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let y = floor((bounds.height - 20) / 2)
        icon.frame = NSRect(x: 13, y: y, width: 21, height: 20)
        name.frame = NSRect(x: 42, y: y, width: max(1, bounds.width - 80), height: 20)
        arrow.frame = NSRect(x: bounds.width - 30, y: y, width: 18, height: 20)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = ChatStyle.cloud.cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = NSColor.white.cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
}

private final class ChatEntry: NSView {
    enum Kind { case user, assistant, activity, proposal(String) }
    override var isFlipped: Bool { true }
    private let kind: Kind
    private let body = NSTextView()
    private let copy = NSButton()
    private let marker = NSImageView()
    private let panel = NSView()
    private let heading = ChatStyle.label("", 13, .semibold)
    private let plain: String
    private var measuredWidth: CGFloat = -1

    init(_ kind: Kind, text: String) {
        self.kind = kind
        plain = text
        super.init(frame: .zero)
        for view in [panel, marker, heading, body, copy] as [NSView] { addSubview(view) }
        heading.isHidden = true
        marker.isHidden = true
        var label = "Reply"
        var font = NSFont.systemFont(ofSize: 14)
        var color = ChatStyle.ink
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        switch kind {
        case .user:
            label = "Your message"
            ChatStyle.panel(panel, fill: ChatStyle.cloud, radius: 15)
        case .assistant:
            marker.image = ChatStyle.symbol("sparkles", size: 15)
            marker.contentTintColor = ChatStyle.accent
            marker.isHidden = false
        case .activity:
            label = "Activity"
            copy.isHidden = true
            font = .systemFont(ofSize: 12.5)
            color = ChatStyle.secondary
            marker.image = ChatStyle.symbol("circle.fill", size: 6)
            marker.contentTintColor = ChatStyle.accent
            marker.isHidden = false
            paragraph.lineSpacing = 2
        case .proposal(let title):
            label = "Proposed changes"
            font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
            paragraph.lineSpacing = 3
            heading.stringValue = title
            heading.toolTip = title
            heading.isHidden = false
            marker.image = ChatStyle.symbol("doc.text", size: 13)
            marker.contentTintColor = ChatStyle.accent
            marker.isHidden = false
            ChatStyle.panel(panel, fill: .white, radius: 10, stroke: ChatStyle.line)
        }
        ChatStyle.button(copy, "Copy " + label.lowercased(), self, #selector(copyText), image: "doc.on.doc")
        ChatStyle.text(body, name: label)
        let display = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph
        ])
        if case .proposal = kind {
            let string = text as NSString
            var start = 0
            while start < string.length {
                let line = string.lineRange(for: NSRange(location: start, length: 0))
                switch string.character(at: start) {
                case 43:
                    display.addAttributes([.foregroundColor: ChatStyle.accent, .backgroundColor: ChatStyle.pale], range: line)
                case 45:
                    let pale = NSColor(srgbRed: 1, green: 0.938, blue: 0.93, alpha: 1)
                    display.addAttributes([.foregroundColor: ChatStyle.red, .backgroundColor: pale], range: line)
                case 64: display.addAttribute(.foregroundColor, value: ChatStyle.secondary, range: line)
                default: break
                }
                start = NSMaxRange(line)
            }
        }
        body.textStorage?.setAttributedString(display)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plain, forType: .string)
        copy.image = ChatStyle.symbol("checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copy.image = ChatStyle.symbol("doc.on.doc")
        }
    }

    func place(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        if width == measuredWidth {
            setFrameOrigin(NSPoint(x: x, y: y))
            return frame.maxY
        }
        measuredWidth = width
        let height: CGFloat
        switch kind {
        case .user:
            let size = ChatStyle.measure(body, width: width * 0.83 - 28)
            let w = max(42, size.width + 28)
            panel.frame = NSRect(x: width - w, y: 9, width: w, height: size.height + 18)
            body.frame = NSRect(x: width - w + 14, y: 18, width: w - 28, height: size.height)
            copy.frame = NSRect(x: width - w - 32, y: 16, width: 24, height: 24)
            height = panel.frame.maxY + 13
        case .assistant:
            let size = ChatStyle.measure(body, width: width - 29)
            marker.frame = NSRect(x: 0, y: 8, width: 20, height: 20)
            body.frame = NSRect(x: 29, y: 8, width: width - 29, height: size.height)
            copy.frame = NSRect(x: 25, y: body.frame.maxY + 3, width: 24, height: 24)
            height = copy.frame.maxY + 10
        case .activity:
            let size = ChatStyle.measure(body, width: width - 29)
            marker.frame = NSRect(x: 0, y: 5, width: 20, height: 18)
            body.frame = NSRect(x: 29, y: 6, width: width - 29, height: size.height)
            copy.frame = NSRect(x: width - 24, y: 2, width: 24, height: 24)
            height = body.frame.maxY + 4
        case .proposal:
            let size = ChatStyle.measure(body, width: width - 26)
            marker.frame = NSRect(x: 11, y: 14, width: 18, height: 18)
            heading.frame = NSRect(x: 33, y: 15, width: width - 72, height: 18)
            copy.frame = NSRect(x: width - 34, y: 11, width: 24, height: 24)
            body.frame = NSRect(x: 13, y: 41, width: width - 26, height: size.height)
            panel.frame = NSRect(x: 0, y: 5, width: width, height: body.frame.maxY + 6)
            height = panel.frame.maxY + 6
        }
        frame = NSRect(x: x, y: y, width: width, height: height)
        return frame.maxY
    }
}

/// An editable response in the current conversation. Both panes scroll
/// independently of the preceding messages and carry no manuscript authority.
private final class ChatSelectionReview: NSView, NSTextViewDelegate {
    typealias Diff = (String, String, @escaping ([String: Any]?) -> Void) -> Void
    var onDiff: Diff?
    var onEdit: ((String) -> Void)?
    var onResize: (() -> Void)?
    private let original: String
    private let suggestion = NSTextView()
    private let changes = NSTextView()
    private let editorPane = NSScrollView()
    private let changePane = NSScrollView()
    private let mode = NSSegmentedControl(labels: ["Suggestion", "Changes"], trackingMode: .selectOne,
                                          target: nil, action: nil)
    private let detail = ChatStyle.label("", 12, .regular, ChatStyle.secondary)
    private let copyButton = NSButton()
    private let rule = NSView()
    private let localUndo = UndoManager()
    private var generation = 0
    private var diffReady = false
    override var isFlipped: Bool { true }
    private var showingDiff: Bool { mode.selectedSegment == 1 }
    var text: String { suggestion.string }
    var canApply: Bool {
        !suggestion.hasMarkedText() && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !text.utf8.elementsEqual(original.utf8)
    }

    init(_ proposal: String, original: String) {
        self.original = original
        super.init(frame: .zero)
        ChatStyle.panel(self, fill: .white, radius: 12, stroke: ChatStyle.line)
        ChatStyle.panel(rule, fill: ChatStyle.line, radius: 0)
        mode.selectedSegment = 0
        mode.target = self
        mode.action = #selector(switchMode)
        mode.setAccessibilityLabel("Suggestion or changes")
        ChatStyle.button(copyButton, "Copy suggestion", self, #selector(copySuggestion), image: "doc.on.doc")
        detail.alignment = .right
        for view in [mode, detail, copyButton, rule, editorPane, changePane] as [NSView] { addSubview(view) }
        ChatStyle.text(suggestion, name: "Suggested LaTeX", editable: true)
        ChatStyle.text(changes, name: "Changes to review")
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        for (pane, view) in [(editorPane, suggestion), (changePane, changes)] {
            pane.drawsBackground = false
            pane.borderType = .noBorder
            pane.hasVerticalScroller = true
            pane.autohidesScrollers = true
            pane.scrollerStyle = .overlay
            pane.clipsToBounds = true
            view.defaultParagraphStyle = paragraph
            view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            view.typingAttributes[.paragraphStyle] = paragraph
            pane.documentView = view
        }
        changePane.isHidden = true
        suggestion.string = proposal
        suggestion.setSelectedRange(NSRange(location: 0, length: 0))
        suggestion.allowsUndo = true
        suggestion.delegate = self
        updateDetail()
    }
    required init?(coder: NSCoder) { fatalError() }

    // A suggestion can be undone without touching the editor's undo history.
    func undoManager(for view: NSTextView) -> UndoManager? { localUndo }

    func place(x: CGFloat, y: CGFloat, width: CGFloat, viewport: CGFloat) -> CGFloat {
        let view = showingDiff ? changes : suggestion
        let pane = showingDiff ? changePane : editorPane
        let textWidth = width - 32
        let full = ChatStyle.measure(view, width: textWidth).height
        let available = max(64, min(540, floor(viewport * 0.82) - 76))
        let height = min(available, max(86, full))
        frame = NSRect(x: x, y: y + 6, width: width, height: height + 66)
        mode.frame = NSRect(x: 12, y: 10, width: 188, height: 25)
        copyButton.frame = NSRect(x: width - 39, y: 9, width: 28, height: 26)
        detail.frame = NSRect(x: 203, y: 14, width: max(0, width - 248), height: 17)
        detail.isHidden = detail.intrinsicContentSize.width > detail.frame.width
        rule.frame = NSRect(x: 1, y: 43, width: width - 2, height: 1)
        pane.frame = NSRect(x: 15, y: 55, width: width - 25, height: height)
        view.setFrameSize(NSSize(width: textWidth, height: max(height, full)))
        return frame.maxY + 5
    }

    @objc private func copySuggestion() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copyButton.image = ChatStyle.symbol("checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copyButton.image = ChatStyle.symbol("doc.on.doc")
        }
    }
    private func updateDetail() {
        let count = text.count
        detail.stringValue = "\(count) character\(count == 1 ? "" : "s")"
        copyButton.isEnabled = !text.isEmpty
    }
    func textDidChange(_ notification: Notification) {
        generation += 1
        diffReady = false
        updateDetail()
        onEdit?(text)
        suggestion.scrollRangeToVisible(suggestion.selectedRange())
    }

    @objc private func switchMode() {
        editorPane.isHidden = showingDiff
        changePane.isHidden = !showingDiff
        generation += 1
        guard showingDiff, !diffReady else { onResize?(); return }
        let ticket = generation
        changes.string = "Comparing…"
        onResize?()
        let finish: ([String: Any]?) -> Void = { [weak self] value in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == ticket, self.showingDiff else { return }
                self.display(value)
            }
        }
        if let onDiff { onDiff(original, text, finish) } else { finish(nil) }
    }
    private func display(_ value: [String: Any]?) {
        defer {
            changes.setSelectedRange(NSRange(location: 0, length: 0))
            onResize?()
            changes.scrollToBeginningOfDocument(nil)
        }
        guard let text = value?["text"] as? String, let spans = value?["spans"] as? [[String: Any]] else {
            changes.string = "Comparison unavailable. Review the full suggestion."
            return
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: ChatStyle.ink, .paragraphStyle: paragraph
        ])
        var lastEnd = -1
        for span in spans {
            guard let start = span["start"] as? Int, let length = span["length"] as? Int,
                  let kind = span["kind"] as? String, start >= 0, length > 0, start <= result.length - length else { continue }
            let range = NSRange(location: start, length: length)
            // Keep adjacent replacements distinct without inserting spaces
            // into the compared text or changing the runtime's UTF-16 offsets.
            if lastEnd == start, start > 0 {
                let previous = (text as NSString).rangeOfComposedCharacterSequence(at: start - 1)
                result.addAttribute(.kern, value: 4, range: previous)
            }
            lastEnd = NSMaxRange(range)
            if kind == "removed" {
                result.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: ChatStyle.red, .backgroundColor: NSColor.systemRed.withAlphaComponent(0.075)], range: range)
            } else if kind == "added" {
                result.addAttributes([.foregroundColor: ChatStyle.accent, .backgroundColor: ChatStyle.pale], range: range)
            }
        }
        changes.textStorage?.setAttributedString(result)
        diffReady = true
    }
}

/// Conversation surface hosted in WritingWindow's preview column. All project
/// access, provider requests, change review and cancellation belong to the host.
final class WritingChatView: NSView, NSTextViewDelegate {
    var onSend: ((String, Bool, Bool) -> Void)?
    var onQuickEdit: ((String) -> Void)?
    var onSelectionEdit: ((String) -> Void)?
    var onSelectionDiff: ((String, String, @escaping ([String: Any]?) -> Void) -> Void)?
    var onStop: (() -> Void)?
    var onSettings: (() -> Void)?
    var onClose: (() -> Void)?
    var onReset: (() -> Void)?
    var onRevoke: (() -> Void)?
    var onUndo: (() -> Void)?
    var onApply: ((String) -> Void)?
    var onDiscard: (() -> Void)?
    private(set) var automatic = false
    override var isFlipped: Bool { true }

    private let mark = ChatStyle.icon("sparkles", size: 17)
    private let heading = ChatStyle.label("Project chat", 15, .semibold)
    private let service = NSButton()
    private let reset = NSButton()
    private let more = NSButton()
    private let undo = NSButton()
    private let close = NSButton()
    private let rule = NSView()
    private let messages = NSScrollView()
    private let transcript = ChatPlane()
    private let welcome = ChatPlane()
    private let logo = ChatStyle.icon("text.bubble", size: 24)
    private let greeting = ChatStyle.label("Ask about your paper", 24, .semibold)
    private let subtitle = ChatStyle.label("Start with a question or try a task below.", 13, .regular, ChatStyle.secondary)
    private let starters = [
        ChatStarter("text.alignleft", "Summarize the main argument",
                    "Summarize the main argument of this paper and identify any gaps in the reasoning."),
        ChatStarter("pencil", "Polish the abstract",
                    "Polish the abstract for clarity and concision. Preserve the scientific meaning and all LaTeX commands."),
        ChatStarter("function", "Check notation across sections",
                    "Check the manuscript for inconsistent notation. List the affected sections and suggest corrections.")
    ]
    private let composer = ChatPlane()
    private let input = NSTextView()
    private let inputScroll = NSScrollView()
    private let hint = ChatStyle.label("", 14, .regular, .placeholderTextColor)
    private let scope = NSPopUpButton()
    private let policy = NSPopUpButton()
    private let send = NSButton()
    private let quickBar = ChatPlane()
    private let quickIcon = ChatStyle.icon("selection.pin.in.out", size: 13)
    private let selectedText = ChatStyle.label("", 12.5, .medium, ChatStyle.accent)
    private let quickNote = ChatStyle.label("Selection only", 12, .regular, ChatStyle.secondary)
    private static let quickActions = [
        ("Polish", "Immediately generate a clearer academic version of the selected text."),
        ("Shorten", "Immediately generate a shorter version of the selected text."),
        ("Translate", "Immediately translate the selected text into academic English."),
        ("Custom", "Enter your own instructions before generating a suggestion.")
    ]
    private let quickButtons = quickActions.map { _ in NSButton() }
    private let review = ChatPlane()
    private let reviewTitle = ChatStyle.label("Review changes", 13, .semibold)
    private let discard = NSButton()
    private let apply = NSButton()
    private let context = ChatStyle.label("", 11.5, .regular, ChatStyle.secondary)
    private let shortcut = ChatStyle.label("⇧ Return for a new line", 11.5, .regular, ChatStyle.secondary)
    private let status = NSTextView()
    private let statusScroll = NSScrollView()
    private let progress = NSProgressIndicator()
    private var entries = [ChatEntry]()
    private var busy = false
    private var reviewing = false
    private var latestID: String?
    private var canUndo = false
    private var destination = ""
    private var file: String?
    private var followTail = true
    private var selectionLength = 0
    private var selectionReview: ChatSelectionReview?
    private var beforeCustom: (scope: Int, automatic: Bool, draft: String)?
    private var selectionOnly: Bool { scope.indexOfSelectedItem == 1 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(service name: String, destination: String, selection: String?) {
        service.title = " " + name
        self.destination = destination
        service.toolTip = "AI writing settings\n" + destination
        file = selection
        update()
    }
    func setBusy(_ busy: Bool) {
        self.busy = busy
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        update()
    }
    func setStatus(_ text: String) {
        status.string = text
        status.setSelectedRange(NSRange(location: 0, length: 0))
        status.scrollToBeginningOfDocument(nil)
        needsLayout = true
    }
    func setUndoAvailable(_ value: Bool) { canUndo = value; update() }
    func setAutomatic(_ value: Bool) {
        automatic = value
        policy.selectItem(at: value ? 1 : 0)
        update()
    }
    func setSelectionLength(_ length: Int) {
        let count = max(0, length)
        guard count != selectionLength else { return }
        let changed = (count == 0) != (selectionLength == 0)
        selectionLength = count
        selectedText.stringValue = "\(count) character\(count == 1 ? "" : "s") selected"
        if changed {
            let selected = count > 0
            logo.image = ChatStyle.symbol(selected ? "text.quote" : "text.bubble", size: 24)
            greeting.stringValue = selected ? "Edit the selected text" : "Ask about your paper"
            subtitle.stringValue = selected ? "Choose a quick edit below to review a suggestion."
                                            : "Start with a question or try a task below."
            for item in starters { item.isHidden = selected }
        }
        updateSelection()
    }
    func beginCustomEdit() {
        guard !busy, !reviewing else { return }
        if beforeCustom == nil {
            beforeCustom = (scope.indexOfSelectedItem, automatic, input.string)
        }
        scope.selectItem(at: 1)
        setAutomatic(false)
        focus()
    }

    func setSelectionProposal(_ text: String, original: String, id: String = "selection") {
        selectionReview?.removeFromSuperview()
        let panel = ChatSelectionReview(text, original: original)
        panel.onDiff = onSelectionDiff
        panel.onResize = { [weak self, weak panel] in
            guard let self, let panel, self.selectionReview === panel else { return }
            self.followTail = true
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
        }
        panel.onEdit = { [weak self, weak panel] text in
            guard let self, let panel, self.selectionReview === panel else { return }
            self.onSelectionEdit?(text)
            self.update()
            self.layoutSubtreeIfNeeded()
        }
        selectionReview = panel
        latestID = id
        transcript.addSubview(panel)
        followTail = true
        setReviewPending(true, selection: true)
    }
    func clearSelectionProposal() {
        guard selectionReview != nil || beforeCustom != nil else { return }
        setReviewPending(false)
    }

    func setReviewPending(_ value: Bool, selection: Bool = false) {
        if !value || !selection {
            if let panel = selectionReview {
                panel.removeFromSuperview()
                selectionReview = nil
                latestID = nil
            }
            if let saved = beforeCustom {
                beforeCustom = nil
                scope.selectItem(at: saved.scope)
                setAutomatic(saved.automatic)
                if input.string.isEmpty { setDraft(saved.draft) }
            }
        }
        reviewing = value
        let action = selection ? "Apply" : "Apply all"
        apply.title = action
        apply.toolTip = action
        apply.setAccessibilityLabel(action)
        reviewTitle.stringValue = selection ? "Review selection" : "Review changes"
        update()
    }
    func addUser(_ text: String) { append(.user, text) }
    func addAssistant(_ text: String) { append(.assistant, text) }
    func addActivity(_ text: String) { append(.activity, text) }
    func addProposal(id: String, title: String, text: String) {
        latestID = id
        append(.proposal(title), text)
    }
    func clear() {
        clearSelectionProposal()
        for entry in entries { entry.removeFromSuperview() }
        entries.removeAll()
        latestID = nil
        reviewing = false
        input.string = ""
        setStatus("")
        update()
    }
    func focus() {
        if !reviewing { window?.makeFirstResponder(input) }
    }

    func setDraft(_ text: String) {
        input.string = text
        input.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        update()
        layoutSubtreeIfNeeded()
        input.scrollRangeToVisible(input.selectedRange())
    }
    private func append(_ kind: ChatEntry.Kind, _ text: String) {
        let entry = ChatEntry(kind, text: text)
        entries.append(entry)
        transcript.addSubview(entry)
        followTail = true
        update()
    }

    private func setup() {
        ChatStyle.panel(self, fill: .white, radius: 0)
        ChatStyle.panel(rule, fill: ChatStyle.line, radius: 0)
        ChatStyle.button(service, "AI writing settings", self, #selector(settings), image: "gearshape", title: " Codex")
        service.cell?.lineBreakMode = .byTruncatingTail
        ChatStyle.button(undo, "Undo last change", self, #selector(undoEdit), image: "arrow.uturn.backward")
        ChatStyle.button(reset, "New chat", self, #selector(resetChat), image: "square.and.pencil")
        ChatStyle.button(more, "Chat options", self, #selector(chatOptions), image: "ellipsis")
        ChatStyle.button(close, "Back to PDF", self, #selector(closeChat), image: "xmark")
        for view in [mark, heading, service, undo, reset, more, close, rule, messages, statusScroll, progress,
                     quickBar, composer, review, context, shortcut] as [NSView] { addSubview(view) }
        for scroll in [messages, inputScroll, statusScroll] {
            scroll.borderType = .noBorder
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.clipsToBounds = true
        }
        messages.documentView = transcript
        messages.setAccessibilityLabel("Conversation")
        transcript.addSubview(welcome)
        ChatStyle.panel(logo, fill: ChatStyle.pale, radius: 23)
        for item in [logo, greeting, subtitle] as [NSView] { welcome.addSubview(item) }
        for item in starters {
            item.target = self
            item.action = #selector(starter(_:))
            welcome.addSubview(item)
        }
        greeting.alignment = .center
        subtitle.alignment = .center
        ChatStyle.text(status, name: "Chat status")
        status.font = .systemFont(ofSize: 12.5)
        status.textColor = ChatStyle.secondary
        statusScroll.documentView = status
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        quickNote.alignment = .right
        quickNote.toolTip = "Quick edits send only the selected text and editing instructions."
        for item in [quickIcon, selectedText, quickNote] as [NSView] { quickBar.addSubview(item) }
        for (i, button) in quickButtons.enumerated() {
            let (key, help) = Self.quickActions[i]
            let title = key == "Custom" ? "Custom…" : key
            ChatStyle.button(button, title, self, #selector(quickEdit(_:)), title: title, color: ChatStyle.accent)
            button.tag = i
            button.toolTip = help
            button.setAccessibilityHelp(help)
            button.refusesFirstResponder = true
            ChatStyle.panel(button, fill: ChatStyle.pale, radius: 8)
            quickBar.addSubview(button)
        }

        ChatStyle.panel(composer, fill: .white, radius: 17,
                        stroke: NSColor(srgbRed: 0.80, green: 0.83, blue: 0.85, alpha: 1))
        composer.shadow = NSShadow()
        composer.layer?.shadowOffset = CGSize(width: 0, height: -2)
        composer.layer?.shadowColor = NSColor.black.cgColor
        composer.layer?.shadowRadius = 6
        composer.layer?.shadowOpacity = 0.055
        for view in [hint, inputScroll, scope, policy, send] as [NSView] { composer.addSubview(view) }
        ChatStyle.text(input, name: "Message", editable: true)
        input.delegate = self
        input.allowsUndo = true
        inputScroll.documentView = input
        for picker in [scope, policy] {
            picker.isBordered = false
            picker.font = .systemFont(ofSize: 12.5, weight: .medium)
            picker.target = self
            picker.action = #selector(choice(_:))
            picker.focusRingType = .none
        }
        scope.setAccessibilityLabel("Chat scope")
        scope.addItems(withTitles: ["Project", "Selection"])
        scope.item(at: 0)?.image = ChatStyle.symbol("folder", size: 12)
        scope.item(at: 1)?.image = ChatStyle.symbol("text.cursor", size: 12)
        policy.setAccessibilityLabel("Edit mode")
        policy.addItems(withTitles: ["Review", "Automatic"])
        policy.item(at: 0)?.image = ChatStyle.symbol("eye", size: 12)
        policy.item(at: 1)?.image = ChatStyle.symbol("bolt", size: 12)
        ChatStyle.button(send, "Send message", self, #selector(submit), image: "arrow.up", color: .white)
        ChatStyle.panel(send, fill: ChatStyle.accent, radius: 16)
        ChatStyle.button(discard, "Discard", self, #selector(discardChanges), title: "Discard")
        ChatStyle.button(apply, "Apply all", self, #selector(applyChanges), title: "Apply all", color: .white)
        ChatStyle.panel(apply, fill: ChatStyle.accent, radius: 14)
        ChatStyle.panel(review, fill: ChatStyle.cloud, radius: 12)
        for view in [reviewTitle, discard, apply] as [NSView] { review.addSubview(view) }
        shortcut.alignment = .right
        update()
    }

    private func update() {
        let locked = busy || reviewing
        welcome.isHidden = !entries.isEmpty || locked
        service.isEnabled = !locked
        undo.isHidden = !canUndo
        undo.isEnabled = !locked
        reset.isEnabled = !locked
        composer.isHidden = reviewing
        review.isHidden = !reviewing
        apply.isEnabled = !busy && latestID != nil && (selectionReview?.canApply ?? true)
        discard.isEnabled = !busy
        scope.isEnabled = !locked
        policy.isEnabled = !locked && !selectionOnly
        policy.toolTip = selectionOnly ? "Selection edits always require review." : automatic ? "Apply proposed edits automatically" : "Review proposed edits before applying"
        policy.contentTintColor = automatic ? ChatStyle.accent : ChatStyle.secondary
        scope.toolTip = selectionOnly ? "Use the passage selected in the editor" : "Work with the current project"
        hint.stringValue = beforeCustom != nil ? "Describe how to revise this selection…"
            : selectionOnly ? "Ask about the selected text…" : "Ask about this project…"
        hint.isHidden = !input.string.isEmpty
        send.image = ChatStyle.symbol(busy ? "stop.fill" : "arrow.up", size: busy ? 12 : 16)
        send.toolTip = busy ? "Stop generation" : "Send message"
        send.setAccessibilityLabel(send.toolTip)
        send.isEnabled = busy || !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        send.layer?.backgroundColor = (busy ? ChatStyle.ink : send.isEnabled ? ChatStyle.accent : ChatStyle.line).cgColor
        updateSelection()
    }

    private func updateSelection() {
        quickBar.isHidden = selectionLength == 0 || busy || reviewing
        let whereTo = [file ?? "", destination].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if selectionOnly && !reviewing {
            context.stringValue = selectionLength == 0 ? "Select text in the editor before sending."
                : selectedText.stringValue + (destination.isEmpty ? "" : "  ·  " + destination)
        } else { context.stringValue = whereTo }
        context.toolTip = whereTo
        needsLayout = true
    }

    // The split view can be dragged between compact and full-page widths.
    // Keep the composer pinned and let only the conversation scroll.
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        guard w >= 260, h >= 250 else { return }
        let tight = h < 510
        let inset: CGFloat = w < 440 ? 13 : 20
        let header: CGFloat = tight ? 43 : 50
        let edge = max(inset, floor((w - 810) / 2))
        let width = w - 2 * edge
        mark.frame = NSRect(x: inset, y: floor((header - 22) / 2), width: 21, height: 22)
        heading.frame = NSRect(x: inset + 27, y: floor((header - 21) / 2), width: 99, height: 21)
        var right = w - inset + 4
        for control in [close, more, reset, undo] where !control.isHidden {
            right -= 29
            control.frame = NSRect(x: right, y: floor((header - 28) / 2), width: 28, height: 28)
        }
        let serviceWidth = min(ceil(service.intrinsicContentSize.width + 3), max(24, right - inset - 132))
        service.frame = NSRect(x: right - serviceWidth - 4, y: floor((header - 28) / 2), width: serviceWidth, height: 28)
        rule.frame = NSRect(x: 0, y: header - 1, width: w, height: 1)

        let footer: CGFloat = tight ? 25 : 32
        shortcut.isHidden = width < 475 || reviewing || selectionOnly
        context.frame = NSRect(x: edge + 3, y: h - footer + 5, width: width - (shortcut.isHidden ? 6 : 158), height: 16)
        shortcut.frame = NSRect(x: w - edge - 149, y: h - footer + 5, width: 146, height: 16)
        var bottom = h - footer
        if reviewing {
            bottom -= 52
            review.frame = NSRect(x: edge, y: bottom, width: width, height: 52)
            reviewTitle.frame = NSRect(x: 11, y: 17, width: width - 185, height: 20)
            discard.frame = NSRect(x: width - 169, y: 12, width: 69, height: 28)
            apply.frame = NSRect(x: width - 92, y: 12, width: 81, height: 28)
        } else {
            let textWidth = width - 32
            let required = ChatStyle.measure(input, width: textWidth).height
            let shown = min(max(tight ? 37 : 54, required), min(155, floor(h * 0.23)))
            let height = shown + 58
            bottom -= height
            composer.frame = NSRect(x: edge, y: bottom, width: width, height: height)
            hint.frame = NSRect(x: 14, y: 12, width: textWidth, height: 20)
            inputScroll.frame = NSRect(x: 16, y: 12, width: textWidth, height: shown)
            input.setFrameSize(NSSize(width: textWidth, height: max(required, shown)))
            let left = min(111, floor((width - 56) * 0.48))
            scope.frame = NSRect(x: 10, y: height - 37, width: left, height: 26)
            policy.frame = NSRect(x: 10 + left, y: height - 37, width: min(119, width - left - 56), height: 26)
            send.frame = NSRect(x: width - 41, y: height - 41, width: 32, height: 32)
        }
        if !quickBar.isHidden {
            let gap: CGFloat = width < 420 ? 6 : 8
            let row: CGFloat = tight ? 28 : 32
            let y: CGFloat = tight ? 22 : 26
            bottom -= row + y + (tight ? 8 : 12)
            quickBar.frame = NSRect(x: edge, y: bottom, width: width, height: y + row)
            quickIcon.frame = NSRect(x: 1, y: 0, width: 18, height: 18)
            let note: CGFloat = width < 420 ? 94 : 211
            selectedText.frame = NSRect(x: 22, y: 1, width: width - 29 - note, height: 17)
            quickNote.stringValue = width < 420 ? "Selection only" : "Quick edits use only this selection"
            quickNote.frame = NSRect(x: width - note - 2, y: 1, width: note, height: 17)
            let step = (width + gap) / CGFloat(quickButtons.count)
            for (i, button) in quickButtons.enumerated() {
                let x = floor(CGFloat(i) * step)
                button.frame = NSRect(x: x, y: y, width: floor(CGFloat(i + 1) * step) - x - gap, height: row)
            }
        }
        statusScroll.isHidden = status.string.isEmpty
        if busy || !statusScroll.isHidden {
            let offset: CGFloat = busy ? 22 : 0
            let textWidth = width - 9 - offset
            let required = ChatStyle.measure(status, width: textWidth).height
            let shown = max(19, min(required, floor(min(118, h * 0.18))))
            bottom -= shown + 9
            statusScroll.frame = NSRect(x: edge + 4 + offset, y: bottom, width: textWidth, height: shown)
            status.setFrameSize(NSSize(width: textWidth, height: max(required, shown)))
            progress.frame = NSRect(x: edge + 4, y: bottom, width: 16, height: 16)
        }
        let atEnd = transcript.bounds.height - messages.contentView.bounds.maxY < 5
        messages.frame = NSRect(x: 0, y: header, width: w, height: max(20, bottom - header - 9))
        let viewport = messages.contentSize
        var y: CGFloat = 10
        if !welcome.isHidden {
            let selected = selectionLength > 0
            let compact = viewport.height < 310
            let row: CGFloat = compact ? 35 : 45
            let welcomeWidth = min(414, viewport.width - 2 * edge - (w < 420 ? 6 : 24))
            let gap: CGFloat = compact ? 6 : 9
            let start: CGFloat = compact ? 45 : 135
            let height = selected ? (compact ? 62 : 118) : start + 3 * row + 2 * gap
            welcome.frame = NSRect(x: floor((viewport.width - welcomeWidth) / 2),
                                   y: max(9, floor((viewport.height - height) * 0.44)), width: welcomeWidth, height: height)
            logo.isHidden = compact
            logo.frame = NSRect(x: floor((welcomeWidth - 46) / 2), y: 0, width: 46, height: 46)
            greeting.font = .systemFont(ofSize: compact ? 19 : 24, weight: .semibold)
            greeting.frame = NSRect(x: 0, y: compact ? 3 : 59, width: welcomeWidth, height: 31)
            subtitle.isHidden = compact && !selected
            subtitle.frame = NSRect(x: 0, y: compact ? 36 : 94, width: welcomeWidth, height: 20)
            for (i, item) in starters.enumerated() {
                item.frame = NSRect(x: 0, y: start + CGFloat(i) * (row + gap), width: welcomeWidth, height: row)
            }
            y = welcome.frame.maxY + 8
        } else {
            for entry in entries { y = entry.place(x: edge, y: y, width: viewport.width - 2 * edge) }
            if let selectionReview {
                y = selectionReview.place(x: edge, y: y, width: viewport.width - 2 * edge, viewport: viewport.height)
            }
        }
        transcript.setFrameSize(NSSize(width: viewport.width, height: max(y, viewport.height)))
        if followTail || atEnd {
            transcript.scroll(NSPoint(x: 0, y: max(0, y - viewport.height)))
            followTail = false
        }
    }

    @objc private func quickEdit(_ sender: NSButton) {
        guard selectionLength > 0, !busy, !reviewing, Self.quickActions.indices.contains(sender.tag) else { return }
        onQuickEdit?(Self.quickActions[sender.tag].0)
    }

    @objc private func starter(_ sender: ChatStarter) {
        scope.selectItem(at: 0)
        setDraft(sender.prompt)
        focus()
    }
    @objc private func settings() { onSettings?() }
    @objc private func resetChat() { onReset?() }
    @objc private func chatOptions() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Forget Project Access", action: #selector(revoke), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.height), in: more)
    }
    @objc private func revoke() { onRevoke?() }
    @objc private func closeChat() { onClose?() }
    @objc private func undoEdit() { onUndo?() }
    @objc private func applyChanges() {
        guard !busy, let latestID else { return }
        if let selectionReview {
            guard selectionReview.canApply else { return }
            onSelectionEdit?(selectionReview.text)
        }
        onApply?(latestID)
    }
    @objc private func discardChanges() { onDiscard?() }
    @objc private func choice(_ sender: NSPopUpButton) {
        if sender === scope, !selectionOnly, let saved = beforeCustom {
            beforeCustom = nil
            policy.selectItem(at: saved.automatic ? 1 : 0)
        }
        if selectionOnly { policy.selectItem(at: 0) }
        automatic = policy.indexOfSelectedItem == 1
        update()
        focus()
    }

    @objc private func submit() {
        if busy { onStop?(); return }
        guard !reviewing, !input.hasMarkedText(), let onSend else { return }
        let prompt = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        input.string = ""
        input.undoManager?.removeAllActions(withTarget: input)
        update()
        onSend(prompt, selectionOnly, automatic)
    }

    func textDidChange(_ notification: Notification) {
        update()
        layoutSubtreeIfNeeded()
        input.scrollRangeToVisible(input.selectedRange())
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            textView.insertNewlineIgnoringFieldEditor(nil)
        } else if !busy {
            submit()
        }
        return true
    }
}
