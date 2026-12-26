import Foundation

/// Per-session simulated translations, shared across topology snapshots.
final class NatState {
    var leases = [String:[UInt32:UInt32]]()
    var rows = [String:[String]]()
    var cursor = [String:UInt32]()
    func add(_ d:String, _ row:String) {
        if !(rows[d]?.contains(row) ?? false) { rows[d,default:[]].append(row) }
    }
    func clear(_ device:String) {
        rows.removeValue(forKey:device)
        leases = leases.filter { !$0.key.hasPrefix(device + " ") }
        cursor = cursor.filter { !$0.key.hasPrefix(device + " ") }
    }

    /// Reuse a valid binding. Never overlap static publications, another active
    /// lease, or another pool on this device. Skip whole reserved prefixes at once.
    func lease(device:String, pool:String, source:UInt32, range:ClosedRange<UInt32>,
               reserved:[ClosedRange<UInt32>]) -> UInt32? {
        let key = device + " " + pool
        let used = Set(leases.filter { $0.key.hasPrefix(device + " ") }.flatMap { entry in
            entry.value.compactMap { entry.key == key && $0.key == source ? nil : $0.value }
        })
        if let existing = leases[key]?[source], range.contains(existing), !used.contains(existing),
           !reserved.contains(where:{ $0.contains(existing) }) { return existing }
        leases[key]?[source] = nil
        var ip = range.lowerBound
        while true {
            if let conflict = reserved.first(where: { $0.contains(ip) }) {
                guard conflict.upperBound < range.upperBound else { return nil }
                ip = conflict.upperBound + 1
            } else if used.contains(ip) {
                guard ip < range.upperBound else { return nil }
                ip += 1
            } else {
                leases[key,default:[:]][source] = ip
                return ip
            }
        }
    }
}

/// A point-in-time view of the lab. Never opens a socket or consults the host's routing table.
struct Forwarding {
    private let nat: NatState
    private typealias Section = [String: String]
    private struct Prefix: Hashable {
        let base: UInt32
        let mask: UInt32
        init?(_ ip: UInt32, _ mask: UInt32) {
            guard mask.nonzeroBitCount == (~mask).leadingZeroBitCount else { return nil }
            self.base = ip & mask
            self.mask = mask
        }
        func contains(_ ip: UInt32) -> Bool { ip & mask == base }
        var text: String { "\(base.decimalIP)/\(mask.nonzeroBitCount)" }
    }
    private struct Interface {
        let device, port, domain: String
        let ip: UInt32
        let net: Prefix
        var description: String {
            let suffix = port.hasSuffix("a") ? ".1" : port.hasSuffix("b") ? ".2" : String(port.drop(while: { $0 != "." }))
            let index = port.dropFirst().prefix(while: { $0.isNumber })
            switch port.first {
            case "f": return "FastEthernet0/\(index)\(suffix)"
            case "s": return "Serial0/\(index)\(suffix)"
            case "e": return "Ethernet\(index)"
            case "v": return "Vlan\(index)"
            case "c": return "Port-channel" + port.dropFirst(7)
            case "l": return "Loopback\(index)"
            default: return port
            }
        }
        func neighbor(_ other: Interface) -> Bool {
            domain == other.domain && ip != other.ip && device != other.device &&
            net.contains(other.ip) && other.net.contains(ip)
        }
    }
    private struct Path {
        let prefix: Prefix
        let kind: String
        let exit: Interface
        let hop: UInt32?
        let metric: Int
        var preference: Int? = nil
        var distance: Int { preference ?? ["C":0,"S":1,"B":20,"I":100,"O":110,"R":120][kind] ?? 255 }
        var line: String {
            if kind == "C" { return "C   \(prefix.text) is directly connected,  \(exit.description)" }
            let via = hop?.decimalIP ?? exit.description
            return "\(kind)   \(prefix.text)   [\(distance)/\(metric)]  via  \(via)"
        }
    }

    private var config: [String: Section] = [:]
    private var cables: [String: String] = [:]
    private var interfaces: [String: [Interface]] = [:]
    private var tables: [String: [Path]] = [:]
    private var liveSegments = Set<String>()

    init(config: [String: [String: String]], links: [String: String], nat:NatState = NatState()) {
        self.nat = nat
        for (name, fields) in config {
            for (key, value) in fields {
                let words = key.lowercased().split(separator: " ", maxSplits: 1)
                if name.uppercased() == "PC", words.count == 2 {
                    self.config[words[0].uppercased(), default: [:]][String(words[1])] = value
                } else {
                    self.config[name.uppercased(), default: [:]][key.lowercased()] = value
                }
            }
        }
        for (left,right) in links where left.count >= 3 && right.count >= 3 && left != right {
            let a = logicalPort(left), b = logicalPort(right)
            cables[a] = b
            cables[b] = a
        }
        preparePIX()
        prepareCloud()
        discoverInterfaces()
        buildTables()
    }

