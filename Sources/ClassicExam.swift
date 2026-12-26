import Foundation

/// Local sim.txt exercises and name.txt score sheets. All inputs are supplied by the document controller.
enum ClassicExam {
    private static func trim<S: StringProtocol>(_ s: S) -> String {
        String(s).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
    }

    private static func lines(_ text: String) -> [String] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(trim)
    }

    private static func score(_ n: Double) -> String {
        let s = String(format: "%.2f", n)
        return s.hasSuffix(".00") ? String(s.dropLast(3)) : s.hasSuffix("0") ? String(s.dropLast()) : s
    }

    private static func number(_ s: String) -> Double? {
        guard let n = Double(trim(s)), n.isFinite, n >= 0, n <= 1_000_000 else { return nil }
        return n
    }

    private static func device(_ s: String) -> String {
        let id = trim(s).uppercased().replacingOccurrences(of: " ", with: "")
        for (full, short) in [("ROUTER", "RO"), ("SWITCH", "SW"), ("HOST", "PC")] {
            if id.hasPrefix(full) && id.count == full.count + 1 { return short + id.suffix(1) }
        }
        return id
    }

    private static func key(_ s: String) -> String {
        let name = s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name.hasSuffix(":") ? String(name.dropLast()) : name
    }

    private struct Lab {
        typealias Fields = [String: String]
        let network: Forwarding
        let nodes: [String: Fields]

        init(_ config: [String: Fields], links: [String: String]) {
            var records: [String: Fields] = [:]
            for (section, settings) in config {
                let name = device(section)
                for (k, v) in settings {
                    let field = key(k)
                    if name == "PC" && field.hasPrefix("pc") && field.dropFirst(3).first == " " {
                        records[String(field.prefix(3)).uppercased(), default: [:]][trim(field.dropFirst(3))] = trim(v)
                    }
                    records[name, default: [:]][field] = trim(v)
                }
            }
            for (from, to) in links where from.count >= 3 {
                let name = String(from.prefix(3)).uppercased()
                let port = String(from.dropFirst(3)).lowercased()
                records[name, default: [:]][trim(port + " to")] = to
            }
            if links["PCI"] != nil || links.values.contains("PCI") {
                let ip = records["INTERNET"]?["ipaddress0"] ?? records["INTERNET"]?["ipaddress"] ?? records["PCI"]?["ip"] ?? "133.0.0.2"
                records["PCI", default: [:]]["ip"] = ip
            }
            nodes = records
            network = Forwarding(config: records, links: links)
        }

        private func ip(_ value: String) -> String? {
            let text = value.prefix { !" /|".contains($0) }
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4, parts.allSatisfy({ UInt8($0).map { String($0) } == String($0) }),
                  let first = UInt8(parts[0]), first > 0, first < 224 else { return nil }
            return String(text)
        }

        private func addresses(_ endpoint: String) -> [String] {
            if let direct = ip(endpoint), direct == endpoint { return [direct] }
            let id = device(endpoint)
            let name = String(id.prefix(3))
            guard let fields = nodes[name] else { return [] }
            let port = String(id.dropFirst(3)).lowercased()
            let names = port.isEmpty
                ? fields.keys.sorted().filter { $0 == "ip" || $0.hasSuffix(" ip") }
                : [port + " ip", port + "a ip", port + "b ip"]
            return names.compactMap { fields[$0].flatMap(ip) }
        }

        func ping(_ test: String) -> Bool {
            let negative = test.first == "!"
            let pair = test.dropFirst(negative ? 5 : 4).replacingOccurrences(of: "→", with: "->")
                .components(separatedBy: "->").map(trim)
            guard pair.count == 2 else { return false }
            let name = device(pair[0])
            let targets = addresses(pair[1])
            // An unknown device or a missing IP cannot pass a negative ping test.
            guard nodes[name] != nil, !addresses(name).isEmpty, !targets.isEmpty else { return false }
            let reachable = targets.contains { network.ping(from: name, to: $0) }
            return reachable != negative
        }

        func matches(_ field: String, _ expected: String, scope: String?) -> Bool {
            let prefix = String(field.prefix(3)).uppercased()
            if ["RO", "SW", "PC"].contains(String(prefix.prefix(2))), prefix.count == 3,
               prefix.last?.isLetter == true, nodes[prefix] != nil {
                return matchesField(trim(field.dropFirst(3)), expected, in: prefix)
            }
            if let name = scope { return matchesField(field, expected, in: name) }
            // An unscoped condition is one question, even when several sections match.
            return nodes.keys.contains { matchesField(field, expected, in: $0) }
        }

        private func matchesField(_ field: String, _ expected: String, in name: String) -> Bool {
            guard let section = nodes[name] else { return false }
            if name.hasPrefix("SW"), field.count == 2, field.first == "f", field.last?.isNumber == true {
                let trunk = section[field + " trunk"]?.lowercased() == "yes" || section[field]?.lowercased() == "trunk"
                if trunk || expected.lowercased() == "trunk" { return trunk && expected.lowercased() == "trunk" }
                let members = section[expected]?.lowercased().split(separator: "|") ?? []
                return members.contains { $0 == name.lowercased() + field || $0 == field } || section[field] == expected
            }
            guard let stored = section[field] else { return false }
            if stored == expected { return true }
            if stored.contains("|") && !expected.contains("|") {
                return stored.split(separator: "|").contains { trim($0) == expected }
            }
            return false
        }
    }

    typealias Config = [String: [String: String]]
    struct Assessment {
        let text: String
        let earned: Double
        let maximum: Double
        let errors: [String]
    }

    static func grade(_ requirements: String, config: Config, links: [String: String]) -> String {
        assess(requirements, config: config, links: links).text
    }

    static func assess(_ requirements: String, config: Config, links: [String: String],
                       visible: [String]? = nil) -> Assessment {
        // Default VLAN entries exist for switches before they are placed on the board.
        let active = visible.map(Set.init)
        let settings = config.filter { name, _ in
            guard let active else { return true }
            return active.contains(name) || (name == "internet" && active.contains("PCI"))
        }
        let lab = Lab(settings, links: links)
        var issues = [String]()
        var earned = 0.0, maximum = 0.0
        var report = ["得分    考试要求"]
        var scope: String?
        var seen = Set<String>()
        for (index, line) in lines(requirements).enumerated() {
            let failure = "第 " + String(index + 1) + " 行"
            let lower = line.lowercased()
            if line.isEmpty { report.append(""); continue }
            if line.first == "[" && line.last == "]" { scope = device(String(line.dropFirst().dropLast())) }
            if lower.hasPrefix("set ") { scope = device(String(line.dropFirst(4))) }
            if lower == "end" { scope = nil }
            guard let split = line.lastIndex(where: { $0 == ";" || $0 == "；" }),
                  let points = number(trim(line[line.index(after: split)...])) else {
                if line.contains(";") || line.contains("；") { issues.append(failure + "的分数无效") }
                report.append("*       " + line)
                continue
            }
            let condition = trim(line[..<split])
            let normalized = condition.lowercased()
            let ok: Bool
            let identity: String
            if normalized.hasPrefix("ping ") || normalized.hasPrefix("!ping ") {
                identity = normalized.filter { !$0.isWhitespace }.replacingOccurrences(of: "→", with: "->")
                let endpoints = identity.dropFirst(normalized.hasPrefix("!") ? 5 : 4).components(separatedBy: "->")
                if endpoints.count != 2 || endpoints.contains("") { issues.append(failure + "的探测目标不完整") }
                ok = lab.ping(condition)
            } else if let equals = condition.firstIndex(of: "=") {
                let field = key(String(condition[..<equals]))
                let expected = trim(condition[condition.index(after: equals)...])
                if field.isEmpty || expected.isEmpty { issues.append(failure + "的配置要求不完整") }
                identity = (scope ?? "*") + "." + field + "=" + expected
                ok = !field.isEmpty && lab.matches(field, expected, scope: scope)
            } else {
                issues.append(failure + "的评分条件无法识别")
                report.append("*       " + line + "（未识别）")
                continue
            }
            guard seen.insert(identity).inserted else {
                issues.append(failure + "的评分条件重复")
                report.append("*       " + line + "（重复）")
                continue
            }
            maximum += points
            if ok { earned += points }
            report.append(score(ok ? points : 0) + "       " + line)
        }
        report.append("成绩  " + score(earned) + " / " + score(maximum))
        report.append("sum:=" + score(earned))
        if maximum <= 0 { issues.append("请至少提供一项有效的评分条件。") }
        return Assessment(text: report.joined(separator: "\n"), earned: earned, maximum: maximum, errors: issues)
    }

    private struct Mark {
        let name: String
        var number = ""
        let points: Double
        var machine = ""
        var fileKey = ""
    }

    private static func roster(_ text: String) -> [Mark] {
        var seen = Set<String>()
        return lines(text).compactMap { line in
            let parts = line.split(omittingEmptySubsequences: false) { ":：;；".contains($0) }.map(trim)
            guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty, let n = number(parts[2]),
                  seen.insert(parts[1]).inserted else { return nil }
            return Mark(name: parts[0], number: parts[1], points: n)
        }
    }

    private static func practice(_ name: String, _ text: String) -> Mark? {
        if text.hasPrefix(Submission.marker) {
            guard let sheet = try? Submission.read(text) else { return nil }
            return Mark(name: sheet.name.isEmpty ? name : sheet.name, number: sheet.number, points: sheet.points,
                        machine: sheet.labAddress, fileKey: name)
        }
        var points: Double?
        var machine = ""
        var section = ""
        for line in lines(text) {
            if line.first == "[", line.last == "]" {
                section = trim(line.dropFirst().dropLast()).lowercased()
                continue
            }
            guard let separator = line.firstIndex(of: "=") else { continue }
            let field = key(String(line[..<separator]))
            let value = trim(line[line.index(after: separator)...])
            if (section == "成绩" && field == "sum") || (section == "sum" && field == "成绩") ||
               (["sum", "成绩"].contains(field) && (section.isEmpty || line.hasPrefix("sum:="))) {
                points = number(value)
            }
            if section == "computer" && field == "id" { machine = value }
        }
        guard let n = points else { return nil }
        return Mark(name: name, points: n, machine: machine, fileKey: name)
    }

    static func summary(_ files: [String: String], theory: String? = nil, midterm: String? = nil,
                        practiceWeight: Int = 100) -> String {
        guard (0...100).contains(practiceWeight) else { return "实验题占百分比应为 0 至 100。" }
        var scores: [String: Mark] = [:]
        var finalSheet = theory, midSheet = midterm
        var unreadable: [String] = []
        for path in files.keys.sorted() {
            guard let raw = files[path] else { continue }
            let last = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
            let name = last.lowercased().hasSuffix(".txt") ? String(last.dropLast(4)) : last
            switch name.lowercased() {
            case "name": if finalSheet == nil { finalSheet = raw }
            case "name0": if midSheet == nil { midSheet = raw }
            case "namea", "namei", "sim", "ks": continue
            default:
                if let row = practice(name, raw) { scores[name] = row }
                else { unreadable.append(name) }
            }
        }
        let concepts = finalSheet.map(roster)
        let mid = midSheet.map(roster)
        let weight = Double(practiceWeight) / 100
        let combined = concepts != nil
        let list = concepts ?? scores.values.sorted { ($0.name, $0.number, $0.fileKey) < ($1.name, $1.number, $1.fileKey) }
        var header = combined ? "序号\t姓名\t考号\t理论\t实验\t成绩" : "序号\t姓名\t考号\t成绩\t计算机标识"
        if mid != nil { header += "\t期中\t总评" }
        var output = [header, String(repeating: "-", count: 55)]
        var results: [Double] = []
        var used = Set<String>()
        let nameCounts = Dictionary(grouping: list, by: \.name)
        let byID = Dictionary(grouping: scores.values.filter { !$0.number.isEmpty }, by: \.number)
        for (index, record) in list.enumerated() {
            var row = [String(index + 1), record.name]
            let unique = nameCounts[record.name]?.count == 1
            let matched = byID[record.number] ?? []
            let byFile = scores[record.number] ?? (unique ? scores[record.name] : nil)
            let legacy = byFile?.number.isEmpty == true ? byFile : nil
            let exercise = !combined ? record : (matched.isEmpty ? legacy : (matched.count == 1 ? matched.first : nil))
            if let found = exercise { used.insert(found.fileKey) }
            var grade: Double?
            if combined {
                row += [record.number, score(record.points), exercise.map { score($0.points) } ?? "缺项"]
                if exercise != nil || practiceWeight == 0 {
                    grade = record.points * (1 - weight) + (exercise?.points ?? 0) * weight
                }
                row.append(grade.map(score) ?? "缺项")
            } else {
                grade = record.points
                row += [record.number.isEmpty ? "—" : record.number, score(record.points), record.machine.isEmpty ? "—" : record.machine]
            }
            if let mid {
                let match = mid.filter { record.number.isEmpty ? $0.name == record.name : $0.number == record.number }
                let first = match.count == 1 ? match[0].points : nil
                row.append(first.map(score) ?? "缺项")
                if let exam = grade, let first { grade = exam * 0.7 + first * 0.3 }
                else { grade = nil }
                row.append(grade.map(score) ?? "缺项")
            }
            if let grade { results.append((grade * 100).rounded() / 100) }
            output.append(row.joined(separator: "\t"))
        }
        if list.isEmpty { output.append("没有可汇总的考生成绩。") }
        let notMatched = scores.keys.filter { !used.contains($0) }.sorted()
        if !notMatched.isEmpty { output.append("未匹配实验成绩  " + notMatched.joined(separator: "、")) }
        if !unreadable.isEmpty { output.append("未读到成绩  " + unreadable.joined(separator: "、")) }
        let mean = results.isEmpty ? "—" : score(results.reduce(0,+) / Double(results.count))
        var counts = Array(repeating: 0, count: 5)
        for total in results { counts[total >= 90 ? 0 : total >= 80 ? 1 : total >= 70 ? 2 : total >= 60 ? 3 : 4] += 1 }
        output.append("考试人数: \(results.count)    总平均分数: \(mean)")
        output.append("≥90: \(counts[0])人，80~89: \(counts[1])人，70~79: \(counts[2])人，60~69: \(counts[3])人，<60: \(counts[4])人")
        return output.joined(separator: "\n")
    }
}

