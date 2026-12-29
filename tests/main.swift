import AppKit

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let file = directory.appendingPathComponent("history.plist")
let board = NSPasteboard.withUniqueName()
let suite = "CopyShelfTests." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer {
    defaults.removePersistentDomain(forName: suite)
    board.releaseGlobally()
    try? FileManager.default.removeItem(at: directory)
}
let history = History(file: file)
let monitor = ClipboardMonitor(pasteboard: board, history: history, defaults: defaults)
for index in 1...101 {
    board.clearContents()
    precondition(board.setString("Copy \(index)", forType: .string))
    monitor.captureIfChanged()
}
precondition(history.clips.count == 100)
precondition(history.clips.last?.title == "Copy 2")
let older = history.clips[50]
precondition(monitor.restore(older))
precondition(board.string(forType: .string) == older.title)
precondition(history.clips.first == older)
precondition(history.clips.count == 100)
monitor.captureIfChanged()
precondition(history.clips.filter { $0.items == older.items }.count == 1)
history.finishSaving()
precondition(History(file: file).clips.first == older)
print("Passed sliding window, paste promotion, deduplication, and persistence.")

// Reopen the preferences and history as a new app instance would.
let pauseFile = directory.appendingPathComponent("pause.plist")
func restartMonitor() -> ClipboardMonitor {
    ClipboardMonitor(pasteboard: board, history: History(file: pauseFile), defaults: UserDefaults(suiteName: suite)!)
}
let initial = restartMonitor()
precondition(!initial.paused)
initial.paused = true
let restarted = restartMonitor()
precondition(restarted.paused)
board.clearContents()
precondition(board.setString("Private after restart", forType: .string))
restarted.captureIfChanged()
precondition(restarted.history.clips.isEmpty)
restarted.paused = false
restarted.captureIfChanged()
precondition(restarted.history.clips.isEmpty)
board.clearContents()
precondition(board.setString("First copy after resume", forType: .string))
restarted.captureIfChanged()
precondition(restarted.history.clips.first?.title == "First copy after resume")
restarted.history.finishSaving()
let resumed = restartMonitor()
precondition(!resumed.paused && resumed.history.clips == restarted.history.clips)
print("Passed pause and resume across restarts, including skipping the last private copy.")

// Start with a full list. The oldest selection must survive the new combined clip.
let joinFile = directory.appendingPathComponent("joined.plist")
try PropertyListEncoder().encode(history.clips).write(to: joinFile)
let joined = History(file: joinFile)
let joinMonitor = ClipboardMonitor(pasteboard: board, history: joined, defaults: defaults)
let selection = Shelf(history: joined)
selection.commit = { clip, originalIDs, _ in
    precondition(joinMonitor.restore(clip, promoting: originalIDs))
}
for index in [99, 7, 40, 7, 3] {
    selection.index = index
    selection.toggleJoin()
}
selection.pin()
let beforeJoin = joined.clips
let originals = [99, 40, 3].map { beforeJoin[$0] }
let joinedText = originals.map(\.title).joined(separator: "\n")
selection.submit()
joinMonitor.captureIfChanged()
precondition(board.string(forType: .string) == joinedText)
precondition(joined.clips.count == 100)
precondition(Array(joined.clips.prefix(3)) == originals)
precondition(joined.clips[3].items.first?.plainText == joinedText)
let untouched = beforeJoin.filter { !originals.contains($0) }
precondition(Array(joined.clips.dropFirst(4)) == Array(untouched.dropLast()))
selection.submit(copyOnly: true)
precondition(joined.clips.filter { $0.items.first?.plainText == joinedText }.count == 1)
joined.finishSaving()
precondition(History(file: joinFile).clips == joined.clips)
joinMonitor.paused = true
let pausedOrder = joined.clips
selection.edit()
selection.draft = "Edited selection"
selection.submit()
precondition(board.string(forType: .string) == "Edited selection" && joined.clips == pausedOrder)
joinMonitor.paused = false
selection.submit()
precondition(Array(joined.clips.prefix(3)) == originals && joined.clips[3].title == "Edited selection")
joined.finishSaving()
print("Passed joined paste order, deselection, pins, limits, repeat use, persistence, pause and editing.")

