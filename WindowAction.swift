import AppKit

enum WindowAction: String, Codable, CaseIterable {
    case move, maximize

    var title: String {
        self == .move ? "Move Window to Next Display" : "Maximize Window on Next Display"
    }

    struct Display {
        let frame: CGRect
        let visible: CGRect
    }

    // Accessibility uses a top-left origin on the primary display. Work in points
    // throughout, including when two displays have different backing scales.
    static func accessibilityFrame(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    func destination(for window: CGRect, on screens: [Display]) -> CGRect? {
        guard screens.count > 1, !window.isEmpty else { return nil }
        func overlap(_ i: Int) -> CGFloat {
            let rect = window.intersection(screens[i].frame)
            return rect.width * rect.height
        }
        guard let index = screens.indices.max(by: { overlap($0) < overlap($1) }),
              overlap(index) > 0 else { return nil }
        let source = screens[index].visible
        let target = screens[(index + 1) % screens.count].visible
        guard !target.isEmpty else { return nil }
        if self == .maximize { return target }

        // Preserve edge alignment and relative position, shrinking only to fit.
        func fraction(_ offset: CGFloat, _ travel: CGFloat) -> CGFloat {
            travel > 0 ? min(1, max(0, offset / travel)) : 0.5
        }
        let x = fraction(window.minX - source.minX, source.width - window.width)
        let y = fraction(window.minY - source.minY, source.height - window.height)
        let width = min(target.width, window.width)
        let height = min(target.height, window.height)
        return CGRect(x: (target.minX + x * (target.width - width)).rounded(),
                      y: (target.minY + y * (target.height - height)).rounded(),
                      width: width, height: height)
    }

    private static let queue = DispatchQueue(label: "local.copyshelf.windows", qos: .userInitiated)

    func perform(in pid: pid_t) {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return }
        let screens = NSScreen.screens
        guard let primary = screens.first, screens.count > 1 else { NSSound.beep(); return }
        func frame(_ rect: CGRect) -> CGRect {
            Self.accessibilityFrame(rect, primaryHeight: primary.frame.height)
        }
        let displays = screens.map { Display(frame: frame($0.frame), visible: frame($0.visibleFrame)) }
        Self.queue.async {
            if !apply(to: pid, on: displays) {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }

    private func apply(to pid: pid_t, on displays: [Display]) -> Bool {
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            AXUIElementCopyAttributeValue(element, key as CFString, &result)
            return result
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let focused = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let window = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.3)
        var point = CGPoint.zero
        var size = CGSize.zero
        guard attribute(window, "AXFullScreen") as? Bool != true,
              attribute(window, kAXMinimizedAttribute) as? Bool != true,
              let pos = attribute(window, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
              let dim = attribute(window, kAXSizeAttribute), CFGetTypeID(dim) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue, .cgPoint, &point),
              AXValueGetValue(dim as! AXValue, .cgSize, &size),
              var target = destination(for: CGRect(origin: point, size: size), on: displays)
        else { return false }

        func setSize() -> Bool {
            guard let value = AXValueCreate(.cgSize, &target.size) else { return false }
            return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) == .success
        }
        func setPosition() -> Bool {
            guard let value = AXValueCreate(.cgPoint, &target.origin) else { return false }
            return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
        }
        // Shrink before crossing to a smaller display. Grow only after moving.
        if target.width < size.width || target.height < size.height { _ = setSize() }
        guard setPosition() else { return false }
        if self == .maximize {
            // AppKit updates the active display and its menu bar after the move.
            // Wait on the window queue, then use the new usable bounds.
            Thread.sleep(forTimeInterval: 0.12)
            let refreshed: CGRect? = DispatchQueue.main.sync {
                let screens = NSScreen.screens
                guard let height = screens.first?.frame.height,
                      let screen = screens.first(where: {
                          Self.accessibilityFrame($0.frame, primaryHeight: height).contains(
                              CGPoint(x: target.midX, y: target.midY))
                      }) else { return nil }
                return Self.accessibilityFrame(screen.visibleFrame, primaryHeight: height)
            }
            guard let refreshed, let current = attribute(app, kAXFocusedWindowAttribute),
                  CFEqual(current, window) else { return false }
            target = refreshed
            return setPosition() && setSize()
        }
        return size == target.size || setSize()
    }
}
