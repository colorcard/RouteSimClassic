import Foundation

/// Fresh, resource-independent scenarios for the fourteen exercises outside the course set.
/// Fixtures install cables only. All simulated device configuration goes through the CLI.
@main
struct ExtraLessonTests {
    final class Lab {
        let cli = ClassicCLI()
        let number: Int
        private(set) var commands = 0
        private(set) var checks = 0

        init(_ number: Int) { self.number = number }

        func wire(_ left: String, _ right: String) {
            precondition(cli.links[left] == nil && cli.links[right] == nil)
            cli.links[left] = right
            cli.links[right] = left
        }

        func check(_ ok: Bool, _ message: String, line: UInt = #line) {
            if !ok { fatalError("Exercise \(number), line \(line): \(message)") }
            checks += 1
        }

        func command(_ device: String, _ text: String, has token: String = "", line: UInt = #line) {
            let prompt = cli.prompt(device)
            let redacted = cli.isSecret(device)
            let answer = cli.run(text, on: device)
            commands += 1
            let ok = token.isEmpty ? answer.isEmpty || answer.hasPrefix("Enter configuration commands")
                : answer.contains(token)
            let summary = redacted ? "interactive answer" : text
            if !ok { fatalError("Exercise \(number), line \(line): \(prompt) \(summary) => \(answer), expected \(token)") }
            if !token.isEmpty { checks += 1 }
        }

        func send(_ device: String, _ lines: [String], line: UInt = #line) {
            for cmd in lines { command(device,cmd,line:line) }
        }

        func configure(_ device: String, _ commands: [String], line: UInt = #line) {
            if cli.prompt(device).hasSuffix(">") { command(device,"enable",line:line) }
            send(device,["configure terminal"] + commands + ["end"],line:line)
        }

        func ping(_ device: String, _ ip: String, _ expected: Bool, line: UInt = #line) {
            let token = device.hasPrefix("PC") ? (expected ? "4 received" : "0 received")
                                                 : (expected ? "(5/5)" : "(0/5)")
            command(device,"ping " + ip,has:token,line:line)
            let network = Forwarding(config:cli.config,links:cli.links)
            check(network.ping(from:device,to:ip) == expected, "forwarding disagrees with \(device) CLI", line:line)
        }

        func hosts() {
            for (pc,subnet) in [("PCA",30),("PCB",40)] {
                send(pc,["root","linux","ifconfig eth0 192.168.\(subnet).8 netmask 255.255.255.0",
                         "route add default gw 192.168.\(subnet).1"])
            }
        }

        func access(_ sw: String) {
            send(sw,["en","vlan database","vlan 30","vlan 40","exit"])
            configure(sw,["interface f0/1","switchport access vlan 30",
                          "interface f0/2","switchport access vlan 40"])
        }

        func identity() {
            // Check both interactive setup branches without relying on bundled scripts.
            wire("ROBf0","SWBf1")
            command("ROB","ctrl+break")
            command("ROB","reset",has:"Configuration Dialog")
            command("ROB","yes")
            command("ROB","yes",has:"Configuring global")
            send("ROB",["LabGateway","example-A","example-B"])
            command("ROB","session-example",has:"FastEthernet0/0")
            command("ROB","f0/0",has:"Configuring interface")
            send("ROB",["","yes","yes","192.168.81.1"])
            command("ROB","255.255.255.0",has:"[2] Save")
            command("ROB","2")
            command("SWB","ctrl+break")
            command("SWB","boot",has:"Configuration Dialog")
            send("SWB",["yes","192.168.81.2","255.255.255.0","yes","192.168.81.1","LabSwitch","example-C","no"])
            command("SWB","no",has:"following configuration")
            command("SWB","")
            check(cli.prompt("SWB") == "LabSwitch>" && cli.prompt("ROB") == "LabGateway>", "setup identity")
            ping("SWB","192.168.81.1",true)
            for (device, name) in [("ROA","Edge"),("SWA","Access")] {
                configure(device,["hostname " + name,"enable secret practice-only","line console 0",
                                  "password console-test","login"])
                command(device,"copy run start",has:"[OK]")
                configure(device,["hostname Temporary"])
                command(device,"reload",has:"loading IOS")
                command(device,"")
                check(cli.isSecret(device),"console login not requested")
                send(device,["console-test","enable"])
                command(device,"wrong-example",has:"password")
                check(cli.prompt(device) == name + ">", "failed enable must stay unprivileged")
                send(device,["enable","practice-only"])
                check(cli.prompt(device) == name + "#", "startup hostname or privilege missing")
            }
        }

