import Foundation

// The simulation has no socket, subprocess or host-network access.
final class ClassicCLI {
    typealias Section = [String: String]
    var config: [String: Section] = [:]
    var links: [String: String] = [:] {
        didSet { if links != oldValue { syncVTP() } }
    }
    var startup: [String: Section] = [:]

    private final class Session {
        let id: String
        var mode: String
        var ports = [String]()
        var line = "console"
        var vlan = 1
        var setup = Section()
        var rom = Section()
        var transfer: Transfer?
        var vtyTarget: (address: String, peer: Session)?
        var sw: Bool { id.hasPrefix("SW") }
        var pc: Bool { id.hasPrefix("PC") }
        var pix: Bool { id == "ROG" }
        var base: String { sw ? "switch" : (pix ? "pix525" : "router") }
        var physical: [String] {
            if sw { return (1...8).map { "f\($0)" } }
            return pix ? ["e0","e1","e2"] : ["f0","f1","s0","s1"]
        }
        init(_ name: String) {
            id = name
            mode = name.hasPrefix("PC") ? "login" : ">"
        }
    }
    private struct Transfer {
        enum Target { case flash, saveRunning, saveStartup, saveFlash, restoreStartup, restoreRunning }
        let target: Target
        let originalMode: String
        var address = ""
        var filename = ""
    }
    // Simulated PCA storage. Names are labels in the lab, never file paths.
    var archives: [String:Section] = [:]
    private var sessions: [String: Session] = [:]
    let natState = NatState()
    private var network: Forwarding { Forwarding(config: config, links: links, nat: natState) }
    private let unknown = "% Invalid input detected at '^' marker."
    private let incomplete = "% Incomplete command."
    private let ipError = "ip address input error!"
    private static let resources: [String: [String]] = {
        let urls = [Bundle.main.url(forResource: "forms", withExtension: "json"),
                    URL(fileURLWithPath: "Resources/forms.json")]
        guard let data = urls.compactMap({ $0 }).compactMap({ try? Data(contentsOf: $0) }).first,
              let forms = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var result = [String: [String]]()
        for key in ["Form1", "Form7", "Form13", "Form88"] {
            let obj = forms[key] as? [String: Any]
            for child in obj?["children"] as? [[String: Any]] ?? [] {
                guard let name = child["name"] as? String,
                      let props = child["p"] as? [String: Any],
                      let text = props["Lines.Strings"] as? [String] else { continue }
                result[key + "." + name] = text
            }
        }
        return result
    }()
    private func state(_ id: String) -> Session {
        if let session = sessions[id] { return session }
        let session = Session(id)
        sessions[id] = session
        return session
    }
    private func hostname(_ s: Session) -> String {
        config[s.id]?["hostname:"] ?? config[s.id]?["hostname"] ?? s.base
    }
    func welcome(_ device: String) -> String {
        let s = state(device)
        return s.pc && s.mode == "login" ? (Self.resources["Form13.Memo2"] ?? ["Red Hat Linux release 7.3 (Valhalla)", "Kernel 2.4.18-3 on an i686", ""]).joined(separator: "\n") : ""
    }
    func prompt(_ device: String) -> String {
        let local = state(device)
        let s = local.vtyTarget?.peer ?? local
        switch s.mode {
        case "login": return "\(device) login: "
        case "vty-auth": return "enter password: "
        case "server": return "tftp server ip address:"
        case "file": return s.transfer?.target == .flash ? "flash file name:" : "tftp file name:"
        case "pcpass", "enablepass", "consolepass": return "password: "
        case "shell": return "[root@\(device) root]# "
        case "press": return "Press RETURN to get started!"
        case "rom": return s.sw ? "switch:" : "rommon>"
        case "setup": return "Continue with configuration dialog? [yes/no]:"
        case "basic": return "Would you like to enter basic management setup? [yes/no]:"
        case "host": return "Enter host name [\(s.sw ? "Switch" : "Router")]:"
        case "secret": return "Enter enable secret:"
        case "epass": return "Enter enable password:"
        case "vtypass": return s.sw ? "Enter Telnet password:" : "Enter virtual terminal password:"
        case "askvty": return "Would you like to configure a Telnet password? [yes]:"
        case "askgw": return "Would you like to enter a default gateway address? [yes]:"
        case "setupgw": return "IP address of default gateway:"
        case "setupif": return "Enter interface name used to connect to the management network from the above interface summary:"
        case "connector": return "Use the 100 Base-TX (RJ-45) connector? [yes]:"
        case "duplex": return "Operate in full-duplex mode? [no]:"
        case "configureip": return "Configure IP on this interface? [yes]:"
        case "cluster": return "Would you like to enable as a cluster command switch? [no]:"
        case "setupip": return s.sw ? "Enter IP address:" : "IP address for this interface:"
        case "setupmask": return s.sw ? "Enter IP netmask:" : "   Subnet mask for this interface [ ]:"
        case "confirm": return "Enter your selection [2]:"
        default: return hostname(s) + s.mode
        }
    }
    func isSecret(_ device: String) -> Bool {
        let local = state(device)
        return local.vtyTarget?.peer.mode == "vty-auth" || secretPrompt(local.vtyTarget?.peer ?? local)
    }
    private func secretPrompt(_ s: Session) -> Bool {
        ["pcpass", "enablepass", "consolepass", "secret", "epass", "vtypass"].contains(s.mode)
    }
    func resetSession(_ device: String) {
        sessions[device] = nil
        startup[device] = nil
        natState.clear(device)
        for local in sessions.values where local.vtyTarget?.peer.id == device {
            local.vtyTarget = nil
        }
        if device == "PCA" { archives.removeAll() }
    }

    private func help(_ s: Session, _ input: String) -> String {
        if s.pc {
            if s.mode != "shell" { return "user is root and password is linux" }
            return (Self.resources["Form13.Memo3"] ?? ["ifconfig", "ifconfig eth0 <ip> netmask <mask> [up|down]", "route", "route add default gw <ip>", "route del default gw <ip>", "ping <ip address>", "telnet <ip address>", "logout", "init 0"]).joined(separator: "\n")
        }
        let arg = input.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?"))
        let tokens = arg.split(whereSeparator:\.isWhitespace).map(String.init)
        if tokens.first == "access-list" && !s.pix && tokens.count > 1 {
            return aclHelp(tokens)
        }
        if learning && !s.pix {
            let prompt = s.mode == "rom" ? (s.sw ? "switch:" : "rommon>") : s.mode
            let prefix = s.sw ? "??" : "?"
            let lines = Self.resources["Form88.Memo2"] ?? []
            for key in [prefix + prompt + arg, prefix + "#" + arg, prefix + arg] {
                if key != prefix, let i = lines.firstIndex(of:key), i + 1 < lines.count, lines[i+1] == "=" {
                    let result = lines.dropFirst(i + 2).prefix { !$0.hasPrefix("?") && !$0.hasPrefix("---") }
                    let text = result.joined(separator:"\n").trimmingCharacters(in:.newlines)
                    if !text.isEmpty { return text }
                }
                if arg.isEmpty { break }
            }
        }
        let mode = s.mode == "rom" ? (s.sw ? "switch:" : "rommon>") : s.base + s.mode
        let form = s.sw ? "Form7" : "Form1"
        var best: (Int, String)?
        for memo in (learning ? ["Memo6","Memo4"] : ["Memo4","Memo6"]) {
            let lines = Self.resources[form + "." + memo] ?? []
            for i in lines.indices where lines[i].contains("?") {
                let header = lines[i].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ ?"))
                guard header.hasPrefix(mode) else { continue }
                let spec = header.dropFirst(mode.count).split(separator: " ")
                let query = spec.contains("/") ? arg.replacingOccurrences(of:"/",with:" / ") : arg
                let words = query.split(separator: " ")
                guard spec.count == words.count else { continue }
                let pairs = Array(zip(spec, words))
                guard pairs.allSatisfy({ k, v in k.hasPrefix(v) || k.hasPrefix("<") || k == "x" || k == "y" || k == "xxx" || k == "xx" }) else { continue }
                let response = lines.dropFirst(i+1).prefix { !$0.hasPrefix("@") }.joined(separator: "\n").trimmingCharacters(in: .newlines)
                let score = pairs.filter { $0.0 == $0.1 }.count
                if !response.isEmpty && score > (best?.0 ?? -1) { best = (score,response) }
            }
        }
        if let best { return best.1 }
        if ["sh","show","sho"].contains(arg) {
            return choices(for:s,after:tokens).split(separator:" ").map(String.init).joined(separator:"\n") + "\nip route\nip interface brief"
        }
        if arg == "configure terminal" || arg == "router rip" { return "<cr>" }
        if arg.hasPrefix("interface "), portID(tokens.dropFirst().joined(),s) != nil { return "<cr>" }
        if arg.hasPrefix("interface "), let word = tokens.last, word.hasSuffix("/") { return s.sw ? "<1-8>" : "<0-1>" }
        if ["interface serial","interface fastethernet","interface fastethernet 0","interface serial 0"].contains(arg) {
            return arg.hasSuffix(" 0") ? "/" : "<0>  interface slot"
        }
        if arg.hasPrefix("ip address") || arg.hasPrefix("ip route ") || arg == "ip route" {
            switch tokens.count {
            case 2: return "A.B.C.D  IPv4 address"
            case 3: return "A.B.C.D  Subnet mask"
            case 4: return tokens[1] == "route" ? "A.B.C.D  Next hop" : "secondary\n<cr>"
            default: return "<cr>"
            }
        }
        if arg == "ip access-group" { return "<1-199>  Access list" }
        if arg.hasPrefix("ip access-group ") { return tokens.count == 3 ? "in\nout" : "<cr>" }
        if arg == "router ospf" { return "<1-65535>  Process ID" }
        if arg.hasPrefix("router ospf ") { return "<cr>" }
        if let last = tokens.last, !input.hasSuffix(" ?") {
            let matches = choices(for:s,after:Array(tokens.dropLast())).split(separator:" ").filter { $0.lowercased().hasPrefix(last) }
            if !matches.isEmpty { return matches.joined(separator:"\n") }
        }
        let hints = choices(for:s,after:tokens)
        if !hints.isEmpty { return hints.split(separator:" ").joined(separator:"\n") }
        if s.mode == "(vlan)#" { return "vlan <n> [name <name>]\nno vlan <n>\nexit" }
        if s.mode == "(config-vlan)#" { return "name <name>\nexit" }
        if s.mode == "(config-if-range)#" { return "switchport\nchannel-group\nchannel-protocol\nshutdown\nexit" }
        if s.mode.contains("subif") { return "ip address <ip> <mask>\nencapsulation dot1q <n>\nexit" }
        return "% Unrecognized command"
    }

    // The original generic xx/xxx templates overlap. Track the actual address
    // fields so standard, extended, host and wildcard prompts stay distinct.
    private func aclHelp(_ words:[String]) -> String {
        guard let id = Int(words[1]), (1...199).contains(id) else {return "<1-199>  Access list"}
        if words.count == 2 { return "deny\npermit" }
        let extended = id >= 100
        if extended && words.count == 3 { return "icmp\nip\ntcp\nudp" }
        var i = extended ? 4 : 3
        for part in extended ? ["Source","Destination"] : ["Source"] {
            guard i < words.count else { return "A.B.C.D  \(part) address\nany\nhost" }
            if words[i] == "any" { i += 1; continue }
            if words[i] == "host" {
                guard i+1 < words.count else { return "A.B.C.D  \(part) host address" }
                i += 2
            } else {
                guard i+1 < words.count else {
                    return "A.B.C.D  \(part) wildcard bits" + (extended ? "" : "\n<cr>")
                }
                i += 2
            }
        }
        if words.last == "eq" {return "<0-65535>  Port number\nwww\nftp"}
        if extended && i == words.count {
            if words[3] == "icmp" { return "echo\necho-reply\n<cr>" }
            if words[3] == "tcp" || words[3] == "udp" {return "eq\nrange\n<cr>"}
        }
        return "<cr>"
    }