extension ClassicExam {
    /// A draft uses only visible devices and public addressing/interface settings.
    /// Passwords, annotations, and host information never appear in a generated worksheet.
    static func worksheet(config: Config, visible: [String]) -> String {
        var checks = [String]()
        for id in visible.sorted() {
            guard let fields = config[id] else { continue }
            for field in fields.keys.sorted() where field == "ip" || field == "gw" || field.hasSuffix(" ip") {
                guard let value = fields[field], !value.isEmpty, value.allSatisfy({ "0123456789. /".contains($0) }) else { continue }
                let separator = id.hasPrefix("PC") || field == "gw" ? " " : ""
                checks.append(id + separator + field + "=" + value)
            }
            if id.hasPrefix("SW") {
                for i in 1...8 {
                    let port = "f\(i)"
                    if fields[port + " trunk"] == "yes" {
                        checks.append(id + port + "=trunk")
                    } else if let vlan = (fields["vlan"] ?? "").split(separator: "|").first(where: { v in
                        v != "1" && Int(v) != nil && (fields[String(v)] ?? "").split(separator: "|").contains(Substring(id + port))
                    }) {
                        checks.append(id + port + "=" + vlan)
                    }
                }
            }
        }
        guard !checks.isEmpty else {
            return "连通性与地址配置\nPCA ip=192.168.1.1 255.255.255.0;30\nPCB ip=192.168.1.2 255.255.255.0;30\nping PCA->PCB;40"
        }
        let items = checks.prefix(100)
        let weighted = items.enumerated().map { i, c in c + ";" + String(100 / items.count + (i < 100 % items.count ? 1 : 0)) }
        return (["按要求配置网络"] + weighted).joined(separator: "\n")
    }