        func upgrade() {
            // Only labels are copied. No image is read or written.
            command("ROA","ctrl+break")
            let serialCopy = "copy xmodem:training.bin flash:serial.bin"
            command("ROA",serialCopy,has:"not to PC")
            wire("ROAconsole","PCB")
            command("ROA",serialCopy,has:"ok!")
            wire("ROAf0","PCA")
            hosts()
            send("ROA",["IP_ADDRESS=192.168.30.1","IP_SUBNET_MASK=255.255.255.0",
                        "TFTP_FILE=network.bin","TFTP_SERVER=192.168.30.7"])
            command("ROA","tftpdnld",has:"address error")
            command("ROA","TFTP_SERVER=192.168.30.8")
            command("ROA","tftpdnld",has:"ok!")
            command("ROA","boot",has:"loading IOS")
            configure("ROA",["interface f0/0","ip address 192.168.30.1 255.255.255.0","no shut"])
            command("ROA","dir flash:",has:"network.bin")
            command("ROA","copy tftp:next.bin flash:")
            command("ROA","192.168.30.8",has:"ok!")
            command("ROA","dir flash:",has:"next.bin")
        }

        func localRouting() {
            let sw = number == 13 ? "SWE" : "SWA"
            wire("PCA",sw + "f1"); wire("PCB",sw + "f2")
            hosts()
            if number == 6 {
                wire("ROAf0","SWAf8")
                configure("ROA",["ip routing","interface f0/0","ip address 192.168.30.1 255.255.255.0","no shut"])
                ping("PCA","192.168.40.8",false)
                let address = "ip address 192.168.40.1 255.255.255.0 secondary"
                configure("ROA",["interface f0/0",address])
                ping("PCA","192.168.40.8",true)
                ping("PCB","192.168.30.8",true)
                configure("ROA",["interface f0/0","no " + address])
                ping("PCB","192.168.30.8",false)
            } else if number == 7 {
                wire("ROAf0","SWAf8")
                access(sw)
                configure(sw,["int f0/8","switchport mode trunk","switchport trunk allowed vlan 30"])
                configure("ROA",["ip routing","int f0/0","no shutdown",
                                 "int f0/0.3","encapsulation dot1q 30","ip address 192.168.30.1 255.255.255.0",
                                 "int f0/0.4","encapsulation dot1q 40","ip address 192.168.40.1 255.255.255.0"])
                ping("PCA","192.168.30.1",true)
                ping("PCA","192.168.40.8",false)
                configure(sw,["int f0/8","switchport trunk allowed vlan add 40"])
                ping("PCA","192.168.40.8",true)
                ping("PCB","192.168.30.8",true)
            } else {
                access(sw)
                configure(sw,["int vlan 30","ip address 192.168.30.1 255.255.255.0","no shut",
                              "int vlan 40","ip address 192.168.40.1 255.255.255.0","no shut"])
                ping("PCA","192.168.30.1",true)
                ping("PCA","192.168.40.8",false)
                configure(sw,["ip routing"])
                command(sw,"show ip route",has:"192.168.40.0/24")
                ping("PCA","192.168.40.8",true)
                configure(sw,["int vlan 40","shutdown"])
                ping("PCA","192.168.40.8",false)
            }
        }

        func bundles() {
            wire("SWAf3","SWBf3"); wire("SWAf4","SWBf4")
            wire("PCA","SWAf1"); wire("PCB","SWBf1")
            hosts()
            send("PCB",["ifconfig eth0 192.168.30.9 netmask 255.255.255.0"])
            func assign(_ sw:String, _ proto:String, _ mode:String) {
                configure(sw,["int range f0/3 -4","channel-protocol " + proto])
                send(sw,["conf t","int range f0/3 -4"])
                command(sw,"channel-group 8 mode " + mode,has:"Port-channel 8")
                send(sw,["no shutdown","end"])
            }
            for sw in ["SWA","SWB"] {
                access(sw)
                configure(sw,["int range f0/3 -4","switchport mode access","switchport access vlan 30"])
                assign(sw,"pagp","auto")
            }
            ping("PCA","192.168.30.9",false)
            assign("SWA","pagp","desirable")
            command("SWA","show etherchannel summary",has:"Po8(SU)")
            ping("PCA","192.168.30.9",true)
            configure("SWB",["int f0/3","shutdown"])
            ping("PCA","192.168.30.9",true)
            assign("SWB","lacp","active")
            ping("PCA","192.168.30.9",false)
            assign("SWA","lacp","passive")
            ping("PCA","192.168.30.9",true)
        }