// Exercise saved copies through the same restore path used by the menu.
let styled = NSPasteboardItem()
let content = "Hello שלום\nSecond line"
styled.setString(content, forType: .string)
styled.setData(Data("{\\rtf1\\b Hello}".utf8), forType: .rtf)
styled.setString("<b>Hello</b>", forType: .html)
board.clearContents()
precondition(board.writeObjects([styled]))
monitor.captureIfChanged()
history.finishSaving()
let saved = History(file: file).clips[0]
precondition(monitor.restore(saved))
precondition(board.string(forType: .string) == content)
precondition(board.pasteboardItems?.first?.types == [.string])
precondition(history.clips.first == saved)

let richOnly = NSPasteboardItem()
richOnly.setData(Data("{\\rtf1\\ansi\\b Hello}".utf8), forType: .rtf)
board.clearContents()
precondition(board.writeObjects([richOnly]))
monitor.captureIfChanged()
precondition(monitor.restore(history.clips[0]))
precondition(board.string(forType: .string) == "Hello")
precondition(board.data(forType: .rtf) == nil)

board.clearContents()
precondition(board.writeObjects([NSURL(fileURLWithPath: "/tmp/copyshelf-example")]))
monitor.captureIfChanged()
precondition(monitor.restore(history.clips[0]))
precondition(board.string(forType: .fileURL) != nil)
history.finishSaving()
print("Passed plain-text restore for saved formatted copies, RTF-only content, and file references.")

// Some image sources include an empty rich-text fallback beside JPEG data.
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
    bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
let imageItem = NSPasteboardItem()
let jpegType = NSPasteboard.PasteboardType("public.jpeg")
imageItem.setData(jpeg, forType: jpegType)
imageItem.setData(Data("{\\rtf1\\ansi }".utf8), forType: .rtf)
board.clearContents()
precondition(board.writeObjects([imageItem]))
monitor.captureIfChanged()
precondition(history.clips[0].title == "Image")
history.finishSaving()
let savedImage = History(file: file).clips[0]
precondition(monitor.restore(savedImage))
precondition(board.data(forType: jpegType) == jpeg)
precondition(board.string(forType: .string) == nil)
precondition(NSImage(pasteboard: board) != nil)
history.finishSaving()
print("Passed JPEG capture, image labeling, persistence, and image restoration with an RTF fallback.")

// Reproduce the empty text and RTF flavors published by Finder Quick Look.
func writeQuickLookFallback() {
    let item = NSPasteboardItem()
    item.setData(Data(), forType: .string)
    item.setData(Data("{\\rtf1\\ansi }".utf8), forType: .rtf)
    board.clearContents()
    precondition(board.writeObjects([item]))
}

let png = bitmap.representation(using: .png, properties: [:])!
let expectedImage = Clip(image: png, type: .png)
var recoveries = 0
let quickLook = ClipboardMonitor(pasteboard: board, history: history, defaults: defaults) {
    recoveries += 1
    return expectedImage
}
writeQuickLookFallback()
quickLook.captureIfChanged()
// Read the board directly, without selecting or restoring a history entry.
precondition(NSImage(pasteboard: board) != nil)
precondition(board.data(forType: .png) == png)
precondition(board.string(forType: .string) == nil)
precondition(history.clips.first == expectedImage)
quickLook.captureIfChanged()
precondition(recoveries == 1)

let selectedText = NSPasteboardItem()
selectedText.setString("Text selected in the preview", forType: .string)
selectedText.setData(Data("{\\rtf1 selected}".utf8), forType: .rtf)
board.clearContents()
precondition(board.writeObjects([selectedText]))
let before = board.changeCount
quickLook.captureIfChanged()
precondition(board.changeCount == before && recoveries == 1)
precondition(history.clips.first?.title == "Text selected in the preview")