    /// Each answer is a single UTF-8 text file with a readable score and a snapshot.
    /// Regrading uses only the snapshot and the instructor's own copy of sim.txt.
    struct Submission {
        static let marker = "[RouteSim Mac 答卷 1]"
        let name, number, labAddress: String
        let points: Double
        let snapshot: Data
        let report: String

        enum Failure: LocalizedError {
            case invalidIdentity, invalidFile, duplicate
            var errorDescription: String? {
                switch self {
                case .invalidIdentity: return "请输入姓名或考号。请勿使用路径、控制字符或 sim、name 等保留文件名。"
                case .invalidFile: return "答卷不完整，或不属于 RouteSim Mac 答卷格式。"
                case .duplicate: return "收件目录已有同名答卷。请核对考号，或另选目录。原件已保留。"
                }
            }
        }

        private var stem: String { !number.isEmpty ? number : !name.isEmpty ? name : labAddress }
        var filename: String { stem + ".txt" }

        init(name: String, number: String, labAddress: String, points: Double, snapshot: Data, report: String) throws {
            self.name = trim(name)
            self.number = trim(number)
            self.labAddress = trim(labAddress)
            self.points = points
            self.snapshot = snapshot
            self.report = report
            let forbidden = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/\\:;；：=[]"))
            guard !stem.isEmpty, !stem.hasPrefix("."), !stem.lowercased().hasSuffix(".txt"),
                  !["sim","ks","namea","name0","name","namei","复核记录"].contains(stem.lowercased()),
                  [self.name,self.number,self.labAddress].allSatisfy({ $0.utf8.count <= 128 && $0.rangeOfCharacter(from: forbidden) == nil })
            else { throw Failure.invalidIdentity }
            guard !snapshot.isEmpty, points.isFinite, points >= 0, points <= 1_000_000 else { throw Failure.invalidFile }
        }

