import AppKit
@main struct DiagramTest {
 static func main() throws {
    let a=try Data(contentsOf:Forms.resources.appendingPathComponent("sim.ini"))
    precondition(ClassicFile.write(ClassicFile.base)==a)
    let empty=try Diagram(data:a)
    precondition(empty.visible.isEmpty)
    var m=Diagram()
    precondition(Diagram.devices.count==22&&Diagram.edits.count==16)
    for id in Diagram.devices+Diagram.edits { m.add(id) }
    m.positions["ROA"]=NSPoint(x:101,y:90)
    m.positions["PCA"]=NSPoint(x:54,y:117)
    m.notes["Edit0"]=Annotation(text:"子网A = 10.0.0.0",width:131,color:3)
    m.config["PCA"]=["ip":"10.0.0.2 255.255.255.0","gw":"10.0.0.1","eth0":"up"]
    m.config["ROA"]=["f0 ip":"10.0.0.1 255.255.255.0","f0-shutdown":"up"]
    m.displayIPs=true
    precondition(m.connect("PCA","SWAf1"))
    precondition(m.connect("ROAf0","SWAf2"))
    precondition(m.connect("ROAs1","ROBs0"))
    precondition(m.connect("ROGf1","PCI"))
    precondition(!m.connect("SWBf3","SWBf4"))
    let text=try ClassicFile.string(m.encoded())
    precondition(text.contains("[PCA]") && text.contains("PCA to=SWAf1f") && text.contains("SWAf1 to=PCA\r\n"))
    precondition(text.contains("ROAf0 ip=10.0.0.1") && text.contains("ROAf0x=152") && text.contains("f0-shutdown=up"))
    let original=try Diagram(data:Data("[ROA]\r\nROAf0 to=PCAf\r\nROAf0 ip=192.168.0.2 255.255.255.0\r\n[PCA]\r\nPCA ip=192.168.0.3 255.255.255.0\r\n".utf8))
    precondition(original.links["PCA"]=="ROAf0" && original.config["ROA"]?["f0 ip"] != nil)
    let d=try Diagram(data:m.encoded())
    precondition(d.positions==m.positions && d.links==m.links && d.visible==m.visible)
    precondition(d.config["PCA"]==m.config["PCA"] && d.config["ROA"]==m.config["ROA"])
    precondition(d.notes["Edit0"]?.text==m.notes["Edit0"]?.text && d.notes["Edit0"]?.width==131 && d.displayIPs)
    precondition(d.anchor("ROAf0")==NSPoint(x:152,y:118))
    m.internetAddress="133.0.0.2"
    m.remove("PCA");m.toolbar=false
    let restored=try Diagram(data:m.encoded())
    precondition(!restored.toolbar && restored.displayIPs && restored.internetAddress=="133.0.0.2")
    precondition(restored.encoded()==m.encoded() && restored.config["ROUTESIMMAC"]==nil)
    let legacy=try Diagram(data:Data("[Internet]\r\nIPAddress0=133.0.0.3\r\n[pc]\r\npca IP=192.168.0.1 255.255.255.0\r\nPCA TO=SWAF2\r\n".utf8))
    precondition(legacy.internetAddress=="133.0.0.3" && legacy.visible.contains("PCI"))
    precondition(legacy.links["SWAf2"]=="PCA" && legacy.config["PCA"]?["ip"] != nil)
    m=d
    m.remove("ROA")
    precondition(m.links["SWAf2"]==nil && m.links["ROBs0"]==nil && m.links["SWAf1"]=="PCA")
    print("OK: 22 device slots, port anchors, annotations, saved INI, reconnect and delete")
 }
}
