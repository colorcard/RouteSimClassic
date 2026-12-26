import AppKit

/// One control in the JSON manifest. Numeric slots must match the INI format.
struct FormNode {
    let type: String
    let name: String
    let p: [String: Any]
    let children: [FormNode]
    init(_ row: [String: Any]) {
        type = row["type"] as? String ?? ""
        name = row["name"] as? String ?? ""
        p = row["p"] as? [String: Any] ?? [:]
        children = (row["children"] as? [[String: Any]] ?? []).map(FormNode.init)
    }
    func str(_ key: String, _ fallback: String = "") -> String { p[key] as? String ?? fallback }
    func int(_ key: String, _ fallback: Int = 0) -> Int { p[key] as? Int ?? fallback }
    func flag(_ key: String, _ fallback: Bool = false) -> Bool { p[key] as? Bool ?? fallback }
    var frame: NSRect { NSRect(x: int("Left"), y: int("Top"), width: int("Width"), height: int("Height")) }
    func child(_ name: String) -> FormNode? { children.first { $0.name == name } }
}

enum Forms {
    static let resources: URL = {
        if let url = Bundle.main.url(forResource: "forms", withExtension: "json") {
            return url.deletingLastPathComponent()
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
    }()
    static let all: [String: FormNode] = {
        guard let raw = try? Data(contentsOf: resources.appendingPathComponent("forms.json")),
              let json = try? JSONSerialization.jsonObject(with: raw) as? [String: [String: Any]]
        else { return [:] }
        return json.mapValues(FormNode.init)
    }()
    private static var cache = [String: NSImage]()
    static func image(_ file: String) -> NSImage? {
        if file.isEmpty { return nil }
        if let cached = cache[file] { return cached }
        if file.hasPrefix("tool"), let n=Int(file.dropFirst(4).dropLast(4)), (1...20).contains(n) {
            let symbols=["folder","square.and.arrow.down","arrow.triangle.branch","switch.2","desktopcomputer","text.bubble","minus.magnifyingglass","plus.magnifyingglass","list.bullet.rectangle","book","terminal","questionmark.circle","power","clock.arrow.circlepath","info.circle","rectangle.topthird.inset.filled","trash","paintpalette","book.closed","globe"]
            let icon=NSImage(systemSymbolName:symbols[n-1],accessibilityDescription:nil) ?? NSImage(systemSymbolName:"questionmark.square",accessibilityDescription:nil)
            let tinted=icon?.withSymbolConfiguration(.init(paletteColors:[[13,17].contains(n) ? .systemRed:.systemIndigo,.systemTeal])) ?? icon
            if let symbol=tinted {
                let img=NSImage(size:NSSize(width:16,height:16),flipped:true) { _ in
                    let k=16/max(symbol.size.width,symbol.size.height)
                    let w=symbol.size.width*k,h=symbol.size.height*k
                    symbol.draw(in:NSRect(x:(16-w)/2,y:(16-h)/2,width:w,height:h),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
                    return true
                }
                cache[file]=img;return img
            }
        }
        let url = resources.appendingPathComponent("Images").appendingPathComponent(file)
        guard let image = NSImage(contentsOf: url) else { return nil }
        if let rep = image.representations.first {
            image.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        cache[file] = image
        return image
    }
}
