import Foundation

/// Regression cases drawn from the bundled labs, using the INI fields the CLI writes.
@main struct NetworkTest {
    typealias Config = [String: [String: String]]
    static func pc(_ net: Int, _ n: Int = 1) -> [String: String] {
        ["ip":"10.\(net).1.\(n) 255.255.0.0", "gw":"10.\(net).1.2", "eth0":"up"]
    }

    static func main() {
        // Same LAN, switch SVI, disabled interfaces and VLAN isolation.
        var config: Config = ["PCA":pc(65), "PCB":pc(65,3),
                              "SWA":["vlan":"1|2|", "1":"SWAf1|SWAf2|", "2":"",
                                     "v1 ip":"10.65.1.8 255.255.0.0"]]
        var links = ["PCA":"SWAf1","PCB":"SWAf2"]
        func net() -> Forwarding { Forwarding(config:config,links:links) }
        func check(_ target: String, _ expected: Bool, from: String = "PCA",
                   line: UInt = #line) {
            let n = net()
            precondition(n.ping(from:from,to:target) == expected,
                         "ping \(from) to \(target): expected \(expected) at \(line)")
        }
        check("10.65.1.3",true)
        check("10.65.1.8",true)
        check("10.65.1.1",true,from:"SWA")
        check("10.65.1.4",false)
        check("127.0.0.1",true)
        config["SWA"]?["1"] = "SWAf1|"
        config["SWA"]?["2"] = "SWAf2|"
        check("10.65.1.3",false)
        check("10.65.1.1",true)
        config["PCA"]?["eth0"] = "down"
        check("10.65.1.8",false)

        // VLAN 2 crosses two trunks, then fails when excluded at the far end.
        config = ["PCA":pc(66), "PCB":pc(66,3),
                  "SWA":["2":"SWAf1|", "f8 trunk":"yes", "f8 trunk allowed":"1,2"],
                  "SWB":["2":"SWBf1|", "f8 trunk":"yes", "f8 trunk allowed":"1-3"],
                  "SWC":["f1 trunk":"yes","f2 trunk":"yes"]]
        links = ["PCA":"SWAf1","PCB":"SWBf1","SWAf8":"SWCf1","SWBf8":"SWCf2"]
        check("10.66.1.3",true)
        config["SWB"]?["f8 trunk allowed"] = "1,3"
        check("10.66.1.3",false)
        config["SWB"]?["f8 trunk allowed"] = "all"
        config["SWC"]?["f2-shutdown"] = "down"
        check("10.66.1.3",false)

        // A native VLAN must not also provide a second tagged bridge on the same trunk.
        config = ["PCA":pc(65),"PCB":pc(65,3),
                  "SWA":["1":"SWAf1|","2":"SWAf2|","f8 trunk":"yes","f8 native":"2"],
                  "SWB":["f8 trunk":"yes"]]
        links = ["PCA":"SWAf1","PCB":"SWAf2","SWAf8":"SWBf8"]
        check("10.65.1.3",false)
        precondition(net().active("SWAv1") && net().active("SWAv2"))
        config["SWA"]?["f1-shutdown"] = "down"
        precondition(!net().active("SWAv1"))
        check("10.65.1.1",true)
        config["SWA"]?["f1-shutdown"] = "up"
        config["SWA"]?["1"] = "SWAf1|SWAf2|"
        check("10.65.1.3",false) // Conflicting membership in malformed external INI.
        config["SWA"]?["2"] = ""
        check("10.65.1.3",true)

        // The two switches in the channel exercise use PAgP over access VLAN 2.
        // No member may continue to act as a standalone bridge if negotiation fails.
        config = ["PCA":pc(65),"PCB":pc(65,3),
                  "SWA":["2":"SWAf1|SWAf3|SWAf4|","f3 channel-protocol":"pagp","f4 channel-protocol":"pagp",
                         "f3 channel-group":"2 mode desirable","f4 channel-group":"2 mode desirable"],
                  "SWB":["2":"SWBf1|SWBf3|SWBf4|","f3 channel-protocol":"pagp","f4 channel-protocol":"pagp",
                         "f3 channel-group":"4 mode auto","f4 channel-group":"4 mode auto"]]
        links = ["PCA":"SWAf1","PCB":"SWBf1","SWAf3":"SWBf3","SWAf4":"SWBf4"]
        check("10.65.1.3",true)
        precondition(net().active("SWAchannel2") && net().active("SWBchannel4") && net().bundled("SWBf4"))
        config["SWA"]?["f3 channel-group"] = "2 mode auto"
        check("10.65.1.3",true)
        precondition(!net().bundled("SWAf3") && net().bundled("SWAf4"))
        config["SWA"]?["f4-shutdown"] = "down"
        check("10.65.1.3",false)
        precondition(!net().active("SWAchannel2"))
        config["SWA"]?["f3 channel-protocol"] = "lacp"
        config["SWA"]?["f3 channel-group"] = "2 mode active"
        check("10.65.1.3",false)
        config["SWB"]?["f3 channel-protocol"] = "lacp"
        config["SWB"]?["f3 channel-group"] = "4 mode passive"
        check("10.65.1.3",true)
        config["SWA"]?["f3 channel-group"] = "2 mode passive"
        check("10.65.1.3",false)
        config["SWA"]?["f3 channel-protocol"] = nil
        config["SWB"]?["f3 channel-protocol"] = nil
        config["SWA"]?["f3 channel-group"] = "2 mode on"
        config["SWB"]?["f3 channel-group"] = "4 mode on"
        check("10.65.1.3",true)

        // Router on a stick. Inter-VLAN routing needs an enabled router and both gateways.
        config = ["PCA":pc(65),"PCB":pc(66),
                  "SWA":["1":"SWAf1|","2":"SWAf2|","f3 trunk":"yes"],
                  "ROA":["f0a ip":"10.65.1.2 255.255.0.0", "f0 isl1":"1",
                         "f0b ip":"10.66.1.2 255.255.0.0", "f0 isl2":"2", "f0-shutdown":"up"]]
        links = ["PCA":"SWAf1","PCB":"SWAf2","ROAf0":"SWAf3"]
        check("10.65.1.2",true)
        check("10.66.1.1",false)
        config["ROA"]?["ip routing"] = "yes"
        check("10.66.1.1",true)
        config["PCB"]?["gw"] = nil
        check("10.66.1.1",false)
        config["PCB"] = pc(66)
        precondition(net().active("ROAf0a") && net().active("ROAf0b"))
        config["SWA"]?["f3 trunk allowed"] = "1"
        check("10.66.1.1",false)
        precondition(!net().active("ROAf0b"))
        config["ROA"]?["f0 isl2"] = nil
        config["ROA"]?["f0b ip"] = nil
        config["ROA"]?["f0 isl10"] = "2"
        config["ROA"]?["f0.10 ip"] = "10.66.1.2 255.255.0.0"
        config["SWA"]?["f3 trunk allowed"] = "1,2"
        check("10.66.1.1",true)
        precondition(net().active("ROAf0.10") && net().routes("ROA").joined().contains("FastEthernet0/0.10"))
        config["ROA"]?["f0-shutdown"] = "down"
        check("10.66.1.1",false)
        precondition(!net().active("ROAf0.10"))

        // Form23 Memo8. Logical layer-3 channel stays up until its last member goes down.
        config = ["SWE":["channel ip":"10.65.1.1 255.255.0.0","channel switchport":"no","channel number":"5",
                         "f1 channel-group":"5 mode on","f2 channel-group":"5 mode on"],
                  "ROA":["channel ip":"10.65.1.2 255.255.0.0","channel number":"5",
                         "f0 channel-group":"5","f1 channel-group":"5","f0-shutdown":"up","f1-shutdown":"up"]]
        links = ["SWEf1":"ROAf0","SWEf2":"ROAf1"]
        check("10.65.1.2",true,from:"SWE")
        config["ROA"]?["f0-shutdown"] = "down"
        check("10.65.1.2",true,from:"SWE")
        config["ROA"]?["f1-shutdown"] = "down"
        check("10.65.1.2",false,from:"SWE")
        precondition(!net().active("SWEchannel"))

        // The recorded labs use explicit channel numbers, independent at each end.
        config = ["SWE":["channel5 ip":"10.65.1.1 255.255.0.0","channel5 switchport":"no","f1 channel-group":"5 mode on"],
                  "ROA":["channel3 ip":"10.65.1.2 255.255.0.0","f0 channel-group":"3","f0-shutdown":"up"]]
        precondition(net().bundled("SWEf1") && net().active("ROAchannel3"))
        check("10.65.1.2",true,from:"SWE")
        config["SWE"]?["channel5-shutdown"] = "down"
        precondition(!net().bundled("SWEf1") && !net().active("ROAchannel3"))
        check("10.65.1.2",false,from:"SWE")

        // Layer-3 switch with two SVIs.
        config = ["PCA":pc(65),"PCB":pc(66),"SWE":["2":"SWEf2|","3":"SWEf6|",
                  "v2 ip":"10.65.1.2 255.255.0.0","v3 ip":"10.66.1.2 255.255.0.0","ip routing":"yes"]]
        links = ["PCA":"SWEf2","PCB":"SWEf6"]
        check("10.66.1.1",true)
        config["SWE"]?["ip routing"] = "no"
        check("10.66.1.1",false)

        // Form22 static routing exercise, with explicit return route and exactly one DCE clock.
        config = ["PCA":pc(65),"PCB":pc(71),"PCC":pc(70),
                  "ROA":["f0 ip":"10.65.1.2 255.255.0.0","s1 ip":"10.68.1.2 255.255.0.0",
                         "f0-shutdown":"up","s1-shutdown":"up","s1 clock":"64000","ip routing":"yes"],
                  "ROB":["f0 ip":"10.70.1.2 255.255.0.0","f1 ip":"10.71.1.2 255.255.0.0",
                         "s0 ip":"10.68.1.1 255.255.0.0","f0-shutdown":"up","f1-shutdown":"up",
                         "s0-shutdown":"up","ip routing":"yes"]]
        links = ["PCA":"ROAf0","ROAs1":"ROBs0","PCC":"ROBf0","PCB":"ROBf1"]
        check("10.71.1.1",false)
        check("10.68.1.2",true)
        check("10.68.1.1",true,from:"ROA")
        config["ROA"]?["ip route"] = "10.71.0.0 255.255.0.0 10.68.1.1|"
        check("10.71.1.1",false)
        config["ROB"]?["ip route"] = "10.65.0.0 255.255.0.0 10.68.1.2|"
        check("10.71.1.1",true)
        check("10.70.1.1",false)
        precondition(net().routeTable("ROA").contains("S   10.71.0.0/16"))
        config["ROA"]?["ip route"] = "0.0.0.0 0.0.0.0 s0/1|"
        check("10.70.1.1",true)
        config["ROB"]?["s0 clock"] = "64000"
        check("10.70.1.1",false)
        config["ROA"]?["s1 clock"] = nil
        check("10.70.1.1",true)

        // A third router requires actual multi-hop forwarding, not just a shared network command.
        config["ROA"]?["ip route"] = nil
        config["ROB"]?["ip route"] = nil
        config["ROB"]?["s1-shutdown"] = "up"
        config["ROB"]?["s1 clock"] = "64000"
        config["ROB"]?["s1 ip"] = "10.72.1.1 255.255.0.0"
        config["ROC"] = ["s0 ip":"10.72.1.2 255.255.0.0","f0 ip":"10.73.1.2 255.255.0.0",
                         "f0-shutdown":"up","s0-shutdown":"up","ip routing":"yes"]
        config["PCD"] = pc(73)
        links["ROBs1"] = "ROCs0"
        links["PCD"] = "ROCf0"
        for dev in ["ROA","ROB","ROC"] {
            config[dev]?["rip"] = "yes"
            config[dev]?["network"] = "10.0.0.0|"
        }
        check("10.73.1.1",true)
        check("10.65.1.1",true,from:"PCD")
        precondition(net().routeTable("ROA").contains("R   10.73.0.0/16   [120/2]  via  10.68.1.1"))
        config["ROB"]?["ip routing"] = "no"
        check("10.73.1.1",false)
        config["ROB"]?["ip routing"] = "yes"
        config["ROA"]?["ip route"] = "10.73.0.0 255.255.0.0 10.68.1.1 200|"
        precondition(net().routeTable("ROA").contains("R   10.73.0.0/16"))
        config["ROB"]?["router passive-interface"] = "passive-interface s0/0|"
        precondition(net().routeTable("ROA").contains("S   10.73.0.0/16   [200/0]"))
        check("10.73.1.1",true)
        config["ROB"]?["router passive-interface"] = nil
        config["ROA"]?["ip route"] = nil
        for dev in ["ROA","ROB","ROC"] {
            config[dev]?["rip"] = nil
            config[dev]?["igrp"] = "200"
        }
        precondition(net().routeTable("ROA").contains("I   10.73.0.0/16   [100/8892]"))
        check("10.73.1.1",true)
        config["ROC"]?["igrp"] = "201"
        check("10.73.1.1",false)
        for dev in ["ROA","ROB","ROC"] {
            config[dev]?["igrp"] = nil
            config[dev]?["ospf"] = dev == "ROB" ? "3" : "1"
            config[dev]?["network"] = "10.0.0.0 0.255.255.255 area 0|"
        }
        check("10.73.1.1",true)
        precondition(net().routeTable("ROA").contains("O   10.73.0.0/16"))
        config["ROC"]?["network"] = "10.0.0.0 0.255.255.255 area 1|"
        check("10.73.1.1",false)
        config["ROC"]?["network"] = "10.72.1.2 0.0.0.0 area 0|10.73.1.2 0.0.0.0 area 0|"
        check("10.73.1.1",true)
        config["ROB"]?["router router-id"] = "router-id 10.1.1.1"
        config["ROC"]?["router router-id"] = "router-id 10.1.1.1"
        check("10.73.1.1",false)
        config["ROC"]?["router router-id"] = "router-id 10.1.1.2"
        check("10.73.1.1",true)
        config["ROC"]?["f0 out"] = "102"
        config["ROC"]?["access-list 102"] = "deny icmp 10.65.1.1 0.0.0.255 10.73.1.1 echo|permit ip any any|"
        check("10.73.1.1",false)
        check("10.65.1.1",true,from:"PCD")
        check("10.73.1.1",true,from:"PCB")
        config["ROC"]?["f0 out"] = nil
        check("10.73.1.1",true)
        // Telnet uses both TCP directions. Allowing ICMP alone cannot open a session.
        config["ROB"]?["s0 in"] = "110"
        config["ROB"]?["access-list 110"] = "deny tcp any any eq telnet|permit ip any any|"
        check("10.73.1.1",true)
        precondition(!net().telnet(from:"PCA",to:"10.73.1.1"))
        config["ROB"]?["access-list 110"] = "permit tcp any host 10.73.1.1 eq 23|deny ip any any|"
        check("10.73.1.1",false)
        precondition(net().telnet(from:"PCA",to:"10.73.1.1"))
        config["ROB"]?["s0 out"] = "111"
        config["ROB"]?["access-list 111"] = "deny tcp any eq telnet any|permit ip any any|"
        precondition(!net().telnet(from:"PCA",to:"10.73.1.1"))
        config["ROB"]?["access-list 111"] = "permit tcp any eq 23 any gt 1023 established|"
        precondition(net().telnet(from:"PCA",to:"10.73.1.1"))
        // PPP requires both simulated ends to agree on the peer settings.
        links = ["ROAs0":"ROBs0"]
        config = [
            "ROA":["s0 ip":"10.65.1.1 255.255.255.0","s0-shutdown":"up","s0 clock":"64000",
                   "s0 ppp":"yes","s0 auth":"chap","username RouterB":"password demo"],
            "ROB":["s0 ip":"10.65.1.2 255.255.255.0","s0-shutdown":"up","s0 ppp":"yes",
                   "s0 auth":"chap","username RouterA":"password demo"]
        ]
        check("10.65.1.2",true,from:"ROA")
        config["ROB"]?["s0 auth"] = "pap"
        check("10.65.1.2",false,from:"ROA")

        // Two serial edges on the frame relay switch require a reciprocal DLCI mapping.
        links = ["ROAs0":"ROBs0","ROBs1":"ROCs1"]
        config = ["ROA":["s0 ip":"172.16.20.1 255.255.255.0","s0-shutdown":"up",
                         "s0 encapsulation":"frame-relay","s0 frame-relay interface-dlci":"16"],
                  "ROB":["frame-relay switching":"yes","s0-shutdown":"up","s1-shutdown":"up",
                         "s0 clock":"64000","s1 clock":"64000","s0 encapsulation":"frame-relay",
                         "s1 encapsulation":"frame-relay","s0 frame-relay route":"16 interface s0/1 17",
                         "s1 frame-relay route":"17 interface s0/0 16"],
                  "ROC":["s1 ip":"172.16.20.2 255.255.255.0","s1-shutdown":"up",
                         "s1 encapsulation":"frame-relay","s1 frame-relay interface-dlci":"17"]]
        check("172.16.20.2",true,from:"ROA")
        config["ROC"]?["s1 frame-relay interface-dlci"] = "18"
        check("172.16.20.2",false,from:"ROA")
        config["ROC"]?["s1 ip"] = nil
        config["ROC"]?["s1.17 ip"] = "172.16.20.2 255.255.255.0"
        config["ROC"]?["s1.17 frame-relay interface-dlci"] = "17"
        check("172.16.20.2",true,from:"ROA")
        precondition(net().active("ROCs1.17"))
        // An intervening provider is implicit on the direct frame relay circuit.
        links = ["ROAs0":"ROCs1"]
        config["ROB"] = nil
        check("172.16.20.2",true,from:"ROA")
        config["ROA"]?["s0 frame-relay lmi-type"] = "ansi"
        config["ROC"]?["s1 frame-relay lmi-type"] = "cisco"
        check("172.16.20.2",false,from:"ROA")
        config["ROC"]?["s1 frame-relay lmi-type"] = "ansi"
        check("172.16.20.2",true,from:"ROA")

        // Two directly peered ASes, advertising loopbacks.
        links = ["ROAf0":"ROBf0"]
        config = ["ROA":["f0 ip":"8.1.1.1 255.0.0.0","f0-shutdown":"up","l0 ip":"19.1.1.1 255.0.0.0",
                         "ip routing":"yes","bgp":"100","network":"19.0.0.0|","neighbor":"neighbor 8.1.1.2 remote-as 200|"],
                  "ROB":["f0 ip":"8.1.1.2 255.0.0.0","f0-shutdown":"up","l0 ip":"16.1.1.1 255.0.0.0",
                         "ip routing":"yes","bgp":"200","network":"16.0.0.0|","neighbor":"neighbor 8.1.1.1 remote-as 100|"]]
        check("16.1.1.1",true,from:"ROA")
        precondition(net().routeTable("ROA").contains("B   16.0.0.0/8"))
        config["ROB"]?["neighbor"] = nil
        check("16.1.1.1",false,from:"ROA")
        config["ROB"]?["neighbor"] = "neighbor 8.1.1.1 remote-as 100|neighbor 9.1.1.2 remote-as 300|"
        config["ROB"]?["f1 ip"] = "9.1.1.1 255.0.0.0"
        config["ROB"]?["f1-shutdown"] = "up"
        config["ROC"] = ["ip routing":"yes","f0-shutdown":"up","f0 ip":"9.1.1.2 255.0.0.0",
                         "l0 ip":"17.1.1.1 255.0.0.0","bgp":"300","network":"17.0.0.0|",
                         "neighbor":"neighbor 9.1.1.1 remote-as 200|"]
        links["ROBf1"] = "ROCf0"
        precondition(net().routeTable("ROA").contains("B   17.0.0.0/8   [20/2]  via  8.1.1.2"))
        config["ROC"]?["bgp"] = "100"
        config["ROB"]?["neighbor"] = "neighbor 8.1.1.1 remote-as 100|neighbor 9.1.1.2 remote-as 100|"
        precondition(!net().routeTable("ROA").contains("B   17.0.0.0/8"))

        // An outside host without a gateway can reach only a translated local address.
        links = ["PCA":"ROAf0","PCB":"ROAf1"]
        config = ["PCA":pc(65),"PCB":["ip":"60.1.1.8 255.255.255.0"],
                  "ROA":["ip routing":"yes","f0 ip":"10.65.1.2 255.255.0.0","f0-shutdown":"up",
                         "f1 ip":"60.1.1.1 255.255.255.0","f1-shutdown":"up",
                         "f0 nat":"inside","f1 nat":"outside"]]
        check("60.1.1.8",false)
        config["ROA"]?["static"] = "10.65.1.1 60.1.1.33|"
        check("60.1.1.8",true)
        check("60.1.1.33",true,from:"PCB")
        config["ROA"]?["static"] = nil
        config["ROA"]?["access-list 1"] = "permit 10.65.0.0 0.0.255.255|"
        config["ROA"]?["nat pool lab"] = "lab 60.1.1.33 60.1.1.62 netmask 255.255.255.0"
        config["ROA"]?["nats_list"] = "1 pool lab|"
        check("60.1.1.8",true)
        config["ROA"]?["nats_list"] = "1 interface f0/1 overload|"
        check("60.1.1.8",true)
        config["ROA"]?["access-list 1"] = "deny any|"
        check("60.1.1.8",false)
        // Lab 13. Snapshot rebuilds must preserve dynamic allocations and rotary selection.
        let state = NatState()
        func session() -> Forwarding { Forwarding(config:config,links:links,nat:state) }
        links = ["PCA":"SWAf1","PCC":"SWAf2","PCD":"SWAf3","ROAf0":"SWAf4","PCB":"ROAf1"]
        config["PCC"] = pc(65,3)
        config["PCD"] = pc(65,4)
        config["ROA"]?["access-list 1"] = "permit 10.65.0.0 0.0.255.255|"
        config["ROA"]?["nat pool lab"] = "lab 60.1.1.33 60.1.1.34 netmask 255.255.255.0"
        config["ROA"]?["nats_list"] = "1 pool lab|"
        for pc in ["PCA","PCA","PCC"] { precondition(session().ping(from:pc,to:"60.1.1.8")) }
        precondition(state.rows["ROA"]?.count == 2 && !session().ping(from:"PCD",to:"60.1.1.8"))
        config["ROA"]?["nats_list"] = "1 interface f0/1 overload|"
        precondition(session().ping(from:"PCD",to:"60.1.1.8"))
        precondition(state.rows["ROA"]?.last?.contains("icmp 60.1.1.1:") == true)
        config["ROA"]?["static"] = "tcp 10.65.1.1 80 60.1.1.1 8080|"
        precondition(session().tcpProbe(from:"PCB",to:"60.1.1.1",port:8080).contains("10.65.1.1:80 [PCA]"))
        precondition(session().tcpProbe(from:"PCB",to:"60.1.1.1",port:80).contains("NO MATCH"))
        config["ROA"]?["f1 in"] = "103"
        config["ROA"]?["access-list 103"] = "deny tcp any host 60.1.1.1 eq 8080|permit ip any any|"
        precondition(session().tcpProbe(from:"PCB",to:"60.1.1.1",port:8080).contains("DENY ACL in"))
        config["ROA"]?["f1 in"] = nil
        config["ROA"]?["f0 out"] = "104"
        config["ROA"]?["access-list 104"] = "deny tcp any host 10.65.1.1 eq www|permit ip any any|"
        precondition(session().tcpProbe(from:"PCB",to:"60.1.1.1",port:8080).contains("DENY ACL forwarding"))
        config["ROA"]?["f0 out"] = nil
        config["ROA"]?["access-list 2"] = "permit host 60.1.1.1|"
        config["ROA"]?["natd_list"] = "2 pool web|"
        config["ROA"]?["nat pool web"] = "web 10.65.1.3 10.65.1.4 netmask 255.255.0.0 type rotary"
        for host in ["[PCC]","[PCD]","[PCC]"] {
            precondition(session().tcpProbe(from:"PCB",to:"60.1.1.1",port:80).hasSuffix(host))
        }
        state.clear("ROA")
        precondition(state.rows.isEmpty && state.cursor.isEmpty && state.leases.isEmpty)
        config["ROA"]?["static"] = "10.65.1.4 60.1.1.33|"
        config["ROA"]?["nats_list"] = "1 pool lab|"
        precondition(session().ping(from:"PCA",to:"60.1.1.8"))
        precondition(state.rows["ROA"]?.first?.contains("60.1.1.34") == true)
        precondition(!session().ping(from:"PCC",to:"60.1.1.8"))
        state.clear("ROA")

        // Form23 / Memo9, the three ports on the original PIX bitmap and the Internet cloud.
        config = ["PCA":["ip":"10.66.1.1 255.255.0.0", "gw":"10.66.1.200"],
                  "PCB":["ip":"10.65.1.101 255.255.0.0", "gw":"10.65.1.200"],
                  "ROG":["nameif e0":"inside security100","nameif e1":"dmz security50","nameif e2":"outside security0",
                         "e0-shutdown":"up","e1-shutdown":"up","e2-shutdown":"up",
                         "e0 ip":"10.66.1.200 255.255.0.0","e1 ip":"10.65.1.200 255.255.0.0",
                         "e2 ip":"133.0.0.1 255.255.255.252","ip route":"0.0.0.0 0.0.0.0 133.0.0.2|",
                         "pix global":"global (outside) 1 133.1.0.1-133.1.0.14 netmask 255.255.255.240|",
                         "pix static":"static (dmz,outside) 133.1.0.1 10.65.1.101|static (dmz,outside) 133.1.0.2 10.65.1.102|"]]
        links = ["PCA":"ROGf0","PCB":"ROGf1","PCI":"ROGs0"]
        precondition(net().active("ROGf0") && net().active("ROGe1") && net().active("ROGs0"))
        check("133.0.0.2",true,from:"ROG")
        check("133.0.0.2",false) // no matching translation
        config["ROG"]?["pix nat"] = "nat (inside) 1 0 0|"
        check("133.0.0.2",true)
        check("133.1.0.1",true,from:"PCI")
        check("133.1.0.2",false,from:"PCI")
        check("10.65.1.101",false,from:"PCI")
        precondition(net().pixProbe(from:"PCI",to:"133.1.0.1",port:80).contains("DENY security"))
        precondition(net().pixProbe(from:"PCA",to:"133.0.0.2",port:80).contains("translated 133.1.0.3"))
        config["PCC"] = ["ip":"10.66.1.2 255.255.0.0","gw":"10.66.1.200"]
        links["PCA"] = "SWAf1"; links["PCC"] = "SWAf2"; links["ROGf0"] = "SWAf3"
        precondition(session().pixProbe(from:"PCA",to:"133.0.0.2",port:80).contains("translated 133.1.0.3"))
        precondition(session().pixProbe(from:"PCC",to:"133.0.0.2",port:80).contains("translated 133.1.0.4"))
        precondition(session().pixProbe(from:"PCA",to:"133.0.0.2",port:21).contains("translated 133.1.0.3"))
        precondition(state.rows["ROG"]?.count == 2)
        state.clear("ROG")
        precondition(session().pixProbe(from:"PCC",to:"133.0.0.2",port:80).contains("translated 133.1.0.3"))
        config["ROG"]?["e2 in"] = "101"
        config["ROG"]?["access-list 101"] = "permit tcp any host 133.1.0.1 eq www|deny ip any any|"
        check("133.1.0.1",false,from:"PCI")
        precondition(net().pixProbe(from:"PCI",to:"133.1.0.1",port:80).contains("10.65.1.101:80"))
        precondition(net().pixProbe(from:"PCI",to:"133.1.0.1",port:21).contains("DENY ACL 101"))
        config["ROG"]?["e1 out"] = "102"
        config["ROG"]?["access-list 102"] = "deny tcp any host 10.65.1.101 eq www|permit ip any any|"
        precondition(net().pixProbe(from:"PCI",to:"133.1.0.1",port:80).contains("DENY ACL 102 out dmz"))
        config["ROG"]?["e1 out"] = nil
        config["ROG"]?["e2 in"] = nil
        config["internet"] = ["ipaddress0":"133.0.1.2"]
        check("133.0.0.2",false)
        check("133.0.1.2",false)
        config["ROG"]?["e2 ip"] = "133.0.1.1 255.255.255.252"
        check("133.0.1.2",true)
        config["ROG"]?["e2-shutdown"] = "down"
        check("133.0.1.2",false)
        links["PCI"] = "ROGs1"
        precondition(!net().active("ROGs1"))

        // The NAT lab uses PCI as a simulated provider on a router's serial link.
        config = ["PCA":pc(65),"internet":["ipaddress0":"60.1.1.2"],
                  "ROA":["f0-shutdown":"up","f0 ip":"10.65.1.2 255.255.0.0", "f0 nat":"inside",
                         "s0-shutdown":"up","s0 ip":"60.1.1.1 255.255.255.252","s0 nat":"outside",
                         "ip routing":"yes","static":"10.65.1.1 60.1.1.33|"]]
        links = ["PCA":"ROAf0","PCI":"ROAs0"]
        check("60.1.1.2",true)
        check("60.1.1.33",true,from:"PCI")
        check("60.1.1.10",false)
        precondition(net().tcpProbe(from:"PCI",to:"60.1.1.33",port:80).hasSuffix("[PCA]"))
        config["ROA"]?["static"] = nil
        config["ROA"]?["access-list 2"] = "permit host 60.1.1.35|"
        config["ROA"]?["natd_list"] = "2 pool web|"
        config["ROA"]?["nat pool web"] = "web 10.65.1.1 10.65.1.1 netmask 255.255.0.0 type rotary"
        precondition(net().tcpProbe(from:"PCI",to:"60.1.1.35",port:80).contains("MATCH rotary"))
        precondition(net().tcpProbe(from:"PCI",to:"60.1.1.36",port:80) == "NO ROUTE")
        print("Forwarding OK: VLAN / SVIs / LACP / PAgP / serial / floating static / RIP / IGRP / OSPF / TCP and ICMP ACL / PPP / Frame Relay / eBGP / NAT / PAT / rotary TCP / PIX / PCI")
    }
}
