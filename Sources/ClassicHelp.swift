import AppKit

/// Read-only multi-page documents, sourced from the current resource bundle.
final class ClassicHelp {
    private var windows: [String: HelpWindow] = [:]

    func show(_ formName: String, title: String? = nil, text: String? = nil, page: Int = 0) {
        guard let form = Forms.all[formName] else { return }
        let window = windows[formName] ?? HelpWindow(form: form)
        windows[formName] = window
        window.title = title ?? form.str("Caption", formName)
        window.document.display(page, replacement: text)
        window.makeKeyAndOrderFront(nil)
    }
}

private final class HelpWindow: ChildWindow {
    let document: HelpDocument

    init(form: FormNode) {
        // The Delphi Width / Height include the 4 px border and the Win32 title bar.
        let width = CGFloat(form.int("ClientWidth", form.int("Width") - 8))
        let height = CGFloat(form.int("ClientHeight", form.int("Height") - 27))
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let size = NSSize(width: min(width, visible.width - 8), height: min(height, visible.height - 44))
        let rect = NSRect(origin: .zero, size: size)
        document = HelpDocument(form: form, frame: rect)
        super.init(clientRect: rect, minimum: NSSize(width: size.width, height: min(size.height, 465)))
        backgroundColor = .helpFace
        let offset = CGFloat(form.int("VertScrollBar.Position"))
        if offset > 0 {
            // DFM stores child coordinates relative to the current scroll position.
            let area = NSScrollView(frame: rect)
            area.hasVerticalScroller = true
            area.autohidesScrollers = true
            document.autoresizingMask = [.width]
            document.setFrameSize(NSSize(width: area.contentSize.width, height: height + offset))
            area.documentView = document
            installClient(area)
            area.contentView.scroll(to: NSPoint(x: 0, y: offset))
            area.reflectScrolledClipView(area.contentView)
        } else {
            installClient(document)
        }
        center()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 { performClose(nil); return true }
        if event.keyCode == 48 && event.modifierFlags.contains(.control) && document.pageCount > 1 {
            document.step(event.modifierFlags.contains(.shift) ? -1 : 1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private extension NSColor {
    static let helpFace = NSColor(srgbRed: 240/255, green: 240/255, blue: 240/255, alpha: 1)
    static let helpShade = NSColor(white: 0.50, alpha: 1)
    static let helpEdge = NSColor(white: 0.25, alpha: 1)

    static func vclMemo(_ name: String) -> NSColor {
        switch name {
        case "clInfoBk": return NSColor(srgbRed: 1, green: 1, blue: 225/255, alpha: 1)
        case "clCream": return NSColor(srgbRed: 1, green: 251/255, blue: 240/255, alpha: 1)
        case "clBackground": return NSColor(srgbRed: 58/255, green: 110/255, blue: 165/255, alpha: 1)
        case "clBlue": return NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        case "clMoneyGreen": return NSColor(srgbRed: 192/255, green: 220/255, blue: 192/255, alpha: 1)
        case "clWindow", "clWhite": return .white
        default: return .black
        }
    }
}

private func memoFont(_ source: FormNode, inherit: FormNode) -> NSFont {
    let size = abs(CGFloat(source.int("Font.Height", inherit.int("Font.Height", -11))))
    let name: String
    switch source.str("Font.Name", inherit.str("Font.Name")) {
    case "黑体": name = "STHeiti"
    case "宋体", "新宋体": name = "SimSong"
    case "Arial": name = "Arial"
    default: name = "Microsoft Sans Serif"
    }
    return NSFont(name: name, size: size) ?? NSFont(name: "STSong", size: size) ?? NSFont.systemFont(ofSize: size)
}

private class HelpSurface: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.helpFace.setFill()
        bounds.fill()
    }
}

/// Draw the flat, square-cornered tab strip used by TPageControl on Windows.
private final class HelpTab: NSButton {
    var current = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let bottom = bounds.height
        let top: CGFloat = current ? 0 : 2
        let width = bounds.width
        NSColor.helpFace.setFill()
        NSRect(x: 0, y: top + 2, width: width, height: bottom - top - 2).fill()
        NSColor.white.setFill()
        NSRect(x: 0, y: top + 2, width: 1, height: bottom - top - 2).fill()
        NSRect(x: 1, y: top + 1, width: 1, height: 1).fill()
        NSRect(x: 2, y: top, width: width - 4, height: 1).fill()
        NSColor.helpShade.setFill()
        NSRect(x: width - 2, y: top + 1, width: 1, height: bottom - top - 1).fill()
        NSColor.helpEdge.setFill()
        NSRect(x: width - 1, y: top + 2, width: 1, height: bottom - top - 2).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: font!, .foregroundColor: NSColor.black]
        let label = title as NSString
        let textSize = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: floor((width - textSize.width)/2), y: floor((bottom - textSize.height)/2) + top / 2),
                   withAttributes: attributes)
    }
}

