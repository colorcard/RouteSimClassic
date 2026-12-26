import AppKit

struct CoursePlan: Decodable {
    struct Instruction: Decodable {
        let device,line:String
        let contains:String?
        let reachable:Bool?
        var isCheck:Bool {contains != nil || reachable != nil}
        func passes(_ text:String)->Bool {
            if let contains { return !contains.isEmpty && text.contains(contains) }
            if let reachable {
                return reachable ? text.contains(" 4 received, 0% loss") || text.contains("100 percent (5/5)") :
                    text.contains(" 0 received, 100% loss") || text.contains("0 percent (0/5)")
            }
            return true
        }
    }
    struct Step:Decodable {
        let title:String
        let positions:[String:[Int]]
        let links:[[String]]
        let reset:Bool
        let commands:[Instruction]
        var tests:[Instruction] {commands.filter(\.isCheck)}
        func topology(_ initial:Diagram,wired:Bool=true) -> Diagram {
            var m=initial
            for (id,xy) in positions {
                m.add(id)
                m.positions[id]=NSPoint(x:xy[0],y:xy[1])
            }
            for p in Array(m.links.keys) {m.disconnect(p)}
            if wired {
                for pair in links {
                    let a=CoursePlan.control(pair[0]),b=CoursePlan.control(pair[1])
                    precondition(m.connect(a,b),"Invalid lab wiring: "+pair.description)
                }
            }
            m.displayIPs=true
            return m
        }
        var instructions:String {
            var lines=["接线  ·  \(links.count) 条"]
            if reset {lines.append("新方案，请先重建本步起点，以清除上一方案。")}
            for row in links {lines.append(row.map(CoursePlan.port).joined(separator:"    ↔    "))}
            if links.isEmpty {lines.append("本阶段断开所有连线，保留已配置的设备。")}
            lines.append("\n操作命令")
            var last="",inChecks=false
            for item in commands {
                if !inChecks && item.isCheck {
                    lines.append("\n验证命令  ·  \(tests.count) 项")
                    inChecks=true;last=""
                }
                if item.device != last { lines.append("\n【"+item.device+"】");last=item.device }
                lines.append(item.line)
            }
            return lines.joined(separator:"\n")
        }
    }
    let id,title,question,guide:String
    let steps:[Step]
    var count:Int { steps.reduce(0){$0+$1.tests.count} }
    var name:String {id+"   "+title}
    static let directory=Forms.resources.appendingPathComponent("Course")
    static let all:[CoursePlan]={
        guard let data=try? Data(contentsOf:directory.appendingPathComponent("course.json")),
              let plans=try? JSONDecoder().decode([CoursePlan].self,from:data) else{return []}
        return plans
    }()
    static func control(_ p:String)->String {
        ["ROGe0":"ROGf0","ROGe1":"ROGf1","ROGe2":"ROGs0"][p] ?? p
    }
    static func port(_ control:String)->String {
        let text=["ROGf0":"ROGe0","ROGf1":"ROGe1","ROGs0":"ROGe2","ROGs1":"ROG failover"][control] ?? control
        if text.hasSuffix("console") || text.hasSuffix("failover") {return String(text.prefix(3))+" "+text.dropFirst(3).trimmingCharacters(in:.whitespaces)}
        let id=String(text.prefix(3)),p=String(text.dropFirst(3))
        guard let kind=p.first else{return id}
        return id+" "+kind.uppercased()+(kind=="e" ? "":"0/")+p.dropFirst()
    }
    func layout(_ index:Int,from model:Diagram, wired:Bool=true)->Diagram {
        var result=steps[index].topology(model,wired:wired)
        if ["09","10","11"].contains(id) { result.layer3.insert("SWA") }
        return result
    }
    // A step always starts with a new engine or a replay of the preceding inputs.
    // Expected values only participate in comparisons, never in the device model.
    func start(_ index:Int,devicesOnly:Bool=false) -> (Diagram,ClassicCLI) {
        var cli=ClassicCLI(),model=Diagram()
        for i in (devicesOnly ? index : 0)...index {
            let s=steps[i]
            if s.reset {cli=ClassicCLI();model=Diagram()}
            model=layout(i,from:model,wired:!devicesOnly)
            cli.config=model.config;cli.links=model.links
            if i==index {break}
            for row in s.commands {_=cli.run(row.line,on:row.device)}
            model.config=cli.config
        }
        return (model,cli)
    }
}

