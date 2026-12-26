import AppKit
import UniformTypeIdentifiers

@main
final class RouteSim: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let board=Board(frame:.zero)
    lazy var chrome=ClassicFrame(board:board)
    let help=ClassicHelp()
    var mainWindow:ClassicWindow!
    var engine=ClassicCLI()
    var consoles=[String:DeviceTerminal]()
    var routine:Timer?
    var storage:URL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RouteSimClassic")
    var workingFolder:URL?
    var lastExercise:String?
    var documentURL:URL?
    private var priorSession:(diagram:Data,startup:Data?)?
    var unsaved=false
    var courseWindow:CourseWindow?
    var selectedUnit:Int?
    var dirty=false
    private static var retained:RouteSim?
    static func main() {
        let app=NSApplication.shared
        #if COURSE_TEST
        app.setActivationPolicy(.prohibited)
        #else
        app.setActivationPolicy(.regular)
        #endif
        app.appearance=NSAppearance(named:.aqua)
        let controller=RouteSim()
        retained=controller
        app.delegate=controller
        app.run()
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard Forms.all["main"] != nil else { message("缺少原始窗体资源。");NSApp.terminate(nil);return }
        if let folder=ProcessInfo.processInfo.environment["ROUTESIM_TEST_FOLDER"] { storage=URL(fileURLWithPath:folder) }
        if Diagram.main.flag("OpenEdition"), ProcessInfo.processInfo.environment["ROUTESIM_TEST_FOLDER"]==nil {
            storage=storage.deletingLastPathComponent().appendingPathComponent("RouteSimClassicOpen")
        }
        if let data=try? Data(contentsOf:storage.appendingPathComponent("simb.ini")) {
            priorSession=(data,try? Data(contentsOf:storage.appendingPathComponent("sims.ini")))
        }
        if let icon=ClassicFrame.icon { NSApp.applicationIconImage=icon }
        mainWindow=ClassicWindow(contentRect:chrome.bounds,styleMask:[.borderless,.miniaturizable,.closable,.resizable],backing:.buffered,defer:false)
        mainWindow.title=chrome.titleText
        mainWindow.isReleasedWhenClosed=false
        mainWindow.hasShadow=true
        mainWindow.minSize=NSSize(width:764,height:515)
        mainWindow.contentView=chrome;mainWindow.delegate=self
        mainWindow.acceptsMouseMovedEvents=true
        board.openFile={ [weak self] file in self?.load(file) }
        board.action={ [weak self] key in self?.dispatch(key) }
        chrome.action=board.action
        board.changed={ [weak self] in self?.modelChanged() }
        engine.learning=true
        engine.config=board.model.config
        board.courseShortcut=UserDefaults.standard.bool(forKey:"courseShortcut")
        installMenu()
        mainWindow.center()
        #if COURSE_TEST
        mainWindow.alphaValue=0
        DispatchQueue.main.async {self.testCourse()}
        return
        #else
        mainWindow.makeKeyAndOrderFront(nil)
        mainWindow.makeFirstResponder(board)
        routine=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
            guard let self else {return}
            board.setNeedsDisplay(NSRect(x:0,y:board.bounds.height-19,width:board.bounds.width,height:19))
            if dirty { backup() }
        }
        NSApp.activate(ignoringOtherApps:true)
        if let file=documentURL { load(file) }
        #if PREVIEW
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { self.capture() }
        #else
        if documentURL == nil && UserDefaults.standard.bool(forKey:"showCourseAtLaunch") {showCourse(nil)}
        #endif
        #endif
    }
    func installMenu() {
        let bar=NSMenu()
        func root(_ title:String,_ menu:NSMenu) {
            let item=NSMenuItem(title:title,action:nil,keyEquivalent:"");bar.addItem(item);item.submenu=menu
        }
        let app=NSMenu(title:"RouteSim Classic")
        app.addItem(withTitle:"关于 RouteSim Classic",action:#selector(about(_:)),keyEquivalent:"").target=self
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏 RouteSim Classic",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出 RouteSim Classic",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        root("RouteSim Classic",app)
        let lessons=NSMenu(title:"课程实验")
        lessons.addItem(withTitle:"通信与网络基础 · 14 个实验",action:#selector(showCourse(_:)),keyEquivalent:"l").target=self
        for (key,label) in [("courseShortcut","在经典工具栏显示课程按钮"),("showCourseAtLaunch","启动时打开课程实验")] {
            let item=lessons.addItem(withTitle:label,action:#selector(preference(_:)),keyEquivalent:"")
            item.representedObject=key;item.target=self
            item.state=UserDefaults.standard.bool(forKey:key) ? .on:.off
        }
        lessons.addItem(.separator())
        let capture=lessons.addItem(withTitle:"保存当前窗口截图…",action:#selector(captureReport(_:)),keyEquivalent:"s")
        capture.target=self;capture.keyEquivalentModifierMask=[.command,.shift]
        installBook(in:lessons)
        root("课程实验",lessons)
        for node in chrome.menus {
            let menu=chrome.makeMenu(node)
            let title=node.str("Caption").split(separator:"(").first.map {String($0).trimmingCharacters(in:.whitespaces)} ?? ""
            menu.title=title
            if node.name=="N1" {
                for item in menu.items {
                    let key=item.representedObject as? String ?? ""
                    if key=="N3" {item.keyEquivalent="o"}
                    if key=="N4" {item.keyEquivalent="s"}
                }
            }
            if node.name=="N21" && !node.children.contains(where:{$0.name=="N211"}) {
                let extra=menu.addItem(withTitle:"实验 21–28",action:#selector(chrome.chosen(_:)),keyEquivalent:"")
                extra.target=chrome;extra.representedObject="N211"
            }
            if node.name=="N22" {
                menu.addItem(.separator())
                for (label,key) in [("编辑作业与评分标准…","examEditor"),("接收与复核作业…","examInbox")] {
                    let item=menu.addItem(withTitle:label,action:#selector(chrome.chosen(_:)),keyEquivalent:"")
                    item.target=chrome;item.representedObject=key
                }
            }
            if node.name=="N1" {
                menu.addItem(.separator())
                menu.addItem(withTitle:"打印…",action:#selector(printCurrent(_:)),keyEquivalent:"p").target=self
            }
            root(title,menu)
        }
        let edit=NSMenu(title:"编辑")
        for (title,sel,key) in [("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a"),("关闭窗口","performClose:","w")] {
            edit.addItem(withTitle:title,action:NSSelectorFromString(sel),keyEquivalent:key)
        }
        let find=edit.addItem(withTitle:"查找…",action:#selector(NSTextView.performFindPanelAction(_:)),keyEquivalent:"f")
        find.tag=Int(NSFindPanelAction.showFindPanel.rawValue)
        root("编辑",edit)
        let windows=NSMenu(title:"窗口")
        windows.addItem(withTitle:"显示拓扑",action:#selector(raiseBoard(_:)),keyEquivalent:"1").target=self
        windows.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        windows.addItem(.separator())
        root("窗口",windows);NSApp.windowsMenu=windows
        NSApp.mainMenu=bar
    }
    @objc private func preference(_ sender:NSMenuItem) {
        guard let key=sender.representedObject as? String else{return}
        let enabled=sender.state != .on
        UserDefaults.standard.set(enabled,forKey:key);sender.state=enabled ? .on:.off
        if key=="courseShortcut" {board.courseShortcut=enabled}
    }
    @objc private func about(_ sender:Any?) {
        let version=Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "开发版"
        let alert=NSAlert()
        alert.messageText="RouteSim Classic  "+version
        alert.informativeText=Board.credit+"\n\nSwift / AppKit 离线网络实验模拟器\n⌘L　课程实验　　⌘1　拓扑\n⇧⌘S　导出截图　⌘P　打印\n\n独立实现，未接入原版授权与教师服务。"
        alert.runModal()
    }
    @objc private func raiseBoard(_ sender:Any?) {mainWindow.makeKeyAndOrderFront(nil)}
    @objc private func printCurrent(_ sender:Any?) {
        guard let current=NSApp.keyWindow ?? mainWindow,let view=current.contentView else{return}
        if let text=current.firstResponder as? NSTextView, !text.isFieldEditor {
            text.printView(sender)
            return
        }
        let info=NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = .landscape
        info.horizontalPagination = .fit;info.verticalPagination = .fit
        NSPrintOperation(view:view,printInfo:info).run()
    }
    func application(_ sender:NSApplication,openFile filename:String) -> Bool {
        let url=URL(fileURLWithPath:filename)
        if mainWindow != nil { load(url) } else { documentURL=url }
        return true
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool {
        // Reopening an already visible app must leave the current terminal in front.
        if !hasVisibleWindows {
            if mainWindow?.isMiniaturized==true { mainWindow.deminiaturize(nil) }
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return false
    }
    func windowShouldClose(_ sender:NSWindow)->Bool { NSApp.terminate(nil);return false }
    func applicationWillTerminate(_ notification:Notification) { board.finishEditing();if dirty {backup()} }
    @discardableResult func message(_ text:String,confirm:Bool=false)->Bool {
        let a=NSAlert();a.messageText=text;a.addButton(withTitle:"确定")
        if confirm {a.addButton(withTitle:"取消")}
        return a.runModal() == .alertFirstButtonReturn
    }
    func error(_ e:Error) { NSAlert(error:e).runModal() }
    func modelChanged() {
        engine.config=board.model.config;engine.links=board.model.links
        board.model.config=engine.config
        board.needsDisplay=true;dirty=true;unsaved=true
    }
    func cliChanged() {
        board.model.config=engine.config
        board.needsDisplay=true;dirty=true;unsaved=true
    }
    func backup() {
        do {
            try FileManager.default.createDirectory(at:storage,withIntermediateDirectories:true)
            try currentDocument().write(to:storage.appendingPathComponent("simb.ini"),options:.atomic)
            try ClassicFile.write(engine.startup).write(to:storage.appendingPathComponent("sims.ini"),options:.atomic)
            dirty=false
        } catch {board.notify("上次操作保存失败。"+error.localizedDescription)}
    }
    func reset(_ model:Diagram) {
        board.cancelInput()
        for terminal in consoles.values {terminal.close()}
        consoles.removeAll()
        let learning=engine.learning
        engine=ClassicCLI();engine.learning=learning
        board.model=model;board.updateTrackingAreas()
        SessionArchive.decode(model.archive)?.restore(engine)
        board.model.archive=nil
        modelChanged()
    }
    func load(_ file:URL, snapshot:(diagram:Data,startup:Data?)?=nil) {
        do {
            if snapshot==nil {
                let values=try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
                guard values.isRegularFile==true, (values.fileSize ?? Int.max)<16_777_216 else {throw ClassicFile.ReadError.invalid}
            }
            let diagram=try Diagram(data:snapshot?.diagram ?? Data(contentsOf:file))
            board.finishEditing()
            if unsaved && !message("装入文件会替换当前网络结构和配置，继续吗？",confirm:true) {return}
            reset(diagram)
            unsaved=false
            if let snapshot {
                if diagram.archive==nil,let data=snapshot.startup,let startup=try? ClassicFile.read(data) {engine.startup=startup}
                documentURL=nil
            } else {
                documentURL=file;workingFolder=file.deletingLastPathComponent()
            }
            lastExercise=nil
            board.notify(snapshot==nil ? "  "+file.lastPathComponent:"  上次操作")
            let maxX=diagram.positions.keys.map {diagram.rect($0).maxX}.max() ?? 0
            let maxY=diagram.positions.keys.map {diagram.rect($0).maxY}.max() ?? 0
            if let available=mainWindow.screen?.visibleFrame {
                mainWindow.setContentSize(NSSize(width:min(available.width,max(chrome.bounds.width,maxX+12)),height:min(available.height,max(chrome.bounds.height,maxY+95))))
            }
            #if !COURSE_TEST
            mainWindow.makeKeyAndOrderFront(nil)
            #endif
        } catch {self.error(error)}
    }
    func chooseFile() {
        let panel=NSOpenPanel();panel.title="装入文件"
        panel.directoryURL=workingFolder
        if panel.runModal() == .OK, let url=panel.url {load(url)}
    }
    func save() {
        let panel=NSSavePanel();panel.title="保存文件";panel.directoryURL=workingFolder
        panel.nameFieldStringValue=documentURL?.lastPathComponent ?? "network.ini"
        if panel.runModal() == .OK,let url=panel.url {
            do {
                try currentDocument().write(to:url,options:.atomic)
                documentURL=url;workingFolder=url.deletingLastPathComponent()
                unsaved=false;backup();board.notify("  "+url.lastPathComponent)
            } catch {self.error(error)}
        }
    }
    func openDevice(_ id:String) {
        guard board.model.visible.contains(id) else{return}
        if id=="PCI" { editInternet();return }
        let terminal=terminalFor(id)
        terminal.makeKeyAndOrderFront(nil);terminal.makeFirstResponder(terminal.console)
    }
    private func editInternet() {
        let alert=NSAlert()
        alert.messageText="接入互联网";alert.informativeText="input ipaddress"
        let field=NSTextField(string:board.model.internetAddress ?? "133.0.0.2")
        field.frame=NSRect(x:0,y:0,width:240,height:24)
        alert.accessoryView=field;alert.window.initialFirstResponder=field
        alert.addButton(withTitle:"确定");alert.addButton(withTitle:"取消")
        while alert.runModal() == .alertFirstButtonReturn {
            let value=field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            let octets=value.split(separator:".",omittingEmptySubsequences:false)
            if octets.count==4 && octets.allSatisfy({UInt8($0).map {String($0)} == String($0)}) {
                board.model.internetAddress=value;modelChanged();return
            }
            alert.informativeText="ip address input error!"
        }
    }
    func add(_ ids:[String]) {
        guard let id=ids.first(where:{board.model.positions[$0]==nil}) else {board.notify("　添加完毕！　");return}
        board.model.add(id);modelChanged()
        if id.hasPrefix("Edit") {board.edit(id)}
    }
    func dispatch(_ name:String) {
        board.cancelInput()
        if name.hasPrefix("open:") {openDevice(String(name.dropFirst(5)));return}
        if name.hasPrefix("delete:") {
            let id=String(name.dropFirst(7))
            guard id.hasPrefix("Edit") || message("删掉该设备吗?",confirm:true) else {return}
            consoles.removeValue(forKey:id)?.close();engine.resetSession(id)
            board.model.remove(id);modelChanged();return
        }
        let aliases=["SpeedButton1":"N3","SpeedButton2":"N4","SpeedButton3":"N8","SpeedButton4":"N9","SpeedButton5":"PC1","SpeedButton6":"N20","SpeedButton7":"N24","SpeedButton8":"N23","SpeedButton9":"N12","SpeedButton10":"N11","SpeedButton11":"N19","SpeedButton12":"N41","SpeedButton13":"N6","SpeedButton14":"N5","SpeedButton15":"N18","SpeedButton16":"N27","SpeedButton19":"N210"]
        let key=aliases[name] ?? name
        let edits=Diagram.edits
        switch key {
        case "course":showCourse(nil)
        case "N2":
            if message("真的要清空网络结构图吗？",confirm:true) {reset(Diagram());documentURL=nil;lastExercise=nil;board.notify()}
        case "N16":
            if message("要删除配置文件吗？",confirm:true) {
                var model=board.model;model.config=ClassicFile.base;model.archive=nil;reset(model)
            }
        case "N5":
            let file=storage.appendingPathComponent("simb.ini")
            if let priorSession {load(file,snapshot:priorSession)} else {_=message("尚无上次操作。")}
        case "N3":chooseFile()
        case "N4":save()
        case "N6":NSApp.terminate(nil)
        case "N8":add(Array("ABCDEFG").map{"RO"+String($0)})
        case "N9":add(Array("ABCDEF").map{"SW"+String($0)})
        case "N43":add(["SWE","SWF"])
        case "PC1":add(Array("ABCDEFGH").map{"PC"+String($0)})
        case "N33":if board.model.positions["ROG"]==nil {add(["ROG"])}
        case "Internet1":add(["PCI"])
        case "N10":
            for id in Diagram.devices+edits {board.model.add(id)}
            modelChanged()
        case "N20":add(edits)
        case "N23","N24","SpeedButton17","SpeedButton18":
            let target=board.selectedEdit
            guard var note=board.model.notes[target] else {board.notify("请先选择注释");return}
            if key=="SpeedButton17" {board.model.remove(target)}
            else {
                if key=="SpeedButton18" {note.color=(Int(note.color.magnitude%UInt(Board.noteColors.count))+1)%Board.noteColors.count}
                else {note.width=min(750,max(20,note.width+(key=="N23" ? 8:-8)))}
                board.model.notes[target]=note
            }
            modelChanged()
        case "N12":help.show("Form2",text:configuration())
        case "helpip1","helpip2":board.model.displayIPs=key=="helpip1";modelChanged()
        case "N26","N27":board.model.toolbar=key=="N26";board.updateTrackingAreas();modelChanged()
        case "N11":help.show("Form22")
        case "N210":help.show("Form23")
        case "SpeedButton20","N211":help.show("Form24")
        case "N19":help.show("Form21")
        case "N42":help.show("Form9")
        case "N41":help.show("Form8",page:2)
        case "N17":help.show("Form99",title:"常见错误")
        case "N18":about(nil)
        case "CheckBox1":
            board.checked.toggle();engine.learning = !board.checked
            let mode=board.checked ? "仿真方式帮助":"学习方式帮助"
            chrome.titleText=ClassicFrame.welcome+"       "+mode
            mainWindow.title=chrome.titleText;chrome.needsDisplay=true;board.notify("　"+mode+"！")
        case "N14","N15","aa1","N39","N32","examEditor","examInbox":exercise(key)
        default:break
        }
    }
}
