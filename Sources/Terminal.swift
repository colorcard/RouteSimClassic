import AppKit

/// The old program used a single multiline memo for both the prompt and the output.
final class DeviceTerminal: ChildWindow {
    let console: ConsoleText
    let device:String
    init(device id:String, engine:ClassicCLI, changed:@escaping () -> Void) {
        self.device=id
        let pc=id.hasPrefix("PC"), sw=id.hasPrefix("SW")
        let form = Forms.all[pc ? "Form13":sw ? "Form7":"Form1"]!
        let memo = form.child("Memo1")!
        let frame=NSRect(origin:.zero,size:memo.frame.size)
        console=ConsoleText(frame: frame)
        super.init(clientRect: frame, minimum: NSSize(width: 300, height: 170))
        title=pc ? (id=="PCI" ? "接入互联网":id) : (id=="ROG" ? "PIX525":(sw ? "Switch":"Router")+String(id.suffix(1)))
        let scroll=NSScrollView(frame:frame)
        scroll.hasVerticalScroller=true;scroll.autohidesScrollers=false
        scroll.borderType = .bezelBorder
        scroll.scrollerStyle = .legacy
        let color=NSColor(rgb:pc ? 0x000000 : (sw ? 0xa6caf0 : 0xc0dcc0))
        console.backgroundColor=color
        console.textColor=pc ? .white:.black
        console.insertionPointColor=pc ? .white:.black
        console.font=NSFont(name:"SimSong",size:CGFloat(abs(memo.int("Font.Height",-13)))) ?? .monospacedSystemFont(ofSize:13,weight:.medium)
        console.isRichText=false;console.isEditable=false;console.isSelectable=true
        console.isAutomaticQuoteSubstitutionEnabled=false
        console.isAutomaticDashSubstitutionEnabled=false
        console.textContainerInset=NSSize(width:2,height:1)
        console.textContainer?.lineFragmentPadding=0
        console.isVerticallyResizable=true;console.isHorizontallyResizable=false
        console.minSize=NSSize(width:0,height:scroll.contentSize.height)
        console.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        console.textContainer?.widthTracksTextView=true
        console.textContainer?.containerSize=NSSize(width:scroll.contentSize.width,height:CGFloat.greatestFiniteMagnitude)
        console.autoresizingMask = [.width]
        scroll.documentView=console
        installClient(scroll)
        console.attach(engine,id,changed)
        makeFirstResponder(console)
        if let visible=screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let s=self.frame.size
            let h=min(visible.height,s.height)
            let x=min(max(visible.minX,visible.midX-408+form.frame.minX),visible.maxX-s.width)
            setFrame(NSRect(x:x,y:max(visible.minY,visible.maxY-form.frame.minY-h),width:s.width,height:h),display:false)
        }
    }
}

