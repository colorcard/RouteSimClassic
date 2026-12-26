import AppKit

typealias IniSections = [String: [String: String]]

enum ClassicFile {
    enum ReadError: LocalizedError {
        case invalid
        var errorDescription: String? { "无法读取这个文件，请选择 RouteSim 的 INI 配置文件。" }
    }
    static let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static func string(_ data: Data) throws -> String {
        guard data.count < 16_777_216, !data.contains(0),
              let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb) else { throw ReadError.invalid }
        return s.replacingOccurrences(of: "\u{feff}", with: "")
    }
    static func read(_ data: Data) throws -> IniSections {
        var config = IniSections()
        var section = ""
        for raw in try string(data).split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                let label = String(line.dropFirst().dropLast())
                switch label.lowercased() {
                case "device": section = "device"
                case "edit": section = "Edit"
                case "computer": section = "computer"
                case "internet": section = "internet"
                case "routesimmac": section = "RouteSimMac"
                default: section = label.count <= 3 && ["ro","sw","pc"].contains(String(label.lowercased().prefix(2))) ? label.uppercased() : label
                }
                if config[section] == nil { config[section] = [:] }
                continue
            }
            guard !section.isEmpty, let equal = line.firstIndex(of:"="), equal != line.startIndex else { throw ReadError.invalid }
            var key = String(line[..<equal]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: equal)...])
            var dest = section
            if section.hasPrefix("PC") {
                if key.count >= 3, key.uppercased().hasPrefix("PC"), key.prefix(3).last?.isLetter == true {
                    dest = String(key.prefix(3)).uppercased()
                    key = String(key.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
            } else if section.count==3 && (section.hasPrefix("RO") || section.hasPrefix("SW")),
                      key.count>3 && key.prefix(3).uppercased()==section {
                key=key.dropFirst(3).lowercased()
            }
            if section == "Edit" { key = "edit" + String(key.dropFirst(4).prefix(1)).uppercased() + key.dropFirst(5).lowercased() }
            if section == "internet" || dest.hasPrefix("PC") || key.lowercased().hasSuffix(" to") {
                key = key.lowercased()
            }
            config[dest, default: [:]][key] = value
        }
        guard config.keys.contains(where: { $0 == "device" || $0 == "PC" || $0 == "internet" || Diagram.devices.contains($0) }) else { throw ReadError.invalid }
        return config
    }

    private static func externalKey(_ name:String,_ key:String) -> String {
        if name.count==3 && name.hasPrefix("PC") {
            return name + (key=="x" || key=="y" ? "" : " ") + key
        }
        guard name.count==3, name.hasPrefix("RO") || name.hasPrefix("SW") else {return key}
        if key.hasSuffix(" to") || key.hasSuffix(" ip") || key.hasSuffix(" trunk") || key.hasSuffix(" dot1q")
            || key.hasSuffix(" trunk allowed") || key.hasSuffix(" native") {return name+key}
        if key.hasSuffix("x") || key.hasSuffix("y"),Diagram.ports.contains(name+String(key.dropLast())) {return name+key}
        return key
    }
    static func write(_ config: IniSections) -> Data {
        var lines = [String]()
        for name in config.keys.sorted() {
            guard let fields = config[name], !fields.isEmpty else { continue }
            lines.append("[\(name)]")
            for key in fields.keys.sorted(by: { a,b in
                if a == "vlan" { return b != a }
                if b == "vlan" { return false }
                return a.localizedStandardCompare(b) == .orderedAscending
            }) {
                let value = fields[key]!.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
                lines.append("\(externalKey(name,key))=\(value)")
            }
        }
        let text = lines.joined(separator:"\r\n") + "\r\n"
        return text.data(using: gb) ?? Data(text.utf8)
    }
    static let base: IniSections = {
        guard let data = try? Data(contentsOf: Forms.resources.appendingPathComponent("sim.ini")),
              let config = try? read(data) else { return [:] }
        return config
    }()
}

struct Annotation {
    var text = ""
    var width: CGFloat = 65
    var color = 0
}

