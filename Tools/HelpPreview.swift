// From RouteSimClassic, compile Sources/{Forms,ChildFrame,ClassicHelp}.swift and this file.
// Pass an empty output folder to save a few previews there.
import AppKit

@main
struct HelpPreview {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let viewer = ClassicHelp()
        var total = 0, verifiedScrolls = 0, verifiedDiagrams = 0
        let output = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : nil
        let forms = ["Form2", "Form3", "Form21", "Form22", "Form23", "Form24", "Form8", "Form9", "Form99","Form88"]
        for formName in forms {
            let form = Forms.all[formName]!
            let sheets = form.children.first { $0.type == "TPageControl" }?.children ?? [form]
            for (page, sheet) in sheets.enumerated() {
                let replacement = formName == "Form2" || formName == "Form3" ? "ROA F0/0 192.168.0.1" : nil
                viewer.show(formName, text: replacement, page: page)
                let window = app.windows.first { $0.title == form.str("Caption") }!
                let outer = window.contentView!
                let client = (window as! ChildWindow).client!
                let view = (client as? NSScrollView)?.documentView ?? client
                view.layoutSubtreeIfNeeded()
                let active = view.subviews.first { !($0 is NSButton) && !$0.isHidden }!
                let images = active.subviews.compactMap { $0 as? NSImageView }
                let scrolls = active.subviews.compactMap { $0 as? NSScrollView }
                let memos = sheet.children.filter { $0.type == "TMemo" && $0.flag("Visible", true) }
                precondition(images.count == sheet.children.filter { $0.type == "TImage" && !$0.str("Picture.Data").isEmpty }.count)
                precondition(scrolls.count == memos.count && !memos.isEmpty)
                let tabs = view.subviews.compactMap { $0 as? NSButton }
                precondition(tabs.count == (sheets.count == 1 ? 0 : sheets.count))
                if !tabs.isEmpty {
                    let current = tabs.first { $0.tag == page }!
                    precondition(current.title == sheet.str("Caption"))
                    precondition(tabs.allSatisfy { $0.frame.width > 0 && view.bounds.contains($0.frame) })
                }
                for image in images {
                    precondition((image.image?.size.width ?? 0) > 0 && active.bounds.intersects(image.frame))
                    verifiedDiagrams += 1
                }
                for (sc, m) in zip(scrolls, memos) {
                    let textView = sc.documentView as! NSTextView
                    let expected = replacement ?? (m.p["Lines.Strings"] as? [String] ?? []).joined(separator: "\n")
                    precondition(textView.string == expected && !textView.isEditable)
                    precondition(textView.frame.width > 0 && textView.frame.height > 0)
                    textView.layoutManager?.ensureLayout(for: textView.textContainer!)
                    if textView.frame.height > sc.contentSize.height + 10 {
                        textView.scrollToEndOfDocument(nil)
                        precondition(sc.contentView.bounds.minY > 0, "Cannot scroll " + formName + m.name)
                        textView.scrollToBeginningOfDocument(nil)
                        precondition(abs(sc.contentView.bounds.minY) < 1)
                        verifiedScrolls += 1
                    }
                }
                window.displayIfNeeded()
                if let output, [0,7,11].contains(page),
                   let rep = outer.bitmapImageRepForCachingDisplay(in: outer.bounds) {
                    outer.cacheDisplay(in: outer.bounds, to: rep)
                    let dest = output.appendingPathComponent("\(formName)-\(page).png")
                    try rep.representation(using: .png, properties: [:])!.write(to: dest)
                }
                if page == 0 && sheets.count > 1 {
                    // Visit an unbuilt tab at a different window size, then restore the original.
                    let before = window.frame
                    window.setContentSize(NSSize(width: before.width + 120, height: before.height + 80))
                    outer.layoutSubtreeIfNeeded()
                    let next = tabs.first { $0.tag == 1 }!
                    next.performClick(nil)
                    outer.layoutSubtreeIfNeeded()
                    let newPage = view.subviews.first { !($0 is NSButton) && !$0.isHidden }!
                    let newScroll = newPage.subviews.compactMap { $0 as? NSScrollView }.first!
                    precondition(newScroll.frame.width >= newPage.bounds.width - 15)
                    precondition(newScroll.frame.maxY >= newPage.bounds.height - 20)
                    window.setFrame(before, display: true)
                    outer.layoutSubtreeIfNeeded()
                    precondition(newScroll.frame.width <= newPage.bounds.width + 4)
                }
                if page + 1 == sheets.count {
                    if sheets.count > 1 {
                        let first = view.subviews.compactMap { $0 as? NSButton }.first { $0.tag == 0 }!
                        first.performClick(nil)
                        precondition(active.isHidden && !view.subviews.filter { !($0 is NSButton) && !$0.isHidden }.isEmpty)
                    }
                    window.close()
                }
                total += 1
            }
        }
        print("Verified \(total) help pages across \(forms.count) windows, \(verifiedDiagrams) diagrams, \(verifiedScrolls) scroll round trips, tab selection and resizing.")
    }
}
