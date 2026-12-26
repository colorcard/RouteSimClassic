import AppKit

/// Exercise the actual supplementary menu layouts. Never replace their wires
/// with test fixtures, or create off-board devices through the CLI.
extension RouteSim {
    func testCourse() {
        precondition(ProcessInfo.processInfo.environment["ROUTESIM_TEST_FOLDER"] != nil)
        let lessons = [1,4,6,7,13,16,21,22,23,24,25,26,27,28]
        let args = CommandLine.arguments
        let dest = args.firstIndex(of:"--examples").map { i -> URL in
            precondition(args.indices.contains(i+1), "Specify an example directory after --examples")
            let url = URL(fileURLWithPath:args[i+1],isDirectory:true)
            try! FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
            return url
        }
        let goals = [
            1:"保存启动配置后临时改名，重启并输入实验口令。两台设备都应恢复保存时的名称。",
            4:"先从控制台模拟传输镜像，再经网口从 PCA 下载。用 dir flash: 检查文件名，模拟器不会读取真实镜像。",
            6:"两台主机共用一条物理上联。比较路由器只有主地址和增加第二个网关地址后，两台主机能否互通。",
            7:"两个接入口分属不同 VLAN。给路由器配置子接口，再启用上联干线，观察跨 VLAN 通信的变化。",
            13:"分别设置两个 VLAN 的虚接口。先保留二层转发，再启用三层路由，比较两端的 ping 结果。",
            16:"把四条链路加入同一 LACP 通道。先停用三条，再停用最后一条，观察另一台交换机的管理地址是否可达。",
            21:"检查 OSPF 的下一跳。停用 A 到 B 的直连链路后，去往 B 回环接口的流量应当改经 C 转发。",
            22:"让三台路由器在同一个以太网内建立 OSPF 邻接关系，核对远端回环接口的路由和连通性。",
            23:"SWA 在图中代表非广播网络。先观察未声明邻居时的结果，再显式指定对端，检查远端路由。",
            24:"让 PPP 两端使用不同的 CHAP 实验口令，确认链路无法通信。只修正口令后再测。",
            25:"在 B 上配置双向帧中继交换。先验证两端连通，再改变 C 侧的 DLCI，观察不匹配造成的中断。",
            26:"图中的两端代表一条虚电路。先检查 PVC 状态并测试连通性，再改变 C 侧 LMI 类型。",
            27:"SWA 代表运营商网络，B 的两个子接口分别接入两个站点。设置回程路由后互测，再关闭通往 C 的子接口。",
            28:"在两个自治系统之间交换主机网段。核对 B 上的 BGP 路由，从 PCA 测试 PCB，再撤销 B 对网段的发布。"
        ]
        var inputs = 0, checks = 0
        for n in lessons {
            unsaved = false
            openExercise(n)
            let wiring = board.model.links
            precondition(engine.links == wiring && engine.config == ClassicFile.base)
            let number = String(format:"%02d",n)
            var rows = ["实验 \(number)　" + LessonLayouts.titles[n]!, "", goals[n]!, "",
                        "从「课程实验」按软件编号载入实验 \(n)，使用初始接线与空配置。",
                        "双击机身切换终端，依次输入缩进的命令。方括号内为操作说明。口令仅供模拟。","","接线"]
            if wiring.isEmpty { rows.append("  无需连线") }
            for a in wiring.keys.sorted() where a < wiring[a]! {
                rows.append("  " + CoursePlan.port(a) + "　—　" + CoursePlan.port(wiring[a]!))
            }
            var previous = ""
            let start = checks
            func enter(_ device:String, _ text:String, _ token:String = "") {
                precondition(board.model.visible.contains(device))
                if device != previous {
                    rows += ["","【" + device + "】"]
                    previous = device
                }
                switch text {
                case "": rows.append("  [直接按回车]")
                case "ctrl+break": rows.append("  [按 Control+B 进入引导模式]")
                default: rows.append("  " + text)
                }
                let output = terminalFor(device).console.execute(text)
                inputs += 1
                let ok = token.isEmpty ? output.isEmpty || output.hasPrefix("Enter configuration commands")
                                       : output.contains(token)
                if !ok {
                    print("Exercise \(n), \(device) \(text), expected '\(token)', received '\(output)'")
                    fflush(stdout)
                    exit(1)
                }
                if !token.isEmpty {
                    checks += 1
                    let result = output.split(separator:"\n").first { $0.contains(token) }!
                    rows.append("  [检查回显] " + result.trimmingCharacters(in:.whitespaces))
                }
            }
            func send(_ id:String, _ lines:[String]) { for cmd in lines { enter(id,cmd) } }
            func configure(_ id:String, _ lines:[String]) {
                if engine.prompt(id).hasSuffix(">") { enter(id,"enable") }
                send(id,["conf t"] + lines + ["end"])
            }
            func ping(_ id:String, _ addr:String, _ success:Bool) {
                let match = id.hasPrefix("PC") ? (success ? "4 received" : "0 received")
                                               : (success ? "(5/5)" : "(0/5)")
                enter(id,"ping " + addr,match)
            }
            func hosts() {
                for (pc,net) in [("PCA",30),("PCB",40)] {
                    send(pc,["root","linux","ifconfig eth0 192.168.\(net).8 netmask 255.255.255.0",
                             "route add default gw 192.168.\(net).1"])
                }
            }
            switch n {
            case 1:
                for (d, name) in [("ROA","Edge"),("SWA","Access")] {
                    configure(d,["hostname " + name,"enable secret test-only"])
                    enter(d,"copy run start","[OK]")
                    configure(d,["hostname Temporary"])
                    enter(d,"reload","loading IOS")
                    send(d,["","enable","test-only"])
                    precondition(engine.prompt(d) == name + "#")
                    rows.append("  [检查提示符] " + engine.prompt(d))
                    checks += 1
                }
            case 4:
                enter("ROA","ctrl+break")
                enter("ROA","copy xmodem:training.bin flash:serial.bin","ok!")
                send("PCA",["root","linux","ifconfig eth0 192.168.30.8 netmask 255.255.255.0"])
                send("ROA",["IP_ADDRESS=192.168.30.1","IP_SUBNET_MASK=255.255.255.0",
                            "TFTP_FILE=network.bin","TFTP_SERVER=192.168.30.8"])
                enter("ROA","tftpdnld","ok!")
                enter("ROA","boot","loading IOS")
                enter("ROA","enable")
                enter("ROA","dir flash:","network.bin")
            case 6,7,13:
                hosts()
                if n != 6 {
                    send("SWA",["en","vlan database","vlan 30","vlan 40","exit"])
                    let last = n == 7 ? 7 : 6
                    configure("SWA",["int f0/2","switchport access vlan 30",
                                     "int f0/\(last)","switchport access vlan 40"])
                }
                if n == 6 {
                    configure("ROA",["ip routing","int f0/0","ip address 192.168.30.1 255.255.255.0","no shut"])
                    ping("PCA","192.168.40.8",false)
                    configure("ROA",["int f0/0","ip address 192.168.40.1 255.255.255.0 secondary"])
                } else if n == 7 {
                    configure("ROA",["ip routing","int f0/0","no shut",
                                     "int f0/0.3","encapsulation dot1q 30","ip address 192.168.30.1 255.255.255.0",
                                     "int f0/0.4","encapsulation dot1q 40","ip address 192.168.40.1 255.255.255.0"])
                    ping("PCA","192.168.40.8",false)
                    configure("SWA",["int f0/1","switchport mode trunk"])
                } else {
                    configure("SWA",["int vlan 30","ip address 192.168.30.1 255.255.255.0","no shut",
                                     "int vlan 40","ip address 192.168.40.1 255.255.255.0","no shut"])
                    ping("PCA","192.168.40.8",false)
                    configure("SWA",["ip routing"])
                }
                ping("PCA","192.168.40.8",true)
                ping("PCB","192.168.30.8",true)
            case 16:
                for (sw,i) in [("SWA",1),("SWB",2)] {
                    configure(sw,["int vlan 1","ip address 192.168.90.\(i) 255.255.255.0","no shut"])
                    send(sw,["conf t","int range f0/3 -6","channel-protocol lacp"])
                    enter(sw,"channel-group 8 mode active","Port-channel 8")
                    send(sw,["no shut","end"])
                }
                enter("SWA","show etherchannel summary","Po8(SU)")
                ping("SWA","192.168.90.2",true)
                configure("SWB",["int range f0/3 -5","shutdown"])
                ping("SWA","192.168.90.2",true)
                configure("SWB",["int f0/6","shutdown"])
                ping("SWA","192.168.90.2",false)
            case 21:
                for (d,i,p,q) in [("ROA",1,"s0/0","s0/1"),("ROB",2,"s0/0","s0/1"),("ROC",3,"s0/1","s0/0")] {
                    let ip = ["","172.16.12.1","172.16.12.2","172.16.13.3"][i]
                    let other = ["","172.16.13.1","172.16.23.2","172.16.23.3"][i]
                    configure(d,["ip routing","int loopback0","ip address 10.\(i).0.1 255.255.255.0","int "+p]
                              + (i == 1 ? ["clock rate 64000"] : [])
                              + ["ip address \(ip) 255.255.255.0","no shut","int "+q]
                              + (i < 3 ? ["clock rate 64000"] : [])
                              + ["ip address \(other) 255.255.255.0","no shut","exit","router ospf \(i)",
                                 "network 172.16.0.0 0.0.255.255 area 0","network 10.\(i).0.1 0.0.0.0 area 0"])
                }
                enter("ROA","show ip route ospf","10.2.0.0/24   [110/2]  via  172.16.12.2")
                ping("ROA","10.2.0.1",true)
                configure("ROA",["int s0/0","shutdown"])
                enter("ROA","show ip route ospf","10.2.0.0/24   [110/3]  via  172.16.13.3")
                ping("ROA","10.2.0.1",true)
            case 22,23:
                for (d,i) in [("ROA",1),("ROB",2),("ROC",3)] {
                    let port = n == 22 ? "f0/1" : (i == 1 ? "s0/1" : "s0/0")
                    configure(d,["ip routing","int loopback0","ip address 10.\(i).0.1 255.255.255.0","int "+port]
                              + (n == 23 ? ["encapsulation frame-relay"] : [])
                              + ["ip address 172.17.10.\(i) 255.255.255.0","no shut","exit","router ospf \(i)",
                                 "network 172.17.10.0 0.0.0.255 area 0","network 10.\(i).0.1 0.0.0.0 area 0"])
                }
                if n == 23 {
                    ping("ROA","10.3.0.1",false)
                    configure("ROA",["router ospf 1","neighbor 172.17.10.2","neighbor 172.17.10.3"])
                }
                enter("ROA","show ip route ospf","10.3.0.0/24")
                ping("ROA","10.2.0.1",true)
                ping("ROA","10.3.0.1",true)
            case 24:
                configure("ROA",["hostname West","username East password demo-only","int s0/0","clock rate 64000",
                                 "encap ppp","ppp authentication chap","ip address 172.19.1.1 255.255.255.252","no shut"])
                configure("ROB",["hostname East","username West password different","int s0/0","encap ppp",
                                 "ppp authentication chap","ip address 172.19.1.2 255.255.255.252","no shut"])
                ping("ROA","172.19.1.2",false)
                configure("ROB",["username West password demo-only"])
                ping("ROA","172.19.1.2",true)
            case 25,26:
                if n == 25 {
                    configure("ROB",["frame-relay switching","int s0/0","encap frame-relay","frame-relay intf-type dce",
                                     "frame-relay route 100 interface s0/1 200","exit","clock rate 64000","no shut",
                                     "int s0/1","encap frame-relay","frame-relay intf-type dce",
                                     "frame-relay route 200 interface s0/0 100","exit","clock rate 64000","no shut"])
                }
                for (d,i) in [("ROA",1),("ROC",2)] {
                    let port = i == 1 ? "s0/0" : "s0/1"
                    configure(d,["int "+port,"encap frame-relay","frame-relay lmi-type cisco",
                                 "ip address 172.21.0.\(i) 255.255.255.252",
                                 "frame-relay interface-dlci \(i*100)","exit","no shut"])
                }
                enter("ROA","show frame pvc","DLCI = 100")
                ping("ROA","172.21.0.2",true)
                configure("ROC",["int s0/1",n == 25 ? "frame-relay interface-dlci 201" : "frame-relay lmi-type ansi"])
                ping("ROA","172.21.0.2",false)
            case 27:
                configure("ROB",["ip routing","int s0/0","encap frame-relay","no shut",
                                 "int s0/0.30 point-to-point","ip address 172.22.30.1 255.255.255.0",
                                 "frame-relay interface-dlci 71","exit","no shut",
                                 "int s0/0.40 point-to-point","ip address 172.22.40.1 255.255.255.0",
                                 "frame-relay interface-dlci 72","exit","no shut"])
                for (d,i,j) in [("ROA",30,40),("ROC",40,30)] {
                    configure(d,["ip routing","int s0/0","encap frame-relay","no shut",
                                 "int s0/0.\(i) point-to-point","ip address 172.22.\(i).2 255.255.255.0",
                                 "frame-relay interface-dlci \(i)","exit","no shut","exit",
                                 "ip route 172.22.\(j).0 255.255.255.0 172.22.\(i).1"])
                    ping(d,"172.22.\(i).1",true)
                }
                ping("ROA","172.22.40.2",true)
                configure("ROB",["int s0/0.40","shutdown"])
                ping("ROA","172.22.40.2",false)
            case 28:
                hosts()
                for (d,i,net) in [("ROA",1,30),("ROB",2,40)] {
                    configure(d,["ip routing","int f0/0","ip address 192.168.\(net).1 255.255.255.0","no shut",
                                 "int s0/\(2-i)"] + (i == 1 ? ["clock rate 64000"] : [])
                              + ["ip address 172.26.0.\(i) 255.255.255.252","no shut","exit","router bgp \(65000+i)",
                                 "network 192.168.\(net).0","neighbor 172.26.0.\(3-i) remote-as \(65003-i)"])
                }
                enter("ROB","show ip route bgp","192.168.30.0/24")
                ping("PCA","192.168.40.8",true)
                configure("ROB",["router bgp 65002","no network 192.168.40.0"])
                ping("PCA","192.168.40.8",false)
            default: fatalError()
            }
            precondition(board.model.links == wiring && engine.links == wiring && checks > start)
            if let dest {
                let file = dest.appendingPathComponent(number + ".txt")
                try! (rows.joined(separator:"\n") + "\n").write(to:file,atomically:true,encoding:.utf8)
            }
            print("OK \(n) · \(checks-start) checks")
            fflush(stdout)
        }
        print("OK \(lessons.count) menu layouts · \(inputs) terminal commands · \(checks) checks")
        exit(0)
    }
}
