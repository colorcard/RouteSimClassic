import AppKit

/// A classic caption, placed outside the original VCL client rectangle.
class ChildWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    private var normalFrame: NSRect?
    private let chrome: ChildFrame
    var client: NSView? { chrome.client }

    init(clientRect: NSRect, minimum: NSSize, resizable: Bool = true) {
        let outer = NSRect(x: clientRect.minX, y: clientRect.minY,
                           width: clientRect.width + 8, height: clientRect.height + 33)
        chrome = ChildFrame(frame: outer)
        var style: NSWindow.StyleMask = [.borderless, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        super.init(contentRect: outer, styleMask: style, backing: .buffered, defer: false)
        appearance = NSAppearance(named: .aqua)
        isReleasedWhenClosed = false
        hasShadow = true
        isMovableByWindowBackground = false
        contentMinSize = NSSize(width: minimum.width + 8, height: minimum.height + 33)
        contentView = chrome
    }

    func installClient(_ view: NSView) {
        chrome.install(view)
    }

    override var title: String {
        didSet { chrome.needsDisplay = true }
    }

    override func becomeKey() {
        super.becomeKey()
        chrome.needsDisplay = true
    }

    override func resignKey() {
        super.resignKey()
        chrome.needsDisplay = true
    }

    override func zoom(_ sender: Any?) {
        if let prior = normalFrame {
            normalFrame = nil
            setFrame(prior, display: true)
        } else if let screen {
            normalFrame = frame
            setFrame(screen.visibleFrame, display: true)
        }
    }

    override func performClose(_ sender: Any?) { close() }
    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w": close(); return true
            case "m": miniaturize(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private enum CaptionStyle {
    static let face = NSColor(srgbRed: 240/255, green: 240/255, blue: 240/255, alpha: 1)
    static let shadow = NSColor(white: 128/255, alpha: 1)
    static let dark = NSColor(white: 64/255, alpha: 1)
    static let icon = Forms.image("app.png")

    static func edge(_ rect: NSRect, _ light: NSColor, _ dark: NSColor) {
        light.setFill()
        NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1).fill()
        NSRect(x: rect.minX, y: rect.minY, width: 1, height: rect.height).fill()
        dark.setFill()
        NSRect(x: rect.minX, y: rect.maxY-1, width: rect.width, height: 1).fill()
        NSRect(x: rect.maxX-1, y: rect.minY, width: 1, height: rect.height).fill()
    }
}

private final class CaptionButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let down = isHighlighted
        CaptionStyle.face.setFill()
        bounds.fill()
        CaptionStyle.edge(bounds, down ? CaptionStyle.shadow : .white, down ? .white : CaptionStyle.dark)
        CaptionStyle.edge(bounds.insetBy(dx: 1, dy: 1), down ? .black : CaptionStyle.face,
                          down ? CaptionStyle.face : CaptionStyle.shadow)
        let offset: CGFloat = down ? 1 : 0
        let r = bounds.offsetBy(dx: offset, dy: offset)
        NSColor.black.setFill()
        switch tag {
        case 0: NSRect(x: r.minX+4, y: r.maxY-5, width: 7, height: 2).fill()
        case 1:
            CaptionStyle.edge(r.insetBy(dx: 3, dy: 5), .black, .black)
            NSRect(x: r.minX+3, y: r.minY+6, width: 10, height: 1).fill()
        default:
            for i in 0..<8 {
                NSRect(x: r.minX+3+CGFloat(i), y: r.minY+6+CGFloat(i), width: 2, height: 1).fill()
                NSRect(x: r.minX+10-CGFloat(i), y: r.minY+6+CGFloat(i), width: 2, height: 1).fill()
            }
        }
    }
}

private final class ChildFrame: NSView {
    override var isFlipped: Bool { true }
    private(set) weak var client: NSView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let buttons = [("最小化", 57), ("最大化或还原", 41), ("关闭", 23)]
        for (tag, pair) in buttons.enumerated() {
            let b = CaptionButton(frame: NSRect(x: bounds.width-CGFloat(pair.1), y: 6, width: 16, height: 21))
            b.autoresizingMask = [.minXMargin]
            b.title = pair.0
            b.toolTip = pair.0
            b.tag = tag
            b.isBordered = false
            b.focusRingType = .none
            b.refusesFirstResponder = true
            b.target = self
            b.action = #selector(captionAction(_:))
            addSubview(b)
        }
    }

    required init?(coder: NSCoder) { fatalError("VCL forms are loaded from resources") }

    func install(_ view: NSView) {
        client?.removeFromSuperview()
        client = view
        view.frame = NSRect(x: 4, y: 29, width: bounds.width-8, height: bounds.height-33)
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }

    override func draw(_ dirtyRect: NSRect) {
        CaptionStyle.face.setFill()
        bounds.fill()
        CaptionStyle.edge(bounds, CaptionStyle.face, CaptionStyle.dark)
        CaptionStyle.edge(bounds.insetBy(dx: 1, dy: 1), .white, CaptionStyle.shadow)
        let active = window?.isKeyWindow ?? false
        let caption = active ? NSColor(srgbRed: 51/255, green: 153/255, blue: 1, alpha: 1) : NSColor(srgbRed: 191/255, green: 205/255, blue: 220/255, alpha: 1)
        caption.setFill()
        NSRect(x: 4, y: 4, width: bounds.width - 8, height: 25).fill()
        CaptionStyle.icon?.draw(in: NSRect(x: 5, y: 8, width: 16, height: 16), from: .zero, operation: .sourceOver,
                                fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        let font = NSFont(name: "SimSong", size: 13) ?? NSFont.systemFont(ofSize: 13)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let title = (window?.title ?? "") as NSString
        title.draw(in: NSRect(x: 24, y: 10, width: max(1, bounds.width - 84), height: 15),
                   withAttributes: [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: style])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if p.y < 29 {
            if event.clickCount == 2 { window?.zoom(nil) }
            else { window?.performDrag(with: event) }
        } else { super.mouseDown(with: event) }
    }

    @objc private func captionAction(_ sender: NSButton) {
        switch sender.tag {
        case 0: window?.miniaturize(nil)
        case 1: window?.zoom(nil)
        default: window?.close()
        }
    }
}
