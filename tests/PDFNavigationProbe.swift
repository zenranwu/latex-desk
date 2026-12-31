import Cocoa
import PDFKit

// A prohibited app has no system key window. Use its offscreen key window to
// exercise normal AppKit menu targeting without activating the probe.
private final class PDFProbeApp: NSApplication {
    override var isActive: Bool { true }
    override var keyWindow: NSWindow? { windows.first(where: \.isKeyWindow) }
}

@main enum PDFNavigationProbe {
    static func check(_ condition: Bool, _ reason: String) {
        if !condition { fputs("PDF navigation: \(reason)\n", stderr); exit(1) }
    }

    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }

    struct Position {
        let page: Int
        let point: CGPoint
        let scale: CGFloat
        let fit: Bool

        init(_ pdf: PDFView) {
            let destination = pdf.currentDestination!
            page = pdf.document!.index(for: destination.page!)
            point = destination.point
            scale = pdf.scaleFactor
            fit = pdf.autoScales
        }

        func verify(_ pdf: PDFView, _ step: String) {
            let now = Position(pdf)
            check(now.page == page && now.fit == fit && abs(now.scale - scale) < 0.01 &&
                  abs(now.point.y - point.y) < 2 && abs(now.point.x - point.x) < 2,
                  "\(step) expected \(self), got \(now)")
        }
    }

    static func main() {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        check(root.hasPrefix("/private/tmp/desk-pdf-navigation.") && env["HOME"] == root &&
              env["CFFIXED_USER_HOME"] == root && env["DESK_PROBE_RESOURCES"] == root + "/resources", "temporary home")
        let app = PDFProbeApp.shared
        app.setActivationPolicy(.prohibited)
        let desk = DeskApp()
        desk.createMenu()
        let path = root + "/paper.pdf"
        var bounds = CGRect(x: 0, y: 0, width: 900, height: 1200)
        let context = CGContext(URL(fileURLWithPath: path) as CFURL, mediaBox: &bounds, nil)!
        for _ in 0..<4 {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 200, y: 700, width: 50, height: 30))
            context.endPDFPage()
        }
        context.closePDF()

        func manuscript(_ name: String) -> WritingWindow {
            let project = Project(id: name, name: name, root: root + "/" + name, project: root, master: name,
                                  selected: name, manifestFile: root + "/manifest", session: root,
                                  preview: path, final: path, files: [name])
            let ui = WritingWindow(project: project)
            let window = ui.window!
            window.tabbingMode = .disallowed
            window.setContentSize(NSSize(width: 1000, height: 610))
            window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            window.makeKeyAndOrderFront(nil)
            window.makeKey()
            ui.setSource("See the diagram.", selection: NSRange(location: 0, length: 3))
            check(ui.showPDF(path), "load PDF")
            settle()
            return ui
        }
        let ui = manuscript("main.tex")
        let window = ui.window!
        defer { window.close() }
        let pdf = views(window.contentView!).compactMap { $0 as? PDFView }.first!
        func move(to page: Int, zoom: CGFloat, y: CGFloat) {
            pdf.autoScales = false
            pdf.scaleFactor = zoom
            pdf.go(to: PDFDestination(page: pdf.document!.page(at: page)!, at: CGPoint(x: 100, y: y)))
            settle()
        }

        // Use PDFKit's own annotation hit testing and action dispatch. No direct calls
        // to the app's history implementation or synthetic changes to PDF focus.
        func follow(_ index: Int, y: CGFloat = 1050) {
            let center = CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY)
            let source = pdf.page(for: center, nearest: false)!
            let point = pdf.convert(center, to: source)
            let target = pdf.document!.page(at: index)!
            let link = PDFAnnotation(bounds: CGRect(x: point.x - 60, y: point.y - 10, width: 120, height: 20),
                                     forType: .link, withProperties: nil)
            link.action = PDFActionGoTo(destination: PDFDestination(page: target, at: CGPoint(x: 70, y: y)))
            source.addAnnotation(link)
            defer { source.removeAnnotation(link) }
            settle()
            let location = pdf.convert(center, to: nil)
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            let hit = pdf.hitTest(pdf.convert(center, to: pdf.superview))!
            let down = mouse(.leftMouseDown)
            app.postEvent(mouse(.leftMouseUp), atStart: true)
            hit.mouseDown(with: down)
            if let up = app.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
                hit.mouseUp(with: up)
            }
            settle()
            check(Position(pdf).page == index, "click to page \(index + 1) failed, now at \(Position(pdf))")
        }

        let menu = app.mainMenu!.items.compactMap(\.submenu).first { $0.title == "Manuscript" }!
        let tabs = app.windowsMenu!
        func item(_ title: String) -> NSMenuItem {
            guard let item = menu.item(withTitle: title) else { fatalError("Missing \(title)") }
            return item
        }
        func press(_ key: String, enabled: Bool = true) {
            window.makeKey()
            menu.update()
            let entry = item(key == "[" ? "Back in PDF" : "Forward in PDF")
            check(entry.keyEquivalent == key && entry.keyEquivalentModifierMask == .command, "⌘\(key) binding")
            check(entry.isEnabled == enabled, "⌘\(key) enabled \(entry.isEnabled), expected \(enabled) at \(Position(pdf))")
            let before = Position(pdf)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "[" ? 33 : 30)!
            let handled = app.mainMenu!.performKeyEquivalent(with: event)
            settle()
            if enabled { check(handled, "⌘\(key) dispatch at \(before)") }
            else { before.verify(pdf, "disabled ⌘\(key)") }
        }
        for (title, key) in [("Show Previous Tab", "["), ("Show Next Tab", "]")] {
            let tab = tabs.item(withTitle: title)!
            check(tab.keyEquivalent == key && tab.keyEquivalentModifierMask == [.command, .shift], title)
        }
        move(to: 0, zoom: 1.25, y: 940)
        window.makeFirstResponder(ui.editor)
        check(window.firstResponder === ui.editor, "start in source editor")
        let a = Position(pdf)
        follow(2)
        move(to: 2, zoom: 1.6, y: 890)
        let b = Position(pdf)
        follow(1)
        let initial = Position(pdf)
        let scroll = pdf.documentView!.enclosingScrollView!
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + 80))
        scroll.reflectScrolledClipView(clip)
        settle()
        let c = Position(pdf)
        check(abs(c.point.y - initial.point.y) > 20, "ordinary scroll")
        press("[")
        b.verify(pdf, "back after scrolling")
        press("[")
        a.verify(pdf, "second back restores zoom")
        press("[", enabled: false)
        press("]")
        b.verify(pdf, "first forward")
        press("]")
        c.verify(pdf, "second forward restores scrolled location")
        press("[")
        follow(3)
        press("]", enabled: false)
        pdf.autoScales = true
        pdf.goToFirstPage(nil)
        settle()
        let branch = Position(pdf)
        check(branch.fit, "Fit")
        press("[")
        b.verify(pdf, "back from Fit")
        press("]")
        branch.verify(pdf, "forward restores Fit and margin")
        window.makeFirstResponder(ui.editor)
        check(window.firstResponder === ui.editor, "return to source editor")
        press("[", enabled: false)
        let number = views(window.contentView!).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityLabel() == "Page number" }!
        number.selectText(nil)
        check(number.currentEditor() != nil, "page field focus")
        press("[", enabled: false)
        let chat = WritingChatView(frame: .zero)
        ui.showAssistant(chat)
        chat.setDraft("Check the figure.")
        chat.focus()
        settle()
        check((window.firstResponder as? NSView)?.isDescendant(of: chat) == true, "chat focus")
        press("[", enabled: false)
        check(chat.draft == "Check the figure.", "changed draft")
        ui.showAssistant(nil)
        settle()
        let other = manuscript("second.tex")
        let second = other.window!
        let otherPDF = views(second.contentView!).compactMap { $0 as? PDFView }.first!
        second.makeKey()
        second.makeFirstResponder(otherPDF)
        check(app.keyWindow === second && second.firstResponder === otherPDF, "second PDF focus")
        menu.update()
        check(!item("Back in PDF").isEnabled && !item("Forward in PDF").isEnabled, "history leaked to second window")
        second.close()
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        window.makeFirstResponder(pdf)
        check(!ui.showPDF(root + "/missing.pdf"), "failed refresh must keep history")
        press("[")
        b.verify(pdf, "independent window history")
        check(ui.showPDF(path), "refresh")
        settle()
        b.verify(pdf, "refresh preserves reading position")
        window.makeFirstResponder(pdf)
        press("[", enabled: false)
        press("]", enabled: false)
        check(ui.editor.string == "See the diagram.", "changed manuscript")
        print("PDF link clicks, menu shortcuts, zoom and scroll restoration, branching, focus, separate windows and reload passed.")
    }
}
