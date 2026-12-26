import AppKit

/// Compile with Sources/{Forms,Diagram,LessonLayouts}.swift and run in the project root.
@main
struct TestLayouts {
    private typealias Edge = (NSPoint, NSPoint)
    private static func cross(_ a: NSPoint, _ b: NSPoint, _ p: NSPoint) -> CGFloat {
        (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
    }

    private static func intersects(_ ab: Edge, _ cd: Edge) -> Bool {
        let (a, b) = ab, (c, d) = cd
        guard max(min(a.x, b.x), min(c.x, d.x)) <= min(max(a.x, b.x), max(c.x, d.x)),
              max(min(a.y, b.y), min(c.y, d.y)) <= min(max(a.y, b.y), max(c.y, d.y)) else { return false }
        return cross(a,b,c) * cross(a,b,d) <= 0 && cross(c,d,a) * cross(c,d,b) <= 0
    }

    private static func touches(_ line: Edge, _ box: NSRect) -> Bool {
        let a = NSPoint(x: box.minX, y: box.minY), b = NSPoint(x: box.maxX, y: box.minY)
        let c = NSPoint(x: box.maxX, y: box.maxY), d = NSPoint(x: box.minX, y: box.maxY)
        return box.contains(line.0) || box.contains(line.1) || [(a,b), (b,c), (c,d), (d,a)].contains { intersects(line, $0) }
    }

    static func main() throws {
        let counts = [1:0,4:2,6:3,7:3,13:2,16:4,21:3,22:3,23:3,24:1,25:2,26:1,27:3,28:3]
        precondition(Set(counts.keys) == Set(LessonLayouts.titles.keys))
        precondition(LessonLayouts.diagram(0) == nil && LessonLayouts.diagram(14) == nil)
        for n in counts.keys.sorted() {
            guard let model = LessonLayouts.diagram(n) else { fatalError("Invalid lesson \(n)") }
            let read = try Diagram(data: model.encoded())
            precondition(model.positions == read.positions && model.links == read.links && model.layer3 == read.layer3)
            precondition(read.displayIPs && read.toolbar && read.links.count == counts[n]! * 2)
            precondition(model.config == ClassicFile.base && model.visible.count == model.positions.count)
            let canvas = NSRect(x: 1, y: 27, width: 750, height: 407)
            var occupied = [NSRect]()
            for id in model.visible {
                let device = model.rect(id)
                precondition(canvas.contains(device) && !occupied.contains { $0.intersects(device) })
                occupied.append(device)
                for port in Diagram.ports where port.hasPrefix(id) {
                    precondition(device.contains(model.anchor(port)), "Port outside \(id) in \(n)")
                }
            }
            var lines = [Edge]()
            for (a,b) in model.links where a < b {
                precondition(model.links[b] == a)
                let line = (model.anchor(a), model.anchor(b))
                precondition(!lines.contains { intersects(line, $0) }, "Wire crossing in \(n)")
                for id in model.visible where a.hasPrefix(id) || b.hasPrefix(id) {
                    for port in Diagram.ports where port.hasPrefix(id) && port != a && port != b {
                        precondition(!touches(line, model.rect(port)), "Obscured port \(port) in \(n)")
                    }
                }
                lines.append(line)
                for id in model.visible where !a.hasPrefix(id) && !b.hasPrefix(id) {
                    precondition(!touches(line, model.rect(id).insetBy(dx: -2, dy: -2)), "Wire crossing \(id) in \(n)")
                }
            }
            print(n, model.visible.count, lines.count)
        }
    }
}