let racing = ClipboardMonitor(pasteboard: board, history: history, defaults: defaults) {
    board.clearContents()
    precondition(board.setString("Newer copy", forType: .string))
    return expectedImage
}
writeQuickLookFallback()
racing.captureIfChanged()
precondition(board.string(forType: .string) == "Newer copy")
racing.captureIfChanged()
precondition(history.clips.first?.title == "Newer copy")
history.finishSaving()
print("Passed system clipboard image recovery, selected text, and a newer copy during recovery.")

let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
let protectedImage = downloads.appendingPathComponent("Nested/image.png")
let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
let missing = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
let accessError = QuickLookImage.FolderAccessError(reading: protectedImage, error: denied)!
precondition(accessError.folder == "Downloads")
precondition(QuickLookImage.FolderAccessError(reading: protectedImage, error: missing) == nil)
let sibling = downloads.deletingLastPathComponent().appendingPathComponent("Downloads-backup/image.png")
precondition(QuickLookImage.FolderAccessError(reading: sibling, error: denied) == nil)
for dir in [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory] {
    let root = FileManager.default.urls(for: dir, in: .userDomainMask)[0]
    let error = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
    precondition(QuickLookImage.FolderAccessError(reading: root.appendingPathComponent("pic.jpg"),
                                                error: error)?.folder == root.lastPathComponent)
}

let blockedMonitor = ClipboardMonitor(pasteboard: board, history: history, defaults: defaults) { throw accessError }
var reported: [String] = []
blockedMonitor.onFolderAccessDenied = { reported.append($0) }
writeQuickLookFallback()
let unchangedBoard = board.changeCount
let unchangedHistory = history.clips
blockedMonitor.captureIfChanged()
blockedMonitor.captureIfChanged()
precondition(reported == ["Downloads"])
precondition(board.changeCount == unchangedBoard && history.clips == unchangedHistory)

let fixture = directory.appendingPathComponent("sample.png")
try png.write(to: fixture)
let fileImage = try QuickLookImage.readImage(at: fixture)
precondition(fileImage == expectedImage)
print("Passed folder denial reporting, unaffected clipboard and history, and normal image reads.")

precondition(QuickLookImage.summary("sample.png\n1.9 MB\nLast modified today", namesFile: "sample.png"))
precondition(QuickLookImage.summary("sample.png 1.9 MB Last modified today", namesFile: "sample.png"))
precondition(!QuickLookImage.summary("sample.png backup.png 1.9 MB", namesFile: "sample.png"))
precondition(!QuickLookImage.summary("sample.png 1.9 MB", namesFile: "other.png"))

let copyKey = CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: true)!
var letter: UniChar = 99
copyKey.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
copyKey.flags = .maskCommand
precondition(FinderImageCopy.isCopy(copyKey))
for modifier in [CGEventFlags.maskAlternate, .maskControl, .maskShift] {
    copyKey.flags = [.maskCommand, modifier]
    precondition(!FinderImageCopy.isCopy(copyKey))
}
copyKey.flags = []
precondition(!FinderImageCopy.isCopy(copyKey))
print("Passed Finder copy shortcut filtering and Quick Look thumbnail filename checks.")

