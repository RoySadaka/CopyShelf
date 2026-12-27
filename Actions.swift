import AppKit
import Carbon.HIToolbox

struct ShelfAction: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var text = ""
    var keyCode: UInt16 = 0
    var key = ""
    var modifiers: UInt = 0
    var enabled = true
    // Entries saved before Actions have no identifier and still paste text.
    var shortcutID: UUID?
    var windowAction: WindowAction?

    enum Kind: Hashable {
        case paste, shortcut, window(WindowAction)

        var title: String {
            switch self {
            case .paste: return "Paste Text"
            case .shortcut: return "Run Apple Shortcut"
            case .window(let action): return action.title
            }
        }

        var icon: String {
            switch self {
            case .paste: return "text.cursor"
            case .shortcut: return "square.stack.3d.up.fill"
            case .window(.move): return "rectangle.portrait.and.arrow.right"
            case .window(.maximize): return "arrow.up.left.and.arrow.down.right"
            }
        }
    }

    var kind: Kind {
        if let windowAction { return .window(windowAction) }
        return shortcutID == nil ? .paste : .shortcut
    }

    var hasContent: Bool {
        if windowAction != nil { return shortcutID == nil && text.isEmpty }
        return shortcutID == nil ? !text.isEmpty : text.isEmpty
    }

    static let mask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
    var label: String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
        + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key
    }

    var carbonFlags: UInt32 {
        var value = 0
        if flags.contains(.control) { value |= controlKey }
        if flags.contains(.option) { value |= optionKey }
        if flags.contains(.shift) { value |= shiftKey }
        if flags.contains(.command) { value |= cmdKey }
        return UInt32(value)
    }

    func problem(in others: [Self]) -> String? {
        guard !key.isEmpty, flags.isSubset(of: Self.mask),
              !flags.intersection([.command, .control, .option]).isEmpty else {
            return "Include Control, Option, or Command with a key."
        }
        if keyCode == kVK_ANSI_V && [NSEvent.ModifierFlags.command, [.command, .shift], [.command, .control]].contains(flags) {
            return "This shortcut is reserved for paste or clipboard history."
        }
        if flags == .command && [kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_A, kVK_ANSI_Q, kVK_ANSI_W].contains(Int(keyCode)) {
            return "Choose a shortcut that keeps standard editing and window commands available."
        }
        if others.contains(where: { $0.id != id && $0.keyCode == keyCode && $0.modifiers == modifiers }) {
            return "Another action uses this key combination."
        }
        return nil
    }
}

final class ActionStore: ObservableObject {
    @Published private(set) var items: [ShelfAction] = []
    @Published private(set) var unavailable = Set<UUID>()
    @Published private(set) var loadFailed = false
    private let file: URL
    private var registered: [UInt32: EventHotKeyRef] = [:]
    private var active = false
    private var pasteAllowed = false

    init(file: URL) {
        self.file = file
        do {
            items = try PropertyListDecoder().decode([ShelfAction].self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            // First launch.
        } catch {
            loadFailed = true
        }
    }

    func save(_ updated: [ShelfAction]) throws {
        guard !loadFailed, updated.allSatisfy({ $0.hasContent && $0.problem(in: updated) == nil }),
              Set(updated.map(\.id)).count == updated.count else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try PropertyListEncoder().encode(updated).write(to: file, options: .atomic)
        items = updated
        refresh(enabled: active, canPaste: pasteAllowed, force: true)
    }

    func refresh(enabled: Bool, canPaste: Bool = false, force: Bool = false) {
        guard force || active != enabled || canPaste != pasteAllowed || !unavailable.isEmpty else { return }
        active = enabled
        pasteAllowed = canPaste
        for ref in registered.values { UnregisterEventHotKey(ref) }
        registered.removeAll()
        var conflicts = Set<UUID>()
        if enabled {
            for (index, item) in items.enumerated() where item.enabled && (item.shortcutID != nil || canPaste) {
                let id = UInt32(index + 3)
                var ref: EventHotKeyRef?
                guard item.hasContent, item.problem(in: items) == nil,
                      RegisterEventHotKey(UInt32(item.keyCode), item.carbonFlags,
                        EventHotKeyID(signature: 0x43505348, id: id), GetApplicationEventTarget(), 0, &ref) == noErr,
                      let ref else {
                    conflicts.insert(item.id)
                    continue
                }
                registered[id] = ref
            }
        }
        if unavailable != conflicts { unavailable = conflicts }
    }

    func action(for id: UInt32) -> ShelfAction? {
        guard registered[id] != nil else { return nil }
        return items[Int(id) - 3]
    }

    deinit { for ref in registered.values { UnregisterEventHotKey(ref) } }
}

struct AppleShortcut: Identifiable, Equatable {
    let id: UUID
    let name: String

    // Read the final " (UUID)" only. Names can contain spaces and parentheses.
    static func parse(_ output: String) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasSuffix(")"), let separator = line.range(of: " (", options: .backwards),
                  let id = UUID(uuidString: String(line[separator.upperBound...].dropLast())) else { return nil }
            return Self(id: id, name: String(line[..<separator.lowerBound]))
        }
    }

    static func list() async throws -> [Self] {
        let data = try await invoke(["list", "--show-identifiers"])
        let items = parse(String(decoding: data, as: UTF8.self))
        if !data.isEmpty && items.isEmpty { throw CocoaError(.fileReadCorruptFile) }
        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func run(_ id: UUID) async throws {
        _ = try await invoke(["run", id.uuidString])
    }

    private static func invoke(_ arguments: [String]) async throws -> Data {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let output = arguments.first == "list" ? Pipe() : nil
            if let output { process.standardOutput = output }
            else { process.standardOutput = FileHandle.nullDevice }
            try process.run()
            let data = output?.fileHandleForReading.readDataToEndOfFile() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
            return data
        }.value
    }
}
