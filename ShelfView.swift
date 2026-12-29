import SwiftUI
import UniformTypeIdentifiers

// Use the application's real icon without opening a source file or fetching a website.
private enum AppIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for clip: Clip) -> NSImage? {
        guard let name = clip.source else { return nil }
        let key = (clip.sourceBundleID ?? name) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let workspace = NSWorkspace.shared
        let url = clip.sourceBundleID.flatMap { workspace.urlForApplication(withBundleIdentifier: $0) }
            ?? workspace.runningApplications.first { $0.localizedName == name }?.bundleURL
        guard let url else { return nil }
        let icon = workspace.icon(forFile: url.path)
        icon.size = NSSize(width: 36, height: 36)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

private struct Thumbnail: View {
    let entry: ShelfEntry
    var size = 96
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: size > 100 ? .fit : .fill)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }.task(id: entry.id) {
            let result = await Task.detached(priority: .userInitiated) { entry.thumbnail(size: size) }.value
            if !Task.isCancelled { image = result }
        }
    }
}

private struct SourceIcon: View {
    let entry: ShelfEntry
    let selected: Bool

    @ViewBuilder var body: some View {
        if entry.kind == .image {
            Thumbnail(entry: entry).frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.12)))
        } else if entry.kind == .file {
            let ext = (entry.heading as NSString).pathExtension
            Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data))
                .resizable().scaledToFit()
        } else if let icon = AppIcons.icon(for: entry.clip) {
            Image(nsImage: icon).resizable().scaledToFit()
        } else {
            Image(systemName: entry.kind == .link ? "link" : "doc.plaintext")
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(selected ? .white : .secondary)
                .frame(width: 32, height: 32)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private extension ShelfEntry {
    var subtitle: String {
        if kind == .image { return detail }
        if kind == .link, let url = URL(string: text), !url.path.isEmpty && url.path != "/" {
            return String(text.drop(while: { $0 != ":" }).dropFirst(3).prefix(150))
        }
        if kind == .file, let path = text.split(separator: "\n").first {
            return (String(path) as NSString).deletingLastPathComponent
        }
        if let source = clip.source { return source }
        let lines = text.prefix(300).split(whereSeparator: \.isNewline)
        return lines.count > 1 ? String(lines[1]) : detail
    }

    var relativeDate: String {
        guard let date = clip.capturedAt else { return "" }
        if Date().timeIntervalSince(date) < 60 { return "Now" }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    func dragItem() -> NSItemProvider {
        if canJoin { return NSItemProvider(object: text as NSString) }
        if kind == .image, let data = Self.imageData(clip), let image = NSImage(data: data) {
            return NSItemProvider(object: image)
        }
        if let file = clip.items.first?.representations[NSPasteboard.PasteboardType.fileURL.rawValue],
           let path = String(data: file, encoding: .utf8), let url = URL(string: path), url.isFileURL {
            return NSItemProvider(object: url as NSURL)
        }
        let provider = NSItemProvider()
        for (type, data) in clip.items.first?.representations ?? [:] {
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
        }
        return provider
    }
}

private struct ClipDrag: ViewModifier {
    let entry: ShelfEntry
    func body(content: Content) -> some View {
        if entry.clip.items.count == 1 { content.onDrag { entry.dragItem() } }
        else { content }
    }
}

// Keep keyboard navigation independent of SwiftUI's pending scroll requests.
private struct SelectionScroll: NSViewRepresentable, Equatable {
    static let height: CGFloat = 50
    static let spacing: CGFloat = 2
    static let stride = height + spacing
    static let inset: CGFloat = 8
    let index: Int
    let id: UUID?

    final class Marker: NSView {
        var selection: SelectionScroll?
        var lastScroll: CFTimeInterval = 0
    }

    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ marker: Marker, context: Context) {
        guard marker.selection != self else { return }
        marker.selection = self
        DispatchQueue.main.async { [weak marker] in
            guard let marker, marker.selection == self,
                  let scroll = marker.enclosingScrollView else { return }
            let clip = scroll.contentView
            let visible = scroll.documentVisibleRect
            let top = CGFloat(index) * Self.stride
            let bottom = top + Self.height + 2 * Self.inset
            let y = min(top, max(bottom - visible.height, visible.minY))
            let distance = abs(y - visible.minY)
            guard distance > 0 else { return }
            let target = NSPoint(x: visible.minX, y: y)
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            // Retarget the current animation on key repeat instead of queuing steps.
            let now = CACurrentMediaTime()
            let repeating = now - marker.lastScroll < 0.15
            marker.lastScroll = now
            NSAnimationContext.runAnimationGroup { context in
                context.duration = repeating ? 0.075 : 0.15
                if reduceMotion || distance > 4 * Self.stride { context.duration = 0 }
                context.timingFunction = CAMediaTimingFunction(name: repeating ? .easeOut : .easeInEaseOut)
                clip.animator().setBoundsOrigin(target)
            }
        }
    }
}

private struct ResultRow: View {
    let entry: ShelfEntry
    let selected: Bool
    let number: Int
    let queuePosition: Int?
    let showShortcut: Bool
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 11) {
            SourceIcon(entry: entry, selected: selected).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.heading).font(.system(size: 14, weight: .medium))
                Text(verbatim: entry.subtitle).font(.system(size: 12))
                    .foregroundColor(selected ? .white.opacity(0.85) : .primary.opacity(0.65))
                    .truncationMode(entry.kind == .file ? .head : .tail)
            }.lineLimit(1)
            Spacer(minLength: 3)
            if entry.clip.pinned == true {
                Image(systemName: "pin.fill").font(.system(size: 11))
                    .foregroundColor(selected ? .white : .secondary)
            }
            if let position = queuePosition {
                Text("\(position)").font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(selected ? .accentColor : .white)
                    .frame(width: 21, height: 21)
                    .background(selected ? Color.white : Color.accentColor, in: Circle())
            } else {
                Text(showShortcut && number < 10 ? "⌘\(number)" : entry.relativeDate)
                    .font(.system(size: 12)).lineLimit(1).fixedSize()
                    .foregroundColor(selected ? .white.opacity(0.86) : .primary.opacity(0.6))
            }
        }
        .padding(.leading, 9).padding(.trailing, 14).frame(height: SelectionScroll.height)
        .foregroundColor(selected ? .white : .primary)
        .background(selected ? Color(nsColor: .selectedContentBackgroundColor) :
                    (hovered ? Color.primary.opacity(0.075) : .clear),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct SearchInput: NSViewRepresentable {
    @Binding var query: String
    @Environment(\.colorScheme) private var scheme

    final class Field: NSTextField, NSTextFieldDelegate {
        var onEdit: (String) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }

        func controlTextDidChange(_ notification: Notification) { onEdit(stringValue) }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: 21)
        field.setAccessibilityLabel("Search Clipboard")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = field
        field.onEdit = { query = $0 }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if field.stringValue != query { field.stringValue = query }
        let color: NSColor = scheme == .dark ? .white : .black
        field.placeholderAttributedString = NSAttributedString(string: "Search Clipboard",
            attributes: [.font: NSFont.systemFont(ofSize: 21), .foregroundColor: color.withAlphaComponent(0.5)])
    }
}