        var text: String {
            [Self.marker, "姓名=" + name, "考号=" + number, "模拟地址=" + labAddress,
             "[成绩]", "sum=" + score(points), "[作答]", "ini=" + snapshot.base64EncodedString(),
             "[批阅]", report].joined(separator: "\n")
        }

        static func read(_ text: String) throws -> Submission {
            let parts = text.split(maxSplits: 9, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            guard parts.count == 10, parts[0] == marker, parts[1].hasPrefix("姓名="), parts[2].hasPrefix("考号="),
                  parts[3].hasPrefix("模拟地址="), parts[4] == "[成绩]", parts[5].hasPrefix("sum="),
                  let points = ClassicExam.number(String(parts[5].dropFirst(4))),
                  parts[6] == "[作答]", parts[7].hasPrefix("ini="), parts[8] == "[批阅]",
                  let answer = Data(base64Encoded: String(parts[7].dropFirst(4))) else { throw Failure.invalidFile }
            return try Submission(name: String(parts[1].dropFirst(3)), number: String(parts[2].dropFirst(3)),
                                  labAddress: String(parts[3].dropFirst(5)), points: points, snapshot: answer,
                                  report: String(parts[9]))
        }

        func deliver(to folder: URL) throws {
            let file = folder.appendingPathComponent(filename, isDirectory: false)
            let contents = Data(text.utf8)
            guard contents.count < 16_777_216 else { throw Failure.invalidFile }
            // Exclusive creation avoids replacing a previous attempt or following an existing link.
            do { try contents.write(to: file, options: .withoutOverwriting) }
            catch CocoaError.fileWriteFileExists { throw Failure.duplicate }
        }
    }

    static func regrade(_ files: [String: String], using evaluate: (Data) throws -> Assessment) -> String {
        var corrected = [String: String]()
        var details = [String]()
        for key in files.keys.sorted() {
            guard let text = files[key], text.hasPrefix(Submission.marker) else { continue }
            do {
                let answer = try Submission.read(text)
                let result = try evaluate(answer.snapshot)
                let checked = try Submission(name: answer.name, number: answer.number, labAddress: answer.labAddress,
                                             points: result.earned, snapshot: answer.snapshot, report: result.text)
                guard corrected[checked.filename] == nil else {
                    details.append(key + " 与已有答卷重复，未重复计分。")
                    continue
                }
                corrected[checked.filename] = checked.text
                details.append(key + "  原报 " + score(answer.points) + "  复核 " + score(result.earned) + "\n" + result.text)
            } catch {
                details.append(key + "  无法读取作答配置，未计分。")
            }
        }
        if details.isEmpty { return "目录中没有 RouteSim Mac 答卷。普通成绩文件可使用「模拟实验成绩汇总」。" }
        return ([summary(corrected)] + details).joined(separator: "\n\n")
    }
}
