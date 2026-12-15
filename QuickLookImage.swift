import AppKit
import UniformTypeIdentifiers

enum QuickLookImage {
    // Quick Look's Live Text layer can publish empty text for Command-C.
    // Recover only the single image whose filename matches the visible preview.
    static func capture() throws -> Clip? {
        guard AXIsProcessTrusted(),
              let finder = NSWorkspace.shared.frontmostApplication,
              finder.bundleIdentifier == "com.apple.finder" else { return nil }
        return try capture(in: finder.processIdentifier)
    }

    static func capture(in pid: pid_t) throws -> Clip? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        guard let focused = attribute(application, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let preview = focused as! AXUIElement
        guard attribute(preview, kAXSubroleAttribute) as? String == "Quick Look" else { return nil }
        let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
        guard let window = windows.first(where: {
            attribute($0, kAXMainAttribute) as? Bool == true
        }) else { return nil }
        let urls = Set(selectedURLs(window, depth: 0).filter {
            UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
        })
        guard urls.count == 1, let url = urls.first else { return nil }

        var matches = false
        guard permitsImageCopy(preview, name: url.lastPathComponent, depth: 0, matches: &matches),
              matches else { return nil }
        return try readImage(at: url)
    }

    struct FolderAccessError: Error {
        let folder: String

        init?(reading url: URL, error: NSError) {
            let denied = (error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError)
                || (error.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(error.code))
            guard denied else { return nil }

            let path = url.standardizedFileURL.path
            for directory in [FileManager.SearchPathDirectory.downloadsDirectory, .desktopDirectory, .documentDirectory] {
                if let root = FileManager.default.urls(for: directory, in: .userDomainMask).first,
                   path.hasPrefix(root.standardizedFileURL.path + "/") {
                    folder = root.lastPathComponent
                    return
                }
            }
            return nil
        }
    }

    static func readImage(at url: URL) throws -> Clip? {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return nil }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= Clip.byteLimit else { return nil }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: Clip.byteLimit + 1),
                  data.count <= Clip.byteLimit, NSImage(data: data) != nil else { return nil }
            return Clip(image: data, type: type)
        } catch {
            if let denial = FolderAccessError(reading: url, error: error as NSError) { throw denial }
            return nil
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }

    // An image preview can contain selectable Live Text. Leave those selections,
    // edit fields and sheets to Finder. Unknown/deep layouts use the native path.
    private static func permitsImageCopy(_ element: AXUIElement, name: String,
                                         depth: Int, matches: inout Bool) -> Bool {
        guard depth < 9, let role = attribute(element, kAXRoleAttribute) as? String else { return false }
        if role == kAXSheetRole || role == kAXTextFieldRole { return false }
        if role == kAXTextAreaRole {
            guard let text = attribute(element, kAXSelectedTextAttribute) as? String, text.isEmpty
            else { return false }
        }
        let identifier = attribute(element, kAXIdentifierAttribute) as? String
        if identifier == "Image Preview: " + name { matches = true }
        if identifier == "QLAXImageAndText_Text",
           let label = attribute(element, kAXValueAttribute) as? String {
            // The thumbnail/error panel starts with the displayed file's name.
            matches = matches || summary(label, namesFile: name)
        }
        for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if !permitsImageCopy(child, name: name, depth: depth + 1, matches: &matches) { return false }
        }
        return true
    }

    static func summary(_ label: String, namesFile name: String) -> Bool {
        if label.components(separatedBy: .newlines).first == name { return true }
        guard label.hasPrefix(name) else { return false }
        let details = label.dropFirst(name.count)
        return details.range(of: #"^\s+\d[\d.,\s]*\s+(?:bytes|[KMGT]B)\b"#,
                             options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func selectedURLs(_ element: AXUIElement, depth: Int) -> [URL] {
        guard depth < 8 else { return [] }
        for key in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] {
            guard let selected = attribute(element, key) as? [AXUIElement] else { continue }
            if selected.count > 1 { return [] }
            if let single = selected.first {
                let urls = fileURLs(single, depth: 0)
                if !urls.isEmpty { return urls }
            }
            // A row container can have thousands of unselected children.
            if key == kAXSelectedRowsAttribute { return [] }
        }
        return (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
            .flatMap { selectedURLs($0, depth: depth + 1) }
    }

    private static func fileURLs(_ element: AXUIElement, depth: Int) -> [URL] {
        guard depth < 5 else { return [] }
        if let url = attribute(element, kAXURLAttribute) as? URL, url.isFileURL { return [url] }
        return (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
            .flatMap { fileURLs($0, depth: depth + 1) }
    }
}
