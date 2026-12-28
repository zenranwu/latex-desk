import Cocoa

/// Soft wrapping must not affect the line reported to SyncTeX or to the author.
final class WritingSource: NSTextView, NSTextStorageDelegate {
    private var starts = [0]
    private var edited: NSRange?
    private static let syntax = try! NSRegularExpression(pattern:
        #"(%[^\r\n]*)|(\\(?:begin|end|(?:sub)*section|chapter|part|title|author)\b\*?)|(\\(?:[a-zA-Z@]+\*?|[^\r\n]))|(\${1,2}|[{}&^_])"#)
    private static let colors = [
        NSColor(srgbRed: 0.40, green: 0.49, blue: 0.48, alpha: 1),
        NSColor(srgbRed: 0.47, green: 0.23, blue: 0.60, alpha: 1),
        NSColor(srgbRed: 0.02, green: 0.35, blue: 0.64, alpha: 1),
        NSColor(srgbRed: 0.62, green: 0.28, blue: 0.14, alpha: 1)
    ]

    func install(in scroll: NSScrollView) {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        textColor = NSColor(srgbRed: 0.13, green: 0.20, blue: 0.27, alpha: 1)
        insertionPointColor = WritingWindow.teal
        selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        defaultParagraphStyle = paragraph
        typingAttributes[.paragraphStyle] = paragraph
        textContainerInset = NSSize(width: 10, height: 17)
        minSize = NSSize(width: 0, height: 1)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textContainer?.widthTracksTextView = true
        textStorage?.delegate = self
        setAccessibilityLabel("LaTeX source")
        scroll.hasVerticalScroller = true
        scroll.clipsToBounds = true
        frame = NSRect(origin: .zero, size: scroll.contentSize)
        scroll.documentView = self
        scroll.hasVerticalRuler = true
        let gutter = WritingGutter(scrollView: scroll, orientation: .verticalRuler)
        gutter.clipsToBounds = true
        gutter.ruleThickness = 48
        gutter.clientView = self
        scroll.verticalRulerView = gutter
        scroll.rulersVisible = true
        setFrameSize(NSSize(width: scroll.contentSize.width - gutter.ruleThickness,
                            height: scroll.contentSize.height))
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                     range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        // A batch edit (for instance Replace All) may send ranges in different revisions.
        edited = edited == nil ? range : NSRange(location: 0, length: storage.length)
    }

    func updateSyntax(all: Bool = false) {
        guard let manager = layoutManager, let storage = textStorage else { return }
        let source = storage.string as NSString
        let full = NSRange(location: 0, length: source.length)
        let range = source.lineRange(for: all ? full : NSIntersectionRange(edited ?? full, full))
        edited = nil
        // Use temporary attributes, so coloring never enters the undo stack or copied source.
        manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        Self.syntax.enumerateMatches(in: storage.string, range: range) { match, _, _ in
            guard let match else { return }
            for (i, color) in Self.colors.enumerated() where match.range(at: i + 1).location != NSNotFound {
                manager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: match.range)
            }
        }
        starts.removeAll(keepingCapacity: true)
        starts.append(0)
        var index = 0
        while index < source.length {
            source.getLineStart(nil, end: &index, contentsEnd: nil, for: NSRange(location: index, length: 0))
            if index < source.length || [10, 13, 8232, 8233].contains(source.character(at: index - 1)) {
                starts.append(index)
            }
        }
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    func position(at offset: Int) -> (line: Int, column: Int) {
        guard offset != NSNotFound else { return (1, 1) }
        var low = 0, high = starts.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid } else { high = mid }
        }
        return (low + 1, offset - starts[low] + 1)
    }
}

private final class WritingGutter: NSRulerView {
    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.white.setFill()
        rect.intersection(bounds).fill()
        guard let editor = clientView as? WritingSource, let manager = editor.layoutManager,
              let container = editor.textContainer else { return }
        let origin = editor.textContainerOrigin
        let visible = editor.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = manager.glyphRange(forBoundingRect: visible, in: container)
        let current = editor.position(at: editor.selectedRange().location).line
        func draw(_ index: Int, _ y: CGFloat) {
            let location = editor.position(at: index)
            guard location.column == 1 else { return }
            let title = String(location.line) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: location.line == current ? WritingWindow.teal : NSColor.secondaryLabelColor
            ]
            let point = convert(NSPoint(x: 0, y: origin.y + y), from: editor)
            title.draw(at: NSPoint(x: bounds.maxX - 6 - title.size(withAttributes: attributes).width,
                                   y: point.y + 2), withAttributes: attributes)
        }
        manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, line, _ in
            draw(manager.characterIndexForGlyph(at: line.location), fragment.minY)
        }
        if manager.extraLineFragmentTextContainer != nil {
            draw(editor.textStorage?.length ?? 0, manager.extraLineFragmentRect.minY)
        }
    }
}
