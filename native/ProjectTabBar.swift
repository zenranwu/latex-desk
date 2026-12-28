import Cocoa

// Home is a separate window. Mirror the document group here, with the same
// single row, centered titles and trailing "+" as the AppKit tab bar.
final class LibraryTabBar: NSView {
    private let scroll = NSScrollView()
    private let strip = NSView()
    let plus = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "Open another tab")!,
                        target: nil, action: nil)
    private(set) var tabs = [LibraryPaperTab]()
    private var revealSelection = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.documentView = strip
        scroll.hasHorizontalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .none
        addSubview(scroll)
        plus.isBordered = false
        plus.contentTintColor = .secondaryLabelColor
        plus.toolTip = "Open another tab (⌘T)"
        addSubview(plus)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Open manuscripts")
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(windows: [NSWindow], current: NSWindow?, desk: DeskApp) {
        if windows.count != tabs.count || zip(windows, tabs).contains(where: { $0 !== $1.editor }) {
            tabs.forEach { $0.removeFromSuperview() }
            tabs = windows.map { LibraryPaperTab(editor: $0, desk: desk) }
            tabs.forEach { strip.addSubview($0) }
            revealSelection = true
        }
        for tab in tabs {
            let selected = tab.editor === current
            if selected != tab.selected { revealSelection = true }
            tab.configure(selected: selected)
        }
        isHidden = tabs.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !tabs.isEmpty else { return }
        let width = max(0, bounds.width - 28)
        plus.frame = NSRect(x: width, y: 0, width: 28, height: bounds.height)
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        // Preserve space for closing individual papers even on a small display.
        // AppKit reserves the right edge of the final tab for the plus button.
        let length = max(bounds.width, CGFloat(tabs.count) * 144) - 28
        strip.frame = NSRect(x: 0, y: 0, width: length, height: bounds.height)
        let step = (length + 28) / CGFloat(tabs.count)
        for (i, tab) in tabs.enumerated() {
            let x = (CGFloat(i) * step).rounded()
            let right = min(length, (CGFloat(i + 1) * step).rounded())
            tab.frame = NSRect(x: x, y: 0, width: right - x, height: bounds.height)
        }
        if revealSelection, bounds.height > 0, width > 0 {
            revealSelection = false
            if let tab = tabs.first(where: { $0.selected }) { tab.scrollToVisible(tab.bounds) }
        }
    }

    override func draw(_ rect: NSRect) {
        NSColor(white: 0.945, alpha: 1).setFill()
        bounds.fill()
        let shadow = NSGradient(starting: NSColor.black.withAlphaComponent(0.12), ending: .clear)
        shadow?.draw(in: NSRect(x: 0, y: bounds.maxY - 3, width: bounds.width, height: 3), angle: 270)
    }
}

final class LibraryPaperTab: NSView {
    weak var editor: NSWindow?
    private(set) var selected = false
    let title = NSButton(title: "", target: nil, action: nil)
    let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")!,
                         target: nil, action: nil)
    private weak var desk: DeskApp?

    init(editor: NSWindow, desk: DeskApp) {
        self.editor = editor
        self.desk = desk
        super.init(frame: .zero)
        title.isBordered = false
        title.alignment = .center
        title.font = .systemFont(ofSize: 11)
        title.cell?.lineBreakMode = .byTruncatingMiddle
        title.target = self
        title.action = #selector(activate)
        addSubview(title)
        close.isBordered = false
        close.image = close.image?.withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        close.contentTintColor = .tertiaryLabelColor
        close.target = self
        close.action = #selector(dismiss)
        addSubview(close)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(selected: Bool) {
        guard let editor else { return }
        self.selected = selected
        title.title = editor.tab.title
        title.toolTip = editor.tab.toolTip
        title.contentTintColor = selected ? .labelColor : .secondaryLabelColor
        close.toolTip = "Close " + editor.tab.title
        close.setAccessibilityLabel(close.toolTip)
        needsDisplay = true
    }

    @objc private func activate() {
        if let editor { desk?.activateEditor(editor) }
    }
    @objc func dismiss() {
        if let editor { desk?.closeFromLibrary(editor) }
    }

    override func layout() {
        super.layout()
        title.frame = bounds.insetBy(dx: 24, dy: 0)
        close.frame = NSRect(x: 1, y: 2, width: 24, height: max(0, bounds.height - 4))
    }

    override func mouseEntered(with event: NSEvent) { close.contentTintColor = .labelColor }
    override func mouseExited(with event: NSEvent) { close.contentTintColor = .tertiaryLabelColor }
    override func mouseDown(with event: NSEvent) { activate() }

    override func draw(_ rect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
    }
}
