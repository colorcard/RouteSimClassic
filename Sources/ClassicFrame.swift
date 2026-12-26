import AppKit

extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    static let winFace = NSColor(rgb: 0xf0f0f0)
    static let paper = NSColor(rgb: 0xffffe1)
    static let gray3D = NSColor(rgb: 0x808080)
}

enum Win {
    static func font(_ size: CGFloat = 12, bold: Bool = false) -> NSFont {
        NSFont(name: bold ? "STHeitiSC-Medium" : "SimSong", size:size) ?? NSFont.systemFont(ofSize:size,weight:bold ? .bold:.regular)
    }
    static func text(_ text: String, in rect: NSRect, color: NSColor = .black, font: NSFont = font(), center: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byClipping
        p.alignment = center ? .center : .left
        let attributes: [NSAttributedString.Key:Any] = [.foregroundColor:color,.font:font,.paragraphStyle:p]
        let height = ceil((text as NSString).size(withAttributes:attributes).height)
        (text as NSString).draw(in:NSRect(x:rect.minX,y:rect.midY - height/2,width:rect.width,height:height+1),withAttributes:attributes)
    }
    static func line(_ from: NSPoint, _ to: NSPoint, color: NSColor, width:CGFloat=1) {
        let path=NSBezierPath()
        path.move(to:from); path.line(to:to)
        path.lineWidth=width; color.setStroke(); path.stroke()
    }
    static func edge(_ rect: NSRect, _ top: NSColor, _ bottom: NSColor) {
        top.setFill()
        NSRect(x:rect.minX,y:rect.minY,width:rect.width,height:1).fill()
        NSRect(x:rect.minX,y:rect.minY,width:1,height:rect.height).fill()
        bottom.setFill()
        NSRect(x:rect.minX,y:rect.maxY-1,width:rect.width,height:1).fill()
        NSRect(x:rect.maxX-1,y:rect.minY,width:1,height:rect.height).fill()
    }
    static func box(_ rect:NSRect, down:Bool=false) {
        NSColor.winFace.setFill(); rect.fill()
        edge(rect,down ? .gray3D : .white,down ? .white : NSColor(rgb:0x404040))
        edge(rect.insetBy(dx:1,dy:1),down ? .black:.winFace,down ? .winFace:.gray3D)
    }
    static func blit(_ image: NSImage?, _ rect: NSRect) {
        image?.draw(in:rect, from:.zero, operation:.sourceOver, fraction:1, respectFlipped:true, hints:[.interpolation: NSImageInterpolation.none.rawValue])
    }
}

final class ClassicWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var previous: NSRect?
    override func zoom(_ sender: Any?) {
        if let old = previous { setFrame(old,display:true); previous=nil }
        else if let screen { previous=frame;setFrame(screen.visibleFrame, display:true) }
    }
}

final class ClassicFrame: NSView {
    override var isFlipped: Bool { true }
    let board: Board
    let menus = Diagram.main.child("MainMenu1")!.children
    var action: (String)->Void = { _ in }
    private var activeMenu: Int?
    private var drop: DropList?
    private var hot = -1
    static let icon = Forms.image("app.png")
    static let programName="RouteSim Classic"
    static let welcome=programName+"      * 网络实验模拟器 *"
    var titleText = ClassicFrame.welcome
    private var buttons: [NSRect] {
        [NSRect(x:bounds.width-57,y:6,width:16,height:21),NSRect(x:bounds.width-41,y:6,width:16,height:21),NSRect(x:bounds.width-23,y:6,width:16,height:21)]
    }
    private var menuRects: [NSRect] {
        var x:CGFloat=4
        return [80, 78, 76, 77, 73, 75, 68].map { length in
            let width = CGFloat(length)
            defer {x+=width}
            return NSRect(x:x,y:29,width:width,height:20)
        }
    }

