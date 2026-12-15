import AppKit

// Check the actual viewport. The selected clip can stay correct even if the list jumps.
NSApplication.shared.setActivationPolicy(.accessory)
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let history = History(file: folder.appendingPathComponent("sample.plist"))
for i in 1...100 { history.record(Clip(text: "Sample \(i)")!) }
history.finishSaving()
try FileManager.default.removeItem(at: folder)

let shelf = Shelf(history: history)
let panel = ShelfPanel(shelf: shelf, automatic: true, paused: false)
func list(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap { list(in: $0) }.first
}
func settle() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35)) }
func space() {
    panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
        context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
    settle()
}

panel.orderFrontRegardless()
defer { panel.orderOut(nil) }
settle()
for index in [46, 99] {
    shelf.index = index
    settle()
    // Move the selection away from the bottom edge, leaving a partial row at the top.
    if index == 46 {
        let scroll = list(in: panel.contentView!)!
        scroll.documentView!.scroll(NSPoint(x: 0, y: scroll.documentVisibleRect.minY + 125))
        settle()
    }
    let before = list(in: panel.contentView!)!.documentVisibleRect
    precondition(before.minY > 0)
    space()
    precondition(shelf.previewing)
    space()
    precondition(!shelf.previewing && shelf.index == index)
    precondition(list(in: panel.contentView!)!.documentVisibleRect == before)
}
print("Passed Space preview and exact scroll position in the middle and at the end of history.")
