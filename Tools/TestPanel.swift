import AppKit

extension RouteSim {
    func testCourse() {
        precondition(ProcessInfo.processInfo.environment["ROUTESIM_TEST_FOLDER"] != nil)
        let root=URL(fileURLWithPath:"Verification/独立起点",isDirectory:true)
        try! FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        func captureView(_ view:NSView,_ name:String) {
            view.layoutSubtreeIfNeeded();view.display()
            guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{fatalError()}
            view.cacheDisplay(in:view.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(name+".png"))
        }
        let w=CourseWindow(self)
        w.alphaValue=0;w.orderFrontRegardless()
        let sc=w.contentView!.subviews.compactMap{$0 as? NSScrollView}.first!
        precondition((sc.documentView as? NSTextView)?.string.contains("ifconfig eth0")==true)
        captureView(w.contentView!,"课程实验")
        w.orderOut(nil)
        // Jump independently into every stage. Only the preceding commands may
        // establish the start state. Never load any snapshot or recorded output.
        var count=0,total=0,successful=0,saved=0,problems=0,natChecks=0,startups=0
        var lines=["# 各阶段独立进入与配置恢复","",
                   "每次从空配置重演本阶段之前的命令，再通过图形终端运行本步。保存为新文件后，重建设备引擎并比较位置、连线、运行配置、启动配置、转换表、地址租约和轮询指针。","",
                   "| 阶段 | 名称 | 检查 | 需复核 | 配置重载 |","| --- | --- | ---: | ---: | --- |"]
        for plan in CoursePlan.all {
            var done=0
            for n in plan.steps.indices {
                autoreleasepool {
                    let step=plan.steps[n]
                    unsaved=false
                    precondition(setupCourse(plan,n))
                    let result=performCourse(step,checksOnly:false)
                    let id=plan.id+String(format:"-%02d",n+1)
                    if result.total != result.passed || result.issues != 0 {
                        print("MISMATCH",id,result.status)
                        try! result.log.write(to:root.appendingPathComponent(id+"-复核.txt"),atomically:true,encoding:.utf8)
                    }
                    let old=board.model, session=SessionArchive(engine)
                    if !session.rows.isEmpty {natChecks+=1}
                    if !session.startup.isEmpty {startups+=1}
                    let url=root.appendingPathComponent(id+".ini")
                    try! currentDocument().write(to:url,options:.atomic)
                    reset(try! Diagram(data:Data(contentsOf:url)))
                    let loaded=board.model
                    let same=old.links==loaded.links && old.positions==loaded.positions && old.config.filter{!$0.value.isEmpty}==loaded.config.filter{!$0.value.isEmpty} && session==SessionArchive(engine)
                    if !same {
                        print("LOAD MISMATCH",id,old.config.keys.filter{old.config[$0] != loaded.config[$0]},session==SessionArchive(engine))
                    } else {saved+=1}
                    count+=1;total+=result.total;successful+=result.passed;problems+=result.issues;done+=result.passed
                    lines.append("| "+id+" | "+step.title+" | \(result.passed)/\(result.total) | \(result.issues) | "+(same ? "通过":"差异")+" |")
                    if n==plan.steps.count-1 || (plan.id=="08" && n==17) {
                        captureView(chrome,id+"-拓扑")
                    }
                }
            }
            print("Panel",plan.id,done,plan.count)
            fflush(stdout)
        }
        let result="独立进入 \(count) 个阶段，检查 \(successful)/\(total)，需复核 \(problems) 条。配置保存并在新引擎中恢复 \(saved)/\(count)，其中 \(natChecks) 份包含转换记录，\(startups) 份包含启动配置。"
        lines.insert(result+"\n",at:2)
        try! lines.joined(separator:"\n").write(to:root.appendingPathComponent("README.md"),atomically:true,encoding:.utf8)
        print(result)
        exit((count==128 && successful==894 && successful==total && count==saved && problems==0) ? 0:1)
    }
}
