import SwiftUI
import Carbon.HIToolbox

struct ActionSettings: View {
    @ObservedObject var store: ActionStore
    let app: CopyShelf
    @State private var editing: ShelfAction?
    @State private var authorized = false
    @State private var saveFailed = false

    var body: some View {
        Form {
            if store.loadFailed {
                Label("Couldn’t read TextShortcuts.plist. The file has been left intact.", systemImage: "exclamationmark.triangle")
            } else {
                Section("Actions") {
                    if store.items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "bolt.fill").font(.largeTitle).foregroundStyle(.secondary)
                            Text("Create your first action").font(.headline)
                            Text("Paste text, run a shortcut, or move a window.")
                                .foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity).padding(.vertical, 22)
                    }
                    ForEach(store.items) { item in
                        HStack(spacing: 12) {
                            Button { editing = item } label: {
                                HStack {
                                    Image(systemName: item.kind.icon)
                                        .foregroundStyle(Color.accentColor).frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).lineLimit(1)
                                        if store.unavailable.contains(item.id) {
                                            Text("Shortcut unavailable").font(.caption).foregroundStyle(.orange)
                                        } else if item.name != item.kind.title {
                                            Text(item.kind.title)
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Text(item.label).font(.body.monospacedDigit())
                                        .padding(.vertical, 3).padding(.horizontal, 7)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Edit action")
                            Toggle(item.name, isOn: Binding(get: { item.enabled }, set: { enabled in
                                var updated = store.items
                                guard let i = updated.firstIndex(where: { $0.id == item.id }) else { return }
                                updated[i].enabled = enabled
                                do { try store.save(updated) } catch { saveFailed = true }
                            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                    }
                    Button { editing = ShelfAction() } label: {
                        Label("Add Action…", systemImage: "plus")
                    }.buttonStyle(.link)
                }
                if !authorized && !store.loadFailed {
                    HStack {
                        Text("Paste Text and window actions need access.")
                        Spacer()
                        Button("Enable Access…") { app.enableAutomaticPaste() }
                    }
                }
            }
        }
        .formStyle(.grouped).frame(width: 466, height: 408)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if editing == nil { refresh() }
        }
        .sheet(item: $editing, onDismiss: refresh) { item in
            ActionEditor(store: store, draft: item)
        }
        .alert("Couldn’t save actions", isPresented: $saveFailed) { Button("OK") {} }
    }

    private func refresh() {
        app.refreshPermissions()
        authorized = app.canPaste
    }
}

private struct ActionEditor: View {
    @ObservedObject var store: ActionStore
    @State private var draft: ShelfAction
    @State private var kind: ShelfAction.Kind
    @State private var shortcuts: [AppleShortcut]?
    @State private var listFailed = false
    @State private var reload = 0

    init(store: ActionStore, draft: ShelfAction) {
        self.store = store
        _draft = State(initialValue: draft)
        _kind = State(initialValue: draft.kind)
    }

    @Environment(\.dismiss) var dismiss
    @State private var recorder: Any?
    @State private var warning: String?
    @State private var deleting = false

    private var existing: Bool { store.items.contains { $0.id == draft.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "Edit Action" : "New Action").font(.headline)
            Picker("Action", selection: $kind) {
                Text("Paste Text").tag(ShelfAction.Kind.paste)
                Text("Run Apple Shortcut").tag(ShelfAction.Kind.shortcut)
                Divider()
                ForEach(WindowAction.allCases, id: \.self) { action in
                    Text(action.title).tag(ShelfAction.Kind.window(action))
                }
            }
            TextField(isWindow ? "Name (optional)" : "Name", text: $draft.name)
            HStack {
                Text("Keyboard shortcut")
                Spacer()
                Button(recorder != nil ? "Press keys…" : draft.key.isEmpty ? "Record Shortcut" : draft.label) {
                    if recorder == nil { record() } else { stop() }
                }.tint(recorder == nil ? nil : .accentColor)
            }
            if let warning {
                Text(warning).font(.callout).foregroundStyle(.orange)
            }
            if kind == .shortcut {
                shortcutPicker.task(id: reload) {
                    listFailed = false
                    do {
                        let items = try await AppleShortcut.list()
                        if !Task.isCancelled { shortcuts = items }
                    } catch {
                        if !Task.isCancelled { listFailed = true }
                    }
                }
            } else if case .window(let action) = kind {
                Label(action == .move
                      ? "Keeps the window’s size when it fits on the next display."
                      : "Fills the available space on the next display without entering full screen.",
                      systemImage: "display.2")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Text to paste")
                TextEditor(text: $draft.text).font(.body).frame(height: 118)
                    .padding(5).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    .accessibilityLabel("Text to paste")
                Text("Stored on this Mac without encryption. Avoid passwords and other secrets.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if existing {
                    Button("Delete…", role: .destructive) { deleting = true }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(recorder != nil || draft.key.isEmpty || !hasContent ||
                              (!isWindow && draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }.padding(20).frame(width: 426)
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if kind == .shortcut { reload += 1 }
        }
        .alert("Delete this action?", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { save(remove: true) }
        }
    }

    private var isWindow: Bool {
        if case .window = kind { return true }
        return false
    }

    private var hasContent: Bool {
        if isWindow { return true }
        if kind == .paste { return !draft.text.isEmpty }
        return !listFailed && shortcuts?.contains { $0.id == draft.shortcutID } == true
    }

    private var shortcutPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            if listFailed {
                Text("Couldn’t load your shortcuts. Open Shortcuts and try again.")
            } else if let shortcuts {
                if shortcuts.isEmpty {
                    Text("Create a shortcut in the Shortcuts app, then return here.")
                } else {
                    Picker("Shortcut", selection: $draft.shortcutID) {
                        Text("Choose a Shortcut…").tag(nil as UUID?)
                        if let id = draft.shortcutID, !shortcuts.contains(where: { $0.id == id }) {
                            Text("Unavailable").tag(Optional(id))
                        }
                        ForEach(shortcuts) { shortcut in
                            Text(shortcut.name).tag(Optional(shortcut.id))
                        }
                    }
                }
            } else {
                ProgressView("Loading shortcuts…").controlSize(.small)
            }
            HStack {
                Button("Open Shortcuts") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
                }
                Button("Refresh") { reload += 1 }
            }.controlSize(.small)
            Text("Runs the selected shortcut without sending it your clipboard.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func save(remove: Bool = false) {
        var updated = store.items
        if remove {
            updated.removeAll { $0.id == draft.id }
        } else {
            if let problem = draft.problem(in: updated) { warning = problem; return }
            guard hasContent else { return }
            draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if draft.name.isEmpty || draft.name == draft.kind.title { draft.name = kind.title }
            if kind != .paste { draft.text = "" }
            if kind != .shortcut { draft.shortcutID = nil }
            if case .window(let action) = kind { draft.windowAction = action }
            else { draft.windowAction = nil }
            if let i = updated.firstIndex(where: { $0.id == draft.id }) { updated[i] = draft }
            else { updated.append(draft) }
        }
        do { try store.save(updated); dismiss() }
        catch { warning = "Couldn’t save actions. Check file access and free space." }
    }

    private func record() {
        warning = nil
        store.refresh(enabled: false)
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == kVK_Escape { stop(); return nil }
            if event.isARepeat { return nil }
            let symbols = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
                           kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
            let key = symbols[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
            guard symbols[Int(event.keyCode)] != nil ||
                  (!key.isEmpty && key.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 })) else {
                warning = "Choose a letter, number, symbol, or arrow key."
                return nil
            }
            var candidate = draft
            candidate.keyCode = event.keyCode
            candidate.key = key
            candidate.modifiers = event.modifierFlags.intersection(ShelfAction.mask).rawValue
            warning = candidate.problem(in: store.items)
            if warning == nil { draft = candidate; stop() }
            return nil
        }
    }

    private func stop() {
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
    }
}