    private func setting(_ d: String, _ k: String) -> String {
        config[d]?[k]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    // Form23 / Memo9 names the zones explicitly. These fields are private to this snapshot.
    private mutating func preparePIX() {
        guard var state = config["ROG"] else { return }
        state["ip routing"] = state["ip routing"] ?? "yes"
        for (port,fallback) in [("e0","outside"),("e1","inside"),("e2","dmz")] {
            let zone = setting("ROG","nameif " + port).split(separator:" ").first.map(String.init) ?? fallback
            state[port + " zone"] = zone
            state[port + " nat"] = zone == "outside" ? "outside" : "inside"
        }
        for line in setting("ROG","pix static").split(separator:"|") {
            let w = line.split(separator:" ")
            guard w.count >= 4, w[1].hasSuffix(",outside)"), UInt32(dottedIP:w[2]) != nil,
                  UInt32(dottedIP:w[3]) != nil else { continue }
            state["static",default:""] += "\(w[3]) \(w[2])|"
        }
        config["ROG"] = state
    }

    // The cloud is one simulated peer, never the host's Internet connection.
    // Its mask follows the attached lab interface. It knows no private return routes.
    private mutating func prepareCloud() {
        guard let cable = cables["PCI"] else { return }
        let dev = String(cable.prefix(3)), port = String(cable.dropFirst(3))
        let local = setting(dev,port + " ip").split(separator:" ")
        let preset = setting("PCI","ip").split(separator:" ")
        let saved = [setting("INTERNET","ipaddress0"),setting("INTERNET","ipaddress")].first { !$0.isEmpty }
        let address = saved ?? preset.first.map(String.init) ?? "133.0.0.2"
        let mask = local.count == 2 ? String(local[1]) : preset.count == 2 ? String(preset[1]) : "255.255.255.252"
        config["PCI",default:[:]]["ip"] = address + " " + mask
        config["PCI"]?["gw"] = nil
    }

    private func pixAddress(_ source: UInt32, zone: String, to destination:String, outside: UInt32) -> UInt32? {
        for line in setting("ROG","pix nat").split(separator:"|") {
            let w = line.split(separator:" ")
            guard w.count >= 5, w[1] == "(" + zone + ")",
                  let base = UInt32(dottedIP:w[3] == "0" ? "0.0.0.0" : String(w[3])),
                  let mask = UInt32(dottedIP:w[4] == "0" ? "0.0.0.0" : String(w[4])),
                  base & mask == source & mask else { continue }
            for declaration in setting("ROG","pix global").split(separator:"|") {
                let g = declaration.split(separator:" ")
                guard g.count >= 4, g[1] == "(" + destination + ")", g[2] == w[2] else { continue }
                if g[3] == "interface" {
                    nat.add("ROG","Global \(outside.decimalIP) Local \(source.decimalIP)")
                    return outside
                }
                let pool = g[3].split(separator:"-")
                guard let first = pool.first, let last = pool.last,
                      let start = UInt32(dottedIP:first), let end = UInt32(dottedIP:last), start <= end else { continue }
                let reserved = setting("ROG","pix static").split(separator:"|").compactMap { rule -> ClosedRange<UInt32>? in
                    guard let m = PIXMapping(rule.split(separator:" ").map(String.init)), m.low == destination else { return nil }
                    return (m.mapped & m.mask)...(m.mapped | ~m.mask)
                }
                let key = "pix " + destination + " " + String(g[2])
                if let ip = nat.lease(device:"ROG",pool:key,source:source,range:start...end,reserved:reserved) {
                    nat.add("ROG","Global \(ip.decimalIP) Local \(source.decimalIP)")
                    return ip
                }
            }
        }
        return nil
    }

    private func logicalPort(_ name: String) -> String {
        switch name {
        case "ROGf0": return "ROGe0"
        case "ROGf1": return "ROGe1"
        case "ROGs0": return "ROGe2"
        default: return name
        }
    }

    private func enabled(_ full: String) -> Bool {
        let dev = String(full.prefix(3)), port = String(full.dropFirst(3))
        guard full != "ROGs1", !["console","aux"].contains(port) else { return false }
        if dev.hasPrefix("PC") { return setting(dev, "eth0") != "down" }
        if dev.hasPrefix("SW") && setting(dev, port + " wk") == "no" { return false }
        let state = setting(dev, port + "-shutdown")
        return state == "up" || (state.isEmpty && dev.hasPrefix("SW"))
    }

    private func logicalAddressPort(_ dev: String, _ port: String) -> String {
        let parent = String(port.prefix(2))
        if parent.hasPrefix("f") || parent.hasPrefix("s"), port.count == 3,
           port.last == "a" || port.last == "b" {
            let key = parent + (port.last == "a" ? " isl1" : " isl2")
            if setting(dev, key).isEmpty && setting(dev,port + " frame-relay interface-dlci").isEmpty { return parent }
        }
        return port
    }

    func active(_ full: String) -> Bool {
        let fullPort = logicalPort(full)
        let device = String(fullPort.prefix(3)), name = String(fullPort.dropFirst(3))
        if name.hasPrefix("v") || name.hasPrefix("channel") || name.contains(".") ||
            (name.count == 3 && (name.hasSuffix("a") || name.hasSuffix("b"))) {
            return setting(device,name + "-shutdown") != "down" &&
                   liveSegments.contains(device + logicalAddressPort(device,name))
        }
        if name.hasPrefix("l") { return setting(device,name + "-shutdown") == "up" }
        guard let remote = cables[fullPort], cables[remote] == fullPort,
              enabled(fullPort), enabled(remote) else { return false }
        let d = String(fullPort.prefix(3)), p = String(fullPort.dropFirst(3))
        let n = String(remote.prefix(3)), q = String(remote.dropFirst(3))
        if fullPort == "PCI" || remote == "PCI" { return true }
        guard p.hasPrefix("s") || q.hasPrefix("s") else { return true }
        // A serial attachment on a switch denotes a virtual Frame Relay
        // provider, isolated from its Ethernet bridge. No serial HDLC/PPP here.
        if d.hasPrefix("SW") || n.hasPrefix("SW") {
            let (router,serial,cloud,socket) = d.hasPrefix("SW") ? (n,q,d,p) : (d,p,n,q)
            return serial.hasPrefix("s") && socket.hasPrefix("f") &&
                   setting(router,serial + " encapsulation") == "frame-relay" &&
                   setting(cloud,socket + " switchport") != "no" && !trunk(cloud+socket)
        }
        guard p.hasPrefix("s"), q.hasPrefix("s") else { return false }
        let ppp = setting(d,p + " ppp") == "yes"
        guard ppp == (setting(n,q + " ppp") == "yes") else { return false }
        let localFR = setting(d,p + " encapsulation") == "frame-relay"
        guard localFR == (setting(n,q + " encapsulation") == "frame-relay") else { return false }
        let left = Int(setting(d,p + " clock")) ?? 0, right = Int(setting(n,q + " clock")) ?? 0
        // In the two-DTE exercise the supplied virtual circuit provides the clock.
        let provider = localFR && setting(d,"frame-relay switching") != "yes" && setting(n,"frame-relay switching") != "yes"
        guard (left > 0) != (right > 0) || (provider && left == 0 && right == 0) else { return false }
        if localFR {
            let a = setting(d,p + " frame-relay lmi-type"), b = setting(n,q + " frame-relay lmi-type")
            guard a.isEmpty || b.isEmpty || a == b else { return false }
        }
        if ppp {
            let auth = setting(d,p + " auth")
            guard auth == setting(n,q + " auth") else { return false }
            if !auth.isEmpty {
                func name(_ device: String) -> String {
                    let configured = setting(device,"hostname:")
                    return configured.isEmpty ? "router" + device.suffix(1).lowercased() : configured
                }
                let a = config[d]?["username " + name(n)]
                let b = config[n]?["username " + name(d)]
                guard let a, let b, !a.isEmpty, a == b else { return false }
            }
        }
        return true
    }

    private func allowed(_ list: String, _ vid: Int) -> Bool {
        if list.isEmpty || list == "all" { return true }
        for token in list.split(whereSeparator: { ",，| ".contains($0) }) {
            let nums = token.split(separator: "-").compactMap { Int($0) }
            if let a = nums.first, let b = nums.last, a <= vid, vid <= b { return true }
        }
        return false
    }
    private func accessVLAN(_ dev: String, _ port: String) -> Int? {
        var assigned: Int?
        for (key, value) in config[dev] ?? [:] {
            if let vlan = Int(key), value.lowercased().split(separator: "|").contains(where: {
                $0 == dev.lowercased() + port || $0 == port
            }) {
                guard assigned == nil, (1...4094).contains(vlan) else { return nil }
                assigned = vlan
            }
        }
        return assigned ?? 1
    }
    private func trunk(_ full: String) -> Bool {
        let dev = String(full.prefix(3)), port = String(full.dropFirst(3))
        return dev.hasPrefix("SW") && setting(dev, port + " trunk") == "yes"
    }
    private struct ChannelMember {
        let channel: String
        let routed: Bool
        let negotiation: String
        let initiator: Bool
        let profile: [String]
    }

    private func channelMember(_ full: String) -> ChannelMember? {
        let dev = String(full.prefix(3)), port = String(full.dropFirst(3))
        guard port.first == "f" else { return nil }
        let args = setting(dev, port + " channel-group").split(separator:" ")
        guard let group = args.first, (1...64).contains(Int(group) ?? 0),
              args.count == 1 || (args.count == 3 && args[1] == "mode") else { return nil }
        let mode = args.count == 1 ? "on" : String(args[2])
        let negotiation: String
        switch mode {
        case "on": negotiation = "static"
        case "active","passive": negotiation = "lacp"
        case "auto","desirable": negotiation = "pagp"
        default: return nil
        }
        let requested = setting(dev,port + " channel-protocol")
        guard requested.isEmpty || requested == negotiation else { return nil }
        let configured = setting(dev, "channel number")
        let numbered = "channel" + group
        let legacy = (configured.isEmpty || configured == group) && !setting(dev,"channel ip").isEmpty
        let channel = legacy && setting(dev, numbered + " ip").isEmpty ? "channel" : numbered
        guard setting(dev,channel + "-shutdown") != "down" else { return nil }
        let routed = !dev.hasPrefix("SW") || setting(dev,channel + " switchport") == "no"
        var profile = [negotiation]
        if routed {
            guard !setting(dev,channel + " ip").isEmpty else { return nil }
            profile.append("routed")
        } else if trunk(full) {
            profile += ["trunk",setting(dev,port + " native"),setting(dev,port + " trunk allowed")]
        } else {
            guard setting(dev,port + " switchport") != "no", let vid = accessVLAN(dev,port) else { return nil }
            profile += ["access",String(vid)]
        }
        return ChannelMember(channel:dev + channel, routed:routed, negotiation:negotiation,
                             initiator:["on","active","desirable"].contains(mode), profile:profile)
    }

    // All working members at a given end must agree on their peer and forwarding mode.
    // Group numbers are local to a chassis, so the two sides need not use the same ID.
    private mutating func negotiateChannels() -> [String: ChannelMember] {
        var members: [String: ChannelMember] = [:]
        var peers: [String: String] = [:]
        var profiles: [String: [String]] = [:]
        for port in cables.keys.sorted() {
            guard let remote = cables[port], port < remote, active(port),
                  let a = channelMember(port), let b = channelMember(remote),
                  a.routed == b.routed, a.negotiation == b.negotiation, a.initiator || b.initiator,
                  peers[a.channel,default:b.channel] == b.channel, peers[b.channel,default:a.channel] == a.channel,
                  profiles[a.channel,default:a.profile] == a.profile, profiles[b.channel,default:b.profile] == b.profile
            else { continue }
            peers[a.channel] = b.channel
            peers[b.channel] = a.channel
            profiles[a.channel] = a.profile
            profiles[b.channel] = b.profile
            members[port] = a
            members[remote] = b
        }
        activeMembers = Set(members.keys)
        return members
    }

    private var activeMembers = Set<String>()
    func bundled(_ member: String) -> Bool {
        activeMembers.contains(member)
    }

    /// Map a wire tag to a node in a broadcast domain. Tag zero denotes untagged traffic.
    private func bindings(_ full: String, available: Set<Int>) -> [Int: String] {
        let dev = String(full.prefix(3)), port = String(full.dropFirst(3))
        if dev.hasPrefix("SW") && setting(dev, port + " switchport") != "no" {
            if !trunk(full) {
                guard let id = accessVLAN(dev,port) else { return [:] }
                return [0:dev + "v\(id)"]
            }
            let list = setting(dev, port + " trunk allowed")
            var tags: [Int: String] = [:]
            for id in available where allowed(list, id) { tags[id] = dev + "v\(id)" }
            let native = Int(setting(dev, port + " native")) ?? 1
            tags[0] = tags[native]
            // Two trunk peers put their native VLAN on the untagged path only.
            // Exposing it twice can erroneously join two VLANs on the same switch.
            if let peer = cables[full], trunk(peer) { tags[native] = nil }
            return tags
        }
        var tags = [0:full]
        let tagKey = port + " isl"
        for (key,value) in config[dev] ?? [:] where key.hasPrefix(tagKey) {
            guard let id = Int(key.dropFirst(tagKey.count)), let vlan = Int(value), (1...4094).contains(vlan) else { continue }
            let suffix = id == 1 ? "a" : id == 2 ? "b" : ".\(id)"
            tags[vlan] = full + suffix
        }
        return tags
    }

    private func frameRelayPorts(_ full:String) -> [(String,UInt32,Prefix)] {
        let device = String(full.prefix(3)), port = String(full.dropFirst(3))
        let suffix = " frame-relay interface-dlci"
        let rows = (config[device] ?? [:]).filter { $0.key.hasPrefix(port) && $0.key.hasSuffix(suffix) }
        let names = rows.isEmpty ? [port] : rows.compactMap { key,value -> String? in
            guard rows.values.filter({ $0 == value }).count == 1 else { return nil }
            return String(key.dropLast(suffix.count))
        }
        return names.compactMap { name in
            let fields = setting(device,name + " ip").split(separator:" ")
            guard setting(device,name + "-shutdown") != "down", fields.count == 2,
                  let ip = UInt32(dottedIP:fields[0]), let mask = UInt32(dottedIP:fields[1]),
                  let net = Prefix(ip,mask) else { return nil }
            return (device+name,ip,net)
        }
    }

    private mutating func discoverInterfaces() {
        // Switch-internal VLANs bridge their member ports. Only matching wire tags cross a cable.
        var ids: Set<Int> = [1]
        for fields in config.values {
            for (key,value) in fields {
                if let vid = Int(key), (1...4094).contains(vid) { ids.insert(vid) }
                if key.contains(" isl"), let vid = Int(value) { ids.insert(vid) }
                if key == "vlan" { ids.formUnion(value.split(separator: "|").compactMap { Int($0) }) }
            }
        }
        var neighbors: [String: Set<String>] = [:]
        let channels = negotiateChannels()
        var circuits: [String:[String]] = [:]
        for (a, b) in cables where a < b && active(a) {
            if let x = channels[a], let y = channels[b] {
                if x.routed {
                    neighbors[x.channel,default:[]].insert(y.channel)
                    neighbors[y.channel,default:[]].insert(x.channel)
                    continue
                }
            } else if [a,b].contains(where: {
                !setting(String($0.prefix(3)), String($0.dropFirst(3)) + " channel-group").isEmpty
            }) {
                // A failed negotiation cannot silently bridge the two unbundled links.
                continue
            }
            if a.dropFirst(3).first == "s", setting(String(a.prefix(3)),String(a.dropFirst(3)) + " encapsulation") == "frame-relay" {
                if setting(String(a.prefix(3)), "frame-relay switching") == "yes" ||
                   setting(String(b.prefix(3)), "frame-relay switching") == "yes" { continue }
                // Group serial links on the same provider and access VLAN.
                // A direct DTE pair has its own private circuit.
                if b.hasPrefix("SW") {
                    let device = String(b.prefix(3)), port = String(b.dropFirst(3))
                    if let vlan = accessVLAN(device,port) {
                        circuits[device + ":" + String(vlan),default:[]].append(a)
                    }
                } else { circuits[a] = [a,b] }
                continue
            }
            let left = bindings(a, available: ids), right = bindings(b, available: ids)
            for (tag, from) in left {
                guard let to = right[tag] else { continue }
                neighbors[from, default: []].insert(to)
                neighbors[to, default: []].insert(from)
            }
        }
        // DLCI numbers have only local meaning. Bind each endpoint to the
        // matching IP subnet, preserving separate point-to-point subinterfaces.
        for ends in circuits.values {
            let attachments = ends.flatMap { frameRelayPorts($0) }
            for (x,ip,net) in attachments {
                for (y,remote,subnet) in attachments where x.prefix(3) != y.prefix(3)
                    && net.contains(remote) && subnet.contains(ip) {
                    neighbors[x,default:[]].insert(y)
                }
            }
        }
        // A Frame Relay switch joins matching, reciprocal DLCI mappings.
        for dev in config.keys where setting(dev, "frame-relay switching") == "yes" {
            for port in ["s0", "s1"] {
                let rule = setting(dev, port + " frame-relay route").split(separator:" ")
                guard rule.count == 4, rule[1] == "interface" else { continue }
                let other = String(rule[2]).replacingOccurrences(of:"serial",with:"s").replacingOccurrences(of:"0/",with:"")
                let a = dev + port, b = dev + other
                guard active(a), active(b), let left = cables[a], let right = cables[b] else { continue }
                let reverse = setting(dev,other + " frame-relay route").split(separator:" ")
                guard reverse.count == 4, reverse[0] == rule[3], reverse[3] == rule[0],
                      String(reverse[2]).replacingOccurrences(of:"serial",with:"s").replacingOccurrences(of:"0/",with:"") == port else { continue }
                func attachment(_ endpoint:String, dlci:Substring) -> String? {
                    let name = String(endpoint.prefix(3)), p = String(endpoint.dropFirst(3))
                    let suffix = " frame-relay interface-dlci"
                    guard setting(name,p + " encapsulation") == "frame-relay" else { return nil }
                    let ports = (config[name] ?? [:]).compactMap { key, value -> String? in
                        guard key.hasPrefix(p), key.hasSuffix(suffix), value == dlci else { return nil }
                        return name + key.dropLast(suffix.count)
                    }
                    return ports.count == 1 ? ports.first : nil
                }
                guard let x = attachment(left,dlci:rule[0]), let y = attachment(right,dlci:rule[3]) else { continue }
                neighbors[x,default:[]].insert(y)
                neighbors[y,default:[]].insert(x)
            }
        }
        var domains: [String: String] = [:]
        for start in neighbors.keys.sorted() where domains[start] == nil {
            var open = [start]
            while let here = open.popLast() {
                guard domains[here] == nil else { continue }
                domains[here] = start
                open.append(contentsOf: neighbors[here] ?? [])
            }
        }

        liveSegments = Set(domains.keys)
        liveSegments.formUnion(channels.values.map(\.channel))
        for dev in config.keys.sorted() {
            guard let state = config[dev] else { continue }
            for key in state.keys.sorted() where key == "ip" || key.hasSuffix(" ip") {
                let pc = dev.hasPrefix("PC")
                var port = pc ? "" : String(key.dropLast(3))
                guard !pc || (key == "ip" && enabled(dev)) else { continue }
                if setting(dev, port + "-shutdown") == "down" { continue }
                let physical = dev + logicalAddressPort(dev,port)
                if pc { port = "eth0" }
                let localOnly = port.hasPrefix("l") || pc
                guard let segment = domains[physical] ?? (localOnly ? physical : nil) else { continue }
                let fields = setting(dev, key).split(whereSeparator: { " /|".contains($0) })
                guard fields.count >= 2, let ip = UInt32(dottedIP: fields[0]),
                      let mask = UInt32(dottedIP: fields[1]), let net = Prefix(ip,mask),
                      ip != 0, mask > 0 else { continue }
                interfaces[dev,default: []].append(Interface(device: dev, port: port, domain: segment, ip: ip, net: net))
            }
        }
    }

    private func routing(_ device: String) -> Bool {
        !device.hasPrefix("PC") && setting(device, "ip routing") == "yes"
    }

    private func via(_ device: String, _ gateway: UInt32) -> Interface? {
        (interfaces[device] ?? []).filter { $0.net.contains(gateway) && $0.ip != gateway }
            .max { $0.net.mask < $1.net.mask }
    }

    private func staticPaths(_ device: String) -> [Path] {
        var paths: [Path] = []
        for line in setting(device, "ip route").split(separator: "|") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count >= 3, let ip = UInt32(dottedIP: words[0]), let mask = UInt32(dottedIP: words[1]),
                  let prefix = Prefix(ip,mask), prefix.base == ip else { continue }
            let next = UInt32(dottedIP: words[2])
            let outgoing: Interface?
            if let gateway = next {
                outgoing = via(device, gateway)
            } else {
                let name = String(words[2]).replacingOccurrences(of: "0/", with: "")
                outgoing = interfaces[device]?.first {
                    $0.port == name || $0.description.lowercased() == words[2]
                }
            }
            if let port = outgoing {
                let distance = words.count > 3 ? Int(words[3]) : 1
                guard let distance, (1..<255).contains(distance) else { continue }
                paths.append(Path(prefix:prefix,kind:"S",exit:port,hop:next,metric:0,preference:distance))
            }
        }
        return paths
    }

