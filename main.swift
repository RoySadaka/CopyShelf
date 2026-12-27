import AppKit
import Carbon.HIToolbox
import ServiceManagement
import os.log

final class CopyShelf: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var panel: ShelfPanel?
    private var settingsWindow: NSWindow?
    private var lastApp: NSRunningApplication?
    private var recoverImages: Bool { UserDefaults.standard.bool(forKey: "recoverFinderImages") }
    var paused: Bool { monitor.paused }
    var finderConnected: Bool { finderCopy.isConnected }
    private let monitor: ClipboardMonitor
    private let finderCopy = FinderImageCopy()
    private var timer: Timer?
    private var permissionTimer: Timer?
    var canPaste: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }
    private let historyShortcut = HistoryShortcut()
    let actions: ActionStore
    private var clipboardRestore: Timer?
    private var pendingShortcut: Timer?
    private var groupsHotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var target: NSRunningApplication?
    private var reportedFolders = Set<String>()
    private var checkingUpdate = false
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"

    override init() {
        UserDefaults.standard.register(defaults: ["showSources": true, "recoverFinderImages": true])
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let historyFile = folder.appendingPathComponent("CopyShelf/history.plist")
        actions = ActionStore(file: folder.appendingPathComponent("CopyShelf/TextShortcuts.plist"))
        monitor = ClipboardMonitor(pasteboard: .general, history: History(file: historyFile), defaults: .standard,
                                   recoverImage: {
            guard UserDefaults.standard.bool(forKey: "recoverFinderImages") else { return nil }
            return try QuickLookImage.capture()
        })
        super.init()
        monitor.onFolderAccessDenied = { [weak self] folder in self?.reportFolderAccess(folder) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        finderCopy.onFolderAccessDenied = monitor.onFolderAccessDenied
        monitor.source = {
            guard UserDefaults.standard.bool(forKey: "showSources") else { return (nil, nil) }
            let front = NSWorkspace.shared.frontmostApplication
            return (front?.localizedName, front?.bundleIdentifier)
        }
        lastApp = NSWorkspace.shared.frontmostApplication
        statusItem.autosaveName = "CopyShelf"
        updateStatusIcon()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        menu.delegate = self

        let poll = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.monitor.captureIfChanged()
        }
        RunLoop.main.add(poll, forMode: .common)
        timer = poll
        historyShortcut.onPress = { [weak self] in self?.openShelf() }
        installHotKeys()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(foregroundChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        refreshPermissions()
        if CommandLine.arguments.contains("--register-at-login"), SMAppService.mainApp.status == .notRegistered {
            do {
                try SMAppService.mainApp.register()
            } catch {
                os_log("Could not register CopyShelf at login: %{public}@", error.localizedDescription)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        finderCopy.stop()
        timer?.invalidate()
        permissionTimer?.invalidate()
        historyShortcut.stop()
        actions.refresh(enabled: false)
        clipboardRestore?.invalidate()
        monitor.finishShortcutPaste()
        if let groupsHotKey { UnregisterEventHotKey(groupsHotKey) }
        if let eventHandler = eventHandler { RemoveEventHandler(eventHandler) }
        monitor.history.finishSaving()
    }

    private var runningShortcuts = Set<UUID>()

    private func runShortcut(_ id: UUID) {
        guard runningShortcuts.insert(id).inserted else { return }
        Task { @MainActor in
            defer { runningShortcuts.remove(id) }
            do {
                try await AppleShortcut.run(id)
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t run the shortcut"
                alert.informativeText = "Try it in Shortcuts. If you deleted it, choose another shortcut in CopyShelf Settings → Actions."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    private func installHotKeys() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context = context else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<CopyShelf>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else {
                return OSStatus(eventNotHandledErr)
            }
            guard id.signature == 0x43505348 else { return OSStatus(eventNotHandledErr) }
            if id.id == 2 {
                app.openGroups()
            } else if let action = app.actions.action(for: id.id),
                      let front = NSWorkspace.shared.frontmostApplication,
                      front.processIdentifier != NSRunningApplication.current.processIdentifier {
                if let windowAction = action.windowAction {
                    windowAction.perform(in: front.processIdentifier)
                } else if let shortcutID = action.shortcutID {
                    app.runShortcut(shortcutID)
                } else {
                    app.sendPaste(to: front, shortcutText: action.text)
                }
            }
            return noErr
        }, 1, &spec, context, &eventHandler)
        guard status == noErr else {
            os_log("Could not install CopyShelf shortcut handler: %d", status)
            return
        }
        let result = RegisterEventHotKey(
            UInt32(kVK_ANSI_V), UInt32(cmdKey | controlKey), EventHotKeyID(signature: 0x43505348, id: 2),
            GetApplicationEventTarget(), 0, &groupsHotKey
        )
        if result != noErr { os_log("Could not register numbered history shortcut: %d", result) }
    }

    @objc private func statusClicked() {
        guard let button = statusItem.button, let window = button.window else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
            closeShelf()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY - 4), in: button)
        } else {
            showShelf(anchor: window.convertToScreen(button.convert(button.bounds, to: nil)))
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menu.removeAllItems()
        command("Clipboard History", #selector(openShelf)).toolTip = "Left Shift + ⌘V"
        let groups = command("History by Number", #selector(openGroups))
        groups.keyEquivalent = "v"
        groups.keyEquivalentModifierMask = [.command, .control]
        menu.addItem(.separator())
        command(monitor.paused ? "Resume History" : "Pause History", #selector(togglePause))
        command("Settings…", #selector(showSettings)).keyEquivalent = ","
        menu.addItem(.separator())
        command("About CopyShelf", #selector(about))
        command("Check for Updates…", #selector(checkForUpdates)).isEnabled = !checkingUpdate
        command("Quit CopyShelf", #selector(quit)).keyEquivalent = "q"
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if panel == nil { showShelf() }
        return true
    }

    @objc private func showSettings() {
        closeShelf(returnFocus: false)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow == nil { settingsWindow = makeSettingsWindow(for: self) }
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.attachedSheet?.makeKeyAndOrderFront(nil)
    }

    @objc private func openGroups() {
        DispatchQueue.main.async { self.showHistoryAtPointer() }
    }

    @objc private func togglePause() {
        monitor.paused.toggle()
        refreshPermissions()
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let label = paused ? "CopyShelf — History paused" : "CopyShelf"
        let icon = NSImage(systemSymbolName: paused ? "pause.circle" : "square.stack.3d.up.fill",
                           accessibilityDescription: label)
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = label
    }

    @objc private func openShelf() {
        DispatchQueue.main.async { self.showShelf() }
    }

    private func closeShelf(returnFocus: Bool = true) {
        guard let previous = panel else { return }
        panel = nil
        // A click in Settings transfers focus before the panel's deferred dismissal.
        // Hiding the app here would also hide the shortcut editor.
        let wasKey = previous.isKeyWindow
        previous.orderOut(nil)
        guard returnFocus, wasKey, NSApp.isActive else { return }
        if settingsWindow?.isVisible != true {
            NSApp.hide(nil)
        }
    }

    private func pasteDestination() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != NSRunningApplication.current.processIdentifier { return front }
        return lastApp?.isTerminated == false && settingsWindow?.isVisible != true ? lastApp : nil
    }

    private func showShelf(anchor: NSRect? = nil) {
        if anchor != nil, settingsWindow?.attachedSheet != nil {
            showSettings()
            return
        }
        if panel != nil { closeShelf(); return }
        target = pasteDestination()
        monitor.captureIfChanged()
        let shelf = Shelf(history: monitor.history)
        refreshPermissions()
        let authorized = canPaste
        shelf.needsAccess = !authorized
        shelf.destination = target?.localizedName
        shelf.destinationIcon = target?.icon
        shelf.settings = { [weak self] in self?.showSettings() }
        shelf.permissions = { [weak self] in
            guard let self else { return }
            self.closeShelf(returnFocus: false)
            self.showPasteAccessHelp()
        }
        shelf.dismiss = { [weak self] in self?.closeShelf() }
        shelf.options = { [weak self] in
            guard let self else { return }
            self.closeShelf()
            DispatchQueue.main.async { self.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
        }
        shelf.commit = { [weak self] clip, originalIDs, copyOnly in
            guard let self else { return }
            self.closeShelf()
            self.restore(clip, promoting: originalIDs, copyOnly: copyOnly || !authorized || self.target == nil)
        }
        let window = ShelfPanel(shelf: shelf, automatic: target != nil && authorized,
                                paused: monitor.paused, anchor: anchor)
        panel = window
        window.present()
    }

    private func showHistoryAtPointer() {
        closeShelf()
        target = pasteDestination()
        monitor.captureIfChanged()
        let clips = monitor.history.clips
        let menu = NSMenu()
        if clips.isEmpty {
            menu.addItem(withTitle: "No Clips", action: nil, keyEquivalent: "")
        }
        for start in stride(from: 0, to: clips.count, by: 10) {
            let group = menu.addItem(withTitle: "\(start + 1)–\(start + 10)", action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: group.title)
            for (offset, clip) in clips[start..<min(start + 10, clips.count)].enumerated() {
                add(clip, to: submenu, key: String((offset + 1) % 10))
            }
            menu.setSubmenu(submenu, for: group)
        }
        let pointer = NSEvent.mouseLocation
        // Native menu tracking handles arrows, Escape, and screen-edge placement.
        // Queue Right in the tracking run loop to expand the selected first group.
        let expand = Timer(timeInterval: 0.08, repeats: false) { _ in
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                context: nil, characters: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                charactersIgnoringModifiers: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                isARepeat: false, keyCode: UInt16(kVK_RightArrow)
            ) {
                NSApp.postEvent(event, atStart: true)
            }
        }
        if !clips.isEmpty {
            RunLoop.main.add(expand, forMode: .eventTracking)
        }
        menu.popUp(positioning: menu.items.first { $0.submenu != nil }, at: pointer, in: nil)
        expand.invalidate()
    }

    private func add(_ clip: Clip, to menu: NSMenu, key: String) {
        let item = menu.addItem(withTitle: clip.title, action: #selector(paste(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = []
        item.target = self
        item.representedObject = clip
        if clip.pinned == true { item.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned") }
    }

    @discardableResult
    private func command(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func paste(_ sender: NSMenuItem) {
        guard let clip = sender.representedObject as? Clip else { return }
        restore(clip, copyOnly: false)
    }

    private func restore(_ clip: Clip, promoting originalIDs: [UUID] = [], copyOnly: Bool) {
        guard monitor.restore(clip, promoting: originalIDs) else { NSSound.beep(); return }
        guard !copyOnly else { return }
        guard canPaste else {
            DispatchQueue.main.async { self.showPasteAccessHelp(clipWasCopied: true) }
            return
        }
        guard let destination = target,
              destination.processIdentifier != NSRunningApplication.current.processIdentifier else { return }

        if NSApp.isActive { destination.activate(options: .activateIgnoringOtherApps) }
        sendPaste(to: destination)
    }

    private func sendPaste(to destination: NSRunningApplication, shortcutText: String? = nil) {
        pendingShortcut?.invalidate()
        let expectedChange = NSPasteboard.general.changeCount
        // Let the target regain focus and the shortcut modifiers come up. A newer
        // copy or a different frontmost app cancels this paste.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.8
        let check = Timer(fire: Date(timeIntervalSinceNow: 0.045), interval: 0.025, repeats: true) { [weak self] timer in
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard let self, self.panel == nil, !destination.isTerminated,
                  NSPasteboard.general.changeCount == expectedChange,
                  ProcessInfo.processInfo.systemUptime < deadline,
                  front == nil || front == destination.processIdentifier ||
                    front == NSRunningApplication.current.processIdentifier else {
                timer.invalidate()
                return
            }
            guard front == destination.processIdentifier,
                  NSEvent.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return }
            timer.invalidate()
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            if let shortcutText {
                guard self.canPaste, self.monitor.putShortcutText(shortcutText) else { NSSound.beep(); return }
                self.clipboardRestore?.invalidate()
                self.clipboardRestore = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: false) { [weak self] _ in
                    self?.monitor.finishShortcutPaste()
                }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.processIdentifier
                else { self.monitor.finishShortcutPaste(); return }
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        if shortcutText != nil { pendingShortcut = check }
        RunLoop.main.add(check, forMode: .common)
    }

    @objc private func foregroundChanged(_ notification: Notification) {
        guard let front = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              front.processIdentifier != NSRunningApplication.current.processIdentifier else { return }
        if front.activationPolicy == .regular { lastApp = front }
        if front.bundleIdentifier == "com.apple.finder" && !finderCopy.isConnected { refreshPermissions() }
    }

    func refreshPermissions() {
        let authorized = canPaste
        actions.refresh(enabled: eventHandler != nil, canPaste: authorized)
        if authorized { historyShortcut.start() } else { historyShortcut.stop() }
        if recoverImages && !monitor.paused && authorized {
            finderCopy.start()
            if finderCopy.isConnected {
                permissionTimer?.invalidate()
                permissionTimer = nil
            }
        } else {
            finderCopy.stop()
        }
    }

    var pasteAccessInstructions: String {
        if #available(macOS 27.3, *) {
            return "In Privacy & Security → System & App Protection Override, add CopyShelf and review the macOS prompts. Automatic paste and the global shortcut use system-wide access."
        }
        let pane: String
        if #available(macOS 27, *) {
            pane = "Device Control and Data Access"
        } else {
            pane = "Accessibility"
        }
        return "In Privacy & Security → \(pane), turn on CopyShelf. If it’s already on, remove it and add it again from Applications."
    }

    func showPasteAccessHelp(clipWasCopied: Bool = false) {
        let alert = NSAlert()
        alert.messageText = "Set up CopyShelf access"
        let manualPaste = clipWasCopied
            ? "The clip is on your clipboard. Press ⌘V in the destination app to paste it."
            : "You can still copy clips from the shelf and paste them with ⌘V."
        alert.informativeText = "\(pasteAccessInstructions)\n\n\(manualPaste)"
        alert.addButton(withTitle: "Open Privacy & Security")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { openPasteAccessSettings() }
    }

    func openPasteAccessSettings() {
        let destination: String
        if #available(macOS 27.3, *) {
            // The old Accessibility link also serves assistive apps. Open the
            // parent pane so users can choose System & App Protection Override.
            destination = "com.apple.settings.PrivacySecurity.extension"
        } else {
            destination = "com.apple.preference.security?Privacy_Accessibility"
        }
        let settings = URL(string: "x-apple.systempreferences:\(destination)")!
        NSWorkspace.shared.open(settings)
        // Attach the Finder shortcut after approval without asking for another restart.
        permissionTimer?.invalidate()
        let deadline = Date().addingTimeInterval(180)
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self, Date() < deadline else { timer.invalidate(); return }
            self.refreshPermissions()
        }
    }

    private func reportFolderAccess(_ folder: String) {
        guard reportedFolders.insert(folder).inserted else { return }
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "CopyShelf needs access to \(folder) to copy this image."
            alert.informativeText = "In Files & Folders, expand CopyShelf and enable \(folder) Folder. Then return to Quick Look and press ⌘C again."
            alert.addButton(withTitle: "Open Folder Settings")
            alert.addButton(withTitle: "Later")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { self.openFolderSettings() }
        }
    }

    @objc func openFolderSettings() {
        let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
        reportedFolders.removeAll()
        NSWorkspace.shared.open(settings)
    }

    @objc func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        let hasPins = monitor.history.clips.contains { $0.pinned == true }
        alert.informativeText = "This deletes saved clips from this Mac."
        alert.showsSuppressionButton = hasPins
        alert.suppressionButton?.title = "Keep pinned clips"
        alert.suppressionButton?.state = .on
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            monitor.captureIfChanged()
            monitor.history.clear(keepingPins: hasPins && alert.suppressionButton?.state == .on)
        }
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "CopyShelf",
            .applicationVersion: version,
            .credits: NSAttributedString(string: "A small, open-source clipboard manager.\nMIT License · Roy Sadaka"),
            .applicationIcon: NSImage(named: "AppIcon") ?? NSImage()
        ])
    }

    @objc private func checkForUpdates() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/RoySadaka/CopyShelf/releases/latest")!)
        request.timeoutInterval = 20
        request.setValue("CopyShelf/" + version, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            let release = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tag = release?["tag_name"] as? String
            DispatchQueue.main.async {
                self.checkingUpdate = false
                let alert = NSAlert()
                if error == nil, status == 200, let tag = tag {
                    let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                    if latest.compare(self.version, options: .numeric) == .orderedDescending {
                        alert.messageText = "CopyShelf \(latest) is available"
                        alert.informativeText = "You have version \(self.version). Download the new disk image, quit CopyShelf, and drag the updated app into Applications."
                        alert.addButton(withTitle: "Open Download")
                        alert.addButton(withTitle: "Later")
                        NSApp.activate(ignoringOtherApps: true)
                        if alert.runModal() == .alertFirstButtonReturn {
                            NSWorkspace.shared.open(URL(string: "https://github.com/RoySadaka/CopyShelf/releases/latest")!)
                        }
                        return
                    }
                    alert.messageText = "CopyShelf is up to date"
                    alert.informativeText = "You’re running version \(self.version)."
                } else {
                    alert.messageText = "Couldn’t check for updates"
                    alert.informativeText = error?.localizedDescription ?? "GitHub returned an unexpected response. Please try again later."
                }
                alert.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }.resume()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

if CommandLine.arguments.contains("--permission-status") {
    print("Accessibility: \(AXIsProcessTrusted()); event posting: \(CGPreflightPostEventAccess())")
    exit(0)
}

umask(0o077)
let app = NSApplication.shared
if let identifier = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
       $0.processIdentifier != NSRunningApplication.current.processIdentifier && !$0.isTerminated
   }) {
    let alert = NSAlert()
    alert.messageText = "CopyShelf is already running"
    alert.informativeText = "Quit the other copy from its menu bar icon before opening this version."
    app.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(0)
}
let delegate = CopyShelf()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
