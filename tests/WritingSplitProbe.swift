import Cocoa
import PDFKit

// Only the presentation fields consumed by WritingWindow. This isolated
// host has no runtime, provider, model permissions or project registry.
struct Project {
    let project: String
    let id = UUID().uuidString
    let stableId: String? = nil
    let name = "Cavity optics"
    let master = "main.tex"
    var root: String { project + "/" + master }
    var final: String { project + "/main.pdf" }
}

@main enum WritingSplitProbe {
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func checkToolbar(_ anchor: NSControl, in content: NSView) {
        var parent = anchor.superview
        while parent != nil && !(parent is NSStackView) { parent = parent?.superview }
        guard let bar = parent as? NSStackView else { fatalError("Missing toolbar") }
        let controls = bar.arrangedSubviews.compactMap { $0 as? NSControl }.filter { !$0.isHiddenOrHasHiddenAncestor }
        precondition(controls.count >= 4 && content.bounds.contains(bar.convert(bar.bounds, to: content)))
        for (i, control) in controls.enumerated() {
            let name = control.accessibilityLabel() ?? control.toolTip ?? "field"
            let frame = control.convert(control.bounds, to: bar)
            precondition(frame.width >= 12 && frame.height > 0 && bar.bounds.contains(frame),
                         "Clipped \(name) \(frame) in \(bar.bounds)")
            for next in controls.dropFirst(i + 1) {
                let other = next.convert(next.bounds, to: bar)
                precondition(!frame.intersects(other), "Overlap \(name) \(frame) and \(other) in \(bar.bounds)")
            }
        }
    }