    init(board:Board) {
        self.board=board
        super.init(frame:NSRect(x:0,y:0,width:800,height:600))
        board.frame=NSRect(x:4,y:49,width:792,height:547)
        board.autoresizingMask = [.width,.height]
        addSubview(board)
        for name in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self,selector:#selector(refresh),name:name,object:nil)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func refresh() {
        if window?.isKeyWindow == false { closeMenu() }
        needsDisplay=true
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.winFace.setFill();bounds.fill()
        Win.edge(bounds,.winFace,NSColor(rgb:0x404040))
        Win.edge(bounds.insetBy(dx:1,dy:1),.white,.gray3D)
        let focus = window?.isKeyWindow ?? true
        let title = NSRect(x:4,y:4,width:bounds.width-8,height:25)
        NSColor(rgb:focus ? 0x3399ff : 0xbfcddc).setFill(); title.fill()
        NSColor.white.setFill();NSRect(x:4,y:29,width:bounds.width-8,height:20).fill()
        Win.blit(Self.icon,NSRect(x:5,y:8,width:16,height:16))
        Win.text(Self.programName,in:NSRect(x:24,y:4,width:164,height:25),font:NSFont(name:"Microsoft Sans Serif",size:12) ?? Win.font(12))
        Win.text(String(titleText.drop(while:{$0 != "*"})),in:NSRect(x:194,y:4,width:title.width-260,height:25),font:Win.font(13))
        for (n,rect) in buttons.enumerated() {
            Win.box(rect,down:hot==n)
            let r=rect.offsetBy(dx:hot==n ? 1:0,dy:hot==n ? 1:0)
            NSColor.black.setFill()
            switch n {
            case 0: NSRect(x:r.minX+4,y:r.maxY-5,width:7,height:2).fill()
            case 1:
                Win.edge(r.insetBy(dx:3,dy:5),.black,.black)
                NSRect(x:r.minX+3,y:r.minY+6,width:10,height:1).fill()
            default:
                for i in 0..<8 {
                    NSRect(x:r.minX+3+CGFloat(i),y:r.minY+6+CGFloat(i),width:2,height:1).fill()
                    NSRect(x:r.minX+10-CGFloat(i),y:r.minY+6+CGFloat(i),width:2,height:1).fill()
                }
            }
        }
        for (i,r) in menuRects.enumerated() {
            if activeMenu == i { NSColor(rgb:0x3399ff).setFill();r.fill() }
            Win.text(menus[i].str("Caption").replacingOccurrences(of:"&",with:"").trimmingCharacters(in:.whitespaces),in:r,color:activeMenu == i ? .white:.black,font:Win.font(11),center:true)
        }
    }
    override func mouseDown(with e:NSEvent) {
        window?.makeFirstResponder(board)
        let p=convert(e.locationInWindow,from:nil)
        if let i=buttons.firstIndex(where:{$0.contains(p)}) {
            hot=i;needsDisplay=true;return
        }
        if p.y<29 {
            if e.clickCount==2 { window?.zoom(nil) }
            else { window?.performDrag(with:e) }
        } else if let i=menuRects.firstIndex(where:{$0.contains(p)}) { pop(i) }
    }
    override func mouseDragged(with e:NSEvent) {
        guard hot<0 else{return}
        drop?.mouseMoved(with:e)
    }
    override func mouseUp(with e:NSEvent) {
        if hot<0,let drop,convert(e.locationInWindow,from:nil).y>=49 {
            drop.mouseDown(with:e)
            return
        }
        let p=convert(e.locationInWindow,from:nil)
        defer {hot = -1; needsDisplay=true}
        guard hot>=0,buttons[hot].contains(p) else {return}
        switch hot {
        case 0: window?.miniaturize(nil)
        case 1: window?.zoom(nil)
        default:action("N6")
        }
    }
    func pop(_ i:Int) {
        let node=menus[i]
        if node.children.isEmpty {closeMenu();action(node.name);return}
        if activeMenu==i {return}
        drop?.removeFromSuperview()
        activeMenu=i;needsDisplay=true
        let v=DropList(frame:bounds)
        v.parentFrame=self;v.autoresizingMask=[.width,.height]
        v.set(node,at:menuRects[i].minX)
        addSubview(v);drop=v;window?.makeFirstResponder(v)
    }
    func closeMenu() {
        guard drop != nil else {return}
        drop?.removeFromSuperview();drop=nil;activeMenu=nil;needsDisplay=true
        window?.makeFirstResponder(board)
    }
    func select(_ key:String) {closeMenu();action(key)}
    func hover(_ p:NSPoint, click:Bool) {
        if let i=menuRects.firstIndex(where:{$0.contains(p)}) {
            if click && activeMenu==i {closeMenu()}
            else if click || !menus[i].children.isEmpty {pop(i)}
        } else if click {closeMenu()}
    }
    func nextMenu(_ step:Int) {
        var i=activeMenu ?? 0
        repeat {i=(i+menus.count+step)%menus.count} while menus[i].children.isEmpty
        pop(i)
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.keyCode==109 && event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty {
            if activeMenu==nil {pop(0)} else {closeMenu()}
            return true
        }
        if event.modifierFlags.intersection([.command,.control,.option]) == .option,let raw=event.charactersIgnoringModifiers?.lowercased(),
           let i=["f","a","v","p","s","e","h"].firstIndex(of:raw) {
            pop(i);return true
        }
        return super.performKeyEquivalent(with:event)
    }
    func makeMenu(_ node:FormNode) -> NSMenu {
        let result=NSMenu(title:node.str("Caption"))
        result.font=Win.font(13)
        for entry in (node.children.isEmpty ? [node] : node.children) {
            let title=entry.str("Caption").replacingOccurrences(of:"&",with:"").trimmingCharacters(in:.whitespaces)
            if title=="-" { result.addItem(.separator());continue }
            let item=NSMenuItem(title:title, action:#selector(chosen(_:)),keyEquivalent:"")
            item.representedObject=entry.name; item.target=self
            result.addItem(item)
        }
        return result
    }
    @objc func chosen(_ sender:NSMenuItem) { if let key=sender.representedObject as? String {action(key)} }
}

/// The seven original menus are also mirrored in the macOS menu bar.
private final class DropList:NSView {
    override var isFlipped:Bool {true}
    override var acceptsFirstResponder:Bool {true}
    override var isOpaque:Bool {false}
    weak var parentFrame:ClassicFrame?
    private var entries:[FormNode]=[]
    private var areas:[NSRect]=[]
    private var panel=NSRect.zero
    private var selected:Int?
    func set(_ node:FormNode, at x:CGFloat) {
        entries=node.children
        let width=max(135,entries.map{ceil(($0.str("Caption") as NSString).size(withAttributes:[.font:Win.font(12)]).width)+43}.max() ?? 100)
        var y:CGFloat=52
        for row in entries {
            let h:CGFloat=row.str("Caption")=="-" ? 8:21
            areas.append(NSRect(x:x+3,y:y,width:width-6,height:h))
            y+=h
        }
        panel=NSRect(x:x,y:49,width:width,height:y-46)
        addTrackingArea(NSTrackingArea(rect:bounds,options:[.activeInKeyWindow,.mouseMoved,.inVisibleRect],owner:self))
    }
    override func draw(_ rect:NSRect) {
        NSColor.black.withAlphaComponent(0.17).setFill()
        panel.offsetBy(dx:3,dy:3).fill()
        Win.box(panel)
        for (i,row) in entries.enumerated() {
            let r=areas[i],title=row.str("Caption")
            if title=="-" {
                Win.edge(NSRect(x:r.minX+2,y:r.midY,width:r.width-4,height:2),.gray3D,.white)
            } else {
                if selected==i {NSColor(rgb:0x3399ff).setFill();r.fill()}
                Win.text(title,in:r.insetBy(dx:18,dy:0),color:selected==i ? .white:.black,font:Win.font(12))
            }
        }
    }
    override func mouseMoved(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        if !panel.contains(p) {parentFrame?.hover(p,click:false)}
        selected=areas.indices.first(where:{areas[$0].contains(p) && entries[$0].str("Caption") != "-"})
        needsDisplay=true
    }
    override func mouseDown(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        if let i=areas.indices.first(where:{areas[$0].contains(p)}) {
            if entries[i].str("Caption") != "-" {parentFrame?.select(entries[i].name)}
        } else {parentFrame?.hover(p,click:true)}
    }
    override func keyDown(with event:NSEvent) {
        switch event.keyCode {
        case 53: parentFrame?.closeMenu()
        case 123,124:parentFrame?.nextMenu(event.keyCode==123 ? -1:1)
        case 36,76:if let i=selected {parentFrame?.select(entries[i].name)}
        case 125,126:
            let step=event.keyCode==125 ? 1:-1
            var i=selected ?? (step>0 ? -1:0)
            repeat {i=(i+entries.count+step)%entries.count} while entries[i].str("Caption")=="-"
            selected=i;needsDisplay=true
        default: break
        }
    }
}
