import AppKit

final class Board: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder:NSCoder) {fatalError()}
    var openFile:(URL)->Void={_ in}
    private func droppedFile(_ sender:NSDraggingInfo)->URL? {
        let options:[NSPasteboard.ReadingOptionKey:Any]=[.urlReadingFileURLsOnly:true]
        guard let urls=sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:options) as? [URL],
              urls.count==1,let url=urls.first,url.pathExtension.lowercased()=="ini" else{return nil}
        return url
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        droppedFile(sender) != nil ? .copy:[]
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        guard let file=droppedFile(sender) else{return false}
        DispatchQueue.main.async { [weak self] in self?.openFile(file) }
        return true
    }
    var model=Diagram()
    var action:(String)->Void = { _ in }
    var changed:()->Void = {}
    var selectedEdit="Edit0"
    var editor:NSTextField?
    var checked=false
    static let credit = "colorcard Mac复刻版"
    private(set) var status = Board.credit
    var courseShortcut = false { didSet {updateTrackingAreas(); needsDisplay=true} }
    let tools = Diagram.main.child("ToolBar1")!.children
    static let noteColors: [NSColor] = [NSColor(rgb:0xc0dcc0),.paper,.winFace,NSColor(rgb:0xc0c0c0),NSColor(rgb:0xa6caf0)]
    var fromPort:String? { didSet { needsDisplay=true } }
    private var downTool = ""
    private var drag: (id:String, point:NSPoint, origin:NSPoint)?
    private var moved=false
    private var singleClick: DispatchWorkItem?
    private var tracker:NSTrackingArea?
    private var hintTitle = ""
    private let started = Date()
    private var statusBox:NSRect { .init(x:0,y:bounds.height-19,width:bounds.width,height:19) }
    private var checkBox:NSRect { Diagram.all["CheckBox1"]!.frame }

    private var base:Int {model.toolbar ? 26:0}
    private let courseRect=NSRect(x:593,y:2,width:71,height:22)

    func notify(_ text:String?=nil) {
        status=text ?? Self.credit
        needsDisplay=true
    }
    private func toolAt(_ p:NSPoint) -> String? {
        guard model.toolbar, p.y<26 else {return nil}
        if courseShortcut && courseRect.contains(p) {return "course"}
        if checkBox.contains(p) {return "CheckBox1"}
        return tools.first(where:{$0.type=="TSpeedButton" && $0.frame.contains(p)})?.name
    }
    private func target(_ p:NSPoint) -> String? {
        guard p.y>=CGFloat(base),p.y<statusBox.minY else{return nil}
        for edit in Diagram.edits.reversed() where model.notes[edit] != nil && model.rect(edit).contains(p) {return edit}
        for id in model.visible.reversed() {
            guard model.rect(id).contains(p) else {continue}
            for port in Diagram.ports where port.hasPrefix(id) && model.rect(port).contains(p) {return port}
            return id
        }
        return nil
    }
    private func drawTools() {
        let bar=NSRect(x:0,y:0,width:bounds.width,height:26)
        NSColor(rgb:0xc8c8c8).setFill(); bar.fill()
        Win.edge(bar,.white,.gray3D)
        for tool in tools {
            let r=tool.frame
            if tool.type=="TToolButton" {
                Win.edge(NSRect(x:r.minX+2,y:3,width:2,height:20),.gray3D,.white)
                continue
            }
            let down=downTool==tool.name
            Win.box(r,down:down)
            if let glyph=Forms.image(tool.str("Glyph.Data")) {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect:r.insetBy(dx:1,dy:1)).addClip()
                let pos=NSPoint(x:floor(r.midX-glyph.size.width/2)+(down ? 1:0),y:floor(r.midY-glyph.size.height/2)+(down ? 1:0))
                Win.blit(glyph,NSRect(origin:pos,size:glyph.size))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        let check=NSRect(x:checkBox.minX,y:checkBox.minY,width:13,height:13)
        if courseShortcut {
            Win.box(courseRect,down:downTool=="course")
            Win.text("课程实验",in:courseRect,color:NSColor(rgb:0x183c7c),font:.systemFont(ofSize:12,weight:.semibold),center:true)
        }
        NSColor.white.setFill();check.fill()
        Win.edge(check,.gray3D,.white);Win.edge(check.insetBy(dx:1,dy:1),.black,.winFace)
        if checked {
            Win.line(.init(x:571,y:14),.init(x:574,y:17),color:.black,width:2)
            Win.line(.init(x:574,y:17),.init(x:578,y:11),color:.black,width:2)
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.white.setFill();bounds.fill()
        drawDiagram(in:bounds,topInset:base,bottomInset:19)
        if model.toolbar {drawTools()}
        NSColor(rgb:0xf0f0f0).setFill();statusBox.fill()
        Win.edge(statusBox.insetBy(dx:1,dy:1),.gray3D,.white)
        let duration = max(0,Int(Date().timeIntervalSince(started)))
        let font=NSFont(name:"Microsoft Sans Serif",size:11) ?? Win.font(11)
        let right = status == Self.credit ? "working time: \(duration/60):\(duration%60)" : status
        Win.text(Self.credit,in:NSRect(x:10,y:statusBox.minY,width:135,height:19),font:font)
        Win.text(right,in:NSRect(x:146,y:statusBox.minY,width:max(1,bounds.width-166),height:19),font:font)
        for i in [4,8,12] {
            let v=CGFloat(i)
            Win.line(.init(x:bounds.width-v,y:bounds.height-2),.init(x:bounds.width-2,y:bounds.height-v),color:.gray3D)
        }
    }
    func drawDiagram(in bounds:NSRect,topInset base:Int=0,bottomInset:Int=0) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:NSRect(x:0,y:base,width:Int(bounds.width),height:max(0,Int(bounds.height)-base-bottomInset))).addClip()
        for id in model.visible {
            if let n=Diagram.all[model.layer3.contains(id) ? "SWE":id] { Win.blit(Forms.image(n.str("Picture.Data")),model.rect(id)) }
            if !id.hasPrefix("PC") {
                for node in Diagram.controls where node.type=="TImage" && node.name.hasPrefix(id) && node.name != id && model.links[node.name]==nil && fromPort != node.name {
                    Win.blit(Forms.image(node.str("Picture.Data")),model.rect(node.name))
                }
            }
            if let label=Diagram.all[Diagram.label(id)] {
                var box = model.rect(label.name);box.size.width+=16
                let font=NSFont(name:"Arial",size:11) ?? Win.font(11)
                Win.text(label.str("Caption"),in:box,font:font)
            }
            if id=="PCA", let n=Diagram.all["TFTP"] {
                Win.text(n.str("Caption"),in:model.rect(n.name).insetBy(dx:-2,dy:0),color:NSColor(rgb:0x000080),font:NSFont(name:"Arial",size:11) ?? Win.font(11))
            }
            if id != "PCI", id.hasPrefix("PC"), model.displayIPs, let ip=model.config[id]?["ip"]?.split(separator:" ").first {
                var r=model.rect(Diagram.label(id)+"i")
                r.size.width=110
                Win.text(String(ip),in:r,color:NSColor(rgb:0x800000),font:Win.font(11))
            }
        }
        for (a,b) in model.links where a<b {
            Win.line(model.anchor(a),model.anchor(b),color:.red,width:2)
        }
        // The VCL paint handler brings the hosts to the front after drawing cables.
        for id in model.visible where id.hasPrefix("PC") && model.links[id] != nil {
            Win.blit(Forms.image(Diagram.all[id]!.str("Picture.Data")),model.rect(id))
        }
        if model.positions["PCI"] != nil,let ip=model.internetAddress {
            var r=model.rect("lpii");r.size.width=90
            Win.text(ip,in:r,font:Win.font(11))
        }
        if let port=fromPort {Win.edge(model.rect(port).insetBy(dx:-1,dy:-1),.red,.red)}
        for (key,note) in model.notes {
            let rect=model.rect(key)
            Self.noteColors[Int(note.color.magnitude % UInt(Self.noteColors.count))].setFill()
            rect.fill()
            if editor == nil || selectedEdit != key {Win.text(note.text,in:rect,font:Win.font(11))}
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    static func preview(_ diagram:Diagram) -> NSImage {
        let view=Board(frame:NSRect(x:0,y:0,width:792,height:528))
        view.model=diagram
        return NSImage(size:view.bounds.size,flipped:true) { rect in
            NSColor.white.setFill();rect.fill()
            view.drawDiagram(in:rect)
            return true
        }
    }
    func edit(_ name:String) {
        finishEditing()
        guard let note=model.notes[name] else {return}
        selectedEdit=name
        let field=NSTextField(frame:model.rect(name))
        field.isBordered=false;field.focusRingType = .none
        field.font=Win.font(11);field.textColor = .black;field.drawsBackground=false
        field.stringValue=note.text;field.delegate=self
        field.isAutomaticTextCompletionEnabled=false
        editor=field;addSubview(field)
        window?.makeFirstResponder(field);field.selectText(nil)
        needsDisplay=true
    }
    func finishEditing() {
        guard let field=editor else{return}
        editor=nil;field.delegate=nil
        if model.notes[selectedEdit]?.text != field.stringValue {
            model.notes[selectedEdit]?.text=field.stringValue;changed()
        }
        field.removeFromSuperview();needsDisplay=true
    }
    func controlTextDidEndEditing(_ obj:Notification) {
        finishEditing()
        window?.makeFirstResponder(self)
    }
    func controlTextDidChange(_ obj:Notification) {
        if let editor {model.notes[selectedEdit]?.text=editor.stringValue;changed()}
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker {removeTrackingArea(tracker)}
        let t=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInActiveApp,.mouseMoved,.mouseEnteredAndExited],owner:self)
        addTrackingArea(t);tracker=t
        removeAllToolTips()
        if model.toolbar {
            for tool in tools where tool.type=="TSpeedButton" {addToolTip(tool.frame,owner:self,userData:nil)}
            addToolTip(checkBox,owner:self,userData:nil)
            if courseShortcut {addToolTip(courseRect,owner:self,userData:nil)}
        }
    }
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point:NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        if courseShortcut && courseRect.contains(point) {return "课程实验 (⌘L)"}
        if checkBox.contains(point) {return "帮助方式"}
        return tools.first(where:{$0.frame.contains(point)})?.str("Hint") ?? ""
    }
    override func mouseMoved(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        var info=""
        if let target=toolAt(p) {info=target=="course" ? "课程实验 (⌘L)" : target=="CheckBox1" ? "帮助方式":tools.first(where:{$0.name==target})?.str("Hint") ?? ""}
        else if let item=target(p), Diagram.ports.contains(item) {
            info=CoursePlan.port(item)+(model.links[item].map{"   →   "+CoursePlan.port($0)} ?? "")
        }
        if hintTitle != info {
            hintTitle=info
            notify(info.isEmpty ? fromPort.map{$0+"   →"}:info)
        }
    }
    override func mouseExited(with event:NSEvent) {hintTitle="";notify(fromPort.map{$0+"   →"})}
    override func mouseDown(with e:NSEvent) {
        finishEditing();window?.makeFirstResponder(self)
        let p=convert(e.locationInWindow,from:nil)
        drag=nil;moved=false
        if let tool=toolAt(p) { downTool=tool;needsDisplay=true;return }
        guard let item=target(p) else {singleClick?.cancel();fromPort=nil;notify();return}
        if item.hasPrefix("Edit") {selectedEdit=item}
        if e.clickCount==2 {
            singleClick?.cancel()
            fromPort=nil
            if item.hasPrefix("Edit") {edit(item)}
            else if item.count==3 {action("open:"+item)}
            return
        }
        if item.count == 3 || item.hasPrefix("Edit") {
            drag=(item,p,model.rect(item).origin)
        } else if Diagram.ports.contains(item) {endpoint(item)}
    }
    override func mouseDragged(with e:NSEvent) {
        if !downTool.isEmpty {needsDisplay=true;return}
        guard let drag else {return}
        let p=convert(e.locationInWindow,from:nil)
        let dx=p.x-drag.point.x,dy=p.y-drag.point.y
        guard moved || abs(dx)+abs(dy)>3 else {return}
        moved=true;singleClick?.cancel()
        let rect=model.rect(drag.id)
        let x=max(0,min(bounds.width-rect.width,round(drag.origin.x+dx)))
        let above:CGFloat = drag.id.hasPrefix("Edit") || (drag.id.hasPrefix("PC") && drag.id != "PCA") ? 0:16
        let below:CGFloat = drag.id.hasPrefix("PC") && drag.id != "PCI" ? (model.displayIPs ? 30:16) : 0
        let y=max(CGFloat(base)+above,min(statusBox.minY-rect.height-below,round(drag.origin.y+dy)))
        model.positions[drag.id]=NSPoint(x:x,y:y)
        needsDisplay=true
    }
    override func mouseUp(with e:NSEvent) {
        defer {drag=nil;downTool="";needsDisplay=true}
        if !downTool.isEmpty {
            if downTool==toolAt(convert(e.locationInWindow,from:nil)) {action(downTool)}
            return
        }
        guard let drag else{return}
        if moved {moved=false;changed();return}
        if drag.id.hasPrefix("Edit") {edit(drag.id);return}
        if drag.id.hasPrefix("PC") {
            let item=drag.id
            if fromPort != nil { endpoint(item); return }
            // Wait for a potential double-click before changing a host's existing cable.
            if model.links[item] != nil {
                let click=DispatchWorkItem { [weak self] in self?.endpoint(item) }
                singleClick=click;DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval,execute:click)
            } else { endpoint(item) }
        }
    }
    override func rightMouseDown(with e:NSEvent) {
        cancelInput()
        guard let item=target(convert(e.locationInWindow,from:nil)) else {return}
        action("delete:"+Diagram.group(item))
    }
    override func keyDown(with e:NSEvent) {
        if e.keyCode==53 {cancelInput();notify();return}
        super.keyDown(with:e)
    }
    func endpoint(_ port:String) {
        singleClick?.cancel();singleClick=nil
        if let first=fromPort {
            fromPort=nil
            if first==port {notify();return}
            guard model.connect(first,port) else {fromPort=first;notify("接法不对！不能与自己相接!");NSSound.beep();return}
            notify(first+"   →   "+port)
        } else if model.links[port] != nil {
            model.disconnect(port);notify()
        } else if port.hasPrefix("PC") && port != "PCI" {
            notify("请先单击交换机或路由器端口，再单击主机");return
        } else {fromPort=port;notify(port+"   →");return}
        changed()
    }
    func cancelInput() {
        if moved && drag != nil {changed()}
        singleClick?.cancel();finishEditing();fromPort=nil;drag=nil;moved=false;downTool=""
    }
}
