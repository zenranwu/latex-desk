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

/// Draw only the live input envelope. No microphone buffers or timer survive
/// the recording. With Reduce Motion, show the current level without scrolling.
private final class ChatWaveform: NSView {
    private var bars = [CGFloat]()
    private var reduceMotion = false

    func reset() {
        bars.removeAll()
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        needsDisplay = true
    }

    func push(_ value: Float) {
        let level = CGFloat(value.isFinite ? min(1, max(0, value)) : 0)
        let previous = bars.last ?? 0
        bars.append(max(level, previous * 0.65))
        if bars.count > 200 { bars.removeFirst() }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if reduceMotion {
            let track = NSRect(x: 0, y: bounds.midY - 2, width: bounds.width, height: 4)
            ChatStyle.line.setFill()
            NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
            ChatStyle.accent.setFill()
            NSRect(x: 0, y: track.minY, width: (bars.last ?? 0) * track.width, height: 4).fill()
            return
        }
        let count = Int(bounds.width / 4)
        for i in 0..<count {
            let level = i < bars.count ? bars[bars.count - 1 - i] : 0
            let height = 2 + level * (bounds.height - 2)
            let rect = NSRect(x: bounds.maxX - CGFloat(i * 4) - 3, y: bounds.midY - height / 2, width: 2.5, height: height)
            ChatStyle.accent.withAlphaComponent(level < 0.02 ? 0.25 : 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.25, yRadius: 1.25).fill()
        }
    }
}

