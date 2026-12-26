import AppKit
import UniformTypeIdentifiers

extension RouteSim {
    func configuration() -> String {
        var rows=[String]()
        for id in board.model.visible.sorted() {
            let d=engine.config[id] ?? [:]
            var lines=[String]()
            if id.hasPrefix("PC") {
                if id == "PCI" { lines.append("Internet  " + (board.model.internetAddress ?? "133.0.0.2")) }
                else if let ip=d["ip"] {lines.append(id+" ip : "+ip)}
                if let gw=d["gw"] {lines.append(id+" gw : "+gw)}
            } else {
                if id.hasPrefix("SW") {
                    for v in (d["vlan"] ?? "").split(separator:"|").map(String.init) {
                        let ports=(d[v] ?? "").split(separator:"|").map{ "F0/"+$0.suffix(1) }.joined(separator:", ")
                        lines.append(id+" vlan"+v+" : "+ports)
                    }
                    for n in 1...8 where d["f\(n) trunk"]=="yes" {lines.append(id+" F0/\(n)=trunk")}
                }
                for k in d.keys.sorted() where k.hasSuffix(" ip") {
                    let port=String(k.dropLast(3))
                    let name=port.first.map{ String($0).uppercased() } ?? ""
                    let full=(name=="F" || name=="S") ? name+"0/"+port.dropFirst() : port
                    lines.append(id+" "+full+": "+(d[k] ?? "")+(d[port+"-shutdown"]=="up" ? " *":""))
                }
                for k in ["ip routing","ip route","rip","ospf","network"] {
                    if let value=d[k] {lines.append(id+" "+(k=="ip route" ? "Static-route":k)+": "+value)}
                }
            }
            if lines.isEmpty { lines=[id+"    没设置 ip"] }
            rows+=lines+[""]
        }
        return rows.joined(separator:"\n")
    }

    func exercise(_ command: String) {
        do {
            switch command {
            case "examEditor": try editWorksheet()
            case "examInbox", "N39", "N32": try collect(command)
            case "N14":
                if let current = lastExercise {
                    let selection = NSAlert()
                    selection.messageText = "显示作业内容"
                    selection.informativeText = String(current.prefix(120))
                    selection.addButton(withTitle: "显示当前作业")
                    selection.addButton(withTitle: "另选文件…")
                    selection.addButton(withTitle: "取消")
                    switch selection.runModal() {
                    case .alertFirstButtonReturn: help.show("Form3", title: "作业内容", text: current); return
                    case .alertSecondButtonReturn: break
                    default: return
                    }
                }
                guard let rules = try chooseWorksheet() else { return }
                lastExercise = rules
                help.show("Form3", title: "作业内容", text: rules)
            case "aa1", "N15":
                if lastExercise == nil { lastExercise = try chooseWorksheet() }
                guard let rules = lastExercise else { return }
                let result = assessment(rules)
                if !result.errors.isEmpty {
                    let notes = result.errors.prefix(12).joined(separator: "\n")
                    if command == "N15" || result.maximum == 0 { message("请先修订评分标准。\n" + notes); return }
                    if !message(notes + "\n只按有效条件试算吗？", confirm: true) { return }
                }
                if command == "N15" { try submit(result) }
                else { try showReport(result.text, title: "成绩", filename: "成绩.txt") }
            default: return
            }
        } catch { self.error(error) }
    }

    private func assessment(_ text: String) -> ClassicExam.Assessment {
        ClassicExam.assess(text, config: engine.config, links: engine.links, visible: board.model.visible)
    }

    private func chooseWorksheet(in directory: URL? = nil) throws -> String? {
        let panel = NSOpenPanel()
        panel.title = "打开作业内容 sim.txt"
        panel.directoryURL = directory ?? workingFolder
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let file = panel.url else { return nil }
        let rules = try readExamText(file)
        guard !rules.hasPrefix(ClassicExam.Submission.marker), rules.utf8.count < 262_144 else {
            message("请选择 256 KB 以内的 sim.txt 评分标准。")
            return nil
        }
        return rules
    }

    private func readExamText(_ file: URL) throws -> String {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize, size < 16_777_216
        else { throw ClassicExam.Submission.Failure.invalidFile }
        return try ClassicFile.string(Data(contentsOf: file))
    }

