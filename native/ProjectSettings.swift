import Cocoa

extension DeskApp {
    @objc func showSettings() {
        guard !busy, window.attachedSheet == nil else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        let source = libraryRoot
        let settings = LibrarySettingsSheet(current: source)
        window.beginSheet(settings) { response in
            if response == .OK { DispatchQueue.main.async { self.pickLibraryLocation(source) } }
            if response == LibrarySettingsSheet.writing {
                DispatchQueue.main.async {
                    WritingAISettings.present(on: self.window) {}
                }
            }
        }
    }

    private func pickLibraryLocation(_ source: URL) {
        guard !busy else { return }
        let picker = NSOpenPanel()
        picker.title = "Move Project Library"
        picker.prompt = "Review Move"
        picker.message = "Select an empty folder on the same volume. If it contains files, you can move the library into a new subfolder instead."
        picker.directoryURL = source.deletingLastPathComponent()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.resolvesAliases = false
        picker.beginSheetModal(for: window) { response in
            // AppKit still lists the previous sheet during its completion.
            DispatchQueue.main.async {
                guard response == .OK, let url = picker.url else { self.showSettings(); return }
                self.reviewLibraryLocation(source, selection: url)
            }
        }
    }

    private func reviewLibraryLocation(_ source: URL, selection: URL) {
        do {
            let plan = try ProjectRootMove(source: source, selection: selection)
            let review = LibrarySettingsSheet(current: source, plan: plan)
            window.beginSheet(review) { result in
                DispatchQueue.main.async {
                    if result == .OK { self.moveLibrary(plan, from: source) }
                    else { self.showSettings() }
                }
            }
        } catch {
            failure(error.localizedDescription)
            showSettings()
        }
    }

    func moveLibrary(_ plan: ProjectRootMove, from source: URL, preferences: UserDefaults = .standard) {
        guard !busy, source == libraryRoot else { return }
        do { try plan.preflight() }
        catch { failure(error.localizedDescription); return }
        withClosedProjects(under: plan.oldPath) {
            do { try plan.move() }
            catch {
                self.finishMoving()
                self.failure(error.localizedDescription)
                return
            }
            self.call(["relocate-library", plan.oldPath, plan.newPath, "1"]) { result in
                defer { self.finishMoving() }
                guard result != nil else {
                    do { try plan.rollback() }
                    catch {
                        self.failure("Library recovery needs attention. Check both locations before continuing.\n\n"
                            + plan.oldPath + "\n" + plan.newPath + "\n\n" + error.localizedDescription)
                    }
                    return
                }
                preferences.set(plan.newPath, forKey: "LaTeXDesk.LibraryRoot")
                do { try plan.commit() }
                catch { self.failure(error.localizedDescription) }
            }
        }
    }
}

/// Use separate sheets for choosing and approving the final paths. Only the
/// final Move Library action can close manuscripts or change the filesystem.
final class LibrarySettingsSheet: NSPanel {
    static let writing = NSApplication.ModalResponse(rawValue: 704)
    private let width: CGFloat = 502
    private let accent = NSColor(srgbRed: 0.045, green: 0.46, blue: 0.29, alpha: 1)

    init(current: URL, plan: ProjectRootMove? = nil) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 550, height: 300),
                   styleMask: [.titled], backing: .buffered, defer: false)
        title = plan == nil ? "Settings" : "Move Library"
        appearance = NSAppearance(named: .aqua)
        isReleasedWhenClosed = false
        let content = contentView!
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 15
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        let symbol = plan == nil ? "gearshape" : "folder"
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 21, weight: .medium)
        icon.contentTintColor = accent
        let heading = NSTextField(labelWithString: plan == nil ? "Settings" : "Move the entire library?")
        heading.font = .systemFont(ofSize: 21, weight: .semibold)
        let header = NSStackView(views: [icon, heading])
        header.spacing = 10
        stack.addArrangedSubview(header)

        func row(_ view: NSView) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        let done = NSButton(title: plan == nil ? "Done" : "Cancel", target: self, action: #selector(dismissSheet))
        done.keyEquivalent = plan == nil ? "\r" : "\u{1b}"
        let accept = NSButton(title: plan == nil ? "Change…" : "Move Library", target: self, action: #selector(acceptSheet))
        let footer: NSStackView
        if let plan {
            row(location("Current folder", plan.oldPath))
            row(location("New library folder", plan.newPath))
            if plan.usesSubfolder {
                row(note("The selected folder contains files. A new subfolder will keep them separate from your library."))
            }
            row(note("All projects, subfolders, hidden files and Trash will move together. External projects stay in place. LaTeX Desk will save and close affected windows and keep existing MCP permissions. Close other editors first."))
            accept.keyEquivalent = "\r"
            footer = NSStackView(views: [NSView(), done, accept])
        } else {
            row(location("Project library", current.path))
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: current.path, isDirectory: &directory), directory.boolValue {
                row(note("New projects and imports go here. Changing the location moves the entire library, including folders and Trash. External projects stay in place."))
            } else {
                accept.isEnabled = false
                row(note("Library unavailable. Reconnect the drive or restore the original folder before changing its location."))
            }
            row(NSStackView(views: [accept, NSView()]))
            let ai = NSButton(title: "AI Writing…", target: self, action: #selector(writingSettings))
            ai.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            ai.imagePosition = .imageLeading
            footer = NSStackView(views: [ai, NSView(), done])
        }
        footer.spacing = 10
        let divider = NSBox()
        divider.boxType = .separator
        row(divider)
        row(footer)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.widthAnchor.constraint(equalToConstant: width)
        ])
        setContentSize(NSSize(width: width + 48, height: ceil(stack.fittingSize.height) + 44))
    }

    private func note(_ message: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: message)
        label.preferredMaxLayoutWidth = width
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func location(_ label: String, _ path: String) -> NSView {
        let title = NSTextField(labelWithString: label)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let value = note(path)
        value.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        value.lineBreakMode = .byWordWrapping
        value.isSelectable = true
        value.textColor = .labelColor
        value.widthAnchor.constraint(equalToConstant: width).isActive = true
        let group = NSStackView(views: [title, value])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 5
        return group
    }

    override func cancelOperation(_ sender: Any?) { dismissSheet() }
    @objc private func writingSettings() { sheetParent?.endSheet(self, returnCode: Self.writing) }
    @objc private func dismissSheet() { sheetParent?.endSheet(self, returnCode: .cancel) }
    @objc private func acceptSheet() { sheetParent?.endSheet(self, returnCode: .OK) }
}