        func ospf() {
            let serial = number != 22
            let port = serial ? "s0/0" : "f0/0"
            let devices = number == 21 ? ["ROA","ROB"] : ["ROA","ROB","ROC"]
            if number == 21 { wire("ROAs0","ROBs0") }
            for (index,router) in devices.enumerated() {
                let n = index + 1
                if number != 21 { wire(router + (serial ? "s0" : "f0"),"SWAf\(n)") }
                var commands = ["ip routing","interface loopback0","ip address 10.\(n).0.1 255.255.255.0","interface " + port]
                if index == 0 && number == 21 { commands += ["clock rate 64000"] }
                if number == 23 { commands += ["encapsulation frame-relay"] }
                commands += ["ip address 172.17.10.\(n) 255.255.255.0","no shutdown",
                             "exit","router ospf \(n)","network 172.17.10.0 0.0.0.255 area 0",
                             "network 10.\(n).0.1 0.0.0.0 area 0"]
                configure(router,commands)
            }
            let remote = "10.\(devices.count).0.1"
            if number == 23 {
                ping("ROA","172.17.10.3",true)
                ping("ROA",remote,false)
                configure("ROA",["router ospf 1","neighbor 172.17.10.2","neighbor 172.17.10.3"])
            }
            command("ROA","show ip route ospf",has:"10.\(devices.count).0.0/24")
            ping("ROA",remote,true)
            configure("ROA",["router ospf 1","passive-interface " + port])
            ping("ROA",remote,false)
            configure("ROA",["router ospf 1","no passive-interface " + port])
            ping("ROA",remote,true)
            if number != 21 {
                ping("ROA","10.2.0.1",true)
                return
            }
            // Complete a serial triangle. Lose the direct path and observe the changed next hop.
            wire("ROAs1","ROCs0"); wire("ROBs1","ROCs1")
            for (router,n) in [("ROA",1),("ROB",2)] {
                configure(router,["int s0/1","ip address 172.18.\(n).1 255.255.255.0","clock rate 64000",
                                  "no shut","exit","router ospf \(n)","network 172.18.\(n).0 0.0.0.255 area 0"])
            }
            configure("ROC",["ip routing","int s0/0","ip address 172.18.1.2 255.255.255.0","no shut",
                             "int s0/1","ip address 172.18.2.2 255.255.255.0","no shut","exit",
                             "router ospf 3","network 172.18.0.0 0.0.255.255 area 0"])
            command("ROA","show ip route ospf",has:"via  172.17.10.2")
            configure("ROA",["int s0/0","shutdown"])
            command("ROA","show ip route ospf",has:"via  172.18.1.2")
            ping("ROA",remote,true)
        }

        func ppp() {
            wire("ROAs0","ROBs0")
            configure("ROA",["hostname West","username East password demo-only","int s0/0","clock rate 64000",
                             "encap ppp","ppp authentication chap","ip address 172.19.1.1 255.255.255.252","no shut"])
            configure("ROB",["hostname East","username West password different","int s0/0",
                             "encap ppp","ppp authentication chap","ip address 172.19.1.2 255.255.255.252","no shut"])
            ping("ROA","172.19.1.2",false)
            configure("ROB",["username West password demo-only"])
            ping("ROA","172.19.1.2",true)
            configure("ROB",["int s0/0","ppp authentication pap"])
            ping("ROA","172.19.1.2",false)
        }