struct ShelfView: View {
    @ObservedObject var shelf: Shelf
    let automatic: Bool
    let paused: Bool
    @FocusState private var editing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasSelection: Bool { shelf.selected != nil || !shelf.queue.isEmpty }
    private var inDetail: Bool { shelf.previewing || shelf.draft != nil }
    private var primary: String {
        if !automatic { return "Copy" }
        if shelf.queue.count > 1 { return "Paste \(shelf.queue.count) Items" }
        if shelf.imageText != nil { return "Paste Text" }
        return "Paste"
    }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 60).padding(.horizontal, 19)
            Divider().padding(.horizontal, 14)
            ZStack {
                // Keep the same scroll view while previewing or editing a clip.
                if !shelf.results.isEmpty {
                    results
                        .opacity(inDetail ? 0 : 1)
                        .allowsHitTesting(!inDetail)
                        .accessibilityHidden(inDetail)
                }
                if shelf.draft != nil { editor }
                else if shelf.previewing { preview }
                else if shelf.searching { ProgressView().controlSize(.small) }
                else if shelf.results.isEmpty { empty }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: inDetail)
            Divider().padding(.horizontal, 14)
            footer.frame(height: 50).padding(.horizontal, 15)
        }
        .font(.system(size: 13))
        .onChange(of: shelf.draft != nil) { isEditing in editing = isEditing }
    }

    private var previewTitle: String {
        guard let entry = shelf.selected else { return "Preview" }
        if shelf.imageText != nil { return "Text in Image" }
        if entry.kind == .image { return entry.detail }
        return entry.clip.source ?? entry.detail
    }

    private var header: some View {
        HStack(spacing: 12) {
            if inDetail {
                Button { shelf.back() } label: {
                    Image(systemName: "chevron.backward.circle").font(.system(size: 20))
                }.buttonStyle(.plain).help("Back (Esc)").accessibilityLabel("Back")
                Text(shelf.draft != nil ? "Edit Before Pasting" :
                        (!shelf.queue.isEmpty ? "Combined Text" : previewTitle))
                    .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Spacer()
                if shelf.draft == nil && shelf.queue.isEmpty {
                    Button { shelf.move(-1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.plain).disabled(shelf.index == 0).help("Previous Clip")
                    Button { shelf.move(1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.plain).disabled(shelf.index + 1 >= shelf.results.count).help("Next Clip")
                }
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.secondary)
                SearchInput(query: $shelf.query).frame(height: 28)
                if !shelf.query.isEmpty {
                    Button { shelf.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain).help("Clear Search")
                }
                Menu {
                    Picker("Show", selection: $shelf.filter) {
                        ForEach(ShelfFilter.allCases, id: \.self) { filter in
                            Label(filter.rawValue, systemImage: filter.symbol).tag(filter)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 5) {
                        if shelf.filter != .all { Text(shelf.filter.rawValue).fontWeight(.medium) }
                        Image(systemName: shelf.filter == .all ? "line.3.horizontal.decrease.circle" :
                                "line.3.horizontal.decrease.circle.fill").font(.system(size: 19))
                    }.foregroundColor(shelf.filter == .all ? .secondary : .accentColor)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).imageScale(.large).fixedSize()
                    .help("Filter Clips (\(shelf.keyGuide.label(.filter)))").accessibilityLabel("Filter Clips")
            }
            if shelf.draft == nil {
                Menu {
                    if let selected = shelf.selected { clipActions(selected) }
                    Divider()
                    if shelf.needsAccess { Button("Enable Automatic Paste…") { shelf.permissions() } }
                    Button("Settings…") { shelf.settings() }.keyboardShortcut(",")
                    Button("CopyShelf Menu") { shelf.options() }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 19)).foregroundStyle(.secondary)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).imageScale(.large).fixedSize()
                    .help("Actions and Settings").accessibilityLabel("Actions and Settings")
            }
        }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: SelectionScroll.spacing) {
                ForEach(Array(shelf.results.enumerated()), id: \.element.id) { index, entry in
                    ResultRow(entry: entry, selected: index == shelf.index, number: index + 1,
                              queuePosition: shelf.queue.firstIndex { $0.id == entry.id }.map { $0 + 1 },
                              showShortcut: shelf.showingShortcuts)
                        .onTapGesture(count: 2) { shelf.index = index; shelf.submit() }
                        .onTapGesture {
                            shelf.index = index
                            if NSEvent.modifierFlags.contains(.command) { shelf.toggleJoin() }
                        }
                        .contextMenu { clipActions(entry) }
                        .modifier(ClipDrag(entry: entry))
                        .accessibilityAction { shelf.index = index; shelf.submit() }
                }
            }
            .padding(.horizontal, 9).padding(.vertical, SelectionScroll.inset)
            .background(SelectionScroll(index: shelf.index, id: shelf.selected?.id))
        }
    }

    private func select(_ entry: ShelfEntry, action: () -> Void) {
        guard let row = shelf.results.firstIndex(where: { $0.id == entry.id }) else { return }
        shelf.index = row
        action()
    }

    @ViewBuilder private func clipActions(_ entry: ShelfEntry) -> some View {
        Button(automatic ? "Paste" : "Copy") { select(entry) { shelf.submit() } }
        if automatic { Button("Copy") { select(entry) { shelf.submit(copyOnly: true) } } }
        Button(shelf.previewing ? "Hide Preview" : "Preview") { select(entry, action: shelf.togglePreview) }
        if entry.canJoin || (entry.id == shelf.selected?.id && shelf.imageText != nil) || !shelf.queue.isEmpty {
            Button("Edit Before Pasting…") { select(entry, action: shelf.edit) }
        }
        if entry.kind == .image && shelf.queue.isEmpty {
            Button(shelf.imageText == nil ? "Read Text in Image" : "Show Image") { select(entry, action: shelf.readImage) }
        }
        if entry.canJoin {
            Button(shelf.queue.contains { $0.id == entry.id } ? "Remove from Selection" : "Add to Selection") {
                select(entry, action: shelf.toggleJoin)
            }
        }
        Divider()
        Button(entry.clip.pinned == true ? "Unpin" : "Pin") { select(entry, action: shelf.pin) }
        Button("Delete", role: .destructive) { select(entry, action: shelf.delete) }
    }

    private var empty: some View {
        VStack(spacing: 9) {
            Image(systemName: shelf.query.isEmpty ? shelf.filter.symbol : "magnifyingglass")
                .font(.system(size: 37, weight: .light)).foregroundStyle(.secondary)
            Text(shelf.query.isEmpty ? (shelf.filter == .pinned ? "No Pinned Clips" : "No Clips") : "No Results")
                .font(.system(size: 17, weight: .semibold))
            if !shelf.query.isEmpty || shelf.filter != .all {
                Button("Show All Clips") { shelf.query = ""; shelf.filter = .all }
            } else {
                Text(paused ? "Clipboard history is paused." : "Copy text, an image, or a file to get started.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var editor: some View {
        TextEditor(text: Binding(get: { shelf.draft ?? "" }, set: { shelf.draft = $0 }))
            .focused($editing).scrollContentBackground(.hidden)
            .font(.system(size: 16)).lineSpacing(3).padding(15)
            .accessibilityLabel("Text to Paste")
    }

    @ViewBuilder private var preview: some View {
        if let entry = shelf.selected, shelf.queue.isEmpty, entry.kind == .image && shelf.imageText == nil {
            Thumbnail(entry: entry, size: 1400).id(entry.id).padding(14)
        } else {
            let text = shelf.displayText
            ScrollView {
                Text(verbatim: text.isEmpty ? shelf.selected?.heading ?? "" : String(text.prefix(24000)))
                    .textSelection(.enabled).font(.system(size: 16)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if text.prefix(24001).count > 24000 { Text("Preview shortened").foregroundStyle(.secondary) }
            }.padding(20).id(shelf.selected?.id)
        }
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 12) {
            if let notice = shelf.notice {
                Text(notice).foregroundStyle(.secondary).lineLimit(1)
            } else if shelf.draft != nil {
                Button("Cancel") { shelf.back() }.buttonStyle(.plain)
            } else if !shelf.queue.isEmpty {
                Button { shelf.togglePreview() } label: {
                    Label("\(shelf.queue.count) selected", systemImage: "square.stack")
                }.buttonStyle(.plain)
                Button("Clear") { shelf.queue.removeAll(); shelf.previewing = false }.buttonStyle(.link)
            } else if let entry = shelf.selected {
                Button { shelf.togglePreview() } label: {
                    Image(systemName: shelf.previewing ? "eye.slash" : "eye").frame(width: 22, height: 24)
                }.help("Preview (\(shelf.keyGuide.label(.preview)) or \(shelf.keyGuide.label(.alternatePreview)))").accessibilityLabel("Preview")
                Button { shelf.pin() } label: {
                    Image(systemName: entry.clip.pinned == true ? "pin.fill" : "pin").frame(width: 22, height: 24)
                        .foregroundColor(entry.clip.pinned == true ? .accentColor : .secondary)
                }.help("Pin or Unpin (\(shelf.keyGuide.label(.pin)))").accessibilityLabel(entry.clip.pinned == true ? "Unpin" : "Pin")
                if entry.kind == .image {
                    Button { shelf.readImage() } label: {
                        Image(systemName: shelf.imageText == nil ? "text.viewfinder" : "photo")
                    }.disabled(shelf.reading != nil).help("Read Text in Image (\(shelf.keyGuide.label(.readImage)))").accessibilityLabel("Read Text")
                }
                if shelf.canEdit {
                    Button { shelf.edit() } label: { Image(systemName: "square.and.pencil").frame(width: 22, height: 24) }
                        .help("Edit Before Pasting (\(shelf.keyGuide.label(.edit)))").accessibilityLabel("Edit Before Pasting")
                }
            }
            Spacer(minLength: 2)
            if paused { Label("Paused", systemImage: "pause.fill").font(.system(size: 12)) }
            if shelf.reading != nil {
                ProgressView().controlSize(.small)
            } else if shelf.needsAccess {
                Button("Enable Paste…") { shelf.permissions() }.buttonStyle(.link).font(.system(size: 13))
            }
            if hasSelection {
                Button { shelf.submit() } label: {
                    HStack(spacing: 7) {
                        if automatic, let icon = shelf.destinationIcon {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        }
                        Text(primary).lineLimit(1).font(.system(size: 13, weight: .semibold))
                        if shelf.draft != nil {
                            Text(shelf.keyGuide.label(.submitEdit)).font(.system(size: 11, weight: .medium))
                        } else {
                            Image(systemName: "return").font(.system(size: 11, weight: .medium))
                        }
                    }.padding(.horizontal, 13).frame(height: 30)
                        .foregroundColor(.white).background(Color.accentColor, in: Capsule())
                }.buttonStyle(.plain)
                    .disabled(shelf.draft?.isEmpty == true || shelf.reading != nil)
                    .help(automatic ? "Paste into " + (shelf.destination ?? "previous app") : "Copy to Clipboard")
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 16))
        .foregroundColor(.primary.opacity(0.76))
    }
}