// Exercise upgrade from a clip without source, date or pin metadata.
let shelfFile = directory.appendingPathComponent("shelf.plist")
try PropertyListEncoder().encode([older]).write(to: shelfFile)
let storage = History(file: shelfFile)
let capture = ClipboardMonitor(pasteboard: board, history: storage, defaults: defaults)
capture.source = { ("Notes", "com.apple.Notes") }
func copySample(_ text: String) {
    board.clearContents()
    precondition(board.setString(text, forType: .string))
    capture.captureIfChanged()
}
copySample("First line\nCafé in Lisbon")
copySample("https://example.com/page")
let shelf = Shelf(history: storage)
precondition(shelf.results.count == 3)
shelf.filter = .link
precondition(shelf.results.count == 1 && shelf.selected?.heading == "example.com")
shelf.toggleJoin()
shelf.filter = .all
shelf.query = "notes cafe"
precondition(shelf.results.count == 1 && shelf.selected?.clip.capturedAt != nil)
shelf.pin()
shelf.toggleJoin()
var submitted: Clip?
shelf.commit = { clip, originalIDs, copyOnly in
    precondition(copyOnly)
    precondition(originalIDs == shelf.queue.map(\.id))
    submitted = clip
}
shelf.submit(copyOnly: true)
precondition(submitted?.items.first?.plainText == "https://example.com/page\nFirst line\nCafé in Lisbon")
shelf.query = ""
shelf.filter = .pinned
precondition(shelf.results.count == 1)
let favorite = shelf.results[0].clip
precondition(capture.restore(favorite))
precondition(storage.clips.first?.pinned == true)
capture.paused = true
copySample("Private")
capture.paused = false
capture.captureIfChanged()
precondition(storage.clips.first == favorite)
for index in 1...101 { copySample("Recent \(index)") }
storage.finishSaving()
let reloaded = History(file: shelfFile)
precondition(reloaded.clips.count == 100 && reloaded.clips.last == favorite)
let after = Shelf(history: reloaded)
after.filter = .pinned
after.delete()
precondition(after.results.isEmpty && reloaded.clips.count == 99)
reloaded.finishSaving()
print("Passed search, source metadata, joining, pins, eviction, pause, deletion and upgrade.")

let edited = Shelf(history: reloaded)
let original = edited.selected!.clip
edited.togglePreview()
edited.edit()
precondition(edited.draft == original.items.first?.plainText)
edited.draft = "Edited before pasting\nשלום"
var delivered: Clip?
edited.commit = { clip, _, _ in delivered = clip }
edited.submit()
precondition(delivered?.items.first?.plainText == edited.draft)
precondition(delivered!.items[0].representations.keys.count == 1)
precondition(reloaded.clips.first == original)
edited.back()
precondition(edited.draft == nil && edited.previewing)
edited.back()
precondition(!edited.previewing)
edited.toggleJoin()
edited.move(1)
edited.toggleJoin()
edited.edit()
precondition(edited.draft == edited.combined)
edited.back()
edited.pin()
reloaded.clear(keepingPins: true)
precondition(reloaded.clips.count == 1 && reloaded.clips[0].pinned == true)
reloaded.finishSaving()
precondition(History(file: shelfFile).clips.count == 1)
print("Passed edit, cancellation, combined preview and keeping pins on clear.")

let largeFile = directory.appendingPathComponent("large.plist")
let longText = String(repeating: "plain text ", count: 200_000)
try PropertyListEncoder().encode([Clip(text: longText + "needle")!, original]).write(to: largeFile)
let largeShelf = Shelf(history: History(file: largeFile))
largeShelf.query = "absent"
largeShelf.query = "needle"
let deadline = Date().addingTimeInterval(3)
while largeShelf.searching && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
}
precondition(largeShelf.results.count == 1 && largeShelf.selected!.text.hasSuffix("needle"))
largeShelf.query = "needle"
largeShelf.query = ""
RunLoop.current.run(until: Date().addingTimeInterval(0.08))
precondition(largeShelf.results.count == 2 && !largeShelf.searching)
print("Passed large text search and cancellation of obsolete results.")

