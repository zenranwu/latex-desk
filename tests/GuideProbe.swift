import Cocoa
@preconcurrency import WebKit

@main enum GuideProbe {
    static func check(_ ok: Bool, _ msg: String) {
        if !ok { fputs("Guide did not pass: " + msg + "\n", stderr); exit(1) }
    }

    static func wait(_ name: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(14)
        while !done() {
            check(Date() < end, name)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
    }

    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func main() throws {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        check(root.hasPrefix("/private/tmp/latex-desk-guide.") && env["HOME"] == root &&
              env["CFFIXED_USER_HOME"] == root && env["DESK_PROBE_RESOURCES"] == root + "/resources", "temporary home")
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let desk = DeskApp()
        UserDefaults.standard.set(root + "/desk", forKey:"LaTeXDesk.LibraryRoot")
        desk.createMenu()
        desk.createWindow()
        let help = application.mainMenu!.items.compactMap(\.submenu).first { $0.title == "Help" }!
        let idx = help.indexOfItem(withTitle:"User Guide")
        check(idx >= 0, "menu entry")
        help.performActionForItem(at: idx)
        guard let window = application.windows.first(where: { $0.title.contains("User Guide") }),
              let web = window.contentView?.subviews.compactMap({$0 as? WKWebView}).first else {
            check(false, "Help did not open a WebKit guide"); return
        }
        wait("loading local resource") { web.superview == nil || !web.isHidden }
        check(web.superview != nil && window.isVisible, "expected complete guide, got fallback")
        func js(_ expression: String) {
            var finished = false
            web.evaluateJavaScript(expression) { value, err in
                if let err { print(err.localizedDescription) }
                check(value as? Bool == true, expression)
                finished = true
            }
            wait("evaluating test script") { finished }
        }
        js("document.body.classList.contains('enhanced') && document.querySelectorAll('nav a').length===12 && !document.getElementById('start').hidden")
        js("[...document.querySelectorAll('figure img, .brand img')].every(i => i.complete && i.naturalWidth > 0)")
        js("[...document.querySelectorAll('a[href^=\"#\"]')].every(a=>document.getElementById(a.hash.slice(1)))")
        if env["DESK_GUIDE_PREVIEW"] == "1" {
            var done = false
            web.takeSnapshot(with: nil) { image, _ in
                if let image, let bytes = image.tiffRepresentation {
                    let data = NSBitmapImageRep(data:bytes)!.representation(using:.png,properties:[:])!
                    try! data.write(to:URL(fileURLWithPath:"build/guide-preview.png"))
                }
                done = true
            }
            wait("preview") { done }
        }
        js("document.querySelector('nav a[href=\"#chat\"]').click(); !document.getElementById('chat').hidden")
        js("['writing-split','chat-dictation','chat-models','chat-continue'].every(name => document.querySelector('#chat img[src$=\"'+name+'.png\"]')?.naturalWidth > 0) && document.getElementById('chat').innerText.includes('Multi-agent')")
        js("document.querySelector('#chat figure button').click(); !document.getElementById('zoom').hidden")
        js("document.getElementById('zoom').click(); document.getElementById('zoom').hidden")
        js("document.getElementById('prev').click(); !document.getElementById('start').hidden")
        js("document.getElementById('next').click(); !document.getElementById('chat').hidden")
        js("var box = document.getElementById('query'); box.value = '自定义 API'; box.dispatchEvent(new Event('input')); !!document.querySelector('#hits a[href=\"#models\"]')")
        js("document.querySelector('#hits a[href=\"#models\"]').click(); !!document.querySelector('#models mark')")
        js("box.value='notfound@123'; box.dispatchEvent(new Event('input')); document.querySelector('#hits h2').textContent.includes('没有找到')")
        js("box.value=''; box.dispatchEvent(new Event('input')); !document.getElementById('models').hidden")
        window.setContentSize(NSSize(width:660, height:450))
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        js("[...document.querySelectorAll('nav a')].every(a=>{a.click();return document.documentElement.scrollWidth<=innerWidth+1})")
        window.performClose(nil)
        check(!window.isVisible, "close")
        let icon = views(desk.window.contentView!).compactMap { $0 as? NSButton }.first { $0.toolTip=="User Guide" }
        check(icon != nil, "sidebar help")
        icon!.performClick(nil)
        check(window.isVisible && application.windows.filter { $0.title.contains("User Guide") }.count == 1, "reopen and reuse")
        window.close()
        let broken = WritingGuide(resources:root + "/missing")
        broken.present()
        check(views(broken.window!.contentView!).contains { ($0 as? NSTextView)?.string.contains("⌘S") == true }, "missing manual fallback")
        broken.close()
        print("Guide passed: Help, sidebar, reuse, 12 topics, navigation, illustrations, zoom, search, compact window, missing file.")
    }
}