/// Keep the VCL child order intact. The original save routine uses the ordinal, not the name.
struct Diagram {
    static let main = Forms.all["main"]!
    static let controls = main.children.filter { ["TImage","TLabel","TEdit","TToolBar","TStatusBar","TCheckBox"].contains($0.type) }
    static let all = Dictionary(uniqueKeysWithValues: controls.map { ($0.name, $0) })
    static let devices = controls.filter { $0.type == "TImage" && $0.name.count == 3 }.map(\.name)
    static let ports = controls.filter { $0.type == "TImage" && $0.str("OnClick") == "SWAf1Click" && $0.flag("Enabled",true) }.map(\.name)
    static let edits = controls.filter { $0.type == "TEdit" }.map(\.name).sorted()
    var positions = [String: NSPoint]()
    var notes = [String: Annotation]()
    var displayIPs = false
    var layer3=Set<String>()
    var archive:String?
    var toolbar = true
    var config = ClassicFile.base
    var links = [String:String]()
    private var firstEndpoints = Set<String>()
    var visible: [String] { Self.devices.filter { positions[$0] != nil } }
    var internetAddress:String? {
        get { config["internet"]?["ipaddress0"] ?? config["PCI"]?["ip"]?.split(separator:" ").first.map(String.init) }
        set { config["internet",default:[:]]["ipaddress0"]=newValue }
    }

    static func mainName(_ id:String) -> String { String(id.prefix(3)) }
    static func label(_ id: String) -> String {
        "L" + String(id.prefix(1)) + String(id.suffix(1))
    }
    static func group(_ item:String) -> String {
        if item == "TFTP" { return "PCA" }
        if item == "lpi" || item == "lpii" { return "PCI" }
        if item.hasPrefix("L"), item.count>=3 {
            let c = String(item.dropFirst().prefix(1)), suffix = String(item.dropFirst(2).prefix(1))
            return (["P":"PC","R":"RO","S":"SW"][c] ?? "") + suffix
        }
        if item.hasPrefix("Edit") { return item }
        return mainName(item)
    }
    func rect(_ item: String) -> NSRect {
        guard let node = Self.all[item] else { return .zero }
        let group = Self.group(item)
        var result = node.frame
        if let old = Self.all[group]?.frame.origin, let current = positions[group] {
            result = result.offsetBy(dx:current.x-old.x,dy:current.y-old.y)
        }
        if let note = notes[item] { result.size.width = note.width }
        return result
    }
    func anchor(_ port:String) -> NSPoint {
        let rect = rect(port)
        let delta: NSPoint
        if port == "PCI" { delta = NSPoint(x:61,y:61) }
        else if port.hasPrefix("PC") { delta = NSPoint(x:16,y:16) }
        else if port.hasSuffix("s0") || port.hasSuffix("s1") { delta = NSPoint(x:port=="ROGs0" ? 9:18,y:6) }
        else { delta = NSPoint(x:10,y:7) }
        return NSPoint(x: rect.minX + delta.x, y: rect.minY + delta.y)
    }
    mutating func add(_ id:String) {
        guard let original = Self.all[id], positions[id] == nil else { return }
        positions[id] = original.frame.origin
        if id.hasPrefix("Edit") { notes[id] = Annotation() }
    }
    mutating func disconnect(_ port:String) {
        if let remote = links.removeValue(forKey:port) {
            links.removeValue(forKey:remote)
            firstEndpoints.remove(port);firstEndpoints.remove(remote)
        }
    }
    @discardableResult mutating func connect(_ a: String, _ b:String) -> Bool {
        guard Self.ports.contains(a),Self.ports.contains(b),Self.mainName(a) != Self.mainName(b),
              positions[Self.mainName(a)] != nil, positions[Self.mainName(b)] != nil else { return false }
        disconnect(a); disconnect(b)
        links[a] = b; links[b] = a
        firstEndpoints.insert(a)
        return true
    }
    mutating func remove(_ id:String) {
        for key in links.keys.filter({Self.mainName($0) == id}) { disconnect(key) }
        positions[id] = nil
        notes[id] = nil
        config[id] = ClassicFile.base[id]
        layer3.remove(id)
        if id=="PCI" {config["internet"]=nil}
    }

