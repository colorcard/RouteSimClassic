import AppKit

final class CourseWindow:NSWindow {
    unowned let ownerApp:RouteSim
    private let course=NSPopUpButton(frame:.zero,pullsDown:false)
    private let step=NSPopUpButton(frame:.zero,pullsDown:false)
    private let device=NSPopUpButton(frame:.zero,pullsDown:false)
    private let pages=NSSegmentedControl(labels:["步骤","原题","原图","说明","本次结果","安排表"],trackingMode:.selectOne,target:nil,action:nil)
    private let text=NSTextView()
    private let scroll=NSScrollView()
    private let photo=NSImageView()
    private let status=NSTextField(labelWithString:"")
    private var output=""
    private var lastDevice=""
    private var index:Int {max(0,step.indexOfSelectedItem)}
    private var plan:CoursePlan {CoursePlan.all[max(0,course.indexOfSelectedItem)]}
    private var current:CoursePlan.Step {plan.steps[index]}
    private var stepID:String {plan.id+"-"+String(format:"%02d",index+1)}
    private var layoutSize:NSSize {contentView!.bounds.size}
    private var actions=[NSButton]()
    init(_ controller:RouteSim) {
        ownerApp=controller
        let available=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1280,height:720)
        let size=NSSize(width:548,height:min(674,available.height-48))
        super.init(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        isReleasedWhenClosed=false;title="通信与网络基础 · 课程实验"
        contentMinSize=NSSize(width:530,height:470)
        appearance=NSAppearance(named:.aqua)
        let root=contentView!
        root.wantsLayer=true;root.layer?.backgroundColor=NSColor.windowBackgroundColor.cgColor
        func place(_ view:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ mask:NSView.AutoresizingMask=[.minYMargin]) {
            view.frame=NSRect(x:x,y:size.height-y-h,width:w,height:h)
            view.autoresizingMask=mask;root.addSubview(view)
        }
        func button(_ title:String,_ task:Selector,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ tip:String, bottom:Bool=false) {
            let b=NSButton(title:title,target:self,action:task)
            b.bezelStyle = .rounded;b.font = .systemFont(ofSize:13);b.toolTip=tip
            place(b,x,bottom ? size.height-y:y,w,31,bottom ? []:[.minYMargin])
            actions.append(b)
        }
        let label=NSTextField(labelWithString:"通信与网络基础")
        label.font = .systemFont(ofSize:19,weight:.semibold)
        place(label,18,14,205,27)
        let total=NSTextField(labelWithString:"14 个实验   /   128 个阶段   /   ⌘L")
        total.font = .systemFont(ofSize:12);total.textColor = .secondaryLabelColor;total.alignment = .right
        place(total,size.width-298,19,278,20,[.minYMargin,.minXMargin])
        course.addItems(withTitles:CoursePlan.all.map(\.name));course.target=self;course.action=#selector(changedLab)
        place(course,14,48,size.width-28,30,[.width,.minYMargin])
        step.target=self;step.action=#selector(changedStep)
        place(step,14,81,size.width-120,30,[.width,.minYMargin])
        let nav=NSSegmentedControl(labels:["‹","›"],trackingMode:.momentary,target:self,action:#selector(moveStep(_:)))
        nav.setWidth(35,forSegment:0);nav.setWidth(35,forSegment:1)
        place(nav,size.width-94,82,80,26,[.minXMargin,.minYMargin])
        button("只摆设备",#selector(placeOnly),10,115,94,"放置本阶段所需设备，手动接线和配置")
        button("本步起点",#selector(start),104,115,97,"重建此前步骤，载入本步开始时的拓扑和配置")
        button("应用接线",#selector(wire),201,115,98,"按本步骤的图重新接线，保留设备配置")
        button("运行本步",#selector(runStep),304,115,102,"在当前网络执行本阶段的操作与检查")
        button("只做验证",#selector(runChecks),409,115,103,"仅向当前设备终端发送验证命令")
        if Diagram.main.flag("OpenEdition") {
            pages.setLabel("目标",forSegment:1)
            pages.setLabel("接线图",forSegment:2)
            pages.setLabel("目录",forSegment:5)
        }
        pages.selectedSegment=0;pages.target=self;pages.action=#selector(displayPage)
        pages.segmentDistribution = .fillEqually
        place(pages,15,155,size.width-30,26,[.minYMargin,.width])
        scroll.hasVerticalScroller=true;scroll.borderType = .bezelBorder;scroll.autohidesScrollers=true
        place(scroll,16,190,size.width-32,size.height-300,[.height,.width])
        text.isEditable=false;text.isSelectable=true;text.isRichText=false;text.isVerticallyResizable=true
        text.isHorizontallyResizable=false;text.autoresizingMask=[.width]
        text.textContainerInset=NSSize(width:10,height:9);text.textContainer?.widthTracksTextView=true
        text.minSize=NSSize(width:0,height:0);text.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        text.frame=NSRect(origin:.zero,size:scroll.contentSize)
        scroll.documentView=text
        photo.imageScaling = .scaleProportionallyUpOrDown
        place(photo,16,190,size.width-32,size.height-300,[.height,.width])
        place(device,14,size.height-100,126,30,[])
        button("打开终端",#selector(openConsole),140,101,97,"打开所选设备，可手动输入、粘贴和复制命令",bottom:true)
        button("查看拓扑",#selector(showBoard),238,101,96,"返回网络结构图，也可双击机身打开终端",bottom:true)
        button("保存配置",#selector(saveWork),335,101,92,"将当前网络与配置另存为 INI",bottom:true)
        button("装入文件",#selector(loadWork),427,101,94,"打开已有 INI 文件",bottom:true)
        status.textColor = .secondaryLabelColor;status.font = .systemFont(ofSize:12)
        status.lineBreakMode = .byTruncatingTail
        place(status,18,size.height-60,size.width-34,21,[.width])
        let hint=NSTextField(labelWithString:"双击机身进入终端   ·   ⌘⇧S 保存当前窗口截图   ·   ⌘L 回到这里")
        hint.textColor = .secondaryLabelColor;hint.font = .systemFont(ofSize:12)
        place(hint,18,size.height-34,size.width-34,21,[.width])
        center()
        if available.width>=1375 {
            ownerApp.mainWindow.setFrameTopLeftPoint(NSPoint(x:available.minX+8,y:available.maxY-24))
            setFrameTopLeftPoint(NSPoint(x:available.minX+819,y:available.maxY-16))
        }
        if let n=controller.selectedUnit, CoursePlan.all.indices.contains(n) {course.selectItem(at:n)}
        changedLab()
    }
    func select(_ unit:Int) {
        guard CoursePlan.all.indices.contains(unit) else{return}
        course.selectItem(at:unit);changedLab()
    }
    @objc private func changedLab() {
        ownerApp.selectedUnit=course.indexOfSelectedItem
        step.removeAllItems()
        for (n,s) in plan.steps.enumerated() {step.addItem(withTitle:String(format:"%02d   ",n+1)+s.title)}
        changedStep()
    }
    @objc private func moveStep(_ control:NSSegmentedControl) {
        let n=index+(control.selectedSegment==0 ? -1:1)
        guard plan.steps.indices.contains(n) else{return}
        step.selectItem(at:n);changedStep()
    }
    @objc private func changedStep() {
        output="";pages.selectedSegment=0;status.textColor = .secondaryLabelColor
        status.stringValue="本步 \(current.tests.count) 项检查，实验共 \(plan.count) 项。选择「本步起点」开始，切换步骤不会改动拓扑。"
        updateDevices();displayPage()
    }
    private func updateDevices() {
        let previous=device.titleOfSelectedItem
        device.removeAllItems()
        device.addItems(withTitles:Set(current.positions.keys).union(ownerApp.board.model.visible).sorted())
        if let previous {device.selectItem(withTitle:previous)}
    }
    @objc private func displayPage() {
        let page=pages.selectedSegment,showPhoto=page==2 || (page==5 && !Diagram.main.flag("OpenEdition"))
        scroll.isHidden=showPhoto;photo.isHidden = !showPhoto
        if showPhoto {
            photo.image=NSImage(contentsOf:CoursePlan.directory.appendingPathComponent(page==2 ? plan.id+".jpg":"安排表.png")) ?? Board.preview(plan.layout(index,from:Diagram()))
            return
        }
        var content=""
        switch page {
        case 0: content=current.instructions
        case 1: content=plan.question
        case 3: content=plan.guide
        case 5: content=CoursePlan.all.map{ $0.name+"\n      "+String($0.steps.count)+" 个阶段    "+String($0.count)+" 项检查" }.joined(separator:"\n\n")
        default: content=output.isEmpty ? "运行本步或只做验证后，这里会显示各台设备的实际命令和输出。":output
        }
        text.font = (page==0 || page==4) ? NSFont.monospacedSystemFont(ofSize:13,weight:.regular) : NSFont.systemFont(ofSize:14)
        text.textColor = .textColor
        text.string=content
        text.layoutManager?.ensureLayout(for:text.textContainer!)
        text.scrollToBeginningOfDocument(nil)
    }
    private func prepare(only:Bool) {
        guard ownerApp.setupCourse(plan,index,only:only) else{return}
        output="";status.stringValue=only ? "已放置设备。先点设备端口，后点主机或另一端口，单击已接线的端口可断开。":"已重建 "+stepID+" 的起点。按步骤手动输入命令，或选择「运行本步」。"
        status.textColor = .secondaryLabelColor
        updateDevices();pages.selectedSegment=0;displayPage()
    }
    @objc private func placeOnly(){prepare(only:true)}
    @objc private func start(){prepare(only:false)}
    @objc private func wire() {
        ownerApp.board.cancelInput()
        let model=plan.layout(index,from:ownerApp.board.model)
        if model.links != ownerApp.board.model.links && !ownerApp.board.model.links.isEmpty {
            guard ownerApp.message("按 "+stepID+" 调整设备位置，并以步骤中的连线替换当前连线？",confirm:true) else{return}
        }
        ownerApp.board.model=model;ownerApp.modelChanged();updateDevices()
        status.stringValue="已应用 "+stepID+" 的接线，保留原有设备配置。"
        showBoard()
    }
    @objc private func openConsole() {
        guard let id=device.titleOfSelectedItem,ownerApp.board.model.positions[id] != nil else {
            status.stringValue="设备尚未放置，可先选择「只摆设备」或「本步起点」。";return
        }
        ownerApp.openDevice(id)
    }
    @objc private func showBoard() {ownerApp.mainWindow.makeKeyAndOrderFront(nil)}
    @objc private func saveWork() {ownerApp.dispatch("N4")}
    @objc private func loadWork() {ownerApp.dispatch("N3");updateDevices()}
    @objc private func runStep() {run(false)}
    @objc private func runChecks() {run(true)}
    private func run(_ checksOnly:Bool) {
        let app=ownerApp
        if app.board.model.visible.isEmpty {
            if checksOnly {status.stringValue="当前拓扑为空，请先搭建设备和接线。";return}
            guard app.setupCourse(plan,index) else{return}
        }
        app.board.cancelInput()
        let result=app.performCourse(current,checksOnly:checksOnly)
        output=stepID+"   "+current.title+"\n"+result.status+"\n\n"+result.log
        pages.selectedSegment=4;displayPage();updateDevices()
        status.stringValue=stepID+"   "+result.status+"   ·   选择设备并打开终端查看完整回显。"
        status.textColor = result.passed==result.total && result.issues==0 ? .systemGreen:.systemRed
        if !result.last.isEmpty {device.selectItem(withTitle:result.last)}
        makeKeyAndOrderFront(nil)
    }
}
