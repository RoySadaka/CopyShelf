import AppKit

// Finder's Live Text copy command can disconnect the Quick Look view even before
// the clipboard changes. Handle plain Command-C for confirmed whole-image copies.
final class FinderImageCopy {
    private var finderPID: pid_t = 0
    private var tap: CFMachPort?
    private var launchObserver: NSObjectProtocol?
    private let reader = DispatchQueue(label: "local.copyshelf.finder-image", qos: .userInitiated)
    private var pendingRead: DispatchWorkItem?

    var onFolderAccessDenied: ((String) -> Void)?
    var isConnected: Bool { tap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() {
        guard !isConnected else { return }
        stop()
        let workspace = NSWorkspace.shared
        launchObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.bundleIdentifier == "com.apple.finder" { self?.attach(to: app.processIdentifier) }
        }
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            attach(to: finder.processIdentifier)
        }
    }

    func stop() {
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        if let tap { CFMachPortInvalidate(tap) }
        self.launchObserver = nil
        self.tap = nil
    }

    private func attach(to pid: pid_t) {
        if let tap { CFMachPortInvalidate(tap) }
        finderPID = pid
        tap = CGEvent.tapCreateForPid(
            pid: pid, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let handler = Unmanaged<FinderImageCopy>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = handler.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else if type == .keyDown, FinderImageCopy.isCopy(event), handler.copyImage() {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        if let tap, let source = CFMachPortCreateRunLoopSource(nil, tap, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    static func isCopy(_ event: CGEvent) -> Bool {
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        return event.flags.intersection(modifiers) == .maskCommand
            && NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased() == "c"
    }

    private func copyImage() -> Bool {
        // A busy Finder, cloud file, or permission dialog must never hold up keyboard input.
        if let pendingRead, pendingRead.wait(timeout: .now()) == .timedOut { return false }
        let pid = finderPID
        let board = NSPasteboard.general
        let originalCount = board.changeCount
        var image: Clip?
        let read = DispatchWorkItem { [weak self] in
            do {
                image = try QuickLookImage.capture(in: pid)
            } catch let denial as QuickLookImage.FolderAccessError {
                DispatchQueue.main.async { self?.onFolderAccessDenied?(denial.folder) }
            } catch {
                return
            }
        }
        pendingRead = read
        reader.async(execute: read)
        guard read.wait(timeout: .now() + .milliseconds(150)) == .success else { return false }
        pendingRead = nil
        guard let image, originalCount == board.changeCount else { return false }
        return image.write(to: board)
    }
}