// Exercise the actual shortcut filter without posting keystrokes to other apps.
let shortcut = HistoryShortcut()
var presses = 0
shortcut.onPress = { presses += 1 }
let leftShift = CGEventFlags(rawValue: UInt64(NX_DEVICELSHIFTKEYMASK))
let rightShift = CGEventFlags(rawValue: UInt64(NX_DEVICERSHIFTKEYMASK))
let chord: CGEventFlags = [.maskCommand, .maskShift]
func shortcutEvent(_ flags: CGEventFlags, key: Int = kVK_ANSI_V, repeatKey: Bool = false) -> CGEvent {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true)!
    event.flags = flags
    event.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
    return event
}
for side in [NX_DEVICELCMDKEYMASK, NX_DEVICERCMDKEYMASK] {
    let command = CGEventFlags(rawValue: UInt64(side))
    precondition(shortcut.consume(shortcutEvent([chord, command, leftShift])))
    precondition(shortcut.consume(shortcutEvent([chord, command, leftShift], repeatKey: true)))
    let right = shortcutEvent([chord, command, rightShift])
    precondition(!shortcut.consume(right) && right.flags == [chord, command, rightShift])
}
let otherShortcuts: [CGEventFlags] = [
    chord, [chord, leftShift, rightShift], [chord, leftShift, .maskAlternate],
    [chord, leftShift, .maskControl], [chord, leftShift, .maskSecondaryFn],
    [.maskCommand], [.maskCommand, .maskControl], [.maskShift, leftShift]
]
for flags in otherShortcuts { precondition(!shortcut.consume(shortcutEvent(flags))) }
precondition(!shortcut.consume(shortcutEvent([chord, leftShift], key: kVK_ANSI_C)))
precondition(presses == 2)
print("Passed left Shift with either Command key, right Shift passthrough, repeats and unrelated shortcuts.")

// The guide and the two editors share the same conflict rules.
let guide = KeyGuide(defaults: defaults)
precondition(guide.usesLeftShift && guide.label(.history) == "Left Shift + ⌘V")
precondition(guide.label(.groups) == "⌃⌘V")
let eitherShift = KeyCombo(kVK_ANSI_V, "V", [.command, .shift])
precondition(GuideCommand.history.overrideForRecording(eitherShift) == eitherShift)
precondition(GuideCommand.groups.overrideForRecording(guide[.groups]) == nil)
precondition(guide.assign(nil, to: .history, actions: []) == nil && guide.usesLeftShift)
for command in GuideCommand.allCases {
    precondition(guide[command] == command.standard)
    precondition(guide.conflict(command.standard, except: command) == nil)
}
let pinEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option],
    timestamp: 0, windowNumber: 0, context: nil, characters: "k", charactersIgnoringModifiers: "k",
    isARepeat: false, keyCode: UInt16(kVK_ANSI_K))!
let customPin = KeyCombo(event: pinEvent)!
precondition(customPin.code == kVK_ANSI_K && customPin.flags == [.control, .option])
precondition(guide.assign(customPin, to: .pin, actions: []) == nil)
precondition(guide.localCommand(for: pinEvent, editing: false) == .pin)
precondition(guide.localCommand(for: pinEvent, editing: true) == nil)
precondition(guide.conflict(KeyCombo(kVK_ANSI_KeypadEnter, "⌤")) != nil)
precondition(guide.assign(customPin, to: .join, actions: []) != nil)
precondition(guide.assign(customPin, to: .history, actions: []) != nil)
let reserved = [KeyCombo(kVK_ANSI_V, "V"), KeyCombo(kVK_ANSI_1, "1"),
                KeyCombo(kVK_ANSI_C, "C"), KeyCombo(kVK_ANSI_A, "A", []),
                KeyCombo(kVK_ANSI_Z, "Z", [.shift, .command])]
for combo in reserved { precondition(guide.assign(combo, to: .pin, actions: []) != nil) }
let taken = ShelfAction(keyCode: UInt16(kVK_ANSI_K), key: "K", modifiers: NSEvent.ModifierFlags.command.rawValue)
precondition(guide.assign(taken.combo, to: .pin, actions: [taken]) != nil)
let reloadedGuide = KeyGuide(defaults: defaults)
precondition(reloadedGuide[.pin] == customPin && reloadedGuide[.join] == GuideCommand.join.standard)
precondition(reloadedGuide.assign(GuideCommand.pin.standard, to: .pin, actions: []) == nil)
precondition(KeyGuide(defaults: defaults).overrides.isEmpty)
print("Passed Key Guide defaults, persistence, reserved keys, conflicts and reset.")

