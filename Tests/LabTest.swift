import Foundation

// End-to-end teaching scenarios. Only the cables are installed programmatically.
// Each device gets all of its address, VLAN and routing state via the CLI.
@main
struct LabTest {
    private struct Lab {
        let cli = ClassicCLI()

        init(_ links: [(String, String)]) {
            for (a,b) in links {
                precondition(cli.links[a] == nil && cli.links[b] == nil)
                cli.links[a] = b
                cli.links[b] = a
            }
        }

        func send(_ id: String, _ commands: [String], line: UInt = #line) {
            for cmd in commands {
                let prompt = cli.prompt(id)
                let output = cli.run(cmd, on: id)
                precondition(output.isEmpty || output.hasPrefix("Enter configuration commands"),
                             "Line \(line): \(id) \(prompt) \(cmd) -> \(output)")
            }
        }

        func expect(_ id: String, _ cmd: String, _ token: String, line: UInt = #line) {
            let result = cli.run(cmd, on: id)
            precondition(result.contains(token), "Line \(line): \(id) \(cmd) expected \(token): \(result)")
        }

        func ping(_ from: String, _ ip: String, _ pass: Bool, line: UInt = #line) {
            let token = from.hasPrefix("PC") ? (pass ? "4 received" : "0 received") : (pass ? "(5/5)" : "(0/5)")
            expect(from, "ping " + ip, token, line:line)
            let graph = Forwarding(config:cli.config,links:cli.links)
            precondition(graph.ping(from:from,to:ip) == pass, "Forwarding mismatch at \(line)")
        }

        func pc(_ name: String, _ ip: String, gateway: String? = nil) {
            send(name, ["root", "linux", "ifconfig eth0 \(ip) netmask 255.255.0.0"])
            if let gateway { send(name, ["route add default gw " + gateway]) }
            expect(name,"ifconfig",ip)
        }
    }

    private static func direct() {
        let lab = Lab([("PCA","ROAf0"),("PCB","ROAf1")])
        lab.pc("PCA","10.65.1.1",gateway:"10.65.1.2")
        lab.pc("PCB","10.66.1.1",gateway:"10.66.1.2")
        lab.send("ROA",["enable","conf t","int f0/0","ip address 10.65.1.2 255.255.0.0","no shut",
                        "int f0/1","ip address 10.66.1.2 255.255.0.0","no shut","end"])
        lab.ping("PCA","10.65.1.2",true)
        lab.ping("ROA","10.66.1.1",true)
        lab.ping("PCA","10.66.1.1",false)
        lab.send("ROA",["conf t","ip routing","end"])
        lab.ping("PCA","10.66.1.1",true)
        lab.send("PCB",["route del default gw"])
        lab.ping("PCA","10.66.1.1",false)
        lab.send("PCB",["route add default gw 10.66.1.2"])
        lab.ping("PCB","10.65.1.1",true)
        lab.send("ROA",["conf t","int f0/1","shutdown","end"])
        lab.ping("PCA","10.66.1.1",false)
    }

    private static func trunks() {
        let lab = Lab([("PCA","SWAf1"),("PCB","SWAf5"),("PCC","SWBf1"),("PCD","SWBf5"),("SWAf8","SWBf8")])
        lab.pc("PCA","10.65.1.1")
        lab.pc("PCB","10.66.1.1")
        lab.pc("PCC","10.65.1.3")
        lab.pc("PCD","10.66.1.3")
        for sw in ["SWA","SWB"] {
            lab.send(sw,["enable","vlan database","vlan 2 name users","exit","conf t",
                         "int f0/5","switchport access vlan 2","end"])
            lab.expect(sw,"show vlan","users")
        }
        lab.ping("PCA","10.65.1.3",true)
        lab.ping("PCB","10.66.1.3",false)
        for sw in ["SWA","SWB"] {
            lab.send(sw,["conf t","int f0/8","switchport mode trunk","switchport trunk allowed vlan 1，2",
                         "switchport trunk encap dot1q","end"])
            lab.expect(sw,"show int trunk","1,2")
        }
        lab.ping("PCB","10.66.1.3",true)
        lab.send("SWB",["conf t","int f0/8","switchport trunk allowed vlan 1","end"])
        lab.ping("PCB","10.66.1.3",false)
        lab.ping("PCA","10.65.1.3",true)
    }

