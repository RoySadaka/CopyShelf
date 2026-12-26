import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

// Carbon reserves both Shift keys. Match only the left-hand shortcut so
// the original right-Shift event reaches the foreground app unchanged.
final class HistoryShortcut {
    private var tap: CFMachPort?
    var onPress: () -> Void = {}

    func start() {
        if let tap, CFMachPortIsValid(tap) {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let shortcut = Unmanaged<HistoryShortcut>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    shortcut.start()
                } else if type == .keyDown && shortcut.consume(event) {
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
    }

    func consume(_ event: CGEvent) -> Bool {
        let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn]
        let flags = event.flags
        guard flags.intersection(modifiers) == [.maskCommand, .maskShift],
              event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V),
              flags.rawValue & UInt64(NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK) == UInt64(NX_DEVICELSHIFTKEYMASK)
        else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onPress() }
        return true
    }

    deinit { stop() }
}