/// Starter prompts only populate the composer. Sending always requires a separate action.
private final class ChatStarter: NSButton {
    private let icon: NSImageView
    private let name: NSTextField
    private let arrow = ChatStyle.icon("arrow.up.right", size: 12, tint: ChatStyle.secondary)
    private var tracking: NSTrackingArea?
    private let fullTitle: String
    private let shortTitle: String
    let prompt: String
    init(_ symbol: String, _ title: String, short: String, _ prompt: String) {
        self.prompt = prompt
        fullTitle = title
        shortTitle = short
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
        let inline = bounds.height <= 32
        if arrow.isHidden != inline {
            arrow.isHidden = inline
            name.stringValue = inline ? shortTitle : fullTitle
            name.font = .systemFont(ofSize: inline ? 12.5 : 14, weight: .medium)
        }
        if inline {
            let x = max(4, floor((bounds.width - name.intrinsicContentSize.width - 22) / 2))
            icon.frame = NSRect(x: x, y: y, width: 18, height: 20)
            name.frame = NSRect(x: x + 22, y: y, width: max(1, bounds.width - x - 24), height: 20)
            return
        }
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
    private var measuredCompact = false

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

    func place(x: CGFloat, y: CGFloat, width: CGFloat, compact: Bool) -> CGFloat {
        if width == measuredWidth && compact == measuredCompact {
            setFrameOrigin(NSPoint(x: x, y: y))
            return frame.maxY
        }
        measuredWidth = width
        measuredCompact = compact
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
            if compact && size.height >= 46 {
                // Keep the last lines in view even when the transcript is short.
                copy.frame = NSRect(x: 0, y: body.frame.maxY - 24, width: 24, height: 24)
                height = body.frame.maxY + 5
            } else {
                copy.frame = NSRect(x: 25, y: body.frame.maxY + 3, width: 24, height: 24)
                height = copy.frame.maxY + 10
            }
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
    private let onDiff: Diff?
    var onEdit: ((String) -> Void)?
    var onResize: (() -> Void)?
    private let original: String
    private let shortening: Bool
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

    init(_ proposal: String, original: String, shortening: Bool, onDiff: Diff?) {
        self.original = original
        self.shortening = shortening
        self.onDiff = onDiff
        super.init(frame: .zero)
        ChatStyle.panel(self, fill: .white, radius: 12, stroke: ChatStyle.line)
        ChatStyle.panel(rule, fill: ChatStyle.line, radius: 0)
        mode.selectedSegment = original.isEmpty ? 0 : 1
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
        suggestion.string = proposal
        suggestion.setSelectedRange(NSRange(location: 0, length: 0))
        suggestion.allowsUndo = true
        suggestion.delegate = self
        updateDetail()
        switchMode()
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
        if shortening {
            let before = original.count
            detail.stringValue = count < before ? "\(before) → \(count)" : "Not shorter"
            detail.textColor = count < before ? ChatStyle.accent : ChatStyle.red
            detail.toolTip = "Characters including LaTeX · \(before) → \(count)"
        } else {
            detail.stringValue = "\(count) character\(count == 1 ? "" : "s")"
        }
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
    var onContinue: (() -> Void)?
    var onPause: (() -> Void)?
    var onModels: (() -> Void)?
    var onModel: ((String) -> Void)?
    var onEffort: ((String?) -> Void)?
    var onMultiAgent: ((Bool) -> Void)?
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
        ChatStarter("text.alignleft", "Summarize the main argument", short: "Summarize",
                    "Summarize the main argument of this paper and identify any gaps in the reasoning."),
        ChatStarter("pencil", "Polish the abstract", short: "Polish",
                    "Polish the abstract for clarity and concision. Preserve the scientific meaning and all LaTeX commands."),
        ChatStarter("function", "Check notation across sections", short: "Notation",
                    "Check the manuscript for inconsistent notation. List the affected sections and suggest corrections.")
    ]
    private let composer = ChatPlane()
    private let input = NSTextView()
    private let inputScroll = NSScrollView()
    private let hint = ChatStyle.label("", 14, .regular, .placeholderTextColor)
    private let scope = NSPopUpButton()
    private let policy = NSPopUpButton()
    private let send = NSButton()
    private let mic = NSButton()
    private let modelPicker = NSButton()
    private let effortPicker = NSPopUpButton()
    private let multiAgent = NSButton()
    private var multiAgentAvailable = false
    private let pause = NSButton()
    private let resume = NSButton()
    private let endTask = NSButton()
    private let pausedBar = ChatPlane()
    private let pausedTitle = ChatStyle.label("Paused", 13, .semibold)
    private var paused = false
    private var canPause = false
    private var modelID = ""
    private var loadingModels = false
    private var dictation = WritingDictation()
    private let languageButton = NSButton()
    private let waveform = ChatWaveform()
    private let voiceState = ChatStyle.label("", 12.5, .medium, ChatStyle.accent)
    private let voiceProgress = NSProgressIndicator()
    private let cancelVoice = NSButton()
    private let liveSpeech = NSTextView()
    private let liveScroll = NSScrollView()
    private var finishingSpeech = false
    private var listening = false
    private static let languageKey = "LaTeXDesk.DictationLanguage"
    private static let languageChanged = Notification.Name("LaTeXDesk.DictationLanguageChanged")
    private static let languages = [
        (name: "Auto (中英自动)", short: "Auto", code: "mul"),
        (name: "普通话", short: "中文", code: "zh-CN"),
        (name: "English", short: "EN", code: "en-US")
    ]
    private var speechLocale = "mul"
    #if DICTATION_PROBE
    func injectDictation(_ source: WritingDictation) { dictation = source }
    #endif
    private let quickBar = ChatPlane()
    private let quickIcon = ChatStyle.icon("selection.pin.in.out", size: 13)
    private let selectedText = ChatStyle.label("", 12.5, .medium, ChatStyle.accent)
    private let quickNote = ChatStyle.label("Selection only", 12, .regular, ChatStyle.secondary)
    private static let quickActions = [
        ("Polish", "Immediately generate a clearer academic version of the selected text."),
        ("Shorten", "Aim for 25–35% less prose while preserving scientific details and LaTeX."),
        ("Translate", "Translate English into Simplified Chinese, or other languages into academic English."),
        ("Custom", "Enter your own instructions before generating a suggestion.")
    ]
    private let quickButtons = quickActions.map { _ in NSButton() }
    private let customTitle = ChatStyle.label("Custom edit", 13, .semibold, ChatStyle.accent)
    private let cancelCustom = NSButton()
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
    var isCustomEdit: Bool { beforeCustom != nil }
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
    func setModel(_ id: String, efforts: [String], selected: String?) {
        modelID = id
        modelPicker.title = id
        modelPicker.toolTip = "Model for this tab\n" + id
        effortPicker.removeAllItems()
        effortPicker.addItem(withTitle: "Default")
        for effort in efforts {
            effortPicker.addItem(withTitle: effort == "xhigh" ? "XHigh" : effort.capitalized)
            effortPicker.lastItem?.representedObject = effort
        }
        for item in effortPicker.itemArray { item.image = ChatStyle.symbol("speedometer", size: 12) }
        let index = selected.flatMap { efforts.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        effortPicker.selectItem(at: index)
        effortPicker.isHidden = efforts.isEmpty
        effortPicker.toolTip = "Reasoning effort for this tab. Higher levels may take longer and cost more."
        update()
    }
    func setLoadingModels(_ value: Bool) {
        loadingModels = value
        modelPicker.title = value ? "Loading…" : modelID
        update()
    }
    func setMultiAgent(available: Bool, enabled: Bool) {
        multiAgentAvailable = available
        multiAgent.state = available && enabled ? .on : .off
        update()
    }
    func showModels(_ ids: [String]) {
        guard !busy, !reviewing, !paused, !dictation.isActive, window?.isKeyWindow == true else { return }
        let menu = NSMenu()
        for id in ids {
            let item = menu.addItem(withTitle: id, action: #selector(pickModel(_:)), keyEquivalent: "")
            item.target = self
            item.state = id == modelID ? .on : .off
        }
        if !ids.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "AI Writing Settings…", action: #selector(settings), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: modelPicker.bounds.height), in: modelPicker)
    }
    func showPause(_ value: Bool) { canPause = value; update() }
    func setPaused(_ value: Bool) {
        paused = value
        if value { setBusy(false) } else { update() }
    }
    var draft: String { input.string }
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
    // Keep the transcript still on clock ticks and let users copy the status.
    func setRequestStatus(_ text: String) {
        guard status.string != text, status.selectedRange().length == 0 else { return }
        status.string = text
        let width = status.bounds.width
        if statusScroll.isHidden || width <= 0 || max(19, ChatStyle.measure(status, width: width).height) != status.bounds.height {
            needsLayout = true
        }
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
        guard !busy, !reviewing, !paused, !isCustomEdit, !input.hasMarkedText() else { return }
        beforeCustom = (scope.indexOfSelectedItem, automatic, input.string)
        input.undoManager?.removeAllActions(withTarget: input)
        scope.selectItem(at: 1)
        setAutomatic(false)
        setStatus("")
        setDraft("")
        focus()
    }

    private func restoreComposer() {
        guard let saved = beforeCustom else { return }
        beforeCustom = nil
        input.undoManager?.removeAllActions(withTarget: input)
        scope.selectItem(at: saved.scope)
        setAutomatic(saved.automatic)
        setDraft(saved.draft)
    }

    @objc private func cancelCustomEdit() {
        guard isCustomEdit, !busy, !reviewing, !paused, !dictation.isActive else { return }
        setStatus("")
        restoreComposer()
        focus()
    }

    func setSelectionProposal(_ text: String, original: String, id: String = "selection", shortening: Bool = false) {
        selectionReview?.removeFromSuperview()
        let panel = ChatSelectionReview(text, original: original, shortening: shortening, onDiff: onSelectionDiff)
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
            restoreComposer()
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
    func clear(keepingDraft: Bool = false) {
        cancelDictation()
        if !keepingDraft || selectionReview != nil { clearSelectionProposal() }
        for entry in entries { entry.removeFromSuperview() }
        entries.removeAll()
        latestID = nil
        reviewing = false
        if !keepingDraft { input.string = "" }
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
        ChatStyle.button(close, "Close chat", self, #selector(closeChat), image: "xmark")
        for view in [mark, heading, service, undo, reset, more, close, rule, messages, statusScroll, progress,
                     quickBar, composer, review, pausedBar, context, shortcut] as [NSView] { addSubview(view) }
        for scroll in [messages, inputScroll, statusScroll, liveScroll] {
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
        ChatStyle.button(cancelCustom, "Cancel custom edit", self, #selector(cancelCustomEdit), title: "Cancel")
        quickBar.addSubview(customTitle)
        quickBar.addSubview(cancelCustom)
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
        for view in [hint, inputScroll, scope, policy, modelPicker, effortPicker, multiAgent, languageButton,
                     waveform, voiceState, voiceProgress, cancelVoice, liveScroll, mic, pause, send] as [NSView] { composer.addSubview(view) }
        ChatStyle.button(modelPicker, "Choose model", self, #selector(models), image: "chevron.down", title: " Model")
        modelPicker.imagePosition = .imageTrailing
        modelPicker.image = ChatStyle.symbol("chevron.down", size: 10)
        modelPicker.cell?.lineBreakMode = .byTruncatingMiddle
        modelPicker.font = .systemFont(ofSize: 12.5, weight: .medium)
        effortPicker.setAccessibilityLabel("Reasoning effort")
        effortPicker.isHidden = true
        ChatStyle.button(multiAgent, "Multi-agent", self, #selector(toggleMultiAgent), image: "person.2", title: " Multi-agent")
        multiAgent.setButtonType(.pushOnPushOff)
        multiAgent.imageHugsTitle = true
        multiAgent.font = .systemFont(ofSize: 12.5, weight: .medium)
        multiAgent.refusesFirstResponder = true
        multiAgent.toolTip = "Multi-agent · Let the model delegate project work. This can increase API costs."
        multiAgent.setAccessibilityHelp(multiAgent.toolTip)
        ChatStyle.panel(multiAgent, fill: .clear, radius: 8)
        ChatStyle.button(mic, "Dictate message", self, #selector(toggleMic), image: "mic")
        ChatStyle.button(languageButton, "Dictation language", self, #selector(chooseLanguage), image: "chevron.down")
        languageButton.imagePosition = .imageTrailing
        languageButton.image = ChatStyle.symbol("chevron.down", size: 9)
        languageButton.font = .systemFont(ofSize: 12, weight: .medium)
        languageButton.refusesFirstResponder = true
        NotificationCenter.default.addObserver(self, selector: #selector(refreshLanguage),
            name: Self.languageChanged, object: nil)
        refreshLanguage()
        ChatStyle.button(cancelVoice, "Cancel dictation", self, #selector(cancelDictation), image: "xmark")
        cancelVoice.refusesFirstResponder = true
        mic.refusesFirstResponder = true
        ChatStyle.text(liveSpeech, name: "Live transcript")
        liveSpeech.textColor = ChatStyle.accent
        liveScroll.documentView = liveSpeech
        voiceProgress.style = .spinning
        voiceProgress.controlSize = .small
        voiceProgress.isDisplayedWhenStopped = false
        waveform.wantsLayer = true
        waveform.setAccessibilityLabel("Microphone level")
        ChatStyle.button(pause, "Pause request", self, #selector(pauseRequest), image: "pause.fill")
        ChatStyle.panel(pausedBar, fill: ChatStyle.cloud, radius: 12)
        ChatStyle.button(endTask, "End task", self, #selector(endPausedTask), title: "End task")
        ChatStyle.button(resume, "Continue", self, #selector(continueTask), title: "Continue", color: .white)
        ChatStyle.panel(resume, fill: ChatStyle.accent, radius: 14)
        for item in [pausedTitle, endTask, resume] as [NSView] { pausedBar.addSubview(item) }
        ChatStyle.text(input, name: "Message", editable: true)
        input.delegate = self
        input.allowsUndo = true
        inputScroll.documentView = input
        for picker in [scope, policy, effortPicker] {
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
        let speaking = dictation.isActive
        let locked = busy || reviewing || paused || speaking
        welcome.isHidden = !entries.isEmpty || locked || isCustomEdit
        service.isEnabled = !locked
        undo.isHidden = !canUndo
        undo.isEnabled = !locked
        reset.isEnabled = !locked
        composer.isHidden = reviewing || paused
        pausedBar.isHidden = !paused
        mic.isHidden = busy || finishingSpeech
        mic.isEnabled = !locked || (speaking && !finishingSpeech)
        mic.image = ChatStyle.symbol(speaking ? "stop.circle.fill" : "mic", size: speaking ? 23 : 16)
        mic.contentTintColor = speaking ? ChatStyle.red : ChatStyle.secondary
        mic.toolTip = speaking ? "Finish dictation" : "Dictate message"
        mic.setAccessibilityLabel(mic.toolTip)
        languageButton.isEnabled = !locked
        languageButton.isHidden = busy
        send.isHidden = speaking
        cancelVoice.isHidden = !speaking
        liveScroll.isHidden = !speaking || liveSpeech.string.isEmpty
        waveform.isHidden = !speaking || !listening || finishingSpeech
        voiceState.isHidden = !speaking
        voiceState.stringValue = finishingSpeech ? "Transcribing…" : listening ? "Listening" : "Preparing…"
        if speaking && waveform.isHidden { voiceProgress.startAnimation(nil) }
        else { voiceProgress.stopAnimation(nil) }
        pause.isHidden = !busy || !canPause
        input.isEditable = !speaking && !(busy && isCustomEdit)
        inputScroll.isHidden = speaking && input.string.isEmpty
        modelPicker.isHidden = speaking || modelID.isEmpty
        modelPicker.isEnabled = !locked && !loadingModels
        effortPicker.isHidden = speaking || effortPicker.numberOfItems <= 1
        effortPicker.isEnabled = !locked
        multiAgent.isHidden = speaking || !multiAgentAvailable || selectionOnly
        multiAgent.isEnabled = !locked && !multiAgent.isHidden && !loadingModels
        let delegated = !multiAgent.isHidden && multiAgent.state == .on
        multiAgent.image = ChatStyle.symbol(delegated ? "person.2.fill" : "person.2", size: 13)
        multiAgent.contentTintColor = delegated ? ChatStyle.accent : ChatStyle.secondary
        multiAgent.layer?.backgroundColor = (delegated ? ChatStyle.pale : NSColor.clear).cgColor
        shortcut.stringValue = speaking ? "Esc to cancel" : delegated ? "May increase API costs" : "⇧ Return for a new line"
        review.isHidden = !reviewing
        apply.isEnabled = !busy && latestID != nil && (selectionReview?.canApply ?? true)
        discard.isEnabled = !busy
        scope.isHidden = speaking
        policy.isHidden = speaking
        scope.isEnabled = !locked
        policy.isEnabled = !locked && !selectionOnly
        policy.toolTip = selectionOnly ? "Selection edits always require review." : automatic ? "Apply proposed edits automatically" : "Review proposed edits before applying"
        policy.contentTintColor = automatic ? ChatStyle.accent : ChatStyle.secondary
        scope.toolTip = selectionOnly ? "Use the passage selected in the editor" : "Work with the current project"
        hint.stringValue = isCustomEdit ? "Describe the edit, then press Return…"
            : selectionOnly ? "Ask about the selected text…" : "Ask about this project…"
        hint.isHidden = speaking || !input.string.isEmpty
        send.image = ChatStyle.symbol(busy ? "stop.fill" : "arrow.up", size: busy ? 12 : 16)
        send.toolTip = busy ? "Stop generation" : "Send message"
        send.setAccessibilityLabel(send.toolTip)
        updateSelection()
    }

    private func updateSelection() {
        let locked = busy || reviewing || paused || dictation.isActive
        send.isEnabled = busy || (!locked && (!selectionOnly || selectionLength > 0) &&
            !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        send.layer?.backgroundColor = (busy ? ChatStyle.ink : send.isEnabled ? ChatStyle.accent : ChatStyle.line).cgColor
        quickBar.isHidden = locked || (selectionLength == 0 && !isCustomEdit)
        for button in quickButtons { button.isHidden = isCustomEdit }
        customTitle.isHidden = !isCustomEdit
        cancelCustom.isHidden = !isCustomEdit
        if isCustomEdit {
            customTitle.stringValue = selectionLength > 0 ? "Custom edit · " + selectedText.stringValue : "Custom edit · Select text first"
        }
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
        let short = h < 450
        let inset: CGFloat = w < 440 ? 13 : 20
        let header: CGFloat = short ? 37 : tight ? 43 : 50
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

        let crowded = h < 290 && !quickBar.isHidden && !status.string.isEmpty
        let footer: CGFloat = crowded ? 6 : short ? 23 : tight ? 25 : 32
        let showCost = !multiAgent.isHidden && multiAgent.state == .on
        context.isHidden = crowded
        shortcut.isHidden = crowded || (!showCost && width < 475) || reviewing || paused || selectionOnly
        context.frame = NSRect(x: edge + 3, y: h - footer + 5, width: width - (shortcut.isHidden ? 6 : 158), height: 16)
        shortcut.frame = NSRect(x: w - edge - 149, y: h - footer + 5, width: 146, height: 16)
        var bottom = h - footer
        let actionHeight: CGFloat = short ? 42 : 52
        let actionY = (actionHeight - 28) / 2
        let spacing: CGFloat = short ? 6 : 9
        // Reserve a readable part of the transcript even with a long draft,
        // an error and all four selection actions in the shortest split.
        let compactQuick = isCustomEdit || h < 290 || (h < 360 && (!entries.isEmpty || !status.string.isEmpty))
        let quickHeader: CGFloat = compactQuick ? 0 : tight ? 22 : 26
        let quickRow: CGFloat = tight ? 28 : 32
        let quickHeight: CGFloat = quickBar.isHidden ? 0 : quickHeader + quickRow + (short ? 6 : tight ? 8 : 12)
        let minimumTranscript = min(88, max(40, floor(h * (dictation.isActive ? 0.17 : 0.20))))
        let minimumStatus: CGFloat = busy || !status.string.isEmpty ? 19 + spacing : 0
        if paused {
            bottom -= actionHeight
            pausedBar.frame = NSRect(x: edge, y: bottom, width: width, height: actionHeight)
            pausedTitle.frame = NSRect(x: 12, y: actionY + 5, width: width - 185, height: 20)
            endTask.frame = NSRect(x: width - 171, y: actionY, width: 69, height: 28)
            resume.frame = NSRect(x: width - 96, y: actionY, width: 85, height: 28)
        } else if reviewing {
            bottom -= actionHeight
            review.frame = NSRect(x: edge, y: bottom, width: width, height: actionHeight)
            reviewTitle.frame = NSRect(x: 11, y: actionY + 5, width: width - 185, height: 20)
            discard.frame = NSRect(x: width - 169, y: actionY, width: 69, height: 28)
            apply.frame = NSRect(x: width - 92, y: actionY, width: 81, height: 28)
        } else {
            let textWidth = width - 32
            let required = ChatStyle.measure(input, width: textWidth).height
            let speaking = dictation.isActive
            let draftMinimum: CGFloat = speaking ? 20 : short ? 22 : tight ? 37 : 54
            let speechHeight = liveScroll.isHidden ? 0 : ChatStyle.measure(liveSpeech, width: textWidth).height
            let speechShown = min(speechHeight, min(115, floor(h * 0.2)))
            let gap: CGFloat = !inputScroll.isHidden && speechShown > 0 ? 6 : 0
            let languageWidth: CGFloat = width < 380 ? 50 : 56
            let hasModel = !modelPicker.isHidden
            let agentWidth: CGFloat = multiAgent.isHidden ? 0 : (width < 368 ? 32 : 112)
            let oneRowWidth: CGFloat = hasModel ? (effortPicker.isHidden ? 496 : 594) : short ? 294 : 318
            let twoRows = !speaking && width < oneRowWidth + agentWidth + languageWidth
            let rowGap: CGFloat = twoRows ? 32 : 0
            let fixed = gap + speechShown + (short ? 52 : 58) + rowGap
            let draftBudget = bottom - fixed - header - spacing - quickHeight - minimumStatus - minimumTranscript
            let limit = min(155, floor(h * (speaking ? 0.16 : 0.23)), max(20, draftBudget))
            let shown = inputScroll.isHidden ? 0 : min(max(draftMinimum, required), limit)
            let height = shown + fixed
            bottom -= height
            composer.frame = NSRect(x: edge, y: bottom, width: width, height: height)
            let padding: CGFloat = short ? 8 : 12
            hint.frame = NSRect(x: 14, y: padding, width: textWidth, height: 20)
            let inputAtEnd = input.bounds.height - inputScroll.contentView.bounds.maxY < 4
            inputScroll.frame = NSRect(x: 16, y: padding, width: textWidth, height: shown)
            input.setFrameSize(NSSize(width: textWidth, height: max(required, shown)))
            if inputAtEnd && required > shown && !inputScroll.isHidden { input.scrollToEndOfDocument(nil) }
            if !liveScroll.isHidden {
                // Continue following new words only if the user was already
                // at the end. A partial or Stop must not interrupt a review.
                let visible = liveScroll.contentView.bounds
                let atEnd = liveSpeech.bounds.height - visible.maxY < 4
                liveScroll.frame = NSRect(x: 16, y: padding + shown + gap, width: textWidth, height: speechShown)
                liveSpeech.setFrameSize(NSSize(width: textWidth, height: speechHeight))
                if atEnd { liveSpeech.scrollToEndOfDocument(nil) }
                else { liveScroll.contentView.scroll(to: visible.origin) }
            }
            let controlsY = height - 37
            let available = width - (twoRows ? 20 : 88 + languageWidth) - agentWidth
            let left = min(111, floor(available * 0.48))
            let right = min(119, available - left)
            let top = controlsY - rowGap
            scope.frame = NSRect(x: 10, y: top, width: left, height: 26)
            policy.frame = NSRect(x: 10 + left, y: top, width: right, height: 26)
            multiAgent.imagePosition = agentWidth < 112 ? .imageOnly : .imageLeading
            multiAgent.frame = NSRect(x: min(width - 10 - agentWidth, policy.frame.maxX + 6),
                                      y: top, width: agentWidth, height: 26)
            let start = twoRows ? 12 : 18 + left + right + agentWidth
            let room = max(0, width - 80 - languageWidth - start)
            let effortWidth = effortPicker.isHidden ? 0 : min(97, floor(room * 0.46))
            let modelWidth = min(226, max(135, ceil(modelPicker.intrinsicContentSize.width) + 14), max(15, room - effortWidth - 5))
            modelPicker.frame = NSRect(x: start, y: controlsY, width: modelWidth, height: 26)
            effortPicker.frame = NSRect(x: start + modelWidth + 5, y: controlsY, width: effortWidth, height: 26)
            languageButton.frame = NSRect(x: width - 76 - languageWidth, y: controlsY, width: languageWidth, height: 26)
            mic.frame = NSRect(x: width - (speaking ? 42 : 76), y: height - 39, width: 30, height: 30)
            cancelVoice.frame = NSRect(x: width - (finishingSpeech ? 42 : 76), y: height - 39, width: 30, height: 30)
            voiceProgress.frame = NSRect(x: 15, y: height - 32, width: 16, height: 16)
            let voiceX: CGFloat = waveform.isHidden ? 37 : 14
            voiceState.frame = NSRect(x: voiceX, y: height - 34, width: ceil(voiceState.intrinsicContentSize.width) + 8, height: 20)
            waveform.frame = NSRect(x: voiceState.frame.maxX + 10, y: height - 38,
                                    width: max(0, languageButton.frame.minX - voiceState.frame.maxX - 20), height: 28)
            pause.frame = mic.frame
            send.frame = NSRect(x: width - 41, y: height - 41, width: 32, height: 32)
        }
        if !quickBar.isHidden {
            let gap: CGFloat = width < 420 ? 6 : 8
            bottom -= quickHeight
            quickBar.frame = NSRect(x: edge, y: bottom, width: width, height: quickHeader + quickRow)
            customTitle.frame = NSRect(x: 4, y: floor((quickRow - 18) / 2), width: width - 80, height: 18)
            cancelCustom.frame = NSRect(x: width - 68, y: 0, width: 68, height: quickRow)
            for note in [quickIcon, selectedText, quickNote] as [NSView] { note.isHidden = compactQuick }
            quickIcon.frame = NSRect(x: 1, y: 0, width: 18, height: 18)
            let note: CGFloat = width < 420 ? 94 : 211
            selectedText.frame = NSRect(x: 22, y: 1, width: width - 29 - note, height: 17)
            quickNote.stringValue = width < 420 ? "Selection only" : "Quick edits use only this selection"
            quickNote.frame = NSRect(x: width - note - 2, y: 1, width: note, height: 17)
            let step = (width + gap) / CGFloat(quickButtons.count)
            for (i, button) in quickButtons.enumerated() {
                let x = floor(CGFloat(i) * step)
                button.frame = NSRect(x: x, y: quickHeader, width: floor(CGFloat(i + 1) * step) - x - gap, height: quickRow)
            }
        }
        statusScroll.isHidden = status.string.isEmpty
        if busy || !statusScroll.isHidden {
            let offset: CGFloat = busy ? 22 : 0
            let textWidth = width - 9 - offset
            let required = ChatStyle.measure(status, width: textWidth).height
            let budget = bottom - header - minimumTranscript - 2 * spacing
            let shown = short && !busy && budget < 30 ? 16 : max(19, min(required, floor(min(118, h * 0.18)), budget))
            bottom -= shown + spacing
            statusScroll.frame = NSRect(x: edge + 4 + offset, y: bottom, width: textWidth, height: shown)
            status.setFrameSize(NSSize(width: textWidth, height: max(required, shown)))
            progress.frame = NSRect(x: edge + 4, y: bottom, width: 16, height: 16)
        }
        let atEnd = transcript.bounds.height - messages.contentView.bounds.maxY < 5
        messages.frame = NSRect(x: 0, y: header, width: w, height: max(20, bottom - header - spacing))
        let viewport = messages.contentSize
        var y: CGFloat = 10
        if !welcome.isHidden {
            let selected = selectionLength > 0
            let compact = viewport.height < 310
            let inline = compact && (viewport.height < 184 || (short && width >= 460))
            let welcomeWidth = inline ? min(560, viewport.width - 2 * edge)
                                      : min(414, viewport.width - 2 * edge - (w < 420 ? 6 : 24))
            let row: CGFloat = inline ? 31 : compact ? 35 : 45
            let gap: CGFloat = compact ? 6 : 9
            greeting.isHidden = !selected && viewport.height < 84
            subtitle.isHidden = compact && (!selected || viewport.height < 80)
            let start: CGFloat = greeting.isHidden ? 0 : inline ? 37 : compact ? 45 : 135
            let height = selected ? (subtitle.isHidden ? 34 : compact ? 62 : 118)
                                  : start + (inline ? row : 3 * row + 2 * gap)
            welcome.frame = NSRect(x: floor((viewport.width - welcomeWidth) / 2),
                                   y: max(inline ? 0 : 9, floor((viewport.height - height) * 0.44)),
                                   width: welcomeWidth, height: height)
            logo.isHidden = compact
            logo.frame = NSRect(x: floor((welcomeWidth - 46) / 2), y: 0, width: 46, height: 46)
            greeting.font = .systemFont(ofSize: inline ? 17 : compact ? 19 : 24, weight: .semibold)
            greeting.frame = NSRect(x: 0, y: compact ? 3 : 59, width: welcomeWidth, height: 31)
            subtitle.frame = NSRect(x: 0, y: compact ? 36 : 94, width: welcomeWidth, height: 20)
            let itemWidth = inline ? floor((welcomeWidth - 2 * gap) / 3) : welcomeWidth
            for (i, item) in starters.enumerated() {
                item.frame = NSRect(x: inline ? CGFloat(i) * (itemWidth + gap) : 0,
                                    y: inline ? start : start + CGFloat(i) * (row + gap),
                                    width: itemWidth, height: row)
            }
            y = welcome.frame.maxY + (inline ? 0 : 8)
        } else {
            for entry in entries { y = entry.place(x: edge, y: y, width: viewport.width - 2 * edge, compact: short) }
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
    @objc private func models() { onModels?() }
    @objc private func pickModel(_ item: NSMenuItem) { onModel?(item.title) }
    @objc private func continueTask() { if paused { onContinue?() } }
    @objc private func endPausedTask() { if paused { onStop?() } }
    @objc private func pauseRequest() { if busy && canPause { onPause?() } }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let host = window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: host)
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: host)
        }
        cancelDictation()
        super.viewWillMove(toWindow: newWindow)
        if let host = newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: host)
            NotificationCenter.default.addObserver(self, selector: #selector(cancelDictation),
                name: NSWindow.willCloseNotification, object: host)
        }
    }
    @objc private func visibilityChanged() {
        if window?.occlusionState.contains(.visible) != true { cancelDictation() }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if dictation.isActive && event.keyCode == 53 {
            cancelDictation()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    @objc func cancelDictation() {
        guard dictation.isActive else { return }
        dictation.cancel()
        clearRecording()
        setStatus("")
    }
    private func clearRecording() {
        dictation.onLevel = nil
        finishingSpeech = false
        listening = false
        waveform.reset()
        liveSpeech.scrollToEndOfDocument(nil)
        liveSpeech.string = ""
        refreshLanguage()
        update()
    }
    @objc private func toggleMic() {
        if dictation.isActive {
            guard !finishingSpeech else { return }
            finishingSpeech = true
            update()
            dictation.stop()
            return
        }
        guard !busy, !reviewing, !paused, !input.hasMarkedText() else { return }
        let range = input.selectedRange()
        let original = input.string
        setStatus("")
        waveform.reset()
        dictation.onLevel = { [weak self] level in
            guard let self, self.dictation.isActive, !self.finishingSpeech else { return }
            if !self.listening {
                self.listening = true
                self.update()
            }
            self.waveform.push(level)
        }
        dictation.start(locale: Locale(identifier: speechLocale), partial: { [weak self] text in
            guard let self else { return }
            self.liveSpeech.string = text
            self.liveScroll.isHidden = false
            self.needsLayout = true
        }, completion: { [weak self] result in
            guard let self else { return }
            self.clearRecording()
            switch result {
            case .success(let text):
                let draft = self.input.string as NSString
                // AppKit can select the entire composer when focus returns.
                // Keep a deliberate local replacement, but never discard a
                // whole draft because another recording started.
                let useRange = self.input.string.utf16.elementsEqual(original.utf16) &&
                    range.location != NSNotFound && NSMaxRange(range) <= draft.length && range.length < draft.length
                let insertion = useRange ? range : NSRange(location: draft.length, length: 0)
                let join = insertion.location == draft.length
                    ? WritingDictation.separator(between: self.input.string, and: text) : ""
                let addition = join + text
                self.input.insertText(addition, replacementRange: insertion)
                self.setStatus(self.dictation.interruption.map { $0 + " Check the partial draft before sending." } ?? "")
                self.focus()
                let caret = min(insertion.location + addition.utf16.count, self.input.string.utf16.count)
                self.input.setSelectedRange(NSRange(location: caret, length: 0))
                self.layoutSubtreeIfNeeded()
                self.input.scrollRangeToVisible(self.input.selectedRange())
            case .failure(let error): self.setStatus(error.localizedDescription)
            }
        })
        if dictation.isActive { focus() }
        update()
    }
    @objc private func resetChat() { onReset?() }
    private func languageMenu() -> NSMenu {
        let languages = NSMenu()
        languages.autoenablesItems = false
        for entry in Self.languages {
            let row = languages.addItem(withTitle: entry.name, action: #selector(language(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = entry.code
            row.state = entry.code == speechLocale ? .on : .off
            row.isEnabled = languageButton.isEnabled
        }
        return languages
    }
    @objc private func chooseLanguage() {
        languageMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: languageButton.bounds.height), in: languageButton)
    }
    @objc private func chatOptions() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Dictation language", action: nil, keyEquivalent: "").submenu = languageMenu()
        menu.addItem(.separator())
        menu.addItem(withTitle: "Forget Project Access", action: #selector(revoke), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.height), in: more)
    }
    @objc private func language(_ item: NSMenuItem) {
        guard languageButton.isEnabled, let code = item.representedObject as? String,
              Self.languages.contains(where: { $0.code == code }) else { return }
        UserDefaults.standard.set(code, forKey: Self.languageKey)
        NotificationCenter.default.post(name: Self.languageChanged, object: nil)
    }
    @objc private func refreshLanguage() {
        guard !dictation.isActive else { return }
        let value = UserDefaults.standard.string(forKey: Self.languageKey)
        let entry = Self.languages.first { $0.code == value } ?? Self.languages[0]
        speechLocale = entry.code
        languageButton.title = entry.short
        let help = entry.code == "mul" ? "Auto · Recognize mixed Chinese and English" : entry.name
        languageButton.toolTip = "Dictation language · " + help
        languageButton.setAccessibilityHelp(languageButton.toolTip)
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
    @objc private func toggleMultiAgent() {
        guard multiAgent.isEnabled, multiAgentAvailable, !selectionOnly else { return }
        onMultiAgent?(multiAgent.state == .on)
        update()
        focus()
    }
    @objc private func choice(_ sender: NSPopUpButton) {
        if sender === effortPicker {
            onEffort?(sender.selectedItem?.representedObject as? String)
            focus()
            return
        }
        if sender === scope, !selectionOnly, isCustomEdit {
            cancelCustomEdit()
            scope.selectItem(at: 0)
        }
        if selectionOnly { policy.selectItem(at: 0) }
        automatic = policy.indexOfSelectedItem == 1
        update()
        focus()
    }

    @objc private func submit() {
        if busy { onStop?(); return }
        guard send.isEnabled, !reviewing, !paused, !dictation.isActive, !input.hasMarkedText(), let onSend else { return }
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
        if selector == #selector(NSResponder.cancelOperation(_:)), dictation.isActive {
            cancelDictation()
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)), isCustomEdit, !textView.hasMarkedText() {
            cancelCustomEdit()
            return true
        }
        guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            textView.insertNewlineIgnoringFieldEditor(nil)
        } else if !busy {
            submit()
        }
        return true
    }
}
