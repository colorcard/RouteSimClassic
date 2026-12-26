import Foundation

@main
struct ExamTest {
    static func main() throws {
        let config = [
            "PCA": ["ip": "10.0.0.1 255.255.255.0"],
            "PCB": ["ip": "10.0.0.2 255.255.255.0"],
            "PCC": ["ip": "10.0.0.3 255.255.255.0"],
            "SWA": ["vlan":"1|2|", "1":"SWAf1|SWAf2|", "2":"SWAf3|SWAf6|", "f8 trunk":"yes", "f8 dot1q":"yes"],
            "ROA": ["hostname:":"abc", "IOS":"ok!", "ip route":"10.0.1.0 255.255.255.0 10.0.0.1|10.0.2.0 255.255.255.0 10.0.0.2|"],
            "ROB": ["hostname:":"abc","IOS":"old"]
        ]
        let links = ["PCA":"SWAf1", "PCB":"SWAf2", "PCC":"SWAf3"]
        let rules = """
        要求
        ping PCA->PCB;10
        !ping PCA->PCC；5
        SWAf6=2;2
        SWAf8=trunk;2
        SWAf8 dot1q=yes;1
        set RouterA
        hostname:=abc;3
        IOS=ok!;2
        ip route=10.0.2.0 255.255.255.0 10.0.0.2;1
        end
        [ROB]
        IOS=ok!;5
        """
        let result = ClassicExam.grade(rules, config: config, links: links)
        print(result)
        precondition(result.hasSuffix("sum:=26") && result.contains("26 / 31"))
        let check = { (s: String) in ClassicExam.grade(s, config: config, links: links) }
        precondition(check("hostname:=abc;2\r\nHOSTNAME=abc;2").contains("2 / 2"))
        precondition(check("[ROA]\nhostname:=abc;2\n[ROB]\nhostname:=abc;3").contains("5 / 5"))
        precondition(check("!ping NOPE->PCA;4\n!ping PCA->PCH;6").contains("0 / 10"))
        precondition(check("ping PCA->10.0.0.2;1.5\nPCA ip=10.0.0.1 255.255.255.0;2.5").contains("4 / 4"))
        precondition(check("\u{feff}set RouterA\r\nIOS=ok!;5\r\nend\r\nSWAf6=1;3").contains("5 / 8"))
        precondition(check("SWAf6=2;nan\nSWAf6=1;-3\nSWAf3=2;inf").contains("0 / 0"))
        // The original criteria in the bundled Form99 worksheet sum to 100.
        if let data = try? Data(contentsOf: URL(fileURLWithPath: "Resources/forms.json")),
           let forms = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let form = forms["Form99"] as? [String: Any], let controls = form["children"] as? [[String: Any]],
           let memo = controls.first(where: { $0["name"] as? String == "Memo2" })?["p"] as? [String: Any],
           let original = memo["Lines.Strings"] as? [String] {
            let worksheet = check(original.joined(separator: "\r\n"))
            precondition(worksheet.contains(" / 100\n") && !worksheet.contains("未识别"))
        }
        let combined = ClassicExam.summary(["甲.txt":"[成绩]\r\nsum=90", "乙.txt":"sum:=60",
                                            "name.txt":"甲:1;80\r\n乙:2;100",
                                            "name0.txt":"乙:2;40\n甲:1;95"], practiceWeight:50)
        print(combined)
        precondition(combined.contains("甲\t1\t80\t90\t85\t95\t88"))
        precondition(combined.contains("乙\t2\t100\t60\t80\t40\t68"))
        precondition(combined.contains("总平均分数: 78"))
        let practice = ClassicExam.summary(["甲.txt":result, "乙.txt":"[成绩]\nsum:=90", "namea.txt":"sum:=20"])
        precondition(practice.contains("考试人数: 2") && practice.contains("总平均分数: 58") && practice.contains("≥90: 1人"))
        let partial = ClassicExam.summary(["甲.txt":"sum:=80","乙.txt":"其他"], theory:"甲:001;100\n乙:002;86", practiceWeight:30)
        precondition(partial.contains("总平均分数: 94") && partial.contains("缺项"))
        let noPractical = ClassicExam.summary([:], theory:"甲:1;90", practiceWeight:0)
        precondition(noPractical.contains("总平均分数: 90"))
        let duplicateNames = ClassicExam.summary(["甲.txt":"sum:=80"], theory:"甲:1;100\n甲:2;86", practiceWeight:50)
        precondition(duplicateNames.contains("考试人数: 0") && duplicateNames.contains("未匹配实验成绩"))
        precondition(ClassicExam.summary([:]).contains("考试人数: 0"))
        let draft = ClassicExam.worksheet(config: config, visible: config.keys.sorted())
        let generated = ClassicExam.assess(draft, config: config, links: links)
        precondition(generated.errors.isEmpty && generated.earned == 100 && generated.maximum == 100)
        precondition(draft.contains("SWAf3=2;") && draft.contains("SWAf8=trunk;"))
        precondition(!draft.contains("password") && !draft.contains("hostname"))
        let hidden = ClassicExam.assess("SWAf6=2;5", config: config, links: [:], visible: ["PCA"])
        precondition(hidden.earned == 0)
        let invalid = ClassicExam.assess("ping PCA;5\nSWAf6=2;5\nSWAf6=2;5\nX=-;NaN", config: config, links: links)
        precondition(invalid.errors.count == 3)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = Data("[PCA]\r\nPCA ip=10.0.0.1 255.255.255.0\r\n".utf8)
        let answer = try ClassicExam.Submission(name: " 张三 ", number: "003", labAddress: "10.0.0.1", points: 99,
                                                 snapshot: sample, report: "test\nsum:=99")
        try answer.deliver(to: folder)
        let saved = try String(contentsOf: folder.appendingPathComponent("003.txt"), encoding: .utf8)
        do { try answer.deliver(to: folder); preconditionFailure("Replaced an existing answer") }
        catch ClassicExam.Submission.Failure.duplicate {}
        let read = try ClassicExam.Submission.read(saved.replacingOccurrences(of: "\n", with: "\r\n"))
        precondition(read.name == "张三" && read.number == "003" && read.snapshot == sample && read.labAddress == "10.0.0.1")
        for name in ["../other", ".hidden", "sim", "naME", "A\nsum:=20", "a/b", "a:b", "a\\b", ""] {
            let bad = try? ClassicExam.Submission(name: name, number: "", labAddress: "", points: 50, snapshot: sample, report: "")
            precondition(bad == nil)
        }
        let anonymous = try ClassicExam.Submission(name: "", number: "", labAddress: "10.0.0.9", points: 10, snapshot: sample, report: "")
        precondition(anonymous.filename == "10.0.0.9.txt")
        let answerFiles = ["003.txt":saved, "bad.txt":ClassicExam.Submission.marker, "sim.txt":"sum:=5"]
        let scan = ClassicExam.summary(answerFiles, theory: "张三:003;81", practiceWeight: 50)
        precondition(scan.contains("张三\t003\t81\t99\t90"))
        let regrade = ClassicExam.regrade(answerFiles) { bytes in
            precondition(bytes == sample)
            return ClassicExam.assess("ping PCA->PCB;25", config: config, links: links)
        }
        precondition(regrade.contains("原报 99  复核 25") && regrade.contains("总平均分数: 25") && regrade.contains("bad.txt"))
        print("Verified local grading, worksheet generation, submission, independent regrading, combined scores and grade brackets.")
    }
}