    private func editWorksheet() throws {
        let draft = ClassicExam.worksheet(config: engine.config, visible: board.model.visible)
        let dialog = NSAlert()
        dialog.messageText = "编辑作业与评分标准"
        dialog.informativeText = "每行一项，分号后写分值。可用 ping PCA->PCB;5、!ping PCA->PCC;5 或 SWAf6=2;5。无分号的行为说明。生成草稿时只选当前画布的地址、网关和交换端口。"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 470, height: 250))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let editor = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 6, height: 5)
        editor.isRichText = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isVerticallyResizable = true
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = .width
        editor.textContainer?.widthTracksTextView = true
        editor.string = lastExercise ?? draft
        scroll.documentView = editor
        dialog.accessoryView = scroll
        dialog.addButton(withTitle: "保存并使用…")
        dialog.addButton(withTitle: "试算")
        dialog.addButton(withTitle: "打开…")
        dialog.addButton(withTitle: "生成草稿")
        dialog.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        dialog.window.initialFirstResponder = editor
        while true {
            let choice = dialog.runModal()
            if choice == .alertThirdButtonReturn {
                if let loaded = try chooseWorksheet() { editor.string = loaded }
                continue
            }
            if choice.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3 {
                if editor.string.isEmpty || message("用当前网络生成的草稿替换编辑区内容吗？", confirm: true) { editor.string = draft }
                continue
            }
            guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
            let result = assessment(editor.string)
            guard result.errors.isEmpty else { message(result.errors.prefix(12).joined(separator: "\n")); continue }
            if choice == .alertSecondButtonReturn {
                help.show("Form3", title: "当前网络试算", text: result.text)
                message("当前网络得分 \(result.earned)，满分 \(result.maximum)。")
                continue
            }
            if try exportReport(editor.string, "sim.txt", title: "保存评分标准") {
                lastExercise = editor.string
                help.show("Form3", title: "作业内容", text: editor.string)
                return
            }
        }
    }

    private func directory(_ title: String, prompt: String, hint: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.message = hint
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func submit(_ result: ClassicExam.Assessment) throws {
        let address = board.model.visible.sorted().compactMap { id -> String? in
            guard id.hasPrefix("PC"), id != "PCI", let value = engine.config[id]?["ip"]?.split(separator: " ").first,
                  value.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
            return String(value)
        }.first ?? ""
        let dialog = NSAlert()
        dialog.messageText = "提交作业到收件目录"
        dialog.informativeText = "Mac 版使用本地目录或已挂载的共享目录。文件包含成绩和网络配置，可能含模拟口令。文件优先用考号命名，其次用姓名。两项留空时使用模拟主机 IP。"
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 62))
        let name = NSTextField(frame: NSRect(x: 48, y: 34, width: 248, height: 24))
        let number = NSTextField(frame: NSRect(x: 48, y: 4, width: 248, height: 24))
        for (title, field) in [("姓名", name), ("考号", number)] {
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: 4, y: field.frame.minY + 2, width: 40, height: 20)
            fields.addSubview(label)
            fields.addSubview(field)
        }
        dialog.accessoryView = fields
        dialog.window.initialFirstResponder = name
        dialog.addButton(withTitle: "选择收件目录…")
        dialog.addButton(withTitle: "取消")
        while dialog.runModal() == .alertFirstButtonReturn {
            board.finishEditing()
            do {
                // Omit any host metadata and archived startup or history imported with a legacy INI.
                var answerModel = board.model
                let visible = Set(answerModel.visible)
                answerModel.archive = nil
                answerModel.config = engine.config.filter { visible.contains($0.key) || ($0.key == "internet" && visible.contains("PCI")) }
                let answer = try ClassicExam.Submission(name: name.stringValue, number: number.stringValue,
                    labAddress: address, points: result.earned, snapshot: answerModel.encoded(), report: result.text)
                guard let folder = directory("选择教师收件目录", prompt: "提交",
                    hint: "将成绩和作答配置写入 \(answer.filename)。已有文件不会被替换。") else { continue }
                try answer.deliver(to: folder)
                help.show("Form3", title: "已提交作业", text: folder.appendingPathComponent(answer.filename).path + "\n\n" + result.text)
                return
            } catch let problem as ClassicExam.Submission.Failure { message(problem.localizedDescription) }
        }
    }

    private func collect(_ command: String) throws {
        let recheck = command == "examInbox", combined = command == "N32"
        guard let folder = directory(recheck ? "接收与复核作业" : "选择成绩单目录", prompt: "选择",
            hint: recheck ? "选择提交时使用的目录。随后请选择教师留存的 sim.txt，按每份答卷中的网络配置重新评分。" :
            (combined ? "选择含 name.txt 和实验成绩的目录。可同时放入期中成绩 name0.txt。" : "选择保存了实验成绩的目录。")) else { return }
        var rubric: String?
        if recheck {
            guard let text = try chooseWorksheet(in: folder) else { return }
            let issues = assessment(text).errors
            guard issues.isEmpty else { message(issues.prefix(12).joined(separator: "\n")); return }
            rubric = text
        }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
        var scores = [String: String]()
        var unreadable = [String]()
        for file in files where file.pathExtension.lowercased() == "txt" {
            let lower = file.lastPathComponent.lowercased()
            if ["sim.txt","namea.txt","namei.txt","ks.txt","复核记录.txt"].contains(lower) { continue }
            let roster = lower == "name.txt" || lower == "name0.txt"
            if roster && !combined { continue }
            do {
                let body = try readExamText(file)
                if !recheck || body.hasPrefix(ClassicExam.Submission.marker) {
                    scores[roster ? lower : file.lastPathComponent] = body
                }
            } catch { unreadable.append(file.lastPathComponent) }
        }
        var table: String
        if let rubric {
            table = ClassicExam.regrade(scores) { snapshot in
                let lab = try Diagram(data: snapshot)
                return ClassicExam.assess(rubric, config: lab.config, links: lab.links, visible: lab.visible)
            }
        } else {
            var weight = 100
            if combined {
                guard scores["name.txt"] != nil else { message("当前目录没有可读的 name.txt 文件，无法合并。"); return }
                let alert = NSAlert()
                alert.messageText = "实验题占百分比为"
                let field = NSTextField(string: "100")
                field.frame = NSRect(x: 0, y: 0, width: 150, height: 22)
                alert.accessoryView = field
                alert.window.initialFirstResponder = field
                alert.addButton(withTitle: "确定")
                alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                guard let n = Int(field.stringValue), (0...100).contains(n) else { message("请输入 0 到 100 的整数。"); return }
                weight = n
            }
            table = ClassicExam.summary(scores, practiceWeight: weight)
        }
        if !unreadable.isEmpty { table += "\n跳过无法读取的文件  " + unreadable.sorted().joined(separator: "、") }
        try showReport(table, title: recheck ? "作业复核" : "成绩汇总", filename: recheck ? "复核记录.txt" : "namea.txt", folder: folder)
    }

    private func showReport(_ text: String, title: String, filename: String, folder: URL? = nil) throws {
        help.show("Form3", title: title, text: text)
        let options = NSAlert()
        options.messageText = title
        let lines = text.split(separator: "\n")
        if let index = lines.firstIndex(where: { $0.hasPrefix("考试人数") }) {
            options.informativeText = lines[index...].prefix(2).joined(separator: "\n")
        } else {
            options.informativeText = lines.suffix(2).joined(separator: "\n")
        }
        options.addButton(withTitle: "查看明细")
        options.addButton(withTitle: "保存…")
        options.addButton(withTitle: "打印…")
        let response = options.runModal()
        if response == .alertSecondButtonReturn { try exportReport(text, filename, title: "保存" + title, folder: folder) }
        if response == .alertThirdButtonReturn {
            let info = NSPrintInfo.shared.copy() as! NSPrintInfo
            info.horizontalPagination = .fit
            info.verticalPagination = .automatic
            let width = max(200, info.paperSize.width - info.leftMargin - info.rightMargin)
            let page = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1))
            page.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
            page.isVerticallyResizable = true
            page.string = title + "\n\n" + text
            page.sizeToFit()
            let job = NSPrintOperation(view: page, printInfo: info)
            job.jobTitle = title
            job.run()
        }
    }

    @discardableResult private func exportReport(_ text: String, _ name: String, title: String, folder: URL? = nil) throws -> Bool {
        let dialog = NSSavePanel()
        dialog.title = title
        dialog.nameFieldStringValue = name
        dialog.directoryURL = folder ?? workingFolder
        guard dialog.runModal() == .OK, let url = dialog.url else { return false }
        try Data(text.utf8).write(to: url, options: .atomic)
        return true
    }
}