    static func main() throws {
        let root = CommandLine.arguments[1]
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let env = ProcessInfo.processInfo.environment
        precondition(root.hasPrefix("/private/tmp/desk-writing-split.") && env["HOME"] == root && env["CFFIXED_USER_HOME"] == root)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let project = Project(project: root)
        let source = try String(contentsOfFile: project.root, encoding: .utf8)
        let ui = WritingWindow(project: project)
        let window = ui.window!, content = window.contentView!
        defer { window.close() }
        content.wantsLayer = true
        content.layer?.backgroundColor = window.backgroundColor?.cgColor
        let chat = WritingChatView(frame: .zero)
        let model = "gpt-6.3-astra"
        chat.configure(service: "OpenAI API", destination: "api.openai.com · " + model, selection: project.master)
        chat.setModel(model, efforts: WritingModelOptions.efforts(model), selected: "high")
        chat.setMultiAgent(available: true, enabled: false)
        chat.addUser("Does the abstract agree with the equation?")
        chat.addActivity("Read main.tex · 1–\(source.utf8.filter { $0 == 10 }.count)")
        chat.addAssistant("Yes. For fixed n and m, the wavelength is proportional to the cavity length. Doubling the length doubles the wavelength.")
        ui.setFiles([project.master], selected: project.master)
        ui.setSource(source, selection: NSRange(location: 0, length: 0))
        ui.libraryActionTitle = "Show in Library"
        ui.setStatus("PDF up to date", detail: "", busy: false, failed: false)
        func hide() {
            chat.removeFromSuperview()
            ui.showAssistant(nil)
        }
        ui.onAssistant = { ui.assistantVisible ? hide() : ui.showAssistant(chat) }
        chat.onClose = hide
        defer { ui.onAssistant = nil; chat.onClose = nil }

        let outer = views(content).compactMap { $0 as? NSSplitView }.first { $0.isVertical }!
        let pdf = views(content).compactMap { $0 as? PDFView }.first!
        func layout(_ delay: TimeInterval = 0.05) {
            content.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(delay))
            content.layoutSubtreeIfNeeded()
        }
        func resize(_ width: CGFloat, _ height: CGFloat, left: CGFloat) {
            window.setContentSize(NSSize(width: width, height: height))
            layout()
            outer.setPosition(left, ofDividerAt: 0)
            layout()
        }
        func button(_ name: String) -> NSButton {
            guard let b = views(content).compactMap({ $0 as? NSButton }).first(where: {
                $0.accessibilityLabel() == name || $0.toolTip == name
            }) else { fatalError("Missing \(name)") }
            precondition(!b.isHiddenOrHasHiddenAncestor, "Hidden \(name)")
            return b
        }
        func click(_ name: String) {
            let b = button(name)
            precondition(b.isEnabled, "Disabled \(name)")
            b.performClick(nil)
            layout(0.15)
        }
        func check(_ visible: Bool) {
            layout()
            precondition(ui.assistantVisible == visible && ui.editor.string == source)
            precondition(!pdf.isHiddenOrHasHiddenAncestor && pdf.document?.pageCount == 2 && pdf.visibleRect.height > 50,
                         "Lost PDF preview at \(content.bounds.size), PDF \(pdf.frame)")
            checkToolbar(button("AI writing assistant"), in: content)
            checkToolbar(button("Next page"), in: content)
            let sourceFrame = ui.editor.enclosingScrollView!.convert(ui.editor.enclosingScrollView!.bounds, to: nil)
            let page = pdf.convert(pdf.bounds, to: nil)
            precondition(page.minX >= sourceFrame.maxX && sourceFrame.height > 300)
            if visible {
                guard chat.window === window && !chat.isHiddenOrHasHiddenAncestor else { fatalError("Missing chat") }
                let pane = chat.convert(chat.bounds, to: nil)
                precondition(page.minY >= pane.maxY && page.minY - pane.maxY < 30,
                             "Expected PDF above chat, got \(page) and \(pane)")
                precondition(abs(pane.minX - page.minX) < 2 && abs(pane.width - page.width) < 2)
                precondition(pane.height >= 250 && page.height > 50 && abs(pane.minY - sourceFrame.minY) < 2,
                             "Wrong split height at \(content.bounds.size), PDF \(page), chat \(pane)")
                let controls = views(chat).compactMap { $0 as? NSButton }.filter {
                    !$0.isHiddenOrHasHiddenAncestor && $0.enclosingScrollView == nil
                }
                for b in controls {
                    precondition(chat.bounds.contains(b.convert(b.bounds, to: chat)) && b.frame.width > 0,
                                 "Clipped \(b.accessibilityLabel() ?? b.title) at \(pane.size)")
                    for other in controls where b !== other && b.superview === other.superview {
                        precondition(!b.frame.intersects(other.frame), "Overlapping chat controls at \(pane.size)")
                    }
                }
            } else {
                precondition(chat.window == nil && abs(page.minY - sourceFrame.minY) < 2 &&
                             abs(page.height - sourceFrame.height) < 3, "PDF did not regain its pane")
            }
        }
        func capture(_ name: String) throws {
            let page = pdf.document!.page(at: 0)!
            let box = pdf.displayBox, bounds = page.bounds(for: box)
            pdf.go(to: PDFDestination(page: page, at: NSPoint(x: bounds.minX, y: bounds.maxY)))
            layout(0.25)
            window.displayIfNeeded()
            let image = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
            content.cacheDisplay(in: content.bounds, to: image)
            // AppKit snapshots omit PDFKit's asynchronous page tiles offscreen.
            // Render the same compiled PDF into its actual viewport, using the
            // live PDFView page transform and keeping the native page shadows.
            precondition(!content.isFlipped && pdf.currentPage === page)
            let viewport = pdf.convert(pdf.bounds, to: content)
            let rect = pdf.convert(pdf.convert(bounds, from: page), to: content)
            let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
            context.scaleBy(x: CGFloat(image.pixelsWide) / content.bounds.width / context.ctm.a,
                            y: CGFloat(image.pixelsHigh) / content.bounds.height / context.ctm.d)
            context.clip(to: viewport.intersection(rect))
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / bounds.width, y: rect.height / bounds.height)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(bounds)
            page.draw(with: box, to: context)
            context.flush()
            let bytes = image.representation(using: .png, properties: [:])!
            try bytes.write(to: output.appendingPathComponent(name + ".png"), options: .atomic)
        }
        resize(1440, 866, left: 616)
        precondition(ui.showPDF(project.final) && ui.pdfText(page: 2)?.text.contains("length") == true)
        check(false)
        let full = pdf.frame.height
        click("AI writing assistant")
        check(true)
        precondition(pdf.frame.height < full - 250)
        try capture("writing-split")
        var located = 0
        ui.onReverse = { page, _, _ in located = page }
        let center = pdf.convert(NSPoint(x: pdf.bounds.midX, y: pdf.bounds.midY), to: nil)
        let clickPDF = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 2, pressure: 1)!
        NSApp.sendEvent(clickPDF)
        precondition(located == 1 && ui.assistantVisible, "PDF double-click must reach reverse sync with chat open")
        ui.onReverse = nil
        let originalZoom = pdf.scaleFactor
        click("Zoom in")
        precondition(pdf.scaleFactor > originalZoom)
        click("Next page")
        precondition(pdf.currentPage === pdf.document?.page(at: 1))
        check(true)
        click("Previous page")
        precondition(pdf.currentPage === pdf.document?.page(at: 0))
        click("Fit page width")
        precondition(pdf.autoScales)
        let stacked = views(content).compactMap { $0 as? NSSplitView }.first { !$0.isVertical }!
        let before = chat.bounds.height
        stacked.setPosition(stacked.arrangedSubviews[0].frame.height - 36, ofDividerAt: 0)
        check(true)
        precondition(abs(chat.bounds.height - before) > 20, "The divider did not move")
        func ratio() -> CGFloat { chat.bounds.height / (stacked.bounds.height - stacked.dividerThickness) }
        let chosen = ratio()
        func preserved() {
            precondition(abs(ratio() - chosen) < 0.004, "Lost divider fraction \(chosen) → \(ratio()) at \(content.bounds.size)")
        }
        click("AI writing assistant")
        check(false)
        click("AI writing assistant")
        check(true)
        preserved()
        resize(900, 792, left: 412)
        check(true)
        preserved()
        try capture("writing-split-narrow")
        resize(850, 440, left: 380)
        check(true)
        resize(1380, 824, left: 690)
        check(true)
        preserved()
        chat.setDraft("Check the conclusion next.")
        let close = views(chat).compactMap { $0 as? NSButton }.first { $0.action.map(NSStringFromSelector) == "closeChat" }!
        close.performClick(nil)
        check(false)
        click("AI writing assistant")
        check(true)
        preserved()
        precondition(chat.draft == "Check the conclusion next.")
        click("AI writing assistant")
        check(false)
        print("Split preview, navigation, zoom, resizing, toolbar spacing, chat draft and full PDF restoration passed.")
    }
}
