import AppKit

// Drive AppKit's view handlers in a private test process, without sending
// mouse/keyboard input to the user's desktop or touching their clipboard.
extension RouteSim {
    private func clickPort(_ port:String) {
        let r=board.model.rect(port)
        let p=NSPoint(x:r.midX,y:r.midY)
        precondition(board.bounds.contains(p),"Port outside board \(port) \(p) \(board.bounds)")
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
            let event=NSEvent.mouseEvent(with:type,location:board.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:mainWindow.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            if type == .leftMouseDown {board.mouseDown(with:event)} else {board.mouseUp(with:event)}
        }
    }
    private func typeLine(_ row:CoursePlan.Instruction) {
        let t=terminalFor(row.device)
        func press(_ s:String,_ key:UInt16) {
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:t.windowNumber,context:nil,characters:s,charactersIgnoringModifiers:s,isARepeat:false,keyCode:key)!
            t.console.keyDown(with:event)
        }
        for c in row.line {press(String(c),0)}
        if !row.line.hasSuffix("?") {press("\r",36)}
    }
    func testCourse() {
        precondition(ProcessInfo.processInfo.environment["ROUTESIM_TEST_FOLDER"] != nil)
        var report=["# 逐阶段接线、键盘与验证按钮测试","","在独立 AppKit 进程内，每个阶段都从「只摆设备」开始。按画板上各端口矩形的中心坐标向画板传递鼠标按下和释放事件，核实每条连线和转发引擎，再逐条断开。随后从「本步起点」开始，将本步操作按字符和回车发送给终端的键盘事件处理方法，调用「只做验证」对应功能。未对用户桌面发送系统级事件。各阶段重复出现的连线分别计数。","","| 实验 | 阶段 | 接线及断开 | 键入命令 | 验证 |","| --- | ---: | ---: | ---: | ---: |"]
        var links=0,cmds=0,checks=0,total=0
        for plan in CoursePlan.all {
            var lc=0,cc=0,vc=0
            for (i,step) in plan.steps.enumerated() {
                autoreleasepool {
                    let key=plan.id+"-"+String(i+1)
                    unsaved=false
                    precondition(setupCourse(plan,i,only:true))
                    let pairs=step.links.map{$0.map(CoursePlan.control)}
                    precondition(board.model.links.isEmpty)
                    for ports in pairs {
                        let a=ports[0].hasPrefix("PC") ? ports[1]:ports[0], b=a==ports[0] ? ports[1]:ports[0]
                        clickPort(a)
                        precondition(board.fromPort==a,"\(key) start \(a) \(String(describing:board.fromPort))")
                        clickPort(b)
                        precondition(board.model.links[a]==b && engine.links[b]==a,"\(key) connect \(a)-\(b)")
                        lc+=1
                    }
                    precondition(engine.links==board.model.links && engine.links.count==2*pairs.count)
                    for ports in pairs {
                        guard let port=ports.first(where:{ !$0.hasPrefix("PC") }) else {fatalError("Host-only link")}
                        clickPort(port)
                        precondition(board.model.links[ports[0]]==nil && engine.links[ports[1]]==nil,"\(key) disconnect \(port)")
                    }
                    precondition(engine.links.isEmpty && board.model.links.isEmpty)
                    unsaved=false
                    precondition(setupCourse(plan,i))
                    for row in step.commands where !row.isCheck {typeLine(row);cc+=1}
                    let result=performCourse(step,checksOnly:true)
                    if result.passed != step.tests.count || result.issues != 0 {print(key,result.log);fflush(stdout);exit(1)}
                    vc+=result.passed
                    total+=1
                }
            }
            links+=lc;cmds+=cc;checks+=vc
            report.append("| \(plan.id) \(plan.title) | \(plan.steps.count) | \(lc) | \(cc) | \(vc)/\(plan.count) |")
            print(report.last!);fflush(stdout)
        }
        report.append("| 合计 | \(total) | \(links) | \(cmds) | \(checks) |")
        precondition(total==128 && checks==894 && cmds+checks==2758)
        try! report.joined(separator:"\n").write(toFile:"Verification/接线与键盘.md",atomically:true,encoding:.utf8)
        print(report.last!);exit(0)
    }
}
