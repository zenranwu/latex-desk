import Cocoa
import UniformTypeIdentifiers

final class DeskApp: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var window: NSWindow!
    let table = NSTableView()
    let status = NSTextField(labelWithString: "Local writing · Local compilation")
    let progress = NSProgressIndicator()
    var removeRecentButton: NSButton!
    var renameRecentButton: NSButton!
    var recents: [[String: Any]] = []
    var busy = false
    var resources: String { Bundle.main.resourcePath! }
    var code: String? {
        let paths = [ProcessInfo.processInfo.environment["LATEX_DESK_CODE"], "/Applications/Visual Studio Code.app", NSHomeDirectory()+"/Applications/Visual Studio Code.app"]
        return paths.compactMap{$0}.first{FileManager.default.fileExists(atPath:$0+"/Contents/Resources/app/bin/code")}
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        createMenu(); createWindow()
        let args = CommandLine.arguments
        call(["check"]) { result in
            guard result != nil else { return }
            self.refreshRecents()
            if let index = args.firstIndex(of:"--open"), args.count > index+1 { self.openPath(args[index+1]) }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true); refreshRecents(); return true
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if window == nil { createMenu(); createWindow() }
        if let url = urls.first { openPath(url.path) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func createMenu() {
        let bar=NSMenu(); let appItem=NSMenuItem(); bar.addItem(appItem)
        let appMenu=NSMenu(); appItem.submenu=appMenu
        appMenu.addItem(withTitle:"About LaTeX Desk",action:#selector(about),keyEquivalent:"").target=self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Quit LaTeX Desk",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file=NSMenuItem();bar.addItem(file);let menu=NSMenu(title:"File");file.submenu=menu
        menu.addItem(withTitle:"New Project…",action:#selector(newProject),keyEquivalent:"N").target=self
        menu.addItem(withTitle:"New .tex…",action:#selector(newTex),keyEquivalent:"n").target=self
        menu.addItem(.separator())
        menu.addItem(withTitle:"Open .tex…",action:#selector(openTex),keyEquivalent:"o").target=self
        menu.addItem(withTitle:"Open Project…",action:#selector(openProject),keyEquivalent:"O").target=self
        let edit=NSMenuItem();bar.addItem(edit);let em=NSMenu(title:"Edit");edit.submenu=em
        em.addItem(withTitle:"Copy",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        em.addItem(withTitle:"Paste",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        em.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let help=NSMenuItem();bar.addItem(help);let hm=NSMenu(title:"Help");help.submenu=hm
        hm.addItem(withTitle:"User Guide",action:#selector(guide),keyEquivalent:"?").target=self
        NSApp.mainMenu=bar
    }
    func label(_ value:String,_ size:CGFloat,_ weight:NSFont.Weight = .regular)->NSTextField {
        let l=NSTextField(labelWithString:value); l.font=NSFont.systemFont(ofSize:size,weight:weight);l.lineBreakMode = .byWordWrapping; return l
    }
    func button(_ title:String,_ action:Selector)->NSButton { let b=NSButton(title:title,target:self,action:action); b.bezelStyle = .rounded; b.controlSize = .large; return b }
    func createWindow() {
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:580),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="LaTeX Desk";window.minSize=NSSize(width:660,height:500);window.center();window.setFrameAutosaveName("LaTeX Desk Launcher")
        window.appearance=NSAppearance(named:.aqua)
        let content=window.contentView!
        let stack=NSStackView();stack.orientation = .vertical;stack.alignment = .leading;stack.spacing=18;stack.translatesAutoresizingMaskIntoConstraints=false;content.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:34),stack.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-34),stack.topAnchor.constraint(equalTo:content.topAnchor,constant:30),stack.bottomAnchor.constraint(equalTo:content.bottomAnchor,constant:-24)])
        stack.addArrangedSubview(label("LaTeX Desk",32,.semibold))
        let sub=label("A quiet place to write your next paper.",15);sub.textColor = .secondaryLabelColor;stack.addArrangedSubview(sub)
        let creation=NSStackView(views:[button("New Project…",#selector(newProject)),button("New .tex…",#selector(newTex))]);creation.spacing=12;stack.addArrangedSubview(creation)
        let actions=NSStackView(views:[button("Open .tex…",#selector(openTex)),button("Open Project…",#selector(openProject)),button("User Guide",#selector(guide))]);actions.spacing=12;stack.addArrangedSubview(actions)
        removeRecentButton=button("Remove from Recents",#selector(removeRecent(_:)));removeRecentButton.controlSize = .small;removeRecentButton.isEnabled=false
        removeRecentButton.toolTip="Remove the selected entry from this list. Project files and settings are kept."
        renameRecentButton=button("Rename…",#selector(renameRecent(_:)));renameRecentButton.controlSize = .small;renameRecentButton.isEnabled=false
        renameRecentButton.toolTip="Change the display name in LaTeX Desk. Files and folders keep their names."
        let recentHeader=NSStackView(views:[label("Recent Projects",16,.semibold),NSView(),renameRecentButton,removeRecentButton]);recentHeader.distribution = .fill;stack.addArrangedSubview(recentHeader);recentHeader.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true
        let col=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("project"));col.title="Project";table.addTableColumn(col);table.headerView=nil;table.delegate=self;table.dataSource=self;table.rowHeight=55;table.target=self;table.doubleAction=#selector(openRecent);table.intercellSpacing=NSSize(width:0,height:5)
        let recentMenu=NSMenu();recentMenu.addItem(withTitle:"Rename…",action:#selector(renameRecent(_:)),keyEquivalent:"").target=self;recentMenu.addItem(withTitle:"Remove from Recents",action:#selector(removeRecent(_:)),keyEquivalent:"").target=self;table.menu=recentMenu
        let scroll=NSScrollView();scroll.documentView=table;scroll.hasVerticalScroller=true;scroll.borderType = .bezelBorder;scroll.translatesAutoresizingMaskIntoConstraints=false;stack.addArrangedSubview(scroll);scroll.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true;scroll.heightAnchor.constraint(greaterThanOrEqualToConstant:160).isActive=true
        let footer=NSStackView();footer.spacing=10;progress.style = .spinning;progress.controlSize = .small;progress.isDisplayedWhenStopped=false;footer.addArrangedSubview(progress);status.font=NSFont.systemFont(ofSize:12);status.textColor = .secondaryLabelColor;footer.addArrangedSubview(status);stack.addArrangedSubview(footer)
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { recents.count }
    func updateRecentActions(){
        let enabled = !busy && table.selectedRow >= 0 && table.selectedRow < recents.count
        removeRecentButton.isEnabled=enabled;renameRecentButton.isEnabled=enabled
    }
    func tableViewSelectionDidChange(_ notification: Notification) {updateRecentActions()}
    @objc func renameRecent(_ sender:Any?){
        let row = sender is NSMenuItem && table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard !busy,row>=0,row<recents.count,let root=recents[row]["root"] as? String else{return}
        let alert=NSAlert();alert.messageText="Rename Project";alert.informativeText="Choose a display name for LaTeX Desk. The actual file and folder names will stay the same."
        alert.addButton(withTitle:"Rename");alert.addButton(withTitle:"Cancel");alert.addButton(withTitle:"Use Folder Name")
        let field=NSTextField(string:recents[row]["name"] as? String ?? "");field.frame=NSRect(x:0,y:0,width:420,height:26);field.placeholderString="Project display name";field.setAccessibilityLabel("Project display name");alert.accessoryView=field;alert.window.initialFirstResponder=field
        busy=true;updateRecentActions()
        alert.beginSheetModal(for:window){answer in
            guard answer == .alertFirstButtonReturn || answer == .alertThirdButtonReturn else{self.finish();return}
            let name = answer == .alertThirdButtonReturn ? "" : field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            if answer == .alertFirstButtonReturn && name.isEmpty {self.finish();self.failure("Enter a display name, or choose Use Folder Name.");return}
            self.call(["rename-recent",root,name]){value in
                if let rows=value as? [[String:Any]] {self.recents=rows;self.table.reloadData();if let selected=rows.firstIndex(where:{$0["root"] as? String == root}){self.table.selectRowIndexes(IndexSet(integer:selected),byExtendingSelection:false)}}
                self.finish();if value != nil {self.status.stringValue="Display name updated. Files and folders are unchanged."}
            }
        }
    }
    @objc func removeRecent(_ sender:Any?){
        let row = sender is NSMenuItem ? table.clickedRow : table.selectedRow
        guard !busy,row>=0,row<recents.count,let root=recents[row]["root"] as? String else{return}
        busy=true;updateRecentActions()
        call(["remove-recent",root]){value in
            self.finish()
            if let rows=value as? [[String:Any]] {self.recents=rows;self.table.reloadData();self.table.deselectAll(nil);self.status.stringValue="Removed from Recents. Project files are kept."}
        }
    }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        let box=NSStackView();box.orientation = .vertical;box.alignment = .leading;box.spacing=4
        box.addArrangedSubview(label(recents[row]["name"] as? String ?? "Untitled",14,.medium))
        let path=label(recents[row]["root"] as? String ?? "",11);path.textColor = .secondaryLabelColor;path.lineBreakMode = .byTruncatingMiddle;box.addArrangedSubview(path);return box
    }
    @objc func openRecent(){
        let row=table.clickedRow
        if row>=0,let root=recents[row]["root"] as? String {
            let recent=recents[row]
            openPath(recent["input"] as? String ?? root,preferredRoot:root,rememberedMode:recent["mode"] as? String,rememberedConfig:recent["configurationKey"] as? String)
        }
    }
    @objc func openTex(){choose(folder:false)}
    @objc func openProject(){choose(folder:true)}
    @objc func newTex(){createDocument(project:false)}
    @objc func newProject(){createDocument(project:true)}
    func createDocument(project:Bool){
        if busy{return}
        let panel=NSSavePanel();panel.title=project ? "New LaTeX Project" : "New LaTeX Document"
        panel.prompt="Create";panel.nameFieldLabel=project ? "Project Name:" : "File Name:"
        panel.nameFieldStringValue=project ? "Untitled Paper" : "Untitled.tex";panel.canCreateDirectories=true
        panel.message=project ? "Create a new folder with a ready-to-write main.tex." : "Create a ready-to-write article in the selected folder."
        if !project {panel.allowedContentTypes=[UTType(filenameExtension:"tex") ?? .data]}
        let engine=NSPopUpButton(frame:NSRect(x:0,y:0,width:230,height:28))
        engine.addItems(withTitles:["pdfLaTeX","XeLaTeX","LuaLaTeX"])
        let options=NSStackView(views:[label("Engine:",13),engine]);options.spacing=10;panel.accessoryView=options
        panel.beginSheetModal(for:window){answer in
            guard answer == .OK,let url=panel.url else{return}
            self.busy=true;self.status.stringValue="Creating document…";self.progress.startAnimation(nil)
            self.call(["create",project ? "project" : "tex",url.path,["pdflatex","xelatex","lualatex"][engine.indexOfSelectedItem]]){value in
                self.finish()
                if let created=value as? [String:Any],let file=created["file"] as? String {self.openPath(file)}
            }
        }
    }
    func choose(folder:Bool){
        if busy{return};let panel=NSOpenPanel();panel.title=folder ? "Open a LaTeX project" : "Open a LaTeX document";panel.canChooseFiles=true;panel.canChooseDirectories=folder;panel.allowsMultipleSelection=false;panel.allowedContentTypes=[UTType(filenameExtension:folder ? "code-workspace" : "tex") ?? .data];panel.prompt="Open"
        panel.beginSheetModal(for:window){result in if result == .OK,let url=panel.url {self.openPath(url.path)}}
    }
    func call(_ args:[String], completion:@escaping(Any?)->Void){
        guard let app=code else { failure("VS Code is missing.\nInstall Visual Studio Code from code.visualstudio.com and move it into Applications.",url:"https://code.visualstudio.com/");completion(nil);return }
        let executable: URL
        do { executable = try VSCodeInstallation.executable(in: app) }
        catch { failure(error.localizedDescription,url:"https://code.visualstudio.com/");completion(nil);return }
        DispatchQueue.global(qos:.userInitiated).async {
            let p=Process();p.executableURL=executable;p.arguments=[self.resources+"/runtime/cli.cjs"]+args
            var env=ProcessInfo.processInfo.environment;env["ELECTRON_RUN_AS_NODE"]="1";env["LC_ALL"]="C";p.environment=env
            let out=Pipe();p.standardOutput=out;let err=Pipe();p.standardError=err
            do {try p.run();let data=out.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit();let json=try JSONSerialization.jsonObject(with:data) as? [String:Any]
                DispatchQueue.main.async {if json?["ok"] as? Bool == true {completion(json?["result"])}else{self.failure(json?["error"] as? String ?? "Could not start the local runtime.");completion(nil)}}
            }catch{DispatchQueue.main.async{self.failure(error.localizedDescription);completion(nil)}}
        }
    }
    func refreshRecents(){guard code != nil else{return};call(["recents"]){value in self.recents=value as? [[String:Any]] ?? [];self.table.reloadData()}}
    func openPath(_ input:String, preferredRoot:String?=nil, rememberedMode:String?=nil, rememberedConfig:String?=nil){
        if busy{return};busy=true;status.stringValue="Checking project…";progress.startAnimation(nil)
        call(["inspect",input]){value in
            guard let info=value as? [String:Any],let candidates=info["candidates"] as? [String],!candidates.isEmpty else{self.finish();return}
            let rememberedRoot=preferredRoot != nil && candidates.contains(preferredRoot!)
            var root=rememberedRoot ? preferredRoot! : candidates[0]
            let reuse=rememberedConfig != nil && rememberedConfig == info["configurationKey"] as? String
            if candidates.count>1 && !rememberedRoot {
                let alert=NSAlert();alert.messageText="Choose the main document";alert.informativeText="This folder contains multiple independent documents. Each gets its own window, cache and reading position.";alert.addButton(withTitle:"Open Document");alert.addButton(withTitle:"Cancel")
                let popup=NSPopUpButton(frame:NSRect(x:0,y:0,width:540,height:28));popup.addItems(withTitles:candidates);alert.accessoryView=popup
                if alert.runModal() != .alertFirstButtonReturn{self.finish();return};root=candidates[popup.indexOfSelectedItem]
            }
            let configs=info["configs"] as? [String] ?? []
            let other=info["workspaceFiles"] as? [String] ?? []
            if !other.isEmpty && info["workspace"] == nil && !reuse {
                let alert=NSAlert();alert.messageText="Existing workspace found";alert.informativeText="The project contains a VS Code workspace. Open that workspace to use its author settings, or continue with the selected TeX file. Original files will not be changed.";alert.addButton(withTitle:"Use Workspace");alert.addButton(withTitle:"Continue with TeX");alert.addButton(withTitle:"Cancel")
                let popup=NSPopUpButton(frame:NSRect(x:0,y:0,width:540,height:28));popup.addItems(withTitles:other);alert.accessoryView=popup
                let answer=alert.runModal();if answer == .alertFirstButtonReturn {self.finish();self.openPath(other[popup.indexOfSelectedItem],preferredRoot:root);return};if answer == .alertThirdButtonReturn {self.finish();return}
            }
            var mode=reuse ? (rememberedMode ?? "isolated") : "isolated"
            if !configs.isEmpty && !reuse {
                let alert=NSAlert();alert.messageText="Existing project configuration";alert.informativeText=configs.joined(separator:"\n")+"\n\nKeep Project Settings runs the author's recipe / latexmk settings, including their cache folders. Isolated Output keeps engine/package settings, builds in private app storage, and publishes files directly in output/. It disables latexmk publish hooks; custom recipes are not used. Neither option edits the configuration or manuscript.";alert.addButton(withTitle:"Keep Project Settings");alert.addButton(withTitle:"Use Isolated Output");alert.addButton(withTitle:"Cancel")
                let answer=alert.runModal();if answer == .alertThirdButtonReturn {self.finish();return};mode=answer == .alertFirstButtonReturn ? "existing" : "isolated"
            }
            self.call(["trust-status",root]){accepted in
                if accepted as? Bool != true {
                    let alert=NSAlert();alert.messageText="Trust this project?";alert.informativeText=root+"\n\nLaTeX compilation can run project recipes and latexmk configuration. Only trust projects whose authors you trust. This decision applies to this manuscript; VS Code Workspace Trust stays enabled.";alert.addButton(withTitle:"Trust Project and Open");alert.addButton(withTitle:"Cancel")
                    if alert.runModal() != .alertFirstButtonReturn{self.finish();return}
                }
                self.status.stringValue="Opening isolated writing environment…"
                self.call(["launch",input,root,mode,self.resources,"approved"]){value in
                    self.finish();if value != nil {self.status.stringValue="Opened. Trust only this project when VS Code asks.";self.refreshRecents()}
                }
            }
        }
    }
    func finish(){busy=false;updateRecentActions();progress.stopAnimation(nil);status.stringValue="Local writing · Local compilation"}
    func failure(_ message:String,url:String?=nil){
        let alert=NSAlert();alert.alertStyle = .warning;alert.messageText="LaTeX Desk needs attention";alert.informativeText=message;alert.addButton(withTitle:"OK")
        let link=url ?? (message.contains("MacTeX") ? "https://tug.org/mactex/" : nil)
        if link != nil{alert.addButton(withTitle:"Open Installation Page")}
        if alert.runModal() == .alertSecondButtonReturn,let link=link{NSWorkspace.shared.open(URL(string:link)!)}
    }
    @objc func guide(){NSWorkspace.shared.open(URL(fileURLWithPath:resources+"/USER_GUIDE.html"))}
    @objc func about(){let a=NSAlert();a.messageText="LaTeX Desk 0.4.0";a.informativeText="Local LaTeX writing with VS Code, LaTeX Workshop and MacTeX.\n\nThe launcher runs natively on Apple Silicon. Writing windows use VS Code and retain its menu and Dock identity.";a.runModal()}
}
@main
enum LaTeXDeskMain {
    static func main() {
        let app=NSApplication.shared
        let delegate=DeskApp()
        app.delegate=delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
