import SwiftUI
import ServiceManagement

struct SettingsView: View {
    let app: CopyShelf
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
                    Label("Automatic paste and shortcut", systemImage: "doc.on.clipboard")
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

private struct ShortcutsView: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Clipboard History", value: "Left Shift + ⌘V")
                LabeledContent("History by Number", value: "⌃⌘V")
                LabeledContent("Change Filter", value: "Tab")
                LabeledContent("Preview", value: "Space or ⌘Y")
            }
            Section {
                LabeledContent("Pin or Unpin", value: "⌘P")
                LabeledContent("Add to Selection", value: "⌘J")
                LabeledContent("Edit, then paste", value: "⌘E, then ⌘Return")
                LabeledContent("Read Text in Image", value: "⌘T")
                LabeledContent("Delete", value: "⌘Delete")
            }
        }.formStyle(.grouped).controlSize(.small).frame(width: 466, height: 408)
    }
}

func makeSettingsWindow(for app: CopyShelf) -> NSWindow {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    tabs.canPropagateSelectedChildViewControllerTitle = false
    func addTab(_ title: String, icon: String, controller: NSViewController) {
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        tabs.addTabViewItem(item)
    }
    addTab("General", icon: "gearshape", controller: NSHostingController(rootView: SettingsView(app: app)))
    addTab("Shortcuts", icon: "keyboard", controller: NSHostingController(rootView: ShortcutsView()))
    let window = NSWindow(contentViewController: tabs)
    window.title = "CopyShelf Settings"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.toolbarStyle = .preference
    window.setContentSize(NSSize(width: 466, height: 408))
    window.isReleasedWhenClosed = false
    window.center()
    return window
}
