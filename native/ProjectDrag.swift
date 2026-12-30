import Cocoa

extension DeskApp {
    static let projectDragType = NSPasteboard.PasteboardType("local.latexdesk.library-project")

    // Only the active local drag carries a reference to a manuscript. Row numbers
    // can change while dragging, and the pasteboard must not expose file paths.
    func projectDragItem(forRow row: Int) -> NSPasteboardItem? {
        let index = recentIndex(row)
        guard let b = window as? ProjectBrowser, !busy, b.indexReady, b.libraryIssue == nil,
              b.attachedSheet == nil, recents.indices.contains(index) else { return nil }
        let entry = recents[index]
        guard entry["inLibrary"] as? Bool == true, entry["trashed"] as? Bool != true,
              let root = entry["root"] as? String, let project = entry["project"] as? String,
              project.hasPrefix(libraryRoot.path + "/"), root.hasPrefix(project + "/") else { return nil }
        let item = NSPasteboardItem(), token = UUID().uuidString
        guard item.setString(token, forType: Self.projectDragType) else { return nil }
        b.dragProject = (token, root, project)
        return item
    }

    func projectForDrop(_ token: String, into folder: URL) -> Payload? {
        let base = libraryRoot.path, path = folder.path
        guard let b = window as? ProjectBrowser, !busy, b.indexReady, b.libraryIssue == nil,
              b.attachedSheet == nil, let item = b.dragProject, item.token == token,
              item.project.hasPrefix(base + "/"), folder.isFileURL,
              path == base || path.hasPrefix(base + "/"),
              path != (item.project as NSString).deletingLastPathComponent,
              !recents.contains(where: { entry in
                  guard let project = entry["project"] as? String, project != base else { return false }
                  return path == project || path.hasPrefix(project + "/")
              }) else { return nil }
        return recents.first {
            $0["root"] as? String == item.root && $0["project"] as? String == item.project &&
            $0["inLibrary"] as? Bool == true && $0["trashed"] as? Bool != true
        }
    }

    private func projectToken(_ info: NSDraggingInfo) -> String? {
        guard info.draggingSource as? NSTableView === table else { return nil }
        return info.draggingPasteboard.string(forType: Self.projectDragType)
    }

    func canDropProject(_ info: NSDraggingInfo, into folder: URL) -> Bool {
        guard let token = projectToken(info) else { return false }
        return projectForDrop(token, into: folder) != nil
    }

    func dropProject(_ info: NSDraggingInfo, into folder: URL) -> Bool {
        guard let token = projectToken(info) else { return false }
        return reviewDroppedProject(token, into: folder)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        projectDragItem(forRow: row)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        let target = tableView.row(at: tableView.convert(info.draggingLocation, from: nil))
        guard let b = window as? ProjectBrowser, b.folderRows.indices.contains(target),
              canDropProject(info, into: b.folderRows[target]) else { return [] }
        tableView.setDropRow(target, dropOperation: .on)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation operation: NSTableView.DropOperation) -> Bool {
        guard operation == .on, let b = window as? ProjectBrowser, b.folderRows.indices.contains(row) else { return false }
        return dropProject(info, into: b.folderRows[row])
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        (window as? ProjectBrowser)?.dragProject = nil
    }
}