final class ConsoleText: NSTextView {
    private var engine:ClassicCLI!
    private var device=""
    private var update:()->Void={}
    private var output=""
    private var input=""
    private var history=[String]()
    private var previous=0
    private var draft=""
    private var index=0
    private var maskedInput:Bool {engine.isSecret(device)}
    private var prefix:String { engine.prompt(device) }
    override var acceptsFirstResponder:Bool {true}
    func attach(_ cli:ClassicCLI,_ id:String,_ changed:@escaping ()->Void) {
        engine=cli;device=id;update=changed
        output=cli.welcome(id)
        if !output.isEmpty && !output.hasSuffix("\n") {output+="\n"}
        render()
    }
    private func render() {
        if output.utf16.count>120_000 {output=String(output.suffix(90_000))}
        let pad=prefix
        let visible=maskedInput ? String(repeating:"*",count:input.count):input
        let pos=NSRange(location:output.utf16.count+pad.utf16.count+visible.prefix(index).utf16.count,length:0)
        let s=output+pad+visible
        let attrs:[NSAttributedString.Key:Any]=[.font:font ?? NSFont.monospacedSystemFont(ofSize:13,weight:.medium),.foregroundColor:textColor ?? .black]
        textStorage?.setAttributedString(NSAttributedString(string:s,attributes:attrs))
        setSelectedRange(pos);scrollRangeToVisible(pos);needsDisplay=true
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        if window?.firstResponder===self && selectedRange().length==0 && window?.isKeyWindow==true {
            let screenRect=firstRect(forCharacterRange:selectedRange(),actualRange:nil)
            guard let local=window?.convertFromScreen(screenRect) else{return}
            var cursor=convert(local,from:nil)
            cursor.size.width=1.5
            insertionPointColor.setFill();cursor.fill()
        }
    }
    private func enter(_ text:String,_ pos:Int?=nil) {
        input=String(text.prefix(1024))
        index=min(max(0,pos ?? input.count),input.count)
        render()
    }
    @discardableResult func execute(_ line:String, keep:Bool=false) -> String {
        let privateEntry=maskedInput
        output+=prefix+(privateEntry ? "":line)+"\n"
        if !keep && !privateEntry && !line.isEmpty && history.last != line &&
            !["ctrl+z","ctrl+c","ctrl+break"].contains(line.lowercased()) {
            history.append(line)
            if history.count>200 {history.removeFirst()}
        }
        let before=engine.config, saved=SessionArchive(engine)
        let response=engine.run(line,on:device)
        if !response.isEmpty {output+=response+"\n"}
        if !keep {input="";index=0;previous=0;draft=""}
        render()
        if before != engine.config || saved != SessionArchive(engine) {update()}
        return response
    }
    private func recall(_ change:Int) {
        if maskedInput {return}
        if previous==0 {draft=input}
        previous=min(max(0,previous+change),history.count)
        enter(previous==0 ? draft:history[history.count-previous])
    }
    @discardableResult func add(_ s:String) -> String? {
        if s=="?" && !maskedInput {return execute(String(input.prefix(index))+"?",keep:true)}
        enter(String(input.prefix(index))+s+String(input.dropFirst(index)),index+s.count)
        return nil
    }
    @discardableResult func submitInput() -> String {execute(input)}
    @objc override func paste(_ sender:Any?) {
        guard let s=NSPasteboard.general.string(forType:.string) else{return}
        let lines=s.prefix(64000).split(omittingEmptySubsequences:false,whereSeparator:\.isNewline)
        for (i,line) in lines.prefix(500).enumerated() {
            if i>0 {submitInput()}
            add(String(line))
        }
    }
    override func keyDown(with e:NSEvent) {
        let chars=e.charactersIgnoringModifiers ?? ""
        if e.modifierFlags.contains(.command) {
            if chars=="v" {paste(nil)}
            else if chars=="c" {copy(nil)}
            else if chars=="a" {selectAll(nil)}
            else {super.keyDown(with:e)}
            return
        }
        if e.modifierFlags.contains(.control) {
            switch chars.lowercased() {
            case "p": recall(1)
            case "n": recall(-1)
            case "c": execute("ctrl+c")
            case "z": execute("ctrl+z")
            case "b","\u{f732}":execute("ctrl+break")
            case "a":enter(input,0)
            case "e":enter(input)
            case "u":enter(String(input.dropFirst(index)),0)
            case "k":enter(String(input.prefix(index)))
            case "f":enter(input,index+1)
            case "l":output="";render()
            case "w":
                var left=input.prefix(index)
                while left.last?.isWhitespace == true {left=left.dropLast()}
                while left.last?.isWhitespace == false {left=left.dropLast()}
                enter(String(left)+String(input.dropFirst(index)),left.count)
            default:break
            }
            return
        }
        switch e.keyCode {
        case 36,76:submitInput()
        case 48:
            let token=engine.complete(String(input.prefix(index)),on:device)
            enter(token+String(input.dropFirst(index)),token.count)
        case 51:
            if index>0 {enter(String(input.prefix(index-1))+String(input.dropFirst(index)),index-1)}
        case 117:
            if index<input.count {enter(String(input.prefix(index))+String(input.dropFirst(index+1)),index)}
        case 53:previous=0;draft="";enter("")
        case 126:recall(1)
        case 125:recall(-1)
        case 123:enter(input,index-1)
        case 124:enter(input,index+1)
        case 115:enter(input,0)
        case 119:enter(input)
        case 99:output="";render()
        default:
            if let text=e.characters,!text.isEmpty,!text.unicodeScalars.contains(where:{$0.value<32 || (0xF700...0xF8FF).contains($0.value)}) {add(text)}
        }
    }
    override func validateUserInterfaceItem(_ item:NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) {return true}
        return super.validateUserInterfaceItem(item)
    }
}