    /// Match RIP major networks and OSPF wildcard declarations, independently of process IDs.
    private func area(of intf: Interface, protocolName: String) -> String? {
        let dev = intf.device, mode = setting(dev,protocolName)
        guard routing(dev), !["","no","0","off"].contains(mode) else { return nil }
        let scoped = setting(dev,protocolName + " network")
        let networks = scoped.isEmpty ? setting(dev,"network") : scoped
        for line in networks.split(separator: "|") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let first = words.first else { continue }
            if first == "all" { return protocolName == "igrp" ? mode : "0" }
            guard let network = UInt32(dottedIP:first) else { continue }
            let area = words.firstIndex(of:"area")
            if protocolName == "ospf" {
                guard let a = area, words.count > a + 1 else { continue }
                let wildcard = a > 1 ? UInt32(dottedIP:words[1]) ?? 0 : 0
                guard intf.ip & ~wildcard == network & ~wildcard else { continue }
                let id = String(words[a+1])
                return id == "0.0.0.0" ? "0" : id
            }
            if area != nil { continue }
            let major: UInt32 = network >> 24 < 128 ? 0xff000000 : network >> 24 < 192 ? 0xffff0000 : 0xffffff00
            let mask = words.count > 1 ? UInt32(dottedIP:words[1]) ?? major : major
            if intf.ip & mask == network & mask { return protocolName == "igrp" ? mode : "0" }
        }
        return nil
    }

    private struct Advertisement {
        let port: Interface
        let area: String
    }

    private struct Visit {
        let router: String
        let area: String?
        let exit: Interface?
        let next: UInt32?
        let depth: Int
        var bandwidthCost = 0
        var delay = 0
        func cost(adding interface:Interface) -> (bandwidth:Int,delay:Int) {
            // Default K1/K3 weights and the bandwidth/delay values in the lab's interface display.
            let serial = interface.port.first == "s"
            return (max(bandwidthCost,10_000_000 / (serial ? 2048 : 100_000)), delay + (serial ? 2000 : 10))
        }
    }

    private func passive(_ interface: Interface) -> Bool {
        let passivePorts = setting(interface.device,"router passive-interface")
        guard !passivePorts.isEmpty else { return false }
        let names = [interface.port,interface.description.lowercased(),
                     String(interface.port.prefix(1)) + "0/" + interface.port.dropFirst(), "default"]
        return passivePorts.split(separator:"|").contains { line in
            let port = line.split(separator:" ").dropFirst().joined()
            return names.contains(port)
        }
    }

    private func ospfLink(_ local: Interface, _ remote: Interface) -> Bool {
        guard local.port.first == "s", cables[local.device + local.port]?.hasPrefix("SW") == true,
              setting(local.device,local.port + " encapsulation") == "frame-relay" else { return true }
        func declared(_ device:String, _ ip:UInt32) -> Bool {
            setting(device,"neighbor").split(separator:"|").contains { line in
                let parts = line.split(separator:" ")
                return parts.count >= 2 && parts[0] == "neighbor" && parts[1] == ip.decimalIP
            }
        }
        return declared(local.device,remote.ip) || declared(remote.device,local.ip)
    }

    private func routerID(_ device:String) -> UInt32? {
        if let last = setting(device,"router router-id").split(separator:" ").last,
           let configured = UInt32(dottedIP:last) { return configured }
        let ports = interfaces[device] ?? []
        return ports.filter { $0.port.hasPrefix("l") }.map(\.ip).max() ?? ports.map(\.ip).max()
    }

    /// Resolve shortest usable paths after convergence. RIP excludes metric 16.
    private func learned(_ source: String, peers: [String: [Advertisement]], kind: String) -> [Path] {
        guard peers[source] != nil else { return [] }
        var result: [Path] = []
        var queue = [Visit(router:source, area:nil, exit:nil, next:nil, depth:0)]
        var visited = Set<String>()
        var index = 0
        while index < queue.count {
            if kind == "I" {
                queue[index...].sort { $0.bandwidthCost + $0.delay < $1.bandwidthCost + $1.delay }
            }
            let here = queue[index]
            index += 1
            let key = here.router + ":" + (here.area ?? "-")
            guard visited.insert(key).inserted else { continue }
            for advert in peers[here.router] ?? [] {
                if let previous = here.area, previous != advert.area && previous != "0" && advert.area != "0" { continue }
                let cost = here.cost(adding:advert.port)
                if let exit = here.exit {
                    let metric = kind == "I" ? cost.bandwidth + cost.delay : here.depth + (kind == "O" ? 1 : 0)
                    result.append(Path(prefix:advert.port.net, kind:kind, exit:exit, hop:here.next,
                                       metric:metric))
                }
                if kind == "R" && here.depth >= 15 { continue }
                if kind == "O" && passive(advert.port) { continue }
                for neighbor in peers.keys.sorted() where neighbor != source && neighbor != here.router {
                    if kind == "O" && routerID(here.router) == routerID(neighbor) { continue }
                    for remote in peers[neighbor] ?? [] {
                        guard remote.area == advert.area && advert.port.neighbor(remote.port),
                              !passive(remote.port),
                              kind != "O" || ospfLink(advert.port,remote.port),
                              !visited.contains(neighbor + ":" + remote.area) else { continue }
                        queue.append(Visit(router:neighbor, area:remote.area, exit:here.exit ?? advert.port,
                                           next:here.next ?? remote.port.ip, depth:here.depth + 1,
                                           bandwidthCost:cost.bandwidth,delay:cost.delay))
                    }
                }
            }
        }
        return result
    }

    /// Exchange locally originated prefixes over reciprocal eBGP peerings. The
    /// shortest AS path wins and a path cannot re-enter an AS it has crossed.
    private func externalRoutes(_ dev: String) -> [Path] {
        let localAS = setting(dev, "bgp")
        guard (Int(localAS) ?? 0) > 0 else { return [] }
        func accepts(_ d: String, _ peer: Interface) -> Bool {
            let peerAS = setting(peer.device, "bgp")
            guard (Int(peerAS) ?? 0) > 0, peerAS != setting(d, "bgp") else { return false }
            let declaration = "neighbor " + peer.ip.decimalIP + " remote-as " + peerAS
            return setting(d, "neighbor").split(separator:"|").contains { $0 == declaration }
        }
        struct Peer {
            let device: String
            let exit: Interface?
            let next: UInt32?
            let systems: Set<String>
        }
        var results: [Path] = []
        var queue = [Peer(device:dev,exit:nil,next:nil,systems:[localAS])]
        var visited: Set<String> = [dev]
        var index = 0
        while index < queue.count {
            let here = queue[index]
            index += 1
            let localPorts = interfaces[here.device] ?? []
            if let exit = here.exit {
                for entry in localPorts where area(of:entry,protocolName:"bgp") != nil {
                    results.append(Path(prefix:entry.net,kind:"B",exit:exit,hop:here.next,metric:here.systems.count - 1))
                }
            }
            for local in localPorts {
                for remote in interfaces.keys.sorted() where !visited.contains(remote) && routing(remote) {
                    let remoteAS = setting(remote,"bgp")
                    guard !here.systems.contains(remoteAS), accepts(remote,local),
                          let peer = interfaces[remote]?.first(where:{ local.neighbor($0) && accepts(here.device,$0) })
                    else { continue }
                    visited.insert(remote)
                    queue.append(Peer(device:remote,exit:here.exit ?? local,next:here.next ?? peer.ip,
                                      systems:here.systems.union([remoteAS])))
                }
            }
        }
        return results
    }

    private mutating func buildTables() {
        var protocols: [String: [String:[Advertisement]]] = [:]
        for (dev, local) in interfaces {
            for port in local {
                for (name, code) in [("rip","R"),("ospf","O"),("igrp","I")] {
                    if let id = area(of:port,protocolName:name) {
                        protocols[code,default:[:]][dev,default:[]].append(Advertisement(port:port, area:id))
                    }
                }
            }
        }
        for (dev, local) in interfaces {
            var paths = local.map { Path(prefix:$0.net,kind:"C",exit:$0,hop:nil,metric:0) }
            if routing(dev) {
                paths += staticPaths(dev)
                paths += externalRoutes(dev)
                for code in ["R","O","I"] {
                    if let peers = protocols[code] { paths += learned(dev,peers:peers,kind:code) }
                }
            } else if let next = UInt32(dottedIP:setting(dev,"gw")), let exit = via(dev,next),
                      let fallback = Prefix(0,0), !dev.hasPrefix("RO") {
                paths.append(Path(prefix:fallback, kind:"S", exit:exit, hop:next, metric:0))
            }
            var seen = Set<Prefix>()
            tables[dev] = paths.sorted {
                if $0.prefix.mask != $1.prefix.mask { return $0.prefix.mask > $1.prefix.mask }
                if $0.distance != $1.distance { return $0.distance < $1.distance }
                if $0.metric != $1.metric { return $0.metric < $1.metric }
                return $0.exit.port < $1.exit.port
            }.filter { seen.insert($0.prefix).inserted }
        }
    }

    func routes(_ device: String) -> [String] {
        (tables[device] ?? []).sorted {
            $0.distance == $1.distance ? $0.exit.port < $1.exit.port : $0.distance < $1.distance
        }.map(\.line)
    }
    func routeTable(_ device: String) -> String {
        guard routing(device) else { return "ip routing is not set" }
        let legend = ["Codes: C - connected, S - static, I - IGRP,B - BGP ",
                      "            R - RIP, O - OSPF, D - EIGRP,  i - IS-IS"]
        return (legend + routes(device)).joined(separator:"\n")
    }
    private func path(_ d: String, _ ip: UInt32) -> Path? {
        tables[d]?.first { $0.prefix.contains(ip) }
    }
    func source(_ device: String, to target: String) -> String {
        if let ip = UInt32(dottedIP:target) {
            if ip == 0x7f000001 { return target }
            if let local = interfaces[device]?.first(where: { $0.ip == ip }) { return local.ip.decimalIP }
            // A disabled far end preserves the host's local address, but has no wire source.
            if device.hasPrefix("PC"), cables[device] != nil, !liveSegments.contains(device) { return "0.0.0.0" }
            if let exit = path(device,ip)?.exit { return exit.ip.decimalIP }
        }
        return interfaces[device]?.first?.ip.decimalIP ?? "0.0.0.0"
    }

    private func permits(_ port: Interface, _ direction: String, _ src: UInt32, _ dst: UInt32,
                         reply: Bool, tcpPort:Int? = nil) -> Bool {
        let dev = port.device
        var acl = setting(dev,port.port + " " + direction)
        if acl.isEmpty && ["a","b"].contains(String(port.port.suffix(1))) {
            acl = setting(dev,String(port.port.dropLast()) + " " + direction)
        } else if acl.isEmpty && port.port.contains(".") {
            acl = setting(dev,String(port.port.prefix(2)) + " " + direction)
        }
        guard !acl.isEmpty else { return true }
        let rules = setting(dev,"access-list " + acl)
        guard !rules.isEmpty else { return true }
        return filter(dev, rules, src, dst, reply, tcpPort:tcpPort)
    }
    private func filter(_ dev: String, _ rules: String, _ src: UInt32, _ dst: UInt32, _ reply: Bool, tcpPort:Int? = nil) -> Bool {
        for line in rules.split(separator:"|") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let action = words.first, action == "permit" || action == "deny" else { continue }
            var i = 1
            let extended = words.count > i && ["ip","tcp","udp","icmp"].contains(words[i])
            if extended {
                guard words[i] == "ip" || words[i] == (tcpPort == nil ? "icmp" : "tcp") else { continue }
                i += 1
            }
            func matches(_ ip: UInt32, first: Bool = false) -> Bool {
                guard i < words.count else { return false }
                if words[i] == "any" { i += 1; return true }
                let host = words[i] == "host"
                if host { i += 1 }
                guard i < words.count, let address = UInt32(dottedIP:words[i]) else { return false }
                i += 1
                var wildcard: UInt32 = 0
                if !host, i < words.count, let mask = UInt32(dottedIP:words[i]),
                   !extended || !first || words.count > i+1 {
                    wildcard = mask
                    i += 1
                }
                return ip & ~wildcard == address & ~wildcard
            }
            func portMatches(_ port:Int) -> Bool {
                guard i < words.count, ["eq","neq","gt","lt","range"].contains(words[i]) else { return true }
                let op = words[i]
                i += 1
                func number() -> Int? {
                    guard i < words.count else { return nil }
                    let service = String(words[i])
                    i += 1
                    return Int(service) ?? ["www":80,"http":80,"https":443,"ftp":21,"ftp-data":20,
                                            "telnet":23,"ssh":22,"smtp":25,"domain":53][service]
                }
                guard let first = number() else { return false }
                switch op {
                case "eq": return port == first
                case "neq": return port != first
                case "gt": return port > first
                case "lt": return port < first
                default:
                    guard let last = number() else { return false }
                    return port >= first && port <= last
                }
            }
            guard matches(src,first:true) else { continue }
            if let tcpPort, !portMatches(reply ? tcpPort : 49152) { continue }
            if extended && !matches(dst) { continue }
            if let tcpPort {
                guard portMatches(reply ? 49152 : tcpPort) else { continue }
                if i < words.count && words[i] == "established" && !reply { continue }
            } else if i < words.count {
                if reply && ["echo","8"].contains(words[i]) { continue }
                if !reply && ["echo-reply","0"].contains(words[i]) { continue }
            }
            return action == "permit"
        }
        return setting(dev,"firewall default") == "permit"
    }

    private struct Alias {
        let inside, outside: UInt32
    }
    private struct Receipt {
        let device: String
        let src, dst: UInt32
    }

    private func mappings(_ dev: String) -> [Alias] {
        setting(dev,"static").split(separator:"|").compactMap { rule in
            let pair = rule.split(separator:" ")
            guard pair.count == 2, let a = UInt32(dottedIP:pair[0]), let b = UInt32(dottedIP:pair[1]) else { return nil }
            return Alias(inside:a,outside:b)
        }
    }

    // A single simulated exchange consumes at most one address per NAT device.
    private func translation(_ port: Interface, _ src: UInt32, _ dst: UInt32, zone: String, tcpPort:Int?) -> Alias? {
        let dev = port.device
        if let mapping = mappings(dev).first(where: { $0.inside == src }) { return mapping }
        if dev == "ROG", let alias = pixAddress(src,zone:zone,to:"outside",outside:port.ip) {
            return Alias(inside:src,outside:alias)
        }
        for directive in setting(dev,"nats_list").split(separator:"|") {
            let parts = directive.split(separator:" ")
            guard parts.count >= 3 else { continue }
            let acl = setting(dev,"access-list " + parts[0])
            guard !acl.isEmpty, filter(dev,acl,src,dst,false,tcpPort:tcpPort) else { continue }
            if parts[1] == "interface" {
                let name = String(parts[2]).replacingOccurrences(of:"0/",with:"")
                if name == port.port || parts[2] == port.description.lowercased() {
                    if let tcpPort {
                        let local = "\(src.decimalIP):49152"
                        let remote = "\(dst.decimalIP):\(tcpPort)"
                        if !(nat.rows[dev] ?? []).contains(where: { $0.hasPrefix("tcp ") && $0.contains(" " + local + " ") && $0.hasSuffix(" " + remote) }) {
                            let id = 49152 + (nat.rows[dev]?.count ?? 0)
                            guard id <= 65535 else { return nil }
                            nat.add(dev,"tcp  \(port.ip.decimalIP):\(id)       \(local)       \(remote)      \(remote)")
                        }
                    } else {
                        let id = 1024 + (nat.rows[dev]?.count ?? 0)
                        guard id <= 65535 else { return nil }
                        nat.add(dev,"icmp \(port.ip.decimalIP):\(id)       \(src.decimalIP):1       \(dst.decimalIP):1      \(dst.decimalIP):\(id)")
                    }
                    return Alias(inside:src,outside:port.ip)
                }
            } else if parts[1] == "pool" {
                let pool = setting(dev,"nat pool " + parts[2]).split(separator:" ")
                if pool.count > 2, let start = UInt32(dottedIP:pool[1]),
                   let end = UInt32(dottedIP:pool[2]), end >= start {
                    let reserved = mappings(dev).map { $0.outside...$0.outside }
                    guard let assigned = nat.lease(device:dev,pool:String(parts[2]),source:src,range:start...end,
                                                   reserved:reserved) else { return nil }
                    nat.add(dev,"---  \(assigned.decimalIP)       \(src.decimalIP)           ---              ---")
                    return Alias(inside:src,outside:assigned)
                }
            }
        }
        return nil
    }

    // A cloud peer has only its directly attached subnet. The provider additionally
    // forwards published addresses and replies to addresses translated on that link.
    private func peerPath(_ device: String, _ dst: UInt32, translatedBy: String? = nil, tcpPort: Int? = nil) -> Path? {
        if let direct = path(device,dst) { return direct }
        guard device == "PCI", let peer = cables[device], let cloud = interfaces[device]?.first else { return nil }
        let router = String(peer.prefix(3)), port = String(peer.dropFirst(3))
        guard let facing = interfaces[router]?.first(where:{ $0.port == port }), cloud.neighbor(facing),
              let destination = Prefix(dst,UInt32.max) else { return nil }
        guard translatedBy == router || publishes(router,address:dst,tcpPort:tcpPort) else { return nil }
        return Path(prefix:destination,kind:"S",exit:cloud,hop:facing.ip,metric:0)
    }
    private func publishes(_ router:String, address:UInt32, tcpPort:Int?) -> Bool {
        if mappings(router).contains(where: { $0.outside == address }) { return true }
        guard let tcpPort else { return false }
        if setting(router,"static").split(separator:"|").contains(where: { line in
            let rule = line.split(separator:" ")
            return rule.count == 5 && rule[0] == "tcp" && UInt32(dottedIP:rule[3]) == address
        }) { return true }
        return setting(router,"natd_list").split(separator:"|").contains { line in
            let rule = line.split(separator:" ")
            guard rule.count == 3, rule[1] == "pool" else { return false }
            let acl = setting(router,"access-list " + rule[0])
            return !acl.isEmpty && filter(router,acl,address,0,false,tcpPort:tcpPort)
        }
    }

    /// Trace one direction, including the ingress and egress ACLs at intermediate routers.
    private func deliver(_ origin: String, _ source: UInt32, _ target: UInt32, reply: Bool, tcpPort:Int? = nil,
                         aliases: inout [String:Alias]) -> Receipt? {
        var here = origin, src = source, dst = target
        var inbound = "", zone = ""
        var seen = Set<String>()
        while seen.insert(here).inserted {
            if inbound == "outside" {
                if let known = aliases[here], known.outside == dst { dst = known.inside }
                else if let mapping = mappings(here).first(where: { $0.outside == dst }) { dst = mapping.inside }
            }
            if interfaces[here]?.contains(where: { $0.ip == dst }) == true {
                return Receipt(device:here,src:src,dst:dst)
            }
            let translationDevice = here == "PCI" ? aliases.first(where:{ $0.value.outside == dst })?.key : nil
            guard here == origin || routing(here),
                  let route = peerPath(here,dst,translatedBy:translationDevice) else { return nil }
            if inbound == "inside", setting(here, route.exit.port + " nat") == "outside",
               let alias = translation(route.exit,src,dst,zone:zone,tcpPort:tcpPort) {
                aliases[here] = alias
                src = alias.outside
            }
            if here != origin && !permits(route.exit,"out",src,dst,reply:reply,tcpPort:tcpPort) { return nil }
            let neighbors = interfaces.values.flatMap { $0 }.filter {
                $0.device != here && $0.domain == route.exit.domain
            }
            let serial = route.exit.port.hasPrefix("s") && route.kind == "S"
            let address = route.hop ?? dst
            let matches = neighbors.filter { neighbor in
                if neighbor.ip == address { return true }
                guard setting(neighbor.device,neighbor.port + " nat") == "outside" else { return false }
                return aliases[neighbor.device]?.outside == address ||
                       mappings(neighbor.device).contains { $0.outside == address }
            }
            let receiver: Interface
            if matches.count == 1 {
                receiver = matches[0]
            } else if serial, route.hop == nil, neighbors.count == 1 {
                receiver = neighbors[0]
            } else { return nil }
            guard permits(receiver,"in",src,dst,reply:reply,tcpPort:tcpPort) else { return nil }
            here = receiver.device
            inbound = setting(here, receiver.port + " nat")
            zone = setting(here, receiver.port + " zone")
        }
        return nil
    }
    // Route and address-translation diagnostic for a directly attached lab peer.
    // Does not emulate a listening application or use the host TCP stack.
    func tcpProbe(from device:String, to target:String, port:Int) -> String {
        guard (1...65535).contains(port), let dst = UInt32(dottedIP:target),
              let outer = peerPath(device,dst,tcpPort:port) else { return "NO ROUTE" }
        let matches = interfaces.values.flatMap({ $0 }).filter { peer in
            peer.domain == outer.exit.domain && peer.device != device && routing(peer.device) &&
            setting(peer.device,peer.port+" nat") == "outside" &&
            (peer.ip == (outer.hop ?? dst) || (outer.hop == nil && publishes(peer.device,address:dst,tcpPort:port)))
        }
        guard matches.count == 1, let entry = matches.first else { return "NO ROUTE" }
        let dev = entry.device, src = outer.exit.ip
        guard permits(entry,"in",src,dst,reply:false,tcpPort:port) else { return "DENY ACL in " + entry.description }
        var endpoint:UInt32?, mapped = port, mode = "static"
        for command in setting(dev,"static").split(separator:"|") {
            let rule = command.split(separator:" ")
            if rule.count == 5, rule[0] == "tcp", UInt32(dottedIP:rule[3]) == dst,
               Int(rule[4]) == port, let local = Int(rule[2]) {
                endpoint = UInt32(dottedIP:rule[1]); mapped = local; break
            }
        }
        if endpoint == nil { endpoint = mappings(dev).first(where: { $0.outside == dst })?.inside }
        if endpoint == nil {
            for command in setting(dev,"natd_list").split(separator:"|") {
                let rule = command.split(separator:" ")
                guard rule.count == 3, rule[1] == "pool",
                      filter(dev,setting(dev,"access-list "+rule[0]),dst,src,false,tcpPort:port) else {continue}
                let pool = setting(dev,"nat pool "+rule[2]).split(separator:" ")
                guard pool.count >= 5, pool.last == "rotary",let start = UInt32(dottedIP:pool[1]),
                      let last = UInt32(dottedIP:pool[2]),last >= start else { continue }
                let key = dev + " " + rule[2]
                let pick = nat.cursor[key].flatMap { (start...last).contains($0) ? $0 : nil } ?? start
                endpoint = pick
                nat.cursor[key] = pick == last ? start : pick+1
                mode = "rotary"
                break
            }
        }
        guard let ip = endpoint else {return "NO MATCH tcp \(target):\(port)"}
        guard let inner = path(dev,ip), setting(dev,inner.exit.port+" nat") == "inside",
              let recipient = interfaces.values.flatMap({$0}).first(where:{$0.ip == ip && $0.domain == inner.exit.domain}),
              let back = path(recipient.device,src), back.hop == inner.exit.ip, back.exit.domain == inner.exit.domain,
              path(dev,src)?.exit.domain == outer.exit.domain else {return "NO RETURN PATH"}
        guard permits(inner.exit,"out",src,ip,reply:false,tcpPort:mapped),
              permits(inner.exit,"in",ip,src,reply:true,tcpPort:mapped),
              permits(entry,"out",dst,src,reply:true,tcpPort:port)
        else { return "DENY ACL forwarding tcp \(target):\(port)" }
        let client = 49152 + (nat.rows[dev]?.count ?? 0)
        guard client <= 65535 else { return "NO AVAILABLE PORT" }
        nat.add(dev,"tcp  \(target):\(port)       \(ip.decimalIP):\(mapped)       \(src.decimalIP):\(client)     \(src.decimalIP):\(client)")
        return "MATCH \(mode) tcp \(src.decimalIP):\(client) -> \(target):\(port) -> \(ip.decimalIP):\(mapped) [\(recipient.device)]"
    }
    private func exchange(from device: String, to target: String, tcpPort:Int?) -> Bool {
        guard let dst = UInt32(dottedIP:target), dst != 0, dst >> 24 < 224 else { return false }
        if dst == 0x7f000001 { return true }
        var aliases: [String:Alias] = [:]
        guard let src = UInt32(dottedIP:source(device,to:target)), src != 0,
              let peer = deliver(device,src,dst,reply:false,tcpPort:tcpPort,aliases:&aliases),
              let result = deliver(peer.device,peer.dst,peer.src,reply:true,tcpPort:tcpPort,aliases:&aliases) else { return false }
        return result.device == device && result.dst == src && result.src == dst
    }
    func ping(from device: String, to target: String) -> Bool {
        exchange(from:device,to:target,tcpPort:nil)
    }
    /// A VTY connection uses TCP, so a successful echo is neither necessary nor sufficient.
    func telnet(from device: String, to target: String) -> Bool {
        exchange(from:device,to:target,tcpPort:23)
    }
    func ping(_ ip: String, from device: String) -> Bool { ping(from:device,to:ip) }

    // Simulate one TCP policy decision on the three attached PIX zones. No socket or daemon.
    private struct PIXMapping {
        let high, low: String
        let mapped, real, mask: UInt32
        init?(_ fields:[String]) {
            guard fields.count >= 4 else { return nil }
            let labels = fields[1].trimmingCharacters(in:CharacterSet(charactersIn:"()")).split(separator:",")
            guard labels.count == 2, let external = UInt32(dottedIP:fields[2]),
                  let local = UInt32(dottedIP:fields[3]) else { return nil }
            high = String(labels[0]); low = String(labels[1])
            mapped = external; real = local
            if fields.count == 4 { mask = .max }
            else {
                guard fields.count >= 6, fields[4] == "netmask", let m = UInt32(dottedIP:fields[5]) else { return nil }
                mask = m
            }
        }
    }

    func pixProbe(from device:String, to target:String, port:Int) -> String {
        guard (1...65535).contains(port), let dst = UInt32(dottedIP:target), let route = peerPath(device,dst),
              let input = interfaces["ROG"]?.first(where:{ $0.domain == route.exit.domain }),
              input.ip == (route.hop ?? dst) || (route.hop == nil && publishes("ROG",address:dst,tcpPort:port))
        else { return "UNREACHABLE: no route to PIX" }
        func zone(_ p:Interface) -> (String,Int)? {
            let parts = setting("ROG","nameif "+p.port).split(separator:" ")
            guard parts.count == 2, parts[1].hasPrefix("security"), let level = Int(parts[1].dropFirst(8)) else { return nil }
            return (String(parts[0]),level)
        }
        func commands(_ name:String) -> [[String]] {
            setting("ROG","pix "+name).split(separator:"|").map { $0.split(separator:" ").map(String.init) }
        }
        guard let (from,inLevel) = zone(input) else { return "UNREACHABLE: unknown ingress zone" }
        let src = route.exit.ip
        let request = "tcp \(src.decimalIP) -> \(target):\(port)"
        let acl = setting("ROG",input.port + " in")
        // The inbound ACL matches the public destination before address translation.
        if !acl.isEmpty && !filter("ROG",setting("ROG","access-list "+acl),src,dst,false,tcpPort:port) {
            return "DENY ACL \(acl) in \(from) | " + request
        }
        let mappings = commands("static").compactMap(PIXMapping.init)
        let inbound = mappings.first { $0.low == from && dst & $0.mask == $0.mapped & $0.mask }
        var real = dst
        if let m = inbound { real = (m.real & m.mask) | (dst & ~m.mask) }
        guard let outbound = path("ROG",real), let (to,outLevel) = zone(outbound.exit),
              to != from, inbound == nil || inbound?.high == to else { return "UNREACHABLE: no egress for " + request }
        if acl.isEmpty && inLevel <= outLevel { return "DENY security \(from) -> \(to) | " + request }
        var translated:UInt32?
        if inbound != nil { translated = src }
        else if let m = mappings.first(where:{ $0.high == from && $0.low == to && src & $0.mask == $0.real & $0.mask }) {
            translated = (m.mapped & m.mask) | (src & ~m.mask)
        } else {
            translated = pixAddress(src,zone:from,to:to,outside:outbound.exit.ip)
        }
        guard let external = translated else { return "DENY no NAT mapping | " + request }
        let outputACL = setting("ROG",outbound.exit.port + " out")
        if !outputACL.isEmpty && !filter("ROG",setting("ROG","access-list "+outputACL),external,real,false,tcpPort:port) {
            return "DENY ACL \(outputACL) out \(to) | " + request
        }
        guard let peer = interfaces.values.flatMap({ $0 }).first(where:{
            $0.domain == outbound.exit.domain && $0.ip == real && (outbound.hop ?? real) == real
        }), let back = peerPath(peer.device,external,translatedBy:"ROG"), back.exit.domain == outbound.exit.domain,
              (back.hop == outbound.exit.ip || (back.hop == nil && back.exit.net.contains(external))),
              path("ROG",src)?.exit.port == input.port else {
            return "UNREACHABLE: missing destination or return path | " + request
        }
        let basis = acl.isEmpty ? "security \(inLevel)>\(outLevel)" : "ACL " + acl
        return "PERMIT \(basis) \(from) -> \(to) | \(request) | translated \(external.decimalIP) -> \(real.decimalIP):\(port)"
    }
}

typealias ClassicNetwork = Forwarding

private extension UInt32 {
    init?<S: StringProtocol>(dottedIP text: S) {
        let bytes = text.split(separator:".",omittingEmptySubsequences:false)
        guard bytes.count == 4 else { return nil }
        self = 0
        for part in bytes {
            guard let byte = UInt8(part), String(byte) == String(part) else { return nil }
            self = (self << 8) | UInt32(byte)
        }
    }
    var decimalIP: String { [24,16,8,0].map { String((self >> $0) & 255) }.joined(separator:".") }
}