        func relay() {
            if number == 25 {
                wire("ROAs0","ROBs0"); wire("ROCs0","ROBs1")
                configure("ROB",["frame-relay switching","interface s0/0","encap frame-relay",
                                 "frame-relay intf-type dce","frame-relay route 100 interface s0/1 200",
                                 "exit","clock rate 64000","no shut","interface s0/1","encap frame-relay",
                                 "frame-relay intf-type dce","frame-relay route 200 interface s0/0 100",
                                 "exit","clock rate 64000","no shut"])
            } else { wire("ROAs0","ROCs0") }
            for (router, n) in [("ROA",1),("ROC",2)] {
                configure(router,["int s0/0","encap frame-relay","frame-relay lmi-type cisco",
                                  "ip address 172.21.0.\(n) 255.255.255.252",
                                  "frame-relay interface-dlci \(n * 100)","exit","no shut"])
            }
            command("ROA","show frame pvc",has:"DLCI = 100")
            ping("ROA","172.21.0.2",true)
            let toggle = number == 25 ? "frame-relay interface-dlci 201" : "frame-relay lmi-type ansi"
            configure("ROC",["int s0/0",toggle])
            ping("ROA","172.21.0.2",false)
        }

        func relayBranch() {
            wire("ROAs0","SWAf1"); wire("ROBs0","SWAf3"); wire("ROCs0","SWAf7")
            configure("ROB",["ip routing","int s0/0","encap frame-relay","no shut",
                             "int s0/0.30 point-to-point","ip address 172.22.30.1 255.255.255.0",
                             "frame-relay interface-dlci 71","exit","no shut",
                             "int s0/0.40 point-to-point","ip address 172.22.40.1 255.255.255.0",
                             "frame-relay interface-dlci 72","exit","no shut"])
            for (router, n) in [("ROA",30),("ROC",40)] {
                configure(router,["ip routing","int s0/0","encap frame-relay","no shut",
                                  "int s0/0.\(n) point-to-point","ip address 172.22.\(n).2 255.255.255.0",
                                  "frame-relay interface-dlci \(n)","exit","no shut"])
                ping(router,"172.22.\(n).1",true)
            }
            command("ROB","show frame map",has:"Serial0/0.40")
            ping("ROA","172.22.40.2",false)
            configure("ROA",["ip route 172.22.40.0 255.255.255.0 172.22.30.1"])
            configure("ROC",["ip route 172.22.30.0 255.255.255.0 172.22.40.1"])
            ping("ROA","172.22.40.2",true)
            configure("ROB",["interface s0/0.40","shutdown"])
            ping("ROA","172.22.30.1",true)
            ping("ROA","172.22.40.2",false)
        }

        func bgp() {
            wire("ROAf0","ROBf0")
            for (router, n) in [("ROA",1),("ROB",2)] {
                configure(router,["ip routing","int f0/0","ip address 172.26.0.\(n) 255.255.255.252","no shut",
                                  "int loopback0","ip address 192.168.\(n).1 255.255.255.0",
                                  "exit","router bgp \(65000+n)","network 192.168.\(n).0"])
            }
            configure("ROA",["router bgp 65001","neighbor 172.26.0.2 remote-as 65002"])
            ping("ROA","192.168.2.1",false)
            configure("ROB",["router bgp 65002","neighbor 172.26.0.1 remote-as 65001"])
            command("ROB","show ip route bgp",has:"192.168.1.0/24")
            ping("ROA","192.168.2.1",true)
            configure("ROB",["router bgp 65002","no network 192.168.2.0"])
            ping("ROA","192.168.2.1",false)
        }
    }

    static func main() {
        let exercises: [(Int, String, (Lab) -> () -> Void)] = [
            (1,"identity and reload",Lab.identity), (4,"ROM/XMODEM/TFTP",Lab.upgrade),
            (6,"secondary IP",Lab.localRouting), (7,"802.1Q",Lab.localRouting),
            (13,"SVI routing",Lab.localRouting), (16,"PAgP/LACP",Lab.bundles),
            (21,"OSPF serial",Lab.ospf), (22,"OSPF broadcast",Lab.ospf),
            (23,"OSPF nonbroadcast",Lab.ospf), (24,"PPP",Lab.ppp),
            (25,"Frame Relay switch",Lab.relay), (26,"direct circuit",Lab.relay),
            (27,"Frame Relay subinterfaces",Lab.relayBranch), (28,"eBGP",Lab.bgp)
        ]
        var commands = 0, checks = 0
        for (number, name, run) in exercises {
            let lab = Lab(number)
            run(lab)()
            commands += lab.commands
            checks += lab.checks
            print("OK \(number) \(name) · \(lab.commands) commands · \(lab.checks) checks")
        }
        print("OK \(exercises.count) extra exercises · \(commands) commands · \(checks) checks")
    }
}
