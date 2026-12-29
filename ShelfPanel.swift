import SwiftUI

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private let shelf: Shelf

    init(shelf: Shelf, automatic: Bool, paused: Bool, anchor: NSRect? = nil) {
        self.shelf = shelf
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main!
        let bounds = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        let width = min(bounds.width, 536)
        // Six complete rows, including the list insets and both dividers.
        let height = min(bounds.height, 438)
        let x = anchor.map { $0.midX - width / 2 } ?? (pointer.x - 62)
        let top = anchor.map { $0.minY - 6 } ?? (pointer.y + 32)
        let rect = NSRect(x: min(max(x, bounds.minX), bounds.maxX - width),
                          y: min(max(top - height, bounds.minY), bounds.maxY - height),
                          width: width, height: height)
        super.init(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        title = "CopyShelf"
        let view = ShelfView(shelf: shelf, automatic: automatic, paused: paused)
        let host = NSHostingView(rootView: view.frame(width: width, height: height))
        host.frame = NSRect(origin: .zero, size: rect.size)
        host.autoresizingMask = [.width, .height]
        contentView = Self.surface(for: host)
        setFrame(rect, display: false)
    }

    private static func surface(for content: NSView) -> NSView {
        let radius: CGFloat = 25
        // Resolve the public AppKit class at runtime for builds using pre-26 SDKs.
        if #available(macOS 26, *), !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
           let glass = (NSClassFromString("NSGlassEffectView") as? NSView.Type)?.init() {
            glass.frame = content.frame
            glass.setValue(radius, forKey: "cornerRadius")
            glass.setValue(content, forKey: "contentView")
            return glass
        }
        let material = NSVisualEffectView(frame: content.frame)
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = radius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        material.addSubview(content)
        return material
    }

    func present() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isKeyWindow else { return }
            self.shelf.dismiss()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            shelf.showingShortcuts = event.modifierFlags.contains(.command)
        }
        let field = firstResponder as? NSTextView
        guard event.type == .keyDown, field?.hasMarkedText() != true else {
            super.sendEvent(event)
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53 && modifiers.isEmpty {
            shelf.back()
            return
        }
        if let command = shelf.keyGuide.localCommand(for: event, editing: shelf.draft != nil) {
            switch command {
            case .filter, .previousFilter:
                shelf.previewing = false
                shelf.cycle(command == .filter ? 1 : -1)
            case .preview, .alternatePreview:
                if modifiers.isEmpty && !shelf.previewing && !shelf.query.isEmpty {
                    super.sendEvent(event) // Space in a search query.
                } else {
                    shelf.togglePreview()
                }
            case .pin: shelf.pin()
            case .join: shelf.toggleJoin()
            case .readImage: shelf.readImage()
            case .edit: shelf.edit()
            case .submitEdit: shelf.submit()
            case .delete: shelf.delete()
            case .history, .groups: break // Handled globally.
            }
            return
        }
        if modifiers == .command {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch key {
            case "a": field?.selectAll(nil)
            case "v": field?.pasteAsPlainText(nil)
            case "x": field?.cut(nil)
            case "z": field?.undoManager?.undo()
            case "c" where shelf.draft != nil || (field?.selectedRange.length ?? 0) > 0: field?.copy(nil)
            case "w": shelf.dismiss()
            default:
                if shelf.draft == nil && handleCommand(key) { return }
                super.sendEvent(event)
            }
            return
        }
        if shelf.draft != nil { super.sendEvent(event); return }
        guard modifiers.isEmpty else { super.sendEvent(event); return }
        switch event.keyCode {
        case 36, 76: shelf.submit()
        case 125: shelf.move(1)
        case 126: shelf.move(-1)
        case 121: shelf.move(10)
        case 116: shelf.move(-10)
        case 124 where shelf.previewing: shelf.move(1)
        case 123 where shelf.previewing: shelf.move(-1)
        case 124 where shelf.query.isEmpty: shelf.move(10)
        case 123 where shelf.query.isEmpty: shelf.move(-10)
        default: super.sendEvent(event)
        }
    }

    private func handleCommand(_ key: String) -> Bool {
        switch key {
        case "c": shelf.submit(copyOnly: true)
        case ",": shelf.settings()
        default:
            if let number = Int(key), (1...9).contains(number), number <= shelf.results.count {
                shelf.index = number - 1
                shelf.submit()
            } else { return false }
        }
        return true
    }
}
