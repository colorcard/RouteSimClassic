import AppKit

/// Original board coordinates for the supplementary labs. No terminal commands,
/// precomputed answers, configuration snapshots, or external worksheets required.
enum LessonLayouts {
    static let titles: [Int: String] = [
        1: "初始化、主机名与口令", 4: "路由器镜像传输", 6: "单臂路由与副地址", 7: "单臂路由与 VLAN 子接口",
        13: "三层交换与虚接口", 16: "交换机间的端口聚合", 21: "OSPF 点到点连接", 22: "OSPF 广播网络",
        23: "OSPF 非广播网络", 24: "PPP 串行链路", 25: "帧中继交换", 26: "点到点虚电路",
        27: "帧中继子接口", 28: "自治系统间的 BGP"
    ]

    static func diagram(_ number: Int) -> Diagram? {
        var model = Diagram()
        func place(_ id: String, _ x: Int, _ y: Int) {
            model.add(id)
            model.positions[id] = NSPoint(x: x, y: y)
        }
        var wires: [(String, String)] = []
        switch number {
        case 1:
            // Independent console sessions. No physical link required.
            place("ROA", 95, 194)
            place("SWA", 450, 196)
        case 4:
            place("ROA", 276, 111)
            place("PCA", 148, 320)
            place("PCB", 586, 320)
            wires = [("PCA","ROAf0"), ("PCB","ROAconsole")]
        case 6, 7:
            place("ROA", 276, 74)
            place("SWA", 278, 198)
            place("PCA", 166, 354)
            place("PCB", 584, 354)
            wires = [("ROAf0","SWAf1"), ("PCA","SWAf2"), ("PCB","SWAf7")]
        case 13:
            place("SWA", 278, 110)
            model.layer3.insert("SWA")
            place("PCA", 148, 314)
            place("PCB", 589, 314)
            wires = [("PCA","SWAf2"), ("PCB","SWAf6")]
        case 16:
            place("SWA", 278, 113)
            place("SWB", 278, 315)
            model.layer3 = ["SWA", "SWB"]
            wires = (3...6).map { ("SWAf\($0)", "SWBf\($0)") }
        case 21:
            place("ROA", 276, 75)
            place("ROB", 122, 363)
            place("ROC", 461, 363)
            wires = [("ROAs0","ROBs0"), ("ROAs1","ROCs1"), ("ROBs1","ROCs0")]
        case 22:
            place("ROA", 357, 74)
            place("SWA", 360, 197)
            place("ROB", 128, 357)
            place("ROC", 368, 344)
            wires = [("ROAf1","SWAf3"), ("ROBf1","SWAf1"), ("ROCf1","SWAf7")]
        case 23, 27:
            // A switch with serial attachments represents a shared provider network.
            let top = number == 23 ? "ROA" : "ROB"
            let left = number == 23 ? "ROB" : "ROA"
            place(top, number == 23 ? 229 : 293, 74)
            place("SWA", 279, 197)
            place(left, 102, 344)
            place("ROC", 368, 344)
            wires = [(top + (number == 23 ? "s1" : "s0"),"SWAf3"),
                     (left + "s0","SWAf1"), ("ROCs0","SWAf7")]
        case 24:
            place("ROA", 356, 82)
            place("ROB", 219, 348)
            wires = [("ROAs0","ROBs0")]
        case 25:
            place("ROB", 276, 75)
            place("ROA", 122, 363)
            place("ROC", 461, 363)
            wires = [("ROBs0","ROAs0"), ("ROBs1","ROCs1")]
        case 26:
            // A point-to-point provider circuit is represented by its two DTEs.
            place("ROA", 231, 340)
            place("ROC", 326, 85)
            wires = [("ROAs0","ROCs1")]
        case 28:
            place("ROA", 152, 128)
            place("ROB", 428, 128)
            place("PCA", 51, 332)
            place("PCB", 671, 332)
            wires = [("PCA","ROAf0"), ("ROAs1","ROBs0"), ("ROBf0","PCB")]
        default:
            return nil
        }
        for (first, second) in wires {
            guard model.links[first] == nil, model.links[second] == nil, model.connect(first, second) else { return nil }
        }
        model.displayIPs = true
        return model
    }
}