let shortcutFile = directory.appendingPathComponent("TextShortcuts.plist")
let snippets = ActionStore(file: shortcutFile)
let combo: NSEvent.ModifierFlags = [.control, .option, .command]
var phrase = ShelfAction(name: "Sample", text: "Hello 👋\nשלום", keyCode: 19, key: "2", modifiers: combo.rawValue)
precondition(snippets.items.isEmpty && !snippets.loadFailed)
precondition(phrase.label == "⌃⌥⌘2")
precondition(phrase.carbonFlags == UInt32(controlKey | optionKey | cmdKey))
// A pre-Actions file has no shortcutID. Reading it must leave the bytes untouched.
let legacy = try PropertyListSerialization.data(fromPropertyList: [[
    "id": phrase.id.uuidString, "name": phrase.name, "text": phrase.text,
    "keyCode": Int(phrase.keyCode), "key": phrase.key, "modifiers": phrase.modifiers, "enabled": true
] as [String: Any]], format: .binary, options: 0)
try legacy.write(to: shortcutFile)
precondition(ActionStore(file: shortcutFile).items == [phrase])
let legacyBytes = try Data(contentsOf: shortcutFile)
precondition(legacyBytes == legacy)
let automationID = UUID()
let automation = ShelfAction(name: "Sample action", keyCode: 40, key: "K",
                             modifiers: combo.rawValue, shortcutID: automationID)
let names = "Test (1) (\(automationID))\nBad (unknown)\n"
precondition(AppleShortcut.parse(names) == [AppleShortcut(id: automationID, name: "Test (1)")])
precondition(AppleShortcut.parse("").isEmpty)
try snippets.save([phrase, automation])
precondition(ActionStore(file: shortcutFile).items == [phrase, automation])
var ambiguous = automation
ambiguous.text = "Unused"
do { try snippets.save([ambiguous]); preconditionFailure() } catch {}
var empty = automation
empty.shortcutID = nil
do { try snippets.save([empty]); preconditionFailure() } catch {}
precondition(ActionStore(file: shortcutFile).items == [phrase, automation])
let moveAction = ShelfAction(name: "Move", keyCode: 20, key: "3", modifiers: combo.rawValue, windowAction: .move)
let fillAction = ShelfAction(name: "Fill", keyCode: 21, key: "4", modifiers: combo.rawValue, windowAction: .maximize)
let allKinds = [phrase, automation, moveAction, fillAction]
try snippets.save(allKinds)
let loadedActions = ActionStore(file: shortcutFile).items
precondition(loadedActions == allKinds)
precondition(loadedActions.map(\.kind) == [.paste, .shortcut, .window(.move), .window(.maximize)])
var mixedAction = moveAction
mixedAction.shortcutID = UUID()
do { try snippets.save([mixedAction]); preconditionFailure() } catch {}
mixedAction.shortcutID = nil
mixedAction.text = "Unused"
do { try snippets.save([mixedAction]); preconditionFailure() } catch {}

let mainDisplay = WindowAction.Display(frame: CGRect(x: 0, y: 0, width: 1500, height: 1000),
                                       visible: CGRect(x: 0, y: 30, width: 1500, height: 900))
let above = WindowAction.accessibilityFrame(CGRect(x: -300, y: 1000, width: 2100, height: 1300), primaryHeight: 1000)
precondition(above == CGRect(x: -300, y: -1300, width: 2100, height: 1300))
let upperDisplay = WindowAction.Display(frame: above, visible: above.insetBy(dx: 0, dy: 30))
let displays = [mainDisplay, upperDisplay]
let centeredWindow = CGRect(x: 450, y: 280, width: 600, height: 400)
let upperWindow = CGRect(x: 450, y: -850, width: 600, height: 400)
precondition(WindowAction.move.destination(for: centeredWindow, on: displays) == upperWindow)
precondition(WindowAction.move.destination(for: upperWindow, on: displays) == centeredWindow)
precondition(WindowAction.move.destination(for: above, on: displays) == mainDisplay.visible)
precondition(WindowAction.maximize.destination(for: centeredWindow, on: displays) == upperDisplay.visible)
precondition(WindowAction.move.destination(for: centeredWindow, on: [mainDisplay]) == nil)
let spanningWindow = CGRect(x: 200, y: -150, width: 600, height: 500)
precondition(WindowAction.maximize.destination(for: spanningWindow, on: displays) == upperDisplay.visible)
print("Passed both window actions, display geometry, wraparound and mixed action storage.")