    private static func routerOnStick() {
        let lab = Lab([("SWAf1","ROAf0"),("SWAf2","PCA"),("SWAf6","PCB")])
        lab.pc("PCA","10.65.1.1",gateway:"10.65.1.2")
        lab.pc("PCB","10.66.1.1",gateway:"10.66.1.2")
        lab.send("SWA",["enable","vlan database","vlan 2","exit","conf t","int f0/6","switchport access vlan 2",
                        "int f0/1","switchport mode trunk","switchport trunk allowed vlan 1,2,3",
                        "switchport trunk encap dot1q","end"])
        lab.send("ROA",["enable","conf t","int f0/0","no shutdown",
                        "int f0/0.1","encapsulation dot1q 1","ip address 10.65.1.2 255.255.0.0",
                        "int f0/0.2","encapsulation dot1q 2","ip address 10.66.1.2 255.255.0.0",
                        "exit","ip routing","end"])
        lab.ping("PCA","10.66.1.1",true)
        lab.ping("PCB","10.65.1.1",true)
        lab.send("SWA",["conf t","int f0/1","switchport mode access","end"])
        lab.ping("PCA","10.66.1.1",false)
    }

    private static func routed() {
        let lab = Lab([("PCA","ROAf0"),("ROAs1","ROBs0"),("ROBf0","PCC"),
                       ("ROBf1","PCB"),("ROBs1","ROCs0"),("ROCf0","PCD")])
        lab.pc("PCA","10.65.1.1",gateway:"10.65.1.2")
        lab.pc("PCB","10.71.1.1",gateway:"10.71.1.2")
        lab.pc("PCC","10.70.1.1",gateway:"10.70.1.2")
        lab.pc("PCD","10.73.1.1",gateway:"10.73.1.2")
        lab.send("ROA",["enable","conf t","ip routing","int f0/0","ip address 10.65.1.2 255.255.0.0","no shut",
                        "int s0/1","clock rate 64000","ip address 10.68.1.2 255.255.0.0","no shut","end"])
        lab.send("ROB",["enable","conf t","ip routing","int f0/0","ip address 10.70.1.2 255.255.0.0","no shut",
                        "int f0/1","ip address 10.71.1.2 255.255.0.0","no shut",
                        "int s0/0","ip address 10.68.1.1 255.255.0.0","no shut",
                        "int s0/1","clock rate 64000","ip address 10.72.1.1 255.255.0.0","no shut","end"])
        lab.send("ROC",["enable","conf t","ip routing","int f0/0","ip address 10.73.1.2 255.255.0.0","no shut",
                        "int s0/0","ip address 10.72.1.2 255.255.0.0","no shut","end"])
        lab.expect("ROA","show ip route","Serial0/1")
        lab.ping("ROA","10.68.1.1",true)
        lab.ping("PCA","10.71.1.1",false)
        let forward = "ip route 10.71.0.0 255.255.0.0 10.68.1.1"
        let back = "ip route 10.65.0.0 255.255.0.0 10.68.1.2"
        lab.send("ROA",["conf t",forward,"end"])
        lab.expect("ROA","show ip route","S   10.71.0.0/16")
        lab.ping("PCA","10.71.1.1",false)
        lab.send("ROB",["conf t",back,"end"])
        lab.ping("PCA","10.71.1.1",true)
        lab.ping("PCA","10.70.1.1",false)
        lab.send("ROA",["conf t","no "+forward,"end"])
        lab.send("ROB",["conf t","no "+back,"end"])
        lab.ping("PCA","10.71.1.1",false)

        for router in ["ROA","ROB","ROC"] {
            lab.send(router,["conf t","router rip","network 10.0.0.0","end"])
        }
        lab.expect("ROA","show ip route","R   10.73.0.0/16   [120/2]")
        lab.ping("PCA","10.73.1.1",true)
        lab.ping("PCD","10.65.1.1",true)
        for router in ["ROA","ROB","ROC"] { lab.send(router,["conf t","no router rip","end"]) }
        lab.ping("PCA","10.73.1.1",false)

        let interfaces = [("ROA",["10.65.1.2","10.68.1.2"]),("ROB",["10.68.1.1","10.72.1.1"]),
                          ("ROC",["10.72.1.2","10.73.1.2"])]
        for (router, addrs) in interfaces {
            let networks = addrs.map { "network " + $0 + " 0.0.0.0 area 0" }
            lab.send(router,["conf t","router ospf 1"] + networks + ["end"])
        }
        lab.expect("ROA","show ip route","O   10.73.0.0/16")
        lab.ping("PCA","10.73.1.1",true)
        lab.ping("PCA","10.71.1.1",false)
        lab.send("ROB",["conf t","int s0/1","shut","end"])
        lab.ping("PCA","10.73.1.1",false)
        lab.send("ROB",["conf t","int s0/1","no shut","end"])
        lab.ping("PCA","10.73.1.1",true)
    }

    static func main() {
        direct()
        trunks()
        routerOnStick()
        routed()
        print("Teaching labs OK: direct IP, gateway, VLAN, trunk, 802.1Q, static, RIP, OSPF, loss and recovery")
    }
}