private final class HelpDocument: HelpSurface {
    private let control: FormNode
    private let pages: [FormNode]
    private var tabs: [HelpTab] = []
    private var current = -1
    private var bodies: [Int: HelpSurface] = [:]
    private var customText: String?
    var pageCount: Int { pages.count }

    init(form: FormNode, frame: NSRect) {
        let container = form.children.first { $0.type == "TPageControl" }
        control = container ?? form
        pages = container?.children.filter { $0.type == "TTabSheet" } ?? [form]
        super.init(frame: frame)
        if pages.count > 1 {
            let pointSize = CGFloat(abs(control.int("Font.Height", -11)))
            let face = NSFont(name: "SimSong", size: pointSize) ?? NSFont.systemFont(ofSize: pointSize)
            for (index, sheet) in pages.enumerated() {
                let button = HelpTab(frame: .zero)
                button.title = sheet.str("Caption")
                button.font = face
                button.tag = index
                button.isBordered = false
                button.target = self
                button.action = #selector(pick(_:))
                button.setAccessibilityRole(.radioButton)
                addSubview(button)
                tabs.append(button)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("VCL forms are loaded from resources") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !tabs.isEmpty else { return }
        let frame = NSRect(x: 0, y: 20, width: bounds.width, height: bounds.height - 20)
        NSColor.helpEdge.setFill()
        frame.fill()
        NSColor.helpShade.setFill()
        NSRect(x: 0, y: 20, width: frame.width - 1, height: frame.height - 1).fill()
        NSColor.white.setFill()
        NSRect(x: 0, y: 20, width: frame.width - 2, height: frame.height - 2).fill()
        NSColor.helpFace.setFill()
        NSRect(x: 1, y: 21, width: frame.width - 3, height: frame.height - 3).fill()
    }

    private var client: NSRect {
        tabs.isEmpty ? bounds : NSRect(x: 4, y: 24, width: bounds.width - 8, height: bounds.height - 28)
    }

    override func layout() {
        super.layout()
        for body in bodies.values { body.frame = client }
        guard !tabs.isEmpty else { return }
        let widths = tabs.map { ceil(($0.title as NSString).size(withAttributes: [.font: $0.font!]).width) }
        let space = min(13, (bounds.width - 6 - widths.reduce(0, +)) / CGFloat(tabs.count))
        var start: CGFloat = 3
        for (tab, textWidth) in zip(tabs, widths) {
            let end = start + textWidth + space
            let extra: CGFloat = tab.current ? 2 : 0
            tab.frame = NSRect(x: start.rounded() - extra, y: 0, width: end.rounded() - start.rounded() + 2 * extra, height: tab.current ? 22 : 20)
            start = end
        }
    }

    @objc private func pick(_ sender: HelpTab) { display(sender.tag, replacement: nil) }

    func step(_ amount: Int) {
        display((current + pages.count + amount) % pages.count, replacement: nil)
    }

    func display(_ requested: Int, replacement: String?) {
        let index = pages.indices.contains(requested) ? requested : control.int("TabIndex")
        guard pages.indices.contains(index) else { return }
        if customText != replacement {
            for view in bodies.values { view.removeFromSuperview() }
            bodies.removeAll()
            customText = replacement
        }
        bodies[current]?.isHidden = true
        current = index
        for tab in tabs {
            tab.current = tab.tag == index
            tab.setAccessibilityValue(tab.current)
        }
        if !tabs.isEmpty { addSubview(tabs[index], positioned: .above, relativeTo: nil) }
        let body = bodies[index] ?? makeBody(pages[index])
        if bodies[index] == nil {
            bodies[index] = body
            addSubview(body, positioned: .below, relativeTo: nil)
        }
        body.isHidden = false
        needsLayout = true
        if let content = body.subviews.compactMap({ ($0 as? NSScrollView)?.documentView }).first {
            window?.makeFirstResponder(content)
        }
    }

    private func makeBody(_ page: FormNode) -> HelpSurface {
        // Build lazy pages at their resource dimensions first. Applying the live
        // frame afterwards lets AppKit resize a newly visited tab like an existing one.
        let source = NSRect(x: 4, y: 24, width: control.frame.width - 8, height: control.frame.height - 28)
        let body = HelpSurface(frame: tabs.isEmpty ? client : source)
        body.clipsToBounds = true
        let nodes = page.children.filter { $0.flag("Visible", true) }
        for node in nodes where node.type == "TImage" {
            guard let image = Forms.image(node.str("Picture.Data")) else { continue }
            let view = NSImageView(frame: node.frame)
            view.image = image
            view.imageAlignment = .alignTopLeft
            view.imageScaling = node.flag("Stretch") ? .scaleAxesIndependently : .scaleNone
            view.autoresizingMask = [.minXMargin, .maxXMargin]
            body.addSubview(view)
        }
        let memos = nodes.filter { $0.type == "TMemo" }
        for node in memos {
            var frame = node.frame
            frame.origin.y += CGFloat(page.int("VertScrollBar.Position"))
            if node.str("Align") == "alClient" { frame = body.bounds }
            else if memos.count == 1 {
                frame.size.width = min(frame.width, body.bounds.width - frame.minX)
                frame.size.height = min(frame.height, max(1, body.bounds.height - frame.minY))
            }
            let text = customText ?? (node.p["Lines.Strings"] as? [String] ?? []).joined(separator: "\n")
            let scroll = makeMemo(node, frame: frame, text: text)
            if memos.count == 1 { scroll.autoresizingMask = [.width, .height] }
            body.addSubview(scroll)
        }
        body.frame = client
        return body
    }

    private func makeMemo(_ node: FormNode, frame: NSRect, text: String) -> NSScrollView {
        let scroll = NSScrollView(frame: frame)
        let background = NSColor.vclMemo(node.str("Color", "clWindow"))
        let bars = node.str("ScrollBars")
        scroll.borderType = .bezelBorder
        scroll.backgroundColor = background
        scroll.scrollerStyle = .legacy
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = bars == "ssBoth" || bars == "ssHorizontal"
        scroll.autohidesScrollers = bars.isEmpty || bars == "ssNone"
        let width = scroll.contentSize.width
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: scroll.contentSize.height))
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.usesFindBar = true
        view.drawsBackground = true
        view.backgroundColor = background
        view.textColor = NSColor.vclMemo(node.str("Font.Color"))
        view.font = memoFont(node, inherit: control)
        view.textContainerInset = NSSize(width: 1, height: 0)
        view.textContainer?.lineFragmentPadding = 1
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = scroll.hasHorizontalScroller
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = !scroll.hasHorizontalScroller
        if scroll.hasHorizontalScroller {
            view.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        view.string = text
        scroll.documentView = view
        view.scrollToBeginningOfDocument(nil)
        return scroll
    }
}