    func run(_ command: String, on device: String) -> String {
        let s = state(device)
        let input = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if let target = s.vtyTarget {
            return vtyInput(s, target.address, target.peer, input)
        }
        return dispatch(input, session: s)
    }

    private func dispatch(_ input: String, session s: Session, remote: Bool = false) -> String {
        let device = s.id
        if let transfer = s.transfer {
            return transferStep(s, transfer, input: input)
        }
        if input == "\u{3}" || input == "\u{1A}" || ["ctrl+c","ctrl+z"].contains(input.lowercased()) {
            s.setup.removeAll()
            if s.pc {
                if s.mode != "shell" { s.mode = "login" }
            } else if s.mode.hasSuffix("#") { s.mode = "#" }
            else if s.mode != "rom" && s.mode != "consolepass" { s.mode = ">" }
            return ""
        }
        if input.lowercased() == "ctrl+break", !remote, !s.pc, s.mode == ">" { s.mode = "rom"; return "" }
        if (!secretPrompt(s) || s.mode == "pcpass") && (input.hasSuffix("?") || input.lowercased() == "help") { return help(s,input.lowercased() == "help" ? "?" : input) }
        let words = input.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let raw = input.split(whereSeparator: \.isWhitespace).map(String.init)
        let cmd = words.joined(separator: " ")
        let section = config[device] ?? [:]
        if (s.mode == "shell" || s.mode == "#"), words.count == 4,
           words[0] == "probe", words[1] == "tcp", let port = Int(words[3]), (1...65535).contains(port) {
            let net = network
            if config["ROG"] != nil { return net.pixProbe(from:device,to:words[2],port:port) }
            return net.tcpProbe(from:device,to:words[2],port:port)
        }
        if !remote, words.first == "telnet", ["shell", ">", "#"].contains(s.mode) {
            guard words.count == 2, ipv4(words[1]) != nil else { return ipError }
            let ip = words[1]
            guard let peer = vtyPeer(from: device, address: ip), peer != device else { return "telnet is denied!" }
            let count = sessions.values.filter { $0.vtyTarget?.peer.id == peer }.count
            let capacity = Int(config[peer]?["vty capacity"] ?? "") ?? 5
            guard count < capacity else { return "All virtual terminals are in use." }
            let target = Session(peer)
            target.mode = "vty-auth"
            s.vtyTarget = (ip, target)
            return "Connected to \(ip)."
        }
        if s.pc { return pcCommand(s, input, words, section) }
        if s.mode == "rom" {
            if cmd == "boot" || cmd == "reset" {
                if section["IOS"] == "ok!" && startup[device] == nil { s.mode = ">"; return "loading IOS ..." }
                return restart(s)
            }
            if cmd.hasPrefix("dir ") { return directory(s, cmd) }
            return romCommand(s,words,raw:input)
        }
        if s.mode == "press" {
            s.mode = section["console-login"] == "login" && section["console-passwd"] != nil ? "consolepass" : ">"
            return ""
        }
        if s.mode == "enablepass" || s.mode == "consolepass" {
            let privileged = s.mode == "enablepass"
            let expected = privileged ? (section["s-password:"] ?? section["password:"]) : section["console-passwd"]
            if input == expected { s.mode = privileged ? "#" : ">"; return "" }
            s.mode = privileged ? ">" : "consolepass"
            return s.sw ? "The password is incorrectness !" : "The password is error !"
        }
        if !s.mode.hasSuffix("#") && s.mode != ">" { return setup(s,input) }
        if cmd.isEmpty || cmd.hasPrefix("!") { return "" }
        if s.pix && ["sh","sho","show"].contains(words[0]) { return show(s,Array(words.dropFirst())) }
        if cmd == "exit" || cmd == "quit" {
            switch s.mode {
            case ">": s.mode = "press"
            case "#": s.mode = ">"
            case "(config)#", "(vlan)#": s.mode = "#"
            case "(config-fr-dlci)#": s.mode = component(s.ports.first ?? "").index != nil ? "(config-subif)#" : "(config-if)#"
            default: s.mode = "(config)#"
            }
            return ""
        }
        if cmd == "end" && s.mode != ">" { s.mode = "#"; return "" }
        if s.mode == ">" || s.mode == "#" {
            if ["en","ena","enab","enabl","enable"].contains(cmd) {
                if s.mode == ">" && (section["s-password:"] != nil || section["password:"] != nil) { s.mode = "enablepass" }
                else if remote && s.mode == ">" { return "% No password set" }
                else { s.mode = "#" }
                return ""
            }
            if cmd == "disable" { s.mode = ">"; return "" }
            if words[0] == "ping" { return words.count == 2 ? ping(device,words[1]) : incomplete }
            if ["sh","sho","show"].contains(words[0]) { return show(s,Array(words.dropFirst())) }
            if words[0] == "telnet" { return "telnet is denied!" }
            if s.mode == ">" { return unknown }
            if words.count == 2 && words[0].count >= 4 && "configure".hasPrefix(words[0]) && "terminal".hasPrefix(words[1]) {
                s.mode = "(config)#"
                return "Enter configuration commands, one per line.  End with CNTL/Z."
            }
            if s.sw && ["vlan d","vlan da","vlan dat","vlan database"].contains(cmd) { s.mode = "(vlan)#"; return "" }
            if cmd == "setup" { s.mode = "setup"; s.setup = [:]; return setupIntro(s) }
            if cmd == "reload" { return restart(s) }
            if ["clear ip nat translation *", "clear ip nat translations *"].contains(cmd) || (s.pix && cmd == "clear xlate") {
                natState.clear(device)
                return ""
            }
            if ["erase startup-config","erase start","write erase","erase nvram:"].contains(cmd) {
                startup[device] = nil
                return "[OK]"
            }
            if words[0] == "dir" { return directory(s,cmd) }
            if words.count == 3 && words[0] == "copy" && words.contains(where: { $0.hasPrefix("tftp") }) {
                return beginTransfer(s,words[1],words[2])
            }
            if ["w","wr","write","write mem","write memory"].contains(cmd) || (words.count == 3 && words[0] == "copy" && words[1].hasPrefix("run") && words[2].hasPrefix("sta")) {
                startup[device] = section
                return "Building configuration...\n[OK]"
            }
            if words.count == 3 && words[0] == "copy" && words[1].hasPrefix("sta") && words[2].hasPrefix("run") {
                guard let saved = startup[device] else { return "% startup-config is not present" }
                config[device] = saved
                return "[OK]"
            }
            return unknown
        }
        if words.count > 1 && words[0] == "do" && ["sh","show"].contains(words[1]) { return show(s,Array(words.dropFirst(2))) }
        var record = section
        let result = configure(s, raw: raw, words: words, record: &record)
        if record != section {
            config[device] = record
            if s.sw { syncVTP() }
        }
        return result
    }

    private func pcCommand(_ s: Session, _ input: String, _ w: [String], _ section: Section) -> String {
        if s.mode == "login" {
            if input == "root" { s.mode = "pcpass"; return "" }
            return input.isEmpty ? "" : "Login incorrect"
        }
        if s.mode == "pcpass" {
            s.mode = input == "linux" ? "shell" : "login"
            return s.mode == "shell" ? "" : "Login incorrect"
        }
        guard let command = w.first else { return "" }
        let cmd = w.joined(separator: " ")
        if ["login","logout","exit","init 0","shutdown -h now"].contains(cmd) {
            if cmd == "init 0" || cmd == "shutdown -h now" { config[s.id,default:[:]]["eth0"] = "down" }
            s.mode = "login"
            return ""
        }
        if command == "ping" { return w.count == 2 ? ping(s.id,w[1]) : incomplete }
        if command == "ifconfig" {
            if cmd == "ifconfig" || cmd == "ifconfig eth0" {
                var result = ["loopback inet addr: 127.0.0.1   mask: 255.0.0.0"]
                if let (ip,mask) = address(section["ip"]), section["eth0"] != "down" {
                    result.insert(" eth0      inet addr: " + ip + "  mask:" + mask, at: 0)
                }
                return result.joined(separator:"\n")
            }
            guard w.count >= 3, w[1] == "eth0" else { return unknown }
            if w.last == "down" {
                config[s.id,default:[:]]["eth0"] = "down"
                config[s.id]?["ip"] = nil
                return ""
            }
            if w[2] == "up" { config[s.id,default:[:]]["eth0"] = "up"; return "" }
            guard w.count >= 5, w[3] == "netmask", validHost(w[2],w[4]) else { return "netmask error!" }
            config[s.id,default:[:]]["ip"] = w[2] + " " + w[4]
            config[s.id]?["eth0"] = "up"
            return ""
        }
        if command == "route" {
            if w.count == 1 { return "default gateway: " + (section["gw"] ?? "") }
            guard w.count >= 4 && ["default","0.0.0.0"].contains(w[2]) && w[3] == "gw" else { return unknown }
            if w[1] == "del" { config[s.id]?["gw"] = nil; return "" }
            guard w[1] == "add", w.count == 5 else { return incomplete }
            guard let (ip,mask) = address(section["ip"]) else { return "please set eth0 ip address!" }
            guard validHost(w[4],mask), sameNet(w[4],ip,mask) else { return "netid error!" }
            config[s.id,default:[:]]["gw"] = w[4]
            return ""
        }
        return "bash: \(command): command not found"
    }
    private func ping(_ id: String, _ target: String) -> String {
        guard ipv4(target) != nil else { return ipError }
        let net = network
        let pass = net.ping(from:id,to:target)
        if !id.hasPrefix("PC") {
            return "Type escape sequence to abort.\nSending 5, 100-byte ICMP Echos to \(target), timeout is 2 seconds:\n" +
                (pass ? "!!!!!\nSuccess rate is 100 percent (5/5)" : ".....\nSuccess rate is 0 percent (0/5)")
        }
        let source = net.source(id,to:target)
        var lines = ["0.207","0.100","0.96","0.207"].map { t in
            pass ? "64 bytes from \(target): icmp_seq=1 ttl=128 time=\(t) ms" : "From \(source) icmp_seq=1 Destination Host Unreachable"
        }
        lines.append(pass ? "4packets transmitted, 4 received, 0% loss, time 2000ms" : "4packets transmitted, 0 received, 100% loss, time 2000ms")
        return lines.joined(separator:"\n")
    }

