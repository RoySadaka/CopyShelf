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
func key(_ code: UInt16, _ characters: String) {
    panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
}
func space() {
    key(49, " ")
    settle()
}

panel.orderFrontRegardless()
defer { panel.orderOut(nil) }
settle()
let resultsView = list(in: panel.contentView!)!
func checkRow(_ index: Int) {
    let deadline = Date(timeIntervalSinceNow: 0.25)
    var positions = [resultsView.documentVisibleRect.minY]
    repeat {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.008))
        let y = resultsView.documentVisibleRect.minY
        if positions.last != y { positions.append(y) }
    } while Date() < deadline
    let visible = resultsView.documentVisibleRect
    let top = 8 + CGFloat(index) * 52
    if index == 6 && positions.first == 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        precondition(positions.count > 2 && positions == positions.sorted(), "Expected a smooth downward scroll")
    }
    precondition(shelf.index == index)
    precondition(visible.minY <= top && visible.maxY >= top + 50,
                 "Row \(index + 1) is outside the viewport \(visible)")
}

// Cross both edges one key at a time and with several events in one frame.
for index in 1...8 {
    key(125, "\u{f701}")
    checkRow(index)
    if index <= 5 { precondition(resultsView.documentVisibleRect.minY == 0) }
}
for index in (0..<8).reversed() {
    key(126, "\u{f700}")
    checkRow(index)
}
for _ in 0..<5 {
    for _ in 0..<6 { key(125, "\u{f701}") }
    checkRow(6)
    for _ in 0..<6 { key(126, "\u{f700}") }
    checkRow(0)
}
for _ in 0..<10 { key(121, "\u{f72d}") }
checkRow(99)
shelf.query = "Sample 1"
checkRow(0)
for _ in 0..<6 { key(125, "\u{f701}") }
checkRow(6)
shelf.query = ""
checkRow(0)
print("Passed arrow keys, rapid repeats, page jumps and filtered results.")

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