struct CourseRun {
    var passed=0,total=0,issues=0
    var log="",last=""
    var status:String { "检查 \(passed)/\(total)"+(issues==0 ? "":"   ·   \(issues) 条命令需复核") }
    mutating func add(_ item:CoursePlan.Instruction, _ before:String,_ hidden:Bool,_ response:String) {
        last=item.device
        var mark=""
        if item.isCheck {
            total+=1
            if item.passes(response) {passed+=1;mark="✓  "}
            else {mark="✗  "}
        } else if ["% invalid","% incomplete","% ambiguous","command not found","error!","login incorrect","% bad","% unrecognized","% unknown","please set","is denied!"].contains(where:response.lowercased().contains) {
            issues+=1;mark="!  "
        }
        log += mark+"["+item.device+"] "+before+(hidden ? "******":item.line)+"\n"
        if !response.isEmpty {log+=response+"\n"}
        if mark.hasPrefix("✗") {log+="预期  "+(item.contains ?? (item.reachable==true ? "通":"不通"))+"\n"}
    }
}

extension RouteSim {
    @objc func showCourse(_ sender:Any?) {
        guard !CoursePlan.all.isEmpty else {message("缺少课程资源");return}
        if courseWindow==nil {courseWindow=CourseWindow(self)}
        courseWindow?.makeKeyAndOrderFront(nil)
    }
    func setupCourse(_ plan:CoursePlan, _ index:Int,only:Bool=false) -> Bool {
        board.cancelInput()
        if unsaved && !message("重建实验会替换当前拓扑和配置。继续吗？",confirm:true) {return false}
        let (model,cli)=plan.start(index,devicesOnly:only)
        reset(model)
        cli.learning=engine.learning;engine=cli
        documentURL=nil;lastExercise=nil;unsaved=false;dirty=true
        board.notify("  实验 "+plan.id+"    "+plan.steps[index].title)
        #if !COURSE_TEST
        mainWindow.makeKeyAndOrderFront(nil)
        #endif
        return true
    }
    func terminalFor(_ id:String)->DeviceTerminal {
        if let existing=consoles[id] {return existing}
        let t=DeviceTerminal(device:id,engine:engine){[weak self] in self?.cliChanged()}
        consoles[id]=t
        return t
    }
    func performCourse(_ step:CoursePlan.Step,checksOnly:Bool)->CourseRun {
        var result=CourseRun()
        for cmd in step.commands where !checksOnly || cmd.isCheck {
            if board.model.positions[cmd.device]==nil {
                result.issues+=1
                if cmd.isCheck {result.total+=1}
                result.log+="!  请先添加 "+cmd.device+"\n"
                continue
            }
            let terminal=terminalFor(cmd.device)
            let before=engine.prompt(cmd.device),hidden=engine.isSecret(cmd.device)
            let response=terminal.console.execute(cmd.line)
            result.add(cmd,before,hidden,response)
        }
        board.notify("  "+result.status)
        return result
    }
    @objc func captureReport(_ sender:Any?) {
        guard let window=NSApp.keyWindow ?? mainWindow,let view=window.contentView else{return}
        view.layoutSubtreeIfNeeded();window.displayIfNeeded()
        guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{return}
        view.cacheDisplay(in:view.bounds,to:rep)
        guard let data=rep.representation(using:.png,properties:[:]) else{return}
        let d=NSSavePanel()
        d.title="保存当前窗口截图";d.allowedContentTypes=[.png]
        let device=(window as? DeviceTerminal)?.device ?? (window===mainWindow ? "拓扑":"实验")
        let timestamp=DateFormatter();timestamp.dateFormat="yyyyMMdd-HHmmss"
        d.nameFieldStringValue=device+"-"+timestamp.string(from:Date())+".png"
        if d.runModal() == .OK,let url=d.url {
            do {try data.write(to:url,options:.atomic);board.notify("  已保存 "+url.lastPathComponent)} catch {self.error(error)}
        }
    }
}