    init() {}
    init(data: Data) throws {
        let input = try ClassicFile.read(data)
        config = ClassicFile.base.merging(input) { _, loaded in loaded }
        let saved = config.removeValue(forKey: "device") ?? [:]
        let edits = config.removeValue(forKey: "Edit") ?? [:]
        for (index, node) in Self.controls.enumerated() {
            guard let entry = saved[String(index)] else { continue }
            let show = entry.hasSuffix("*")
            if node.type == "TToolBar" { toolbar = show }
            if node.name == "LPAi" { displayIPs = show }
            guard show, Self.devices.contains(node.name) || node.type == "TEdit" else { continue }
            let parts = entry.dropLast().split(separator:",")
            guard parts.count==2,let x=Int(parts[0]),let y=Int(parts[1]),(-100...10000).contains(x),(-100...10000).contains(y) else { throw ClassicFile.ReadError.invalid }
            add(node.name)
            positions[node.name] = NSPoint(x:x,y:y)
            if node.type == "TEdit" {
                let key = "edit" + node.name.suffix(1)
                notes[node.name] = Annotation(text:edits[key] ?? "", width:CGFloat(max(16,min(1500,Int(edits[key+"w"] ?? "") ?? 65))), color:Int(edits[key+"c"] ?? "") ?? 0)
            }
        }
        let flags = config.removeValue(forKey: "RouteSimMac") ?? [:]
        archive=flags["session"]
        displayIPs = flags["showIPs"].map{$0=="1"} ?? displayIPs
        toolbar = flags["toolbar"].map{$0=="1"} ?? toolbar
        layer3=Set((flags["layer3"] ?? "").split(separator:",").map(String.init))
        for id in Self.devices where id.hasPrefix("SW") && config[id]?["ip routing"]=="yes" {layer3.insert(id)}
        if saved.isEmpty {
            for id in Self.devices where input[id] != nil && input[id] != ClassicFile.base[id] { add(id) }
            if internetAddress != nil { add("PCI") }
        }
        for port in Self.ports {
            let device = Self.mainName(port)
            let part = String(port.dropFirst(3))
            let key = part.isEmpty ? "to" : part + " to"
            let remote = config[device]?.removeValue(forKey: key)
            config[device]?.removeValue(forKey: part+"x")
            config[device]?.removeValue(forKey: part+"y")
            guard let raw = remote, !raw.isEmpty else { continue }
            let target = raw.replacingOccurrences(of:" ",with:"")
            // The first endpoint has a trailing "f" on its peer name. The paint
            // routine uses that flag to draw each line just once.
            let plain=Self.ports.first { $0.caseInsensitiveCompare(target) == .orderedSame }
            let marked=target.lowercased().hasSuffix("f") && plain==nil
            if let other = plain ?? (marked ? Self.ports.first { $0.caseInsensitiveCompare(String(target.dropLast())) == .orderedSame } : nil) {
                if saved.isEmpty { add(device); add(Self.mainName(other)) }
                if links[port] == nil && links[other] == nil { connect(port,other) }
                if marked && links[port] == other {firstEndpoints.remove(other);firstEndpoints.insert(port)}
            }
        }
    }
    func encoded() -> Data {
        var data = config
        for (index, node) in Self.controls.enumerated() {
            let group = Self.group(node.name)
            var show = positions[group] != nil
            if node.type=="TImage" && node.name.count>3 && links[node.name] != nil {show=false}
            if node.name=="lpi" {show=false}
            if node.name=="lpii" {show=show && internetAddress != nil}
            if node.name.hasPrefix("LP") && node.name.hasSuffix("i") { show = show && displayIPs }
            if ["TToolBar","TCheckBox"].contains(node.type) { show = toolbar }
            if node.type=="TStatusBar" { show = true }
            let r = rect(node.name)
            data["device",default:[:]][String(index)] = "\(Int(r.minX)),\(Int(r.minY))" + (show ? "*" : "")
        }
        for key in Self.edits {
            let name = "edit" + key.suffix(1)
            let a = notes[key] ?? Annotation()
            data["Edit",default:[:]][name] = a.text
            data["Edit",default:[:]][name+"w"] = String(Int(a.width))
            if a.color != 0 { data["Edit",default:[:]][name+"c"] = String(a.color) }
        }
        for (port,other) in links {
            let id = Self.mainName(port)
            let field = String(port.dropFirst(3))
            let center = anchor(port)
            data[id,default:[:]][field.isEmpty ? "to":field+" to"] = other+(firstEndpoints.contains(port) ? "f":"")
            data[id,default:[:]][field+"x"] = String(Int(center.x))
            data[id,default:[:]][field+"y"] = String(Int(center.y))
        }
        if displayIPs || !toolbar { data["RouteSimMac"] = ["showIPs": displayIPs ? "1" : "0","toolbar":toolbar ? "1":"0"] }
        if !layer3.isEmpty { data["RouteSimMac",default:[:]]["layer3"]=layer3.sorted().joined(separator:",") }
        if let archive {data["RouteSimMac",default:[:]]["session"]=archive}
        return ClassicFile.write(data)
    }
}
