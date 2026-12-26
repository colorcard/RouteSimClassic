import AppKit

// The numbering in the original exercise book differs from the 14-unit course.
enum ExerciseBook {
    static let units = [2,3,5,8,9,10,11,12,14,15,17,18,19,20]
    static func title(_ number:Int) -> String? {
        if let title=LessonLayouts.titles[number] {return title}
        guard let i=units.firstIndex(of:number), CoursePlan.all.indices.contains(i) else {return nil}
        return CoursePlan.all[i].title
    }
    static func layout(_ number:Int) -> Diagram? {
        if let extra=LessonLayouts.diagram(number) {return extra}
        guard let i=units.firstIndex(of:number),CoursePlan.all.indices.contains(i) else{return nil}
        let plan=CoursePlan.all[i]
        guard !plan.steps.isEmpty else{return nil}
        return plan.layout(0,from:Diagram())
    }
    static func example(_ n:Int) -> String? {
        guard LessonLayouts.titles[n] != nil else {return nil}
        let url=Forms.resources.appendingPathComponent(String(format:"Walkthroughs/%02d.txt",n))
        return try? String(contentsOf:url,encoding:.utf8)
    }
    static func chapter(_ n:Int) -> (String,Int) {
        if n<=12 {return ("Form22",n-1)}
        if n<=20 {return ("Form23",n-13)}
        return ("Form24",n-21)
    }
}

extension RouteSim {
    func installBook(in lessons:NSMenu) {
        lessons.addItem(.separator())
        let sets:[(String,ClosedRange<Int>)]=[("基本实验 1–12",1...12),("扩展实验 13–20",13...20),("广域网实验 21–28",21...28)]
        for (title,range) in sets {
            let sub=NSMenu(title:title)
            let entry=lessons.addItem(withTitle:title,action:nil,keyEquivalent:"")
            entry.submenu=sub
            for n in range {
                guard let name=ExerciseBook.title(n) else {continue}
                let item=sub.addItem(withTitle:String(format:"%02d  ",n)+name,action:#selector(loadExercise(_:)),keyEquivalent:"")
                item.tag=n;item.target=self
                item.toolTip="载入空配置接线图并打开本节说明"
            }
        }
        lessons.addItem(.separator())
        let samples=NSMenu(title:"补充实验操作示例")
        lessons.addItem(withTitle:samples.title,action:nil,keyEquivalent:"").submenu=samples
        for n in LessonLayouts.titles.keys.sorted() {
            let title=String(format:"%02d  ",n)+LessonLayouts.titles[n]!
            let item=samples.addItem(withTitle:title, action:#selector(showExample(_:)),keyEquivalent:"")
            item.tag=n;item.target=self
            item.toolTip="查看对应接线和操作示例，保留当前配置"
        }
    }
    @objc private func showExample(_ item:NSMenuItem) {
        guard let text=ExerciseBook.example(item.tag) else {board.notify("未找到该节操作示例");return}
        help.show("Form3",title:"操作示例　"+item.title,text:text)
    }
    @objc private func loadExercise(_ sender:NSMenuItem) {openExercise(sender.tag)}
    func openExercise(_ number:Int) {
        guard let diagram=ExerciseBook.layout(number),let title=ExerciseBook.title(number) else{return}
        board.cancelInput()
        if unsaved && !message("载入实验接线将替换当前拓扑与未保存的配置。继续吗？",confirm:true) {return}
        reset(diagram)
        documentURL=nil;lastExercise=nil;dirty=true;unsaved=false
        board.notify("实验 \(number)　"+title)
        selectedUnit=ExerciseBook.units.firstIndex(of:number)
        if let unit=selectedUnit {courseWindow?.select(unit)}
        let (form,page)=ExerciseBook.chapter(number)
        #if !COURSE_TEST
        mainWindow.makeKeyAndOrderFront(nil)
        help.show(form,title:"实验 \(number)　"+title,page:page)
        #else
        _=(form,page)
        #endif
    }
}