var duplicate = phrase
duplicate.id = UUID()
precondition(duplicate.problem(in: snippets.items) != nil)
precondition(phrase.problem(in: snippets.items) == nil)
for flags in [NSEvent.ModifierFlags.command, [.command, .shift], [.command, .control], [.shift], []] {
    let conflict = ShelfAction(keyCode: UInt16(kVK_ANSI_V), key: "V", modifiers: flags.rawValue)
    precondition(conflict.problem(in: []) != nil)
}
phrase.enabled = false
try snippets.save([phrase])
precondition(ActionStore(file: shortcutFile).items == [phrase])
try snippets.save([])
precondition(ActionStore(file: shortcutFile).items.isEmpty)
try Data("Bad file".utf8).write(to: shortcutFile)
let damaged = ActionStore(file: shortcutFile)
precondition(damaged.loadFailed)
do { try damaged.save([]); preconditionFailure() } catch {}
print("Passed legacy actions, Apple shortcut IDs, mixed storage, editing, conflicts and unreadable data.")

let temporaryBoard = NSPasteboard.withUniqueName()
defer { temporaryBoard.releaseGlobally() }
let tempMonitor = ClipboardMonitor(pasteboard: temporaryBoard, history: History(file: directory.appendingPathComponent("temporary.plist")), defaults: defaults)
tempMonitor.paused = false
let firstItem = NSPasteboardItem()
firstItem.setString("Original", forType: .string)
firstItem.setString("<b>Original</b>", forType: .html)
let secondItem = NSPasteboardItem()
secondItem.setString("Second", forType: .string)
temporaryBoard.clearContents()
precondition(temporaryBoard.writeObjects([firstItem, secondItem]))
tempMonitor.captureIfChanged()
let savedHistory = tempMonitor.history.clips
precondition(tempMonitor.putShortcutText(phrase.text))
precondition(temporaryBoard.string(forType: .string) == phrase.text && temporaryBoard.data(forType: .html) == nil)
precondition(Clip(pasteboard: temporaryBoard) == nil)
tempMonitor.captureIfChanged()
precondition(tempMonitor.putShortcutText("Successive paste"))
tempMonitor.finishShortcutPaste()
precondition(temporaryBoard.pasteboardItems?.count == 2)
precondition(temporaryBoard.string(forType: .html) == "<b>Original</b>")
precondition(temporaryBoard.pasteboardItems?.last?.string(forType: .string) == "Second")
tempMonitor.captureIfChanged()
precondition(tempMonitor.history.clips == savedHistory)
precondition(tempMonitor.putShortcutText(phrase.text))
temporaryBoard.clearContents()
temporaryBoard.setString("New copy", forType: .string)
tempMonitor.finishShortcutPaste()
tempMonitor.captureIfChanged()
precondition(temporaryBoard.string(forType: .string) == "New copy")
precondition(tempMonitor.history.clips.first?.title == "New copy")
tempMonitor.paused = true
temporaryBoard.clearContents()
precondition(tempMonitor.putShortcutText(phrase.text))
tempMonitor.finishShortcutPaste()
precondition(temporaryBoard.pasteboardItems?.isEmpty != false)
tempMonitor.history.finishSaving()
print("Passed plain text shortcut paste, clipboard restoration, rapid reuse, privacy and newer copies.")
