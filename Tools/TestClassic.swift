import AppKit

extension RouteSim {
    // Runs against the actual AppKit objects without using the system keyboard or mouse.
    func testCourse() {
        precondition(ProcessInfo.processInfo.environment["ROUTESIM_TEST_FOLDER"] != nil)
        let dest=CommandLine.arguments.dropFirst().first.map{URL(fileURLWithPath:$0)}
        func capture(_ name:String) {
            guard let dest else{return}
            try! FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
            chrome.layoutSubtreeIfNeeded();chrome.display()
            let rep=chrome.bitmapImageRepForCachingDisplay(in:chrome.bounds)!
            chrome.cacheDisplay(in:chrome.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:dest.appendingPathComponent(name+".png"))
        }
        precondition(chrome.menus.count==7)
        precondition(board.tools.filter{$0.type=="TSpeedButton"}.count==20)
        for item in board.tools where item.type=="TSpeedButton" {
            precondition(Forms.image(item.str("Glyph.Data")) != nil,item.name)
        }
        precondition(Board.credit=="colorcard Mac复刻版" && board.status==Board.credit)
        board.courseShortcut=false
        capture("start")
        chrome.pop(1);capture("menu");chrome.closeMenu()
        // Drag directly from the caption to the first command in Add.
        for (type,y) in [(NSEvent.EventType.leftMouseDown,38.0),(.leftMouseDragged,60.0),(.leftMouseUp,60.0)] {
            let point=chrome.convert(NSPoint(x:110,y:y),to:nil)
            let e=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:mainWindow.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            switch type {
            case .leftMouseDown:chrome.mouseDown(with:e)
            case .leftMouseDragged:chrome.mouseDragged(with:e)
            default:chrome.mouseUp(with:e)
            }
        }
        precondition(board.model.visible.count==22)
        for name in board.model.visible {
            precondition(Forms.image(Diagram.all[name]!.str("Picture.Data")) != nil,name)
        }
        capture("devices")
        let note=board.selectedEdit
        let before=board.model.notes[note]!
        dispatch("N23");precondition(board.model.notes[note]!.width==before.width+8)
        dispatch("N24");precondition(board.model.notes[note]!.width==before.width)
        for i in 1...5 {
            dispatch("SpeedButton18")
            precondition(board.model.notes[note]!.color==(before.color+i)%5)
        }
        dispatch("N27");precondition(!board.model.toolbar)
        dispatch("N26");precondition(board.model.toolbar)
        let learn=engine.learning
        dispatch("CheckBox1");precondition(engine.learning != learn)
        dispatch("CheckBox1");precondition(engine.learning == learn)
        board.notify()
        for i in 1...28 {
            unsaved=false
            openExercise(i)
            let m=board.model
            precondition(!m.visible.isEmpty && m.config==ClassicFile.base)
            let copy=try! Diagram(data:currentDocument())
            precondition(copy.positions==m.positions && copy.links==m.links && copy.layer3==m.layer3,"INI \(i)")
            if LessonLayouts.titles[i] != nil {
                let guide=ExerciseBook.example(i)!
                precondition(guide.contains("【") && guide.contains("接线"))
            }
            let (form,tab)=ExerciseBook.chapter(i)
            precondition(Forms.all[form]!.children.first{$0.type=="TPageControl"}!.children.indices.contains(tab))
            if [1,6,12,16,20,21,27].contains(i) {capture("lesson-\(i)")}
        }
        unsaved=false
        precondition(setupCourse(CoursePlan.all[0],0,only:true))
        board.endpoint("PCA");precondition(board.fromPort==nil);board.endpoint("SWAf3");board.endpoint("PCA")
        board.endpoint("SWAf6");board.endpoint("PCB")
        precondition(engine.links["SWAf3"]=="PCA")
        for (id,suffix) in [("PCA","1"),("PCB","2")] {
            let c=terminalFor(id).console
            for cmd in ["root","linux","ifconfig eth0 10.0.0.\(suffix) netmask 255.255.255.0 up"] {_=c.execute(cmd)}
        }
        let pc=terminalFor("PCA").console
        precondition(pc.execute("ping 10.0.0.2").contains("4 received"))
        board.endpoint("SWAf6")
        precondition(pc.execute("ping 10.0.0.2").contains("0 received"))
        board.endpoint("SWAf6");board.endpoint("PCB")
        board.notify()
        capture("network")
        backup()
        let config=try! Data(contentsOf:storage.appendingPathComponent("simb.ini"))
        reset(try! Diagram(data:config))
        precondition(engine.links["SWAf6"]=="PCB" && engine.config["PCA"]?["ip"]?.hasPrefix("10.0.0.1 ")==true)
        precondition(CoursePlan.port("ROGs0")=="ROG E2")
        print("Verified 7 menus, 20 buttons, 22 devices, 28 exercise layouts, access, cabling, ping, backup and restore")
        exit(0)
    }
}