    // A remote terminal has its own EXEC mode, password prompt and selected
    // interface. Its device configuration is shared with the local console.
    private func vtyPeer(from source: String, address ip: String) -> String? {
        let peers = config.filter { device, fields in
            (device.hasPrefix("SW") || device.hasPrefix("RO")) &&
            fields.contains { $0.key.hasSuffix(" ip") && address($0.value)?.0 == ip }
        }
        guard peers.count == 1, let (id, fields) = peers.first,
              fields["vty-login"] == "login", fields["vty-passwd"]?.isEmpty == false,
              network.telnet(from: source, to: ip) else { return nil }
        return id
    }
    private func vtyInput(_ s: Session, _ ip: String, _ peer: Session, _ input: String) -> String {
        func close(_ response: String) -> String {
            s.vtyTarget = nil
            return response
        }
        let cmd = input.lowercased()
        if ["\u{3}", "\u{1A}", "ctrl+z", "ctrl+c"].contains(cmd) && !peer.mode.hasSuffix("#") {
            return close("Connection closed.")
        }
        guard vtyPeer(from: s.id, address: ip) == peer.id else { return close("Connection lost.") }
        if peer.mode == "vty-auth" {
            guard input == config[peer.id]?["vty-passwd"] else { return close("Login incorrect") }
            peer.mode = ">"
            return ""
        }
        if peer.mode == ">" || peer.mode == "#" {
            if ["exit", "logout", "quit", "disconnect"].contains(cmd) { return close("Connection closed.") }
            if peer.mode == ">" && cmd.hasPrefix("sh") {
                let op = cmd.split(separator:" ").dropFirst().first ?? ""
                if op.hasPrefix("run") || op.hasPrefix("sta") { return unknown }
            }
        }
        let response = dispatch(input,session:peer,remote:true)
        if cmd == "reload" && response.hasPrefix("loading IOS") {
            for other in sessions.values where other.vtyTarget?.peer.id == peer.id { other.vtyTarget = nil }
            state(peer.id).mode = peer.mode
            return response + "\nConnection closed."
        }
        return response
    }
    // MARK: Simulated PCA transfers and serial-console status
    private func labelOK(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 80, !name.hasPrefix(".") else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) }
    }
    private func imageLabel(_ s: Session) -> String {
        config[s.id]?["flash"] ?? (s.sw ? "c2900.bin" : "c2600.bin")
    }
    private func updateLabel(_ s: Session,_ name: String, text: String) -> String {
        guard labelOK(name) else { return "flash:name ?" }
        config[s.id,default:[:]]["flash"] = name.lowercased()
        config[s.id,default:[:]]["IOS"] = "ok!"
        let block = String(repeating:"#",count:63) + "\n"
        return text + "\n" + String(repeating:block,count:text == "loading" ? 4 : 3) + "##########\nok!"
    }
    private func beginTransfer(_ s: Session,_ from: String,_ to: String) -> String {
        let source = from.components(separatedBy:":")
        let dest = to.components(separatedBy:":")
        guard source.count <= 2, dest.count <= 2 else { return unknown }
        let target: Transfer.Target
        switch (source[0],dest[0]) {
        case ("tftp","flash"): target = .flash
        case ("tftp","nvram"),("tftp","startup-config"),("tftp","start"): target = .restoreStartup
        case ("tftp","running-config"),("tftp","run"): target = .restoreRunning
        case ("running-config","tftp"),("run","tftp"): target = .saveRunning
        case ("nvram","tftp"),("startup-config","tftp"),("start","tftp"):
            guard startup[s.id] != nil else { return "% startup-config is not present" }
            target = .saveStartup
        case ("flash","tftp"):
            if source.count == 2 && !source[1].isEmpty && source[1] != imageLabel(s) { return "% File not found" }
            target = .saveFlash
        default: return unknown
        }
        var t = Transfer(target:target, originalMode:s.mode)
        if dest.count == 2 { t.filename = dest[1] }
        if t.filename.isEmpty && source.count == 2 { t.filename = source[1] }
        if !t.filename.isEmpty && !labelOK(t.filename) { return "% Invalid file name" }
        s.transfer = t
        s.mode = "server"
        return ""
    }
    private func transferStep(_ s: Session,_ pending: Transfer,input: String) -> String {
        var t = pending
        let server = s.mode == "server"
        s.transfer = nil
        s.mode = t.originalMode
        if ["ctrl+z","ctrl+c","\u{3}","\u{1a}"].contains(input.lowercased()) { return "" }
        if server { t.address = input }
        else { t.filename = input.lowercased() }
        guard let (pca,_) = address(config["PCA"]?["ip"]), t.address == pca else { return "tftp ip address error" }
        guard network.ping(from:s.id,to:pca) else { return "connect error!" }
        if server && t.filename.isEmpty {
            s.transfer = t
            s.mode = "file"
            return ""
        }
        guard labelOK(t.filename) else { return "% Invalid file name" }
        let key = t.filename
        switch t.target {
        case .flash: return updateLabel(s,t.filename,text:"Now updata IOS")
        case .saveFlash: config["PCA",default:[:]]["tftp flash"] = t.filename
        case .saveRunning: archives[key] = config[s.id] ?? [:]
        case .saveStartup:
            guard let saved = startup[s.id] else { return "% startup-config is not present" }
            archives[key] = saved
        case .restoreStartup, .restoreRunning:
            guard var saved = archives[key] else { return "% File not found" }
            if s.sw {
                for vlan in values(saved["vlan"]) {
                    saved[vlan] = packed(values(saved[vlan]).map { s.id + $0.dropFirst(3) })
                }
            }
            if t.target == .restoreStartup { startup[s.id] = saved }
            else {
                config[s.id,default:[:]].merge(saved) { _, new in new }
                if s.sw { syncVTP() }
            }
        }
        return "copying...\nok!"
    }
    private func romCommand(_ s: Session,_ w: [String],raw: String) -> String {
        if w.isEmpty { return "" }
        if s.sw {
            if w.count == 3 && w[0] == "copy" && w[1].hasPrefix("tftp") && w[2].hasPrefix("flash") {
                return beginTransfer(s,w[1],w[2])
            }
            return unknown
        }
        let consoleLinked = links[s.id+"console"]?.hasPrefix("PC") == true
        if w.count == 3 && w[0] == "copy" && w[1].hasPrefix("xmodem:") && w[2].hasPrefix("flash:") {
            guard consoleLinked else { return "err: the console of router connected not to PC" }
            guard labelOK(String(w[1].dropFirst(7))) else { return "flash:name ?" }
            return updateLabel(s,String(w[2].dropFirst(6)),text:"copying")
        }
        let names = ["IP_ADDRESS","IP_SUBNET_MASK","TFTP_SERVER","TFTP_FILE"]
        let entry = raw.components(separatedBy:"=")
        if entry.count == 2 && names.contains(entry[0]) {
            guard entry[0] == "TFTP_FILE" ? labelOK(entry[1]) : ipv4(entry[1]) != nil else { return "ip address error!" }
            s.rom[entry[0]] = entry[1]
            return ""
        }
        guard w == ["tftpdnld"] else { return unknown }
        guard let ip = s.rom["IP_ADDRESS"], let mask = s.rom["IP_SUBNET_MASK"],
              let server = s.rom["TFTP_SERVER"], let file = s.rom["TFTP_FILE"] else {
            return (Self.resources["Form1.Memo2"] ?? names).map { row in
                guard let name = names.first(where:{ row.contains($0+":") }), let value = s.rom[name],
                      let i = row.firstIndex(of:":") else { return row }
                return String(row[...i])+" "+value
            }.joined(separator:"\n")
        }
        guard consoleLinked else { return "please connected console to PC !" }
        guard let (pca,netmask) = address(config["PCA"]?["ip"]), pca == server else { return "tftp ip address error" }
        guard links[s.id+"f0"] == "PCA", config["PCA"]?["eth0"] != "down",
              ip != server, validHost(ip,mask), sameNet(server,ip,mask), sameNet(server,ip,netmask) else { return "connect error!" }
        return updateLabel(s,file,text:"loading")
    }

    // MARK: Input helpers
    var learning = false
    func complete(_ input: String, on device: String) -> String {
        let local = state(device)
        let s = local.vtyTarget?.peer ?? local
        guard !isSecret(device), !input.hasSuffix(" "), let token = input.split(separator: " ").last else { return input }
        let head = input.lowercased().split(separator: " ").dropLast().map(String.init)
        let choices = choices(for:s,after:head)
        let found = choices.split(separator:" ").filter { $0.lowercased().hasPrefix(token.lowercased()) }
        guard let first = found.first else { return input }
        let exact = found.first(where: { $0.lowercased() == token.lowercased() })
        var result = String(exact ?? first)
        if exact != nil || found.count == 1 { result += " " }
        else {
            for item in found.dropFirst() { result = result.commonPrefix(with:String(item)) }
            guard result.count > token.count else { return input }
        }
        return String(input.dropLast(token.count)) + result
    }
    private func choices(for s:Session,after words:[String]) -> String {
        var head = words
        if head.first == "do" || head.first == "no" { head.removeFirst() }
        if let op = head.first {
            let aliases = ["sh":"show","sho":"show","conf":"configure","config":"configure","int":"interface","sw":"switchport"]
            head[0] = aliases[op] ?? op
        }
        let context = head.joined(separator:" ")
        let choices: String
        switch context {
        case "":
            if s.pc { choices = "ifconfig route shutdown logout login ping init telnet" }
            else {
                switch s.mode {
                case ">": choices = "enable show ping exit telnet"
                case "#": choices = "configure show copy reload write disable exit dir ping setup telnet erase clear" + (s.sw ? " vlan" : "")
                case "rom": choices = "copy dir boot reset tftpdnld"
                case "(config)#": choices = "hostname enable interface access-list ip no line exit end do username" + (s.pix ? " nameif route global nat static access-group" : s.sw ? " router vtp vlan port-channel lacp" : " router frame-relay config-register")
                case "(config-router)#": choices = "network neighbor no exit end version area passive-interface log-adjacency-changes router-id auto-summary"
                case "(config-line)#": choices = "login line password no exit end"
                case "(vlan)#": choices = "vlan no exit"
                case "(config-vlan)#": choices = "name no exit"
                default: choices = "interface ip shutdown description no exit end do" + (s.sw ? " switchport channel-group channel-protocol" : " clock encapsulation frame-relay ppp")
                }
            }
        case "show": choices = "running-config startup-config ip interface cdp access-list version users" + (s.sw ? " vlan vtp etherchannel" : s.pix ? " nameif global static nat route xlate" : " frame-relay etherchannel")
        case "show etherchannel": choices = "summary detail"
        case "show ip route": choices = "connected static rip ospf igrp bgp"
        case "erase": choices = "startup-config nvram:"
        case "clear": choices = s.pix ? "xlate" : "ip"
        case "clear ip": choices = "nat"
        case "clear ip nat": choices = "translation"
        case "write": choices = "memory erase"
        case "frame-relay","frame","fram-relay": choices = "switching interface-dlci local-dlci intf-type route lmi-type"
        case "frame-relay intf-type": choices = "dte dce"
        case "frame-relay lmi-type": choices = "cisco ansi q933a"
        case "ppp": choices = "authentication"
        case "ppp authentication": choices = "chap pap"
        case "channel-protocol": choices = "lacp pagp"
        case "pagp": choices = "learn-method port-priority"
        case "pagp learn-method": choices = "aggregation-port physical-port"
        case "lacp": choices = s.mode == "(config)#" ? "system-priority" : "port-priority"
        case "port-channel": choices = "load-balance"
        case "port-channel load-balance": choices = "src-mac dst-mac"
        case "ip nat inside": choices = "source destination"
        case "ip nat inside source": choices = "static list"
        case "ip nat inside destination": choices = "list"
        case "access-list" where !s.pix: choices = "<1-99> <100-199>"
        case "switchport trunk allowed vlan": choices = "all none add remove except"
        case "route add default","route del default": choices = "gw"
        case "show ip": choices = "interface route nat access-list protocols"
        case "show ip interface","show ip int","show vlan": choices = "brief"
        case "show cdp": choices = "neighbors"
        case "show frame","show frame-relay": choices = "map pvc"
        case "show ip nat": choices = "translation statistics"
        case "configure": choices = "terminal"
        case "copy": choices = "running-config startup-config tftp: flash:"
        case "copy run","copy running-config": choices = "startup-config tftp:"
        case "copy start","copy startup-config": choices = "running-config tftp:"
        case "copy tftp","copy tftp:": choices = "flash: startup-config running-config"
        case "ip": choices = s.mode.contains("-if") || s.mode.contains("-subif") ? "address access-group nat" : "route routing nat default-gateway"
        case "interface","show interface","show int": choices = s.sw ? "fastEthernet vlan range port-channel trunk" : s.pix ? "ethernet0 ethernet1 ethernet2" : "fastEthernet serial loopback port-channel"
        case "ip nat": choices = "inside outside pool"
        case "router": choices = "rip ospf bgp igrp"
        case "vtp": choices = "domain mode password"
        case "vtp mode": choices = "client server transparent"
        case "vlan": choices = "database"
        case "line": choices = "console vty"
        case "enable": choices = "secret password"
        case "switchport": choices = "mode access trunk"
        case "switchport mode": choices = "access trunk"
        case "switchport trunk": choices = "allowed encapsulation native"
        case "switchport trunk encap","switchport trunk encapsulation": choices = "dot1q"
        case "switchport access","switchport trunk allowed","switchport trunk native": choices = "vlan"
        case "clock": choices = "rate"
        case "encap","encapsulation": choices = "dot1q isl hdlc ppp frame-relay"
        case "ifconfig": choices = "eth0"
        case "route" where s.pc: choices = "add del"
        case "route add","route del": choices = "default"
        default:
            if context.hasPrefix("channel-group ") { choices = head.count == 2 ? "mode" : "auto desirable on active passive" }
            else if context.hasPrefix("show etherchannel ") { choices = "summary detail" }
            else if context.hasPrefix("ip access-group ") { choices = "in out" }
            else if head.first == "access-list" && head.count == 2 { choices = "permit deny" }
            else if head.first == "access-list" && head.count == 3 { choices = "icmp ip tcp udp host any" }
            else if context.hasPrefix("ifconfig eth0 ") { choices = "netmask down up" }
            else if context.hasPrefix("ip address ") { choices = "secondary" }
            else { return "" }
        }
        return choices
    }

    private func ipv4(_ s: String) -> UInt32? {
        let parts = s.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count == 4 else { return nil }
        var n: UInt32 = 0
        for part in parts {
            guard let b = UInt8(part), String(b) == part else { return nil }
            n = (n << 8) | UInt32(b)
        }
        return n
    }
    private func address(_ s: String?) -> (String,String)? {
        let parts = (s ?? "").split(separator: " ").map(String.init)
        guard parts.count == 2, ipv4(parts[0]) != nil, ipv4(parts[1]) != nil else { return nil }
        return (parts[0],parts[1])
    }
    private func validHost(_ ip: String, _ mask: String) -> Bool {
        guard let x = ipv4(ip), let m = ipv4(mask), m != 0, m.nonzeroBitCount == (~m).leadingZeroBitCount,
              (1...223).contains(x >> 24), x >> 24 != 127 else { return false }
        return m.nonzeroBitCount >= 31 || (x & ~m != 0 && x & ~m != ~m)
    }
    private func sameNet(_ a: String, _ b: String, _ mask: String) -> Bool {
        guard let i = ipv4(a), let j = ipv4(b), let m = ipv4(mask) else { return false }
        return i & m == j & m
    }
    private func values(_ field: String?) -> [String] { (field ?? "").split(separator:"|").map(String.init) }
    private func packed(_ list: [String]) -> String { list.map { $0 + "|" }.joined() }
    private func store(_ d: inout Section, _ key: String, _ value: String, remove: Bool = false) {
        var list = values(d[key])
        list.removeAll { $0 == value }
        if !remove && !value.isEmpty { list.append(value) }
        d[key] = list.isEmpty ? nil : packed(list)
    }
    private func portID(_ name: String, _ s: Session) -> String? {
        var p = name.lowercased()
        for (long,short) in [("fastethernet","f"),("fasteth","f"),("fa","f"),("serial","s"),("ethernet","e"),("vlan","v"),("loopback","l"),("lo","l"),("port-channel","channel")] where p.hasPrefix(long) {
            p = short + p.dropFirst(long.count)
            break
        }
        if s.sw, p.hasPrefix("v"), let i = Int(p.dropFirst()),(1...4094).contains(i) { return "v\(i)" }
        if !s.sw, p.hasPrefix("l"), let i = Int(p.dropFirst()),(0...9999).contains(i) { return "l\(i)" }
        if p.hasPrefix("channel"), let i = Int(p.dropFirst(7)), (1...64).contains(i) { return "channel\(i)" }
        if p.hasPrefix("f0/") || p.hasPrefix("s0/") { p = String(p.prefix(1) + p.dropFirst(3)) }
        var suffix = ""
        if !s.sw, let dot = p.firstIndex(of:"."), let n = Int(p[p.index(after:dot)...]), (1...4094).contains(n) {
            suffix = n == 1 ? "a" : n == 2 ? "b" : ".\(n)"
            p = String(p[..<dot])
        }
        return s.physical.contains(p) ? p + suffix : nil
    }
    // The first two logical interfaces use the old A/B slots in sim.ini.
    private func component(_ port: String) -> (base:String, index:String?) {
        if port.hasSuffix("a") || port.hasSuffix("b") {
            return (String(port.dropLast()), port.hasSuffix("a") ? "1" : "2")
        }
        if let dot = port.firstIndex(of:".") {
            return (String(port[..<dot]), String(port[port.index(after:dot)...]))
        }
        return (port,nil)
    }
    private func displayName(_ port: String) -> String {
        let n = port.dropFirst().prefix(while: { $0.isNumber })
        let ext = component(port).index.map { "." + $0 } ?? ""
        switch port.first {
        case "f": return "FastEthernet0/\(n)\(ext)"
        case "s": return "Serial0/\(n)\(ext)"
        case "e": return "Ethernet\(n)"
        case "v": return "VLAN\(n)"
        case "l": return "Loopback\(n)"
        case "c": return "Port-channel" + port.dropFirst(7)
        default: return port
        }
    }
    private func enterPort(_ s: Session, _ args: [String]) -> String {
        if args.first == "range" && s.sw {
            let text = args.dropFirst().joined().split(separator:"-").map(String.init)
            guard text.count == 2, let a = portID(text[0],s), let b = portID(text[1].first?.isNumber == true ? "f" + text[1] : text[1],s),
                  a.first == "f", b.first == "f", let left = Int(a.dropFirst()), let right = Int(b.dropFirst()),left <= right else { return unknown }
            s.ports = (left...right).map { "f\($0)" }
            s.mode = "(config-if-range)#"
            return ""
        }
        let name = args.filter { $0 != "point-to-point" }.joined()
        guard let port = portID(name,s) else { return unknown }
        s.ports = [port]
        if port.hasSuffix("a") { s.mode = "(config-subif.1)#" }
        else if port.hasSuffix("b") { s.mode = "(config-subif.2)#" }
        else if port.contains(".") { s.mode = "(config-subif)#" }
        else { s.mode = "(config-if)#" }
        return ""
    }
    private func configure(_ s: Session, raw: [String], words: [String], record d: inout Section) -> String {
        let no = words.first == "no"
        let w = Array(words.dropFirst(no ? 1 : 0))
        let r = Array(raw.dropFirst(no ? 1 : 0))
        guard let op = w.first else { return incomplete }
        let cmd = w.joined(separator:" ")
        if !no && !(s.pix && w.count >= 3 && op == "interface") && ["int","inte","inter","interf","interfa","interfac","interface"].contains(op) {
            return enterPort(s, Array(w.dropFirst()))
        }
        if no && ["interface","int"].contains(op), let p = portID(w.dropFirst().joined(),s) {
            guard let sub = component(p).index else { return unknown }
            let base = component(p).base
            for key in d.keys.filter({ $0.hasPrefix(p+" ") || $0 == p+"-shutdown" }) { d[key] = nil }
            d[base + " isl" + sub] = nil
            s.mode = "(config)#"
            return ""
        }
        if !no && op == "line", w.count >= 2 {
            if w[1].hasPrefix("con") { s.line = "console" }
            else if w[1] == "vty" {
                if w.count > 2 {
                    guard w.count <= 4, let lo = Int(w[2]), let hi = Int(w.last ?? ""),
                          lo >= 0, lo <= hi, hi < 16 else { return unknown }
                    d["vty capacity"] = String(hi - lo + 1)
                    d["vty line"] = w.dropFirst().joined(separator:" ")
                }
                s.line = "vty"
            }
            else { return unknown }
            s.mode = "(config-line)#"
            return ""
        }
        if s.mode == "(config-line)#" {
            if op == "login" {
                d[s.line + "-login"] = no ? "nolog" : "login"
                if !no && s.line == "vty" && d["vty-passwd"] == nil {
                    return (1...4).map { "% Login disabled on line \($0), until password is set" }.joined(separator:"\n")
                }
                return ""
            }
            if op.hasPrefix("pass"), no || r.count == 2 { d[s.line + "-passwd"] = no ? nil : r[1]; return "" }
            return unknown
        }
        if s.mode == "(config-router)#" {
            if op.hasPrefix("net"), w.count >= 2 {
                if no && w[1] == "all" { d["network"] = nil; return "" }
                guard w[1] == "all" || ipv4(w[1]) != nil else { return "network address error !" }
                if w.count > 2 && ipv4(w[2]) == nil { return "wild error!" }
                if w.count > 3 && (w.count != 5 || w[3] != "area") { return unknown }
                store(&d,"network",w.dropFirst().joined(separator:" "),remove:no)
                return ""
            }
            if op == "area", w.count >= 3 {
                store(&d,"router area",cmd,remove:no)
                return ""
            }
            if op == "neighbor" && w.count > 1 && ipv4(w[1]) != nil { store(&d,"neighbor",cmd,remove:no); return "" }
            if op == "passive-interface" && w.count >= 2 {
                guard w[1] == "default" || portID(w.dropFirst().joined(),s) != nil else { return unknown }
                store(&d,"router passive-interface",cmd,remove:no)
                return ""
            }
            if op == "router-id" || (op == "router" && w.dropFirst().first == "id") {
                guard no || ipv4(w.last ?? "") != nil else {return ipError}
                d["router router-id"] = no ? nil : "router-id " + (w.last ?? "")
                return ""
            }
            if ["area","version","auto-summary","log-adjacency-changes"].contains(op) {
                d["router " + op] = no ? nil : cmd
                return ""
            }
        }
        if s.sw, s.mode == "(config-vlan)#", op == "name", r.count >= 2 || no {
            d["\(s.vlan) name"] = no ? nil : r.dropFirst().joined(separator:" ")
            return ""
        }
        if s.sw && op == "vlan" && (s.mode == "(vlan)#" || s.mode == "(config)#" || s.mode == "(config-vlan)#") {
            guard w.count >= 2, let id = Int(w[1]),(1...4094).contains(id),!(no && id == 1) else { return unknown }
            if d["vtp mode"] == "client" { return "% VTP VLAN configuration not allowed when device is in CLIENT mode." }
            ensureVLANs(s,&d)
            let key = String(id)
            if no {
                guard d[key] != nil else { return "vlan is not to create!" }
                let members = values(d[key])
                d["1"] = packed((values(d["1"]) + members).sorted())
                d[key] = nil
                d["v\(id) ip"] = nil
                d[key + " name"] = nil
                store(&d,"vlan",key,remove:true)
            } else {
                if d[key] == nil { d[key] = ""; store(&d,"vlan",key) }
                if r.count > 3 && w[2] == "name" { d[key + " name"] = r.dropFirst(3).joined(separator:" ") }
                if s.mode != "(vlan)#" { s.mode = "(config-vlan)#"; s.vlan = id }
            }
            return ""
        }
        if s.mode.contains("-if") || s.mode.contains("-subif") || s.mode == "(config-fr-dlci)#" {
            return interfaceCommand(s,w,r,no,&d)
        }
        guard ["(config)#","(config-router)#"].contains(s.mode) else { return unknown }
        if op.count >= 3 && "hostname".hasPrefix(op) {
            guard no || (r.count == 2 && r[1].count <= 63) else { return incomplete }
            d["hostname:"] = no ? nil : r[1]
            return ""
        }
        if ["en","enable"].contains(op), w.count >= 2 && (no || r.count >= 3) {
            guard w[1].hasPrefix("s") || w[1].hasPrefix("p") else { return unknown }
            d[w[1].hasPrefix("s") ? "s-password:" : "password:"] = no ? nil : r.last
            return ""
        }
        if cmd == "log-adjacency-changes" { d["log-adjacency-changes"] = no ? nil : "yes"; return "" }
        if w.count == 3 && ["lacp system-priority","port-channel load-balance"].contains(w.prefix(2).joined(separator:" ")) {
            d[op+" "+w[1]] = no ? nil : w[2]
            return ""
        }
        if cmd == "ip routing" { d["ip routing"] = no ? "no" : "yes"; return "" }
        if s.sw && cmd.hasPrefix("ip default") && (no || w.count >= 3) {
            guard no || ipv4(w.last!) != nil else { return ipError }
            d["gw"] = no ? nil : w.last
            return ""
        }
        if s.sw && op == "vtp" && w.count >= 2 && ["mode","domain","password"].contains(w[1]) && (no || w.count == 3) {
            if !no && w[1] == "mode" && !["server","client","transparent"].contains(w[2]) { return unknown }
            d["vtp " + w[1]] = no ? nil : (w[1] == "mode" ? w[2] : r[2])
            return ""
        }
        if no && w.starts(with:["ip","route"]) && w.count <= 4 {
            let match = w.dropFirst(2).joined(separator:" ")
            let keep = values(d["ip route"]).filter { !match.isEmpty && !$0.hasPrefix(match+" ") }
            d["ip route"] = keep.isEmpty ? nil : packed(keep)
            return ""
        }
        if w.starts(with:["ip","route"]) {
            guard (5...6).contains(w.count), let networkID = ipv4(w[2]), let mask = ipv4(w[3]),
                  mask.nonzeroBitCount == (~mask).leadingZeroBitCount, networkID & mask == networkID,
                  w.count < 6 || (1...254).contains(Int(w[5]) ?? 0),
                  ipv4(w[4]) != nil || portID(w[4],s) != nil else { return "network address error !" }
            store(&d,"ip route",w.dropFirst(2).joined(separator:" "),remove:no)
            return ""
        }
        if op.count >= 2 && "router".hasPrefix(op), w.count >= 2, ["rip","ospf","bgp","igrp"].contains(w[1]) {
            if !no && w[1] != "rip" && (w.count != 3 || (Int(w[2]) ?? 0) <= 0) { return incomplete }
            d[w[1]] = no ? nil : (w.count > 2 ? w[2] : "yes")
            if no { d["network"] = nil; s.mode = "(config)#" }
            else { s.mode = "(config-router)#" }
            return ""
        }
        if op == "access-list", w.count >= 2 {
            let key = "access-list " + w[1]
            if no && w.count == 2 { d[key] = nil; return "" }
            guard w.count >= 4 && ["permit","deny"].contains(w[2]) else { return incomplete }
            store(&d,key,w.dropFirst(2).joined(separator:" "),remove:no)
            return ""
        }
        if w.starts(with:["ip","nat"]) && w.count >= 4 {
            if w[2] == "pool" {
                let key = "nat pool " + w[3]
                if no { d[key] = nil; return "" }
                guard w.count >= 7, let first = ipv4(w[4]), let last = ipv4(w[5]), first <= last else { return ipError }
                let maskIndex = w[6] == "netmask" ? 7 : 6
                guard w.indices.contains(maskIndex), let mask = ipv4(w[maskIndex]),
                      mask.nonzeroBitCount == (~mask).leadingZeroBitCount,
                      (first & mask) == (last & mask) else { return "netmask error!" }
                var detail = Array(w.dropFirst(3))
                if maskIndex == 6 { detail.insert("netmask",at:3) }
                d[key] = detail.joined(separator:" ")
                return ""
            }
            guard w.count >= 7 && w[2] == "inside" else { return incomplete }
            let key: String
            switch (w[3], w[4]) {
            case ("source", "static"): key = "static"
            case ("source", "list"): key = "nats_list"
            case ("destination", "list"): key = "natd_list"
            default: return unknown
            }
            store(&d,key,w.dropFirst(5).joined(separator:" "),remove:no)
            return ""
        }
        if op == "username" && r.count > 1 { d["username " + r[1]] = no ? nil : r.dropFirst(2).joined(separator:" "); return "" }
        if cmd == "frame-relay switching" { d[cmd] = no ? "no" : "yes"; return "" }
        if op == "config-register" && w.count == 2 { d["config-register"] = no ? nil : w[1]; return "" }
        if w.count == 3 && w[0] == "firewall" && w[1] == "default" && ["deny","permit"].contains(w[2]) {
            d["firewall default"] = no ? nil : w[2]
            return ""
        }
        if s.pix {
            var labels = ["outside":"e0","inside":"e1","dmz":"e2"]
            for e in s.physical {
                if let named = d["nameif "+e]?.split(separator:" ").first { labels[String(named)] = e }
            }
            if op == "route", (5...6).contains(w.count), labels[w[1]] != nil, ipv4(w[4]) != nil {
                let route = w[2...4].map { $0 == "0" ? "0.0.0.0" : $0 }
                guard route.allSatisfy({ ipv4($0) != nil }) else { return ipError }
                store(&d,"ip route",route.joined(separator:" "),remove:no)
                store(&d,"pix route",cmd,remove:no)
                return ""
            }
            if op == "nameif", w.count >= 3, let port = portID(w[1],s) {
                d["ip routing"] = "yes"
                d["nameif "+port] = no ? nil : w.dropFirst(2).joined(separator:" ")
                return ""
            }
            if w.starts(with:["ip","address"]), w.count == 5, validHost(w[3],w[4]),
               let p = labels[w[2]] {
                d[p+" ip"] = no ? nil : w[3]+" "+w[4]
                return ""
            }
            if op == "interface", w.count >= 3, let port = portID(w[1],s) {
                d[port+" pix-mode"] = w.dropFirst(2).joined(separator:" ")
                d[port+"-shutdown"] = w.contains("shutdown") ? "down" : "up"
                return ""
            }
            if op == "access-group", w.count == 5, let p = labels[w[4]], ["in","out"].contains(w[2]) {
                d[p+" "+w[2]] = no ? nil : w[1]
                return ""
            }
            if ["global","nat","static"].contains(op), w.count >= 3 {
                store(&d,"pix " + op,cmd,remove:no)
                return ""
            }
        }
        return unknown
    }

    // MARK: Ports and VLANs
    private func ensureVLANs(_ s: Session, _ d: inout Section) {
        if d["vlan"] == nil { d["vlan"] = "1|" }
        if d["1"] == nil { d["1"] = packed(s.physical.map { s.id + $0 }) }
    }
    private func vlanFor(_ full: String, in d: Section) -> String {
        values(d["vlan"]).first { values(d[$0]).contains(full) } ?? "1"
    }
    private func move(_ full: String, to vid: String, in d: inout Section) {
        for id in values(d["vlan"]) {
            var members = values(d[id]).filter { $0 != full }
            if id == vid { members.append(full) }
            d[id] = packed(members.sorted())
        }
    }
    private func syncVTP() {
        let servers = config.filter { $0.value["vtp mode"] == "server" }
        guard !servers.isEmpty else { return }
        let net = network
        for server in servers.keys.sorted() {
            guard let record = servers[server] else { continue }
            guard let domain = record["vtp domain"], !domain.isEmpty else { continue }
            var queue = [server]
            var seen = Set<String>()
            while let here = queue.popLast() {
                guard seen.insert(here).inserted else { continue }
                for i in 1...8 {
                    let p = "f\(i)"
                    guard config[here]?[p+" trunk"] == "yes",
                          let peer = links[here+p], peer.hasPrefix("SW") else { continue }
                    let remote = String(peer.prefix(3)), q = String(peer.dropFirst(3))
                    guard var client = config[remote], client[q+" trunk"] == "yes",
                          net.active(here+p), net.active(peer),
                          config[here]?[p+" channel-group"] == nil || net.bundled(here+p),
                          client[q+" channel-group"] == nil || net.bundled(peer) else { continue }
                    if client["vtp mode"] == "transparent" { queue.append(remote); continue }
                    guard client["vtp mode"] == "client", client["vtp domain"] == domain,
                          client["vtp password"] == record["vtp password"] else { continue }
                    ensureVLANs(state(remote), &client)
                    let ids = values(record["vlan"] ?? "1|")
                    for key in values(client["vlan"]) where !ids.contains(key) {
                        client["1"] = packed((values(client["1"]) + values(client[key])).sorted())
                        client[key] = nil
                        client[key+" name"] = nil
                    }
                    for key in ids {
                        if client[key] == nil { client[key] = "" }
                        client[key+" name"] = record[key+" name"]
                    }
                    client["vlan"] = packed(ids)
                    config[remote] = client
                    queue.append(remote)
                }
            }
        }
    }
    private func vlanSet(_ text: String) -> Set<Int>? {
        if text == "all" { return Set(1...4094) }
        if text == "none" { return [] }
        var result = Set<Int>()
        for group in text.split(separator:",",omittingEmptySubsequences:false) {
            let pair = group.split(separator:"-",omittingEmptySubsequences:false)
            guard (1...2).contains(pair.count), let lo = Int(pair[0]), let hi = Int(pair[pair.count-1]),
                  lo >= 1, hi >= lo, hi <= 4094 else { return nil }
            result.formUnion(lo...hi)
        }
        return result
    }
    private func vlanText(_ ids:Set<Int>) -> String {
        if ids.count == 4094 { return "all" }
        if ids.isEmpty { return "none" }
        let sorted = ids.sorted()
        var ranges = [String](), i = 0
        while i < sorted.count {
            let lo = sorted[i]
            while i+1 < sorted.count && sorted[i+1] == sorted[i]+1 { i += 1 }
            ranges.append(lo == sorted[i] ? String(lo) : "\(lo)-\(sorted[i])")
            i += 1
        }
        return ranges.joined(separator:",")
    }
    private func accessCommand(_ s: Session,_ args: [String], _ no: Bool, _ d: inout Section) -> String {
        guard s.sw && s.ports.allSatisfy({ $0.first == "f" || ($0.hasPrefix("channel") && args.isEmpty) }) else { return unknown }
        if args.isEmpty {
            for p in s.ports {
                d[p+" switchport"] = no ? "no" : "yes"
                if no { d[p+" trunk"] = nil }
                else { d[p+" ip"] = nil }
            }
            return ""
        }
        if args[0].hasPrefix("acc"), args.count >= 2, args[1] == "vlan" {
            guard no || args.count == 3 else { return incomplete }
            let vid = no ? "1" : args[2]
            ensureVLANs(s,&d)
            guard values(d["vlan"]).contains(vid) else { return "vlan is not to create!" }
            for p in s.ports {
                d[p+" switchport"] = nil
                move(s.id+p,to:vid,in:&d)
            }
            return ""
        }
        if no && args == ["mode"] {
            for p in s.ports {d[p+" trunk"] = nil}
            return ""
        }
        if args[0] == "mode", args.count == 2, ["access","trunk"].contains(args[1]) {
            let on = args[1] == "trunk" && !no
            for p in s.ports {
                d[p+" switchport"] = nil
                d[p+" trunk"] = on ? "yes" : "no"
                if on && d[p+" trunk allowed"] == nil { d[p+" trunk allowed"] = "all" }
            }
            return ""
        }
        if args[0] == "trunk", args.count >= 2 {
            if args[1].hasPrefix("encap"), no || args.last == "dot1q" {
                for p in s.ports { d[p+" dot1q"] = no ? "no" : "yes" }
                return ""
            }
            if args.count >= 3 && args[1] == "allowed" && args[2] == "vlan" {
                let operation = args.count > 3 && ["add","remove","except"].contains(args[3]) ? args[3] : ""
                let text = no ? "all" : args.dropFirst(operation.isEmpty ? 3 : 4).joined().replacingOccurrences(of:"，",with:",")
                guard let ids = vlanSet(text) else { return unknown }
                for p in s.ports {
                    let key = p+" trunk allowed"
                    if operation.isEmpty || no { d[key] = text; continue }
                    let current = vlanSet(d[key] ?? "all") ?? []
                    if operation == "add" { d[key] = vlanText(current.union(ids)) }
                    if operation == "remove" { d[key] = vlanText(current.subtracting(ids)) }
                    if operation == "except" { d[key] = vlanText(Set(1...4094).subtracting(ids)) }
                }
                return ""
            }
            if no && args == ["trunk","native","vlan"] {
                for p in s.ports {d[p+" native"] = nil}
                return ""
            }
            if args.count == 4 && args[1] == "native" && args[2] == "vlan" && (1...4094).contains(Int(args[3]) ?? 0) {
                for p in s.ports { d[p+" native"] = no ? nil : args[3] }
                return ""
            }
        }
        return unknown
    }
    private func interfaceCommand(_ s: Session, _ w: [String], _ r: [String], _ no: Bool,_ d: inout Section) -> String {
        guard let p = s.ports.first else { return unknown }
        let (parentPort,subIndex) = component(p)
        let sub = subIndex != nil
        let op = w[0]
        if op.count >= 2 && "switchport".hasPrefix(op) { return accessCommand(s,Array(w.dropFirst()),no,&d) }
        if op.count >= 2 && "shutdown".hasPrefix(op) && w.count == 1 {
            for port in s.ports {
                d[port+"-shutdown"] = no ? "up" : "down"
                if s.sw { d[port+" wk"] = no ? "yes" : "no" }
            }
            if p.hasPrefix("s"), no, let peer = links[s.id+parentPort] {
                let hasClock = d[parentPort+" clock"] != nil
                let other = config[String(peer.prefix(3))] ?? [:]
                let otherClock = other[String(peer.dropFirst(3))+" clock"] != nil
                // The lab cloud supplies timing to frame-relay DTE endpoints.
                let cloud = d[parentPort+" encapsulation"] == "frame-relay" &&
                    d["frame-relay switching"] != "yes" && other["frame-relay switching"] != "yes"
                if hasClock == otherClock && (!cloud || hasClock) { return "clock ?" }
            }
            return ""
        }
        if op.hasPrefix("desc"), no || r.count > 1 {
            for port in s.ports { d[port+" description"] = no ? nil : r.dropFirst().joined(separator:" ") }
            return ""
        }
        if op == "duplex" && p.first == "f" && (no || (w.count == 2 && ["auto","full","half"].contains(w[1]))) {
            for port in s.ports { d[port+" duplex"] = no ? nil : w[1] }
            return ""
        }
        if op == "clock" && w.count >= 2 && w[1] == "rate" && p.hasPrefix("s") {
            guard no || (w.count == 3 && (Int(w[2]) ?? 0) > 0) else { return "clock ?" }
            d[p+" clock"] = no ? nil : w[2]
            return ""
        }
        if op == "ip", w.count >= 2 {
            if w[1].hasPrefix("ad") {
                if no {
                    if w.count >= 4 && w.last?.hasPrefix("second") == true {
                        guard let slot = ["a","b"].first(where:{ d[p+$0+" ip"] == w[2]+" "+w[3] && d[p+$0+" secondary"] == "yes" }) else { return ipError }
                        d[p+slot+" ip"] = nil
                        d[p+slot+" secondary"] = nil
                    } else {
                        for port in s.ports {
                            d[port+" ip"] = nil
                            for slot in ["a","b"] where d[port+slot+" secondary"] == "yes" {
                                d[port+slot+" ip"] = nil
                                d[port+slot+" secondary"] = nil
                            }
                        }
                    }
                    return ""
                }
                guard w.count == 4 || (w.count == 5 && w[4].hasPrefix("second")), validHost(w[2],w[3]) else { return ipError }
                if s.sw {
                    if p.first == "v", !(values(d["vlan"] ?? "1|").contains(String(p.dropFirst()))) { return "vlan is not to create!" }
                    if p.first == "f", d[p+" switchport"] != "no" { return "? switchport" }
                }
                var key = p
                if w.count == 5 {
                    guard !sub, d[p+" ip"] != nil else { return ipError }
                    if d[p+"a ip"] == nil && d[p+" isl1"] == nil { key = p+"a" }
                    else if d[p+"b ip"] == nil && d[p+" isl2"] == nil { key = p+"b" }
                    else { return ipError }
                }
                for (item,entry) in d where item.hasSuffix(" ip") && item != key+" ip" {
                    guard let (other,mask) = address(entry) else { continue }
                    if sameNet(w[2],other,mask) || sameNet(w[2],other,w[3]) {
                        return "% " + w[2] + " overlaps with " + displayName(String(item.dropLast(3)))
                    }
                }
                d[key+" ip"] = w[2]+" "+w[3]
                d[key+" secondary"] = w.count == 5 ? "yes" : nil
                if p.hasPrefix("l") && d[p+"-shutdown"] == nil { d[p+"-shutdown"] = "up" }
                return ""
            }
            if w[1].hasPrefix("acc"), (3...4).contains(w.count) {
                guard w.count == 3 || ["in","out"].contains(w[3]) else {return unknown}
                let direction = w.last == "in" ? "in" : "out"
                for port in s.ports where !no || d[port+" "+direction] == w[2] { d[port+" "+direction] = no ? nil : w[2] }
                return ""
            }
            if w[1] == "nat", w.count == 3, ["inside","outside"].contains(w[2]) {
                d[p+" nat"] = no ? nil : w[2]
                return ""
            }
        }
        if op.hasPrefix("encap"), w.count >= 2 {
            if sub && ["dot1q","isl"].contains(w[1]) {
                guard no || (w.count == 3 && (1...4094).contains(Int(w[2]) ?? 0)) else { return incomplete }
                d[parentPort+" isl"+(subIndex ?? "")] = no ? nil : w[2]
                if !no { d[p+" secondary"] = nil }
                return ""
            }
            if p.hasPrefix("s"), ["ppp","hdlc","frame-relay"].contains(w[1]) {
                d[p+" ppp"] = !no && w[1] == "ppp" ? "yes" : "no"
                d[p+" encapsulation"] = no ? nil : w[1]
                return ""
            }
        }
        if op == "ppp", w.count >= 2, w[1].hasPrefix("auth"), no || w.count >= 3 {
            d[p+" auth"] = no ? nil : w[2]
            return ""
        }
        if ["frame-relay","fram-relay","frame"].contains(op) && w.count >= 3 && p.hasPrefix("s") {
            if w[1] == "route" && !no {
                guard w.count == 6, w[3] == "interface", let peer = portID(w[4],s), peer.hasPrefix("s"),
                      (16...1007).contains(Int(w[2]) ?? -1), (16...1007).contains(Int(w[5]) ?? -1) else { return unknown }
            }
            if w[1].hasSuffix("dlci") && !(16...1007).contains(Int(w[2]) ?? -1) { return unknown }
            d[p+" frame-relay "+w[1]] = no ? nil : w.dropFirst(2).joined(separator:" ")
            if !no && ["route","interface-dlci"].contains(w[1]) { s.mode = "(config-fr-dlci)#" }
            return ""
        }
        if ["pagp","lacp"].contains(op) && w.count == 3 {
            for port in s.ports { d[port+" "+op+" "+w[1]] = no ? nil : w[2] }
            return ""
        }
        if ["channel-protocol","channel-group"].contains(op) && (no || w.count >= 2) {
            guard s.ports.allSatisfy({ $0.first == "f" }) else { return unknown }
            if op == "channel-group", w.count > 1 {
                guard let num = Int(w[1]), (1...64).contains(num),
                      w.count == 2 || (w.count == 4 && w[2] == "mode" && ["auto","desirable","on","passive","active"].contains(w[3])) else { return unknown }
            }
            if op == "channel-protocol" && !no && !["pagp","lacp"].contains(w[1]) { return unknown }
            for port in s.ports {
                if no && w.count > 1 && d[port+" "+op]?.split(separator:" ").first.map(String.init) != w[1] {continue}
                d[port+" "+op] = no ? nil : w.dropFirst().joined(separator:" ")
            }
            if op == "channel-group" && !no { return "Creating a port-channel interface Port-channel " + w[1] }
            return ""
        }
        return unknown
    }

    // MARK: Configuration dialog
    private func restart(_ s: Session) -> String {
        natState.clear(s.id)
        let flash = config[s.id]?.filter { ["flash","IOS"].contains($0.key) } ?? [:]
        if let saved = startup[s.id] {
            config[s.id] = saved
            s.mode = "press"
        } else {
            var empty = Section()
            if s.sw { ensureVLANs(s,&empty) }
            config[s.id] = empty
            s.setup = [:]
            s.mode = "setup"
        }
        config[s.id,default:[:]].merge(flash) { _,new in new }
        for local in sessions.values where local.vtyTarget?.peer.id == s.id { local.vtyTarget = nil }
        return "loading IOS ..." + (s.mode == "setup" ? "\n" + setupIntro(s) : "")
    }
    private func setupIntro(_ s:Session) -> String {
        return "         --- System Configuration Dialog ---\n\nUse ctrl-c to abort configuration dialog at any prompt.\nDefault settings are in square brackets '[ ]'."
    }
    private func setup(_ s: Session,_ text: String) -> String {
        if ["setup", "basic", "askvty", "askgw", "connector", "duplex", "configureip", "cluster"].contains(s.mode),
            !["y","n","yes","no",""].contains(text.lowercased()) {
            return "Please answer 'yes' or 'no'."
        }
        let yes = ["yes","y"].contains(text.lowercased()) || (text.isEmpty && !["duplex","cluster"].contains(s.mode))
        switch s.mode {
        case "setup":
            guard yes else { s.mode = ">"; return "" }
            s.mode = s.sw ? "setupip" : "basic"
        case "basic":
            if !yes { s.mode = ">"; return "" }
            s.mode = "host"
            return "Configuring global parameters:"
        case "host":
            guard text.count <= 63, !text.contains(where: \.isWhitespace) else { return "Invalid host name" }
            s.setup["hostname:"] = text.isEmpty ? (s.sw ? "Switch" : "Router") : text
            s.mode = "secret"
        case "secret":
            if !text.isEmpty { s.setup["s-password:"] = text }
            s.mode = s.sw ? "askvty" : "epass"
        case "epass":
            if !text.isEmpty { s.setup["password:"] = text }
            s.mode = "vtypass"
        case "askvty": s.mode = yes ? "vtypass" : "cluster"
        case "vtypass":
            if !text.isEmpty { s.setup["vty-passwd"] = text; s.setup["vty-login"] = "login" }
            s.mode = s.sw ? "cluster" : "setupif"
            if !s.sw { return s.physical.map(displayName).joined(separator:"  ") }
        case "cluster":
            if yes { s.setup["cluster"] = "yes" }
            ensureVLANs(s, &s.setup)
            config[s.id,default:[:]].merge(s.setup) { _,value in value }
            startup[s.id] = config[s.id]
            s.setup = [:]
            s.mode = "press"
            return "The following configuration command script was created:\n" + running(s,config[s.id] ?? [:])
        case "setupif":
            guard let port = portID(text,s), port == "f0" || port == "f1" else { return " please input fastethernet0/0" }
            s.setup["pendingPort"] = port
            s.mode = "connector"
            return "Configuring interface " + displayName(port) + ":"
        case "connector": s.mode = "duplex"
        case "duplex":
            if let port = s.setup["pendingPort"] { s.setup[port+" duplex"] = yes ? "full" : "half" }
            s.mode = "configureip"
        case "configureip":
            if yes { s.mode = "setupip" }
            else {
                s.setup["pendingPort"] = nil
                s.mode = "confirm"
            }
        case "setupip":
            guard ipv4(text) != nil else { return ipError }
            s.setup["pending"] = text
            s.mode = "setupmask"
        case "setupmask":
            guard let ip = s.setup["pending"], validHost(ip,text) else { s.mode = "setupip"; return ipError }
            s.setup["pending"] = nil
            let port = s.setup.removeValue(forKey:"pendingPort") ?? "v1"
            s.setup[port+" ip"] = ip + " " + text
            if !s.sw { s.setup[port+"-shutdown"] = "up" }
            s.mode = s.sw ? "askgw" : "confirm"
        case "askgw": s.mode = yes ? "setupgw" : "host"
        case "setupgw":
            if !text.isEmpty {
                guard let (ip,mask) = address(s.setup["v1 ip"]), validHost(text,mask), sameNet(ip,text,mask) else { return ipError }
                s.setup["gw"] = text
            }
            s.mode = "host"
        case "confirm":
            guard ["0","1","2",""].contains(text) else { return "Select 0, 1 or 2." }
            if text == "1" { s.setup = [:]; s.mode = "setup"; return "" }
            if text == "2" || text.isEmpty {
                config[s.id,default:[:]].merge(s.setup) { _,new in new }
                startup[s.id] = config[s.id]
            }
            s.setup = [:]
            s.mode = ">"
        default: return unknown
        }
        if s.mode == "confirm" {
            return "[0] Exit without saving\n[1] Restart the setup dialog\n[2] Save to NVRAM and exit"
        }
        return ""
    }

    // MARK: Device output
    private func directory(_ s: Session,_ cmd: String) -> String {
        if cmd.contains("nvram") { return startup[s.id] == nil ? "" : "startup-config\nprivate-config" }
        if cmd.contains("flash") || cmd == "dir" {
            return imageLabel(s) + (s.sw ? "\nvlan.dat" + (startup[s.id] == nil ? "" : "\nconfig.text") : "")
        }
        return unknown
    }
    private func show(_ s: Session, _ args: [String]) -> String {
        let d = config[s.id] ?? [:]
        guard let op = args.first else { return incomplete }
        let arg = args.dropFirst().first ?? ""
        if op == "users" {
            let vt = sessions.keys.sorted().filter { sessions[$0]?.vtyTarget?.peer.id == s.id }
            return (["Line     Location","con 0    Local"] + vt.enumerated().map { "vty \($0.offset)    \($0.element)" }).joined(separator:"\n")
        }
        if op.hasPrefix("run") { return running(s,d) }
        if s.pix && op == "xlate" {
            let rows = natState.rows[s.id] ?? []
            return (values(d["pix static"]) + rows).joined(separator:"\n")
        }
        if s.pix && op == "nameif" {
            return s.physical.compactMap { port in d["nameif "+port].map { "nameif "+displayName(port).lowercased()+" "+$0 } }.joined(separator:"\n")
        }
        if s.pix && ["net","static","nat","global"].contains(op) { return values(d["pix "+op]).joined(separator:"\n") }
        if op.hasPrefix("sta") {
            guard let saved = startup[s.id] else { return "% startup-config is not present" }
            return running(s,saved)
        }
        if s.pix && op == "route" { return network.routeTable(s.id) }
        if op == "ip", arg.hasPrefix("ro") {
            let table = network.routeTable(s.id)
            if args.count == 3 && table.contains("Codes:") {
                let type = ["static":"S","connected":"C","rip":"R","ospf":"O","bgp":"B","igrp":"I"][args[2]]
                if let type {
                    let lines = table.components(separatedBy:"\n")
                    return (Array(lines.prefix(2)) + lines.dropFirst(2).filter { $0.hasPrefix(type+" ") }).joined(separator:"\n")
                }
            }
            return table
        }
        if op.hasPrefix("etherch") {
            let group = args.dropFirst().first(where: { Int($0) != nil })
            let members = s.physical.filter { d[$0+" channel-group"] != nil }
            let bundles = Dictionary(grouping:members) { p in String((d[p+" channel-group"] ?? "").split(separator:" ").first ?? "") }
            let net = network
            var rows = ["Group  Port-channel  Protocol  Ports"]
            for key in bundles.keys.sorted() where group == nil || key == group {
                let ports = bundles[key] ?? []
                let port = "channel" + key
                let routed = !s.sw || d[port+" switchport"] == "no" || (d["channel number"] == key && d["channel switchport"] == "no")
                func participating(_ p: String) -> Bool { net.bundled(s.id+p) }
                let status = ports.contains(where:participating) ? "U" : "D"
                let negotiation = (d[(ports.first ?? "")+" channel-group"] ?? "").split(separator:" ").last ?? ""
                let inferred = ["active","passive"].contains(negotiation) ? "lacp" : ["auto","desirable"].contains(negotiation) ? "pagp" : "-"
                let proto = ports.compactMap { d[$0+" channel-protocol"] }.first ?? inferred
                let texts = ports.map { displayName($0) + (participating($0) ? "(P)" : "(D)") }
                let mode = routed ? "R" : "S"
                rows.append("\(key)      Po\(key)(\(mode)\(status))         \(proto)     " + texts.joined(separator:" "))
                if args.contains("detail") {
                    for p in ports { rows.append("  " + displayName(p) + "  " + (d[p+" channel-group"] ?? "")) }
                }
            }
            return rows.joined(separator:"\n")
        }
        if op == "ip", arg.hasPrefix("int") { return interfaces(s,d,args:Array(args.dropFirst(2))) }
        if op.hasPrefix("int") { return interfaces(s,d,args:Array(args.dropFirst())) }
        if op.hasPrefix("acc") || (op == "ip" && arg.hasPrefix("acc")) {
            let selection = args.dropFirst(op == "ip" ? 2 : 1).first
            return acl(d).filter { row in selection.map { row.hasPrefix("access-list "+$0+" ") } ?? true }.joined(separator:"\n")
        }
        if op == "version" {
            let platform = s.pix ? "PIX525" : s.sw ? "Catalyst" : "2621"
            return "RouteSim Classic   " + platform + "\nSystem image file is \"flash:" + imageLabel(s) + "\"\nConfiguration register is " + (d["config-register"] ?? "0x2102")
        }
        if op == "ip" && arg.hasPrefix("proto") {
            var lines = [String]()
            for proto in ["rip","igrp","ospf","bgp"] where d[proto] != nil {
                let value = d[proto] ?? ""
                lines.append("Routing Protocol is \"" + proto + (value == "yes" ? "" : " " + value) + "\"")
                lines.append("  Routing for Networks:")
                for row in values(d["network"]) { lines.append("    " + row) }
                for row in values(d["router passive-interface"]) + values(d["neighbor"]) { lines.append("  " + row) }
            }
            return lines.joined(separator:"\n")
        }
        if op == "cdp" {
            var rows = ["Device-ID Local-Interface Holdtme Capability Platform remote-if"]
            for port in s.physical {
                guard let peer = links[s.id + port] else { continue }
                let other = state(String(peer.prefix(3)))
                let remote = other.pc ? "eth0" : displayName(String(peer.dropFirst(3)))
                let info = other.pc ? "156   server  linux " : other.sw ? "220   switch  2900  " : "171   router  2621  "
                rows.append((other.pc ? other.id : hostname(other)) + "   " + displayName(port) + "   " + info + remote)
            }
            return rows.joined(separator:"\n")
        }
        if s.sw && op.hasPrefix("vl") {
            var rows = ["Vlan Name Status  Ports ","-------   --------   ----------   ------------------------"]
            var data = d
            ensureVLANs(s,&data)
            for vid in values(data["vlan"]) {
                if arg == "id" && args.last != vid { continue }
                if arg == "name" && (data[vid+" name"] ?? (vid == "1" ? "default" : "Vlan0" + vid)).lowercased() != args.last { continue }
                let name = data[vid+" name"] ?? (vid == "1" ? "default" : "Vlan0" + vid)
                let ports = values(data[vid]).filter {
                    let p = String($0.dropFirst(3))
                    return data[p+" trunk"] != "yes" && data[p+" switchport"] != "no"
                }.map { "F0/" + $0.suffix(1) }
                rows.append(vid + "      " + name + "      Active      " + ports.joined(separator:", "))
            }
            if arg != "brief" { rows.append(contentsOf:Self.resources["Form7.Memo2"] ?? []) }
            return rows.joined(separator:"\n")
        }
        if s.sw && op.hasPrefix("vtp") {
            return ["VTP domain name :" + (d["vtp domain"] ?? ""),"VTP operate mode :" + (d["vtp mode"] ?? "server"),
                    "VTP password : " + (d["vtp password"] == nil ? "" : "*****")].joined(separator:"\n")
        }
        if op == "ip" && arg == "nat" {
            if args.last == "statistics" {
                let stat = values(d["static"]).count
                let dynamic = natState.rows[s.id]?.count ?? 0
                var output = ["Total active translations: \(stat + dynamic) (\(stat) static, \(dynamic) dynamic)"]
                for zone in ["inside","outside"] {
                    output.append(zone.capitalized + " interfaces: " + allPorts(s,d).filter { d[$0+" nat"] == zone }.map(displayName).joined(separator:", "))
                }
                return output.joined(separator:"\n")
            }
            var rows = ["Pro  Inside global    Inside local    Outside local   Outside global"]
            for line in values(d["static"]) {
                let fields = line.split(separator:" ")
                if fields.count == 2 { rows.append("---  \(fields[1])       \(fields[0])          ---              ---") }
                if fields.count == 5 { rows.append("\(fields[0])  \(fields[3]):\(fields[4])       \(fields[1]):\(fields[2])          ---              ---") }
            }
            rows += natState.rows[s.id] ?? []
            return rows.joined(separator:"\n")
        }
        if ["frame","frame-relay","fram-relay"].contains(op) {
            let net = network
            var lines = [String]()
            for key in d.keys.sorted() where key.contains(" frame-relay ") {
                guard let p = key.split(separator:" ").first else { continue }
                let port = String(p)
                if key.hasSuffix("dlci") || key.hasSuffix(" route") {
                    let info = d[key] ?? ""
                    let status = net.active(s.id+port) ? "ACTIVE" : "INACTIVE"
                    let interface = displayName(port)
                    if arg == "pvc" { lines.append("DLCI = \(info), PVC STATUS = \(status), INTERFACE = \(interface)") }
                    else { lines.append("\(interface)  dlci \(info)  status defined, \(status)") }
                } else if arg.isEmpty { lines.append(key+" "+(d[key] ?? "")) }
            }
            return lines.joined(separator:"\n")
        }
        return unknown
    }
    private func acl(_ d: Section) -> [String] {
        var lines: [String] = []
        for key in d.keys.sorted() where key.hasPrefix("access-list ") {
            for item in values(d[key]) { lines.append(key + " " + item) }
        }
        return lines
    }
    private func allPorts(_ s: Session,_ d: Section) -> [String] {
        var ports = s.physical
        if s.sw { ports.append("v1") }
        for p in s.physical {
            if let group = d[p+" channel-group"]?.split(separator:" ").first, let id = Int(group), (1...64).contains(id),
               !ports.contains("channel"+group), d["channel number"] != String(group) {
                ports.append("channel"+group)
            }
        }
        for key in d.keys.sorted() where key.hasSuffix(" ip") || key.hasSuffix("-shutdown") {
            let port = String(key.dropLast(key.hasSuffix("-shutdown") ? 9 : 3))
            if !ports.contains(port) && !port.isEmpty && d[port+" secondary"] != "yes" { ports.append(port) }
        }
        return ports
    }
    private func interfaces(_ s: Session,_ d: Section,args: [String]) -> String {
        let brief = args.contains(where:{ $0.hasPrefix("br") })
        var ports = allPorts(s,d)
        var lines = [String]()
        let net = network
        if brief { lines.append("Interface              IP-Address      OK? Method Status                Protocol") }
        else if args.first == "trunk" && s.sw {
            return (["Port       Mode      Encapsulation    Vlans allowed on trunk"] + ports.filter {
                d[$0+" trunk"] == "yes"
            }.map { displayName($0) + "   on   dot1q   " + (d[$0+" trunk allowed"] ?? "all") }).joined(separator:"\n")
        } else if !args.isEmpty {
            guard let port = portID(args.joined(),s) else { return unknown }
            ports = [port]
        }
        for p in ports {
            let ip = address(d[p+" ip"])
            let label = displayName(p) + (p == "channel" ? d["channel number"] ?? "" : "")
            let base = component(p).base
            let admin = d[base+"-shutdown"]
            let enabled = (admin == "up" || ((s.sw || p.hasPrefix("channel")) && admin != "down")) && d[p+"-shutdown"] != "down"
            let active = enabled && net.active(s.id+p)
            let status = !enabled ? "administratively down" : (active ? "up" : "down")
            let line = active ? "up" : "down"
            if brief {
                lines.append(label.padding(toLength:23,withPad:" ",startingAt:0) + (ip?.0 ?? "unassigned").padding(toLength:16,withPad:" ",startingAt:0)
                             + "YES manual " + status.padding(toLength:22,withPad:" ",startingAt:0) + line)
            } else {
                lines.append(label + " is " + status + "   line protocol is " + line)
                if p.hasPrefix("channel") {
                    let group = p == "channel" ? d["channel number"] : String(p.dropFirst(7))
                    let members = s.physical.filter { d[$0+" channel-group"]?.split(separator:" ").first.map(String.init) == group }
                    lines.append("  Members in this channel: " + members.map(displayName).joined(separator:" "))
                }
                for slot in ["a","b"] where d[p+slot+" secondary"] == "yes" {
                    if let extra = d[p+slot+" ip"] { lines.append("  secondary ip: " + extra) }
                }
                if let desc = d[p+" description"] { lines.append("  Description: " + desc) }
                if p.first == "s" { lines.append("  Hardware is DSCC" + (p == "s0" ? "4" : "5") + " Serial") }
                else if p.first == "f" && !s.sw { lines.append("  Hardware is AmdFE, address is 0007.eb78.dda" + (p == "f0" ? "1" : "2")) }
                if let (address,mask) = ip, let m = ipv4(mask) { lines.append("  Internet address is \(address)/\(m.nonzeroBitCount)") }
                if s.sw && p.first == "f" && d[p+" switchport"] != "no" {
                    lines.append("  vlan :" + vlanFor(s.id+p,in:d))
                    if d[p+" trunk"] == "yes" { lines.append("  trunk on     allowed:" + (d[p+" trunk allowed"] ?? "all")) }
                }
                if p.first == "f" || p.first == "s" {
                    let key = p.first == "s" ? "Form88.ms0" : (s.sw ? "Form88.Memo5" : "Form88.mf0")
                    for raw in Self.resources[key] ?? [] {
                        lines.append(raw.replacingOccurrences(of:"HDLC",with:d[p+" encapsulation"]?.uppercased() ?? "HDLC"))
                    }
                }
            }
        }
        return lines.joined(separator:"\n")
    }
    private func running(_ s: Session,_ d: Section) -> String {
        if s.pix {
            var rows = [": Saved", ":", "PIX Version 6.3(5)", "hostname " + (d["hostname:"] ?? s.base)]
            var groups = [String]()
            for port in s.physical {
                let name = displayName(port).lowercased()
                guard let assignment = d["nameif "+port], let label = assignment.split(separator:" ").first else { continue }
                rows.append("nameif \(name) \(assignment)")
                if let mode = d[port+" pix-mode"] { rows.append("interface \(name) \(mode)") }
                if let ip = d[port+" ip"] { rows.append("ip address \(label) \(ip)") }
                for direction in ["in","out"] {
                    if let list = d[port+" "+direction] { groups.append("access-group \(list) \(direction) interface \(label)") }
                }
            }
            for key in ["global","nat","route","static"] { rows += values(d["pix "+key]) }
            rows += acl(d)
            rows += groups
            return rows.joined(separator:"\n")
        }
        let template = Self.resources[s.sw ? "Form88.srun" : "Form88.mrun"] ?? []
        var rows = Array(template.prefix(9))
        if rows.count < 3 { rows = ["Building configuration...", "", "Current configuration:", "!"] }
        rows.append("hostname   " + (d["hostname:"] ?? s.base))
        if d["s-password:"] != nil { rows.append("enable secret  *****") }
        if d["password:"] != nil { rows.append("enable password  *****") }
        rows += ["!", "ip subnet-zero", d["ip routing"] == "yes" ? "ip routing" : "no ip routing"]
        if let gw = d["gw"] { rows.append("ip default-gateway " + gw) }
        for field in ["vtp domain","vtp mode","config-register"] where d[field] != nil { rows.append(field + " " + (d[field] ?? "")) }
        if d["vtp password"] != nil { rows.append("vtp password *****") }
        if d["cluster"] == "yes" { rows.append("cluster enable " + (d["hostname:"] ?? s.base)) }
        if d["frame-relay switching"] == "yes" { rows.append("frame-relay switching") }
        if d["log-adjacency-changes"] == "yes" { rows.append("log-adjacency-changes") }
        for name in d.keys.sorted() where name.hasPrefix("username ") {
            rows.append(name + " password *****")
        }
        for port in allPorts(s,d) {
            let label = displayName(port) + (port == "channel" ? d["channel number"] ?? "" : "")
            rows += ["!", "interface " + label]
            if port.hasPrefix("channel") && d[port+" switchport"] == "no" { rows.append(" no switchport") }
            if let desc = d[port+" description"] { rows.append(" description " + desc) }
            if s.sw && port.first == "f" {
                if d[port+" switchport"] == "no" { rows.append(" no switchport") }
                else if d[port+" trunk"] == "yes" {
                    rows += [" switchport mode trunk"," switchport trunk allowed vlan " + (d[port+" trunk allowed"] ?? "all")]
                    if let vid = d[port+" native"] { rows.append(" switchport trunk native vlan "+vid) }
                    if d[port+" dot1q"] == "yes" { rows.append(" switchport trunk encapsulation dot1q") }
                } else {
                    let vlan = vlanFor(s.id+port,in:d)
                    if vlan != "1" { rows.append(" switchport access vlan " + vlan) }
                }
            }
            if let ip = d[port+" ip"] { rows.append(" ip address " + ip) }
            else if !s.sw { rows.append(" no ip address") }
            if let duplex = d[port+" duplex"] { rows.append(" duplex " + duplex) }
            if let auth = d[port+" auth"] { rows.append(" ppp authentication " + auth) }
            if let clock = d[port+" clock"] { rows.append(" clock rate " + clock) }
            if let encap = d[port+" encapsulation"] { rows.append(" encapsulation " + encap) }
            if let sub = component(port).index, let vid = d[component(port).base + " isl"+sub] {
                rows.append(" encapsulation dot1q " + vid)
            }
            for slot in ["a","b"] where d[port+slot+" secondary"] == "yes" {
                if let ip = d[port+slot+" ip"] { rows.append(" ip address " + ip + " secondary") }
            }
            for key in d.keys.sorted() where key.hasPrefix(port+" frame-relay ") || key.hasPrefix(port+" pagp ") || key.hasPrefix(port+" lacp ") {
                rows.append(String(key.dropFirst(port.count))+" "+(d[key] ?? ""))
            }
            for direction in ["in","out"] {
                if let acl = d[port+" "+direction] { rows.append(" ip access-group " + acl + " " + direction) }
            }
            if let nat = d[port+" nat"] { rows.append(" ip nat " + nat) }
            for key in ["channel-protocol","channel-group"] {
                if let value = d[port+" "+key] { rows.append(" " + key + " " + value) }
            }
            if d[port+"-shutdown"] == "down" || (!s.sw && s.physical.contains(port) && d[port+"-shutdown"] != "up") { rows.append(" shutdown") }
        }
        rows.append("!")
        for proto in ["rip","ospf","igrp","bgp"] {
            if let value = d[proto] {
                rows.append("router " + proto + (value == "yes" ? "" : " " + value))
                for entry in values(d["network"]) { rows.append(" network " + entry) }
                for entry in values(d["neighbor"]) { rows.append(" " + entry) }
                for entry in values(d["router area"]) { rows.append(" " + entry) }
                for entry in values(d["router passive-interface"]) { rows.append(" " + entry) }
                for key in ["version","auto-summary","router-id","log-adjacency-changes"] {
                    if let item = d["router " + key] { rows.append(" " + item) }
                }
            }
        }
        for key in ["lacp system-priority", "port-channel load-balance"] {
            if let value = d[key] { rows.append(key + " " + value) }
        }
        for route in values(d["ip route"]) { rows.append("ip route " + route) }
        rows += acl(d)
        for key in d.keys.sorted() where key.hasPrefix("nat pool ") { rows.append("ip nat pool " + (d[key] ?? "")) }
        for (k,t) in [("static","source static"),("nats_list","source list"),("natd_list","destination list")] {
            for item in values(d[k]) { rows.append("ip nat inside " + t + " " + item) }
        }
        for key in d.keys.sorted() where key.hasPrefix("nameif ") { rows.append(key + " " + (d[key] ?? "")) }
        for key in d.keys.sorted() where key.hasPrefix("pix ") { rows += values(d[key]) }
        for key in ["console","vty"] {
            rows += ["!", key == "console" ? "line con 0" : "line " + (d["vty line"] ?? "vty 0 4")]
            if d[key+"-passwd"] != nil { rows.append(" password *****") }
            if d[key+"-login"] == "login" { rows.append(" login") }
        }
        rows += ["!","end"]
        if !s.sw { rows[2] = "Current configuration : \(rows.dropFirst(3).joined(separator:"\r\n").utf8.count) bytes" }
        return rows.joined(separator:"\n")
    }
}
