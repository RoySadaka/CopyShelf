import SwiftUI
import ServiceManagement

struct SettingsView: View {
    let app: CopyShelf
    @ObservedObject var guide: KeyGuide
    @AppStorage("recoverFinderImages") private var recover = true
    @AppStorage("showSources") private var sources = true
    @State private var login = false
    @State private var authorized = false
    @State private var connected = false

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { login }, set: { _ in
                    app.toggleLogin()
                    refresh()
                }))
                Toggle("Save source app with new clips", isOn: $sources)
                Toggle("Copy images from Finder previews", isOn: $recover)
                    .onChange(of: recover) { _ in refresh() }
            }
            Section("Access") {
                HStack {
                    Label(guide.usesLeftShift ? "Automatic paste and shortcut" : "Automatic paste", systemImage: "doc.on.clipboard")
                    Spacer()
                    if authorized {
                        Label("Ready", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
                    } else {
                        Button("Open Accessibility…") { app.enableAutomaticPaste() }
                    }
                }
                if recover {
                    HStack {
                        Label("Finder images", systemImage: "photo")
                        Spacer()
                        Text(app.paused ? "Paused" : (connected ? "Ready" : "Needs access"))
                            .foregroundStyle(.secondary)
                        Button("Files & Folders…") { app.openFolderSettings() }
                    }
                }
                if !authorized {
                    Text("Turn on CopyShelf in Accessibility. If it’s already on, remove the old entry with − and add CopyShelf from Applications with +.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                HStack {
                    Text("Up to 100 clips on this Mac").foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear History…") { app.clearHistory() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 466, height: 408)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        app.refreshPermissions()
        authorized = app.canPaste
        connected = app.finderConnected
        login = SMAppService.mainApp.status == .enabled
    }
}

// Both editors use a local monitor. Suspend CopyShelf's own hotkeys so
// recording an existing combination never triggers it.
final class ShortcutRecorder: ObservableObject {
    @Published private(set) var active = false
    private var monitor: Any?
    private weak var app: CopyShelf?

    func start(app: CopyShelf, receive: @escaping (KeyCombo) -> Void) {
        self.app = app
        app.setRecordingShortcut(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { self.stop(); return nil }
            if event.isARepeat { return nil }
            guard let combo = KeyCombo(event: event) else { NSSound.beep(); return nil }
            receive(combo)
            self.stop()
            return nil
        }
        active = monitor != nil
        if !active { app.setRecordingShortcut(false) }
    }

    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        active = false
        app?.setRecordingShortcut(false)
    }
}

private struct ShortcutsView: View {
    let app: CopyShelf
    @ObservedObject var guide: KeyGuide
    @StateObject private var recorder = ShortcutRecorder()
    @State private var recording: GuideCommand?
    @State private var warning: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                section([.history, .groups])
                section([.filter, .previousFilter, .preview, .pin, .join, .edit, .submitEdit, .readImage, .delete])
            }
            .controlSize(.small)
            .padding(.horizontal, 18)
            .frame(maxHeight: .infinity)
            Divider()
            HStack {
                if let warning {
                    Text(warning).foregroundStyle(.orange)
                } else if recorder.active {
                    Text("Press a combination with ⌃, ⌥ or ⌘. Esc cancels.")
                } else {
                    Text("Click a shortcut to record new keys.")
                }
                Spacer()
                if recorder.active {
                    Button("Cancel") { recorder.stop() }
                }
            }.font(.callout).padding(.horizontal, 18).frame(height: 44)
        }
        .frame(width: 466, height: 408)
        .onDisappear { recorder.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            recorder.stop()
        }
    }

    private func section(_ commands: [GuideCommand]) -> some View {
        VStack(spacing: 0) {
            ForEach(commands, id: \.self) { command in
                if command != commands.first { Divider() }
                HStack {
                    Text(command.title)
                    Spacer()
                    if guide.unavailable.contains(command) {
                        Text("Unavailable").foregroundStyle(.orange)
                    }
                    binding(command)
                    if command == .preview {
                        Text("or").foregroundStyle(.secondary)
                        binding(.alternatePreview)
                    }
                }.frame(height: 29)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func binding(_ command: GuideCommand) -> some View {
        let listening = recorder.active && recording == command
        return HStack(spacing: 6) {
            if guide.overrides[command.rawValue] != nil {
                Button {
                    recorder.stop()
                    app.setRecordingShortcut(true)
                    warning = guide.assign(command.standard, to: command, actions: app.actions.items)
                    app.setRecordingShortcut(false)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("Restore \(command.title) to its default")
                .accessibilityLabel("Reset \(command.title), \(guide.label(command))")
            }
            Button(listening ? "Press keys…" : guide.label(command)) {
                recorder.stop()
                warning = nil
                guard !listening else { return }
                recording = command
                recorder.start(app: app) { combo in
                    warning = guide.assign(combo, to: command, actions: app.actions.items)
                }
            }
            .buttonStyle(.bordered)
            .tint(listening ? .accentColor : nil)
            .help("Record \(command.title) shortcut")
            .accessibilityLabel("Record \(command.title) shortcut, \(guide.label(command))")
        }
    }
}

func makeSettingsWindow(for app: CopyShelf) -> NSWindow {
    // The menu-bar app needs a responder-chain Edit menu for the text fields.
    let main = NSMenu()
    main.addItem(withTitle: "CopyShelf", action: nil, keyEquivalent: "").submenu = NSMenu(title: "CopyShelf")
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
    NSApp.mainMenu = main

    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    tabs.canPropagateSelectedChildViewControllerTitle = false
    func addTab(_ title: String, icon: String, controller: NSViewController) {
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        tabs.addTabViewItem(item)
    }
    addTab("General", icon: "gearshape", controller: NSHostingController(rootView: SettingsView(app: app, guide: app.keyGuide)))
    addTab("Actions", icon: "bolt.fill", controller: NSHostingController(rootView: ActionSettings(store: app.actions, app: app)))
    addTab("Key Guide", icon: "keyboard", controller: NSHostingController(rootView: ShortcutsView(app: app, guide: app.keyGuide)))
    let window = NSWindow(contentViewController: tabs)
    window.title = "CopyShelf Settings"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.toolbarStyle = .preference
    window.setContentSize(NSSize(width: 466, height: 408))
    window.isReleasedWhenClosed = false
    window.center()
    return window
}
