import AppKit
import Carbon.HIToolbox

struct KeyCombo: Codable, Equatable {
    let code: UInt16
    let key: String
    private let modifiers: UInt

    static let mask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    init(_ code: Int, _ key: String, _ flags: NSEvent.ModifierFlags = .command) {
        self.code = UInt16(code)
        self.key = key
        modifiers = flags.rawValue
    }

    private static let symbols = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_ForwardDelete: "⌦", kVK_ANSI_KeypadEnter: "⌤"
    ]

    init?(event: NSEvent) {
        let code = Int(event.keyCode)
        let key: String
        if let symbol = Self.symbols[code] {
            key = symbol
        } else if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first,
                  (NSF1FunctionKey...NSF20FunctionKey).contains(Int(scalar.value)) {
            key = "F\(Int(scalar.value) - NSF1FunctionKey + 1)"
        } else {
            guard !event.modifierFlags.contains(.function),
                  let text = event.characters(byApplyingModifiers: []), !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) else { return nil }
            key = text.uppercased()
        }
        self.init(code, key, event.modifierFlags.intersection(Self.mask))
    }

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

    func matches(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
        self.code == code && self.flags == flags
    }

    var problem: String? {
        guard !key.isEmpty, flags.isSubset(of: Self.mask), code != kVK_Escape,
              !flags.intersection([.command, .control, .option]).isEmpty else {
            return "Include Control, Option, or Command with a key."
        }
        if flags == .command && ([kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_A, kVK_ANSI_Q,
                                  kVK_ANSI_W, kVK_ANSI_V, kVK_ANSI_Comma].contains(Int(code))
            || ["A", "C", "V", "X", "Z", "W", "Q", ","].contains(key)
            || (Int(key).map { (1...9).contains($0) } ?? false)) {
            return "Choose a shortcut that keeps editing, window and numbered commands available."
        }
        if flags == [.command, .shift] && (code == kVK_ANSI_Z || key == "Z") {
            return "This shortcut is reserved for Redo."
        }
        return nil
    }
}

enum GuideCommand: String, CaseIterable {
    case history, groups, filter, previousFilter, preview, alternatePreview
    case pin, join, edit, submitEdit, readImage, delete

    var title: String {
        switch self {
        case .history: return "Clipboard History"
        case .groups: return "History by Number"
        case .filter: return "Change Filter"
        case .previousFilter: return "Previous Filter"
        case .preview, .alternatePreview: return "Preview"
        case .pin: return "Pin or Unpin"
        case .join: return "Add to Selection"
        case .edit: return "Edit"
        case .submitEdit: return "Paste Edited Clip"
        case .readImage: return "Read Text in Image"
        case .delete: return "Delete"
        }
    }

    var standard: KeyCombo {
        switch self {
        case .history: return KeyCombo(kVK_ANSI_V, "V", [.command, .shift])
        case .groups: return KeyCombo(kVK_ANSI_V, "V", [.command, .control])
        case .filter: return KeyCombo(kVK_Tab, "Tab", [])
        case .previousFilter: return KeyCombo(kVK_Tab, "Tab", .shift)
        case .preview: return KeyCombo(kVK_Space, "Space", [])
        case .alternatePreview: return KeyCombo(kVK_ANSI_Y, "Y")
        case .pin: return KeyCombo(kVK_ANSI_P, "P")
        case .join: return KeyCombo(kVK_ANSI_J, "J")
        case .edit: return KeyCombo(kVK_ANSI_E, "E")
        case .submitEdit: return KeyCombo(kVK_Return, "Return")
        case .readImage: return KeyCombo(kVK_ANSI_T, "T")
        case .delete: return KeyCombo(kVK_Delete, "Delete")
        }
    }

    func overrideForRecording(_ combo: KeyCombo) -> KeyCombo? {
        // The default history tap requires left Shift. A recorded ⇧⌘V
        // uses either Shift key and needs its own global registration.
        if self != .history && standard.matches(combo.code, combo.flags) { return nil }
        return combo
    }

    var globalID: UInt32? {
        switch self {
        case .history: return 1
        case .groups: return 2
        default: return nil
        }
    }
}

final class KeyGuide: ObservableObject {
    private let defaults: UserDefaults
    private static let storageKey = "keyGuideOverrides"
    @Published private(set) var overrides: [String: KeyCombo]
    @Published private(set) var unavailable = Set<GuideCommand>()
    private var registered: [GuideCommand: EventHotKeyRef] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        overrides = [:]
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? PropertyListDecoder().decode([String: KeyCombo].self, from: data) {
            overrides = saved.filter { name, combo in
                GuideCommand(rawValue: name) != nil && combo.problem == nil
            }
        }
    }

    subscript(command: GuideCommand) -> KeyCombo { overrides[command.rawValue] ?? command.standard }
    var usesLeftShift: Bool { overrides[GuideCommand.history.rawValue] == nil }

    func label(_ command: GuideCommand) -> String {
        command == .history && usesLeftShift ? "Left Shift + ⌘V" : self[command].label
    }

    func localCommand(for event: NSEvent, editing: Bool) -> GuideCommand? {
        let flags = event.modifierFlags.intersection(KeyCombo.mask)
        for command in GuideCommand.allCases where command.globalID == nil && (command == .submitEdit) == editing {
            let combo = self[command]
            guard flags == combo.flags else { continue }
            if overrides[command.rawValue] == nil {
                // Default letter shortcuts follow the active keyboard layout.
                if combo.key.count == 1 {
                    if event.charactersIgnoringModifiers?.uppercased() == combo.key { return command }
                    continue
                }
                if command == .submitEdit && event.keyCode == kVK_ANSI_KeypadEnter { return command }
            }
            if event.keyCode == combo.code { return command }
        }
        return nil
    }

    func conflict(_ combo: KeyCombo, except command: GuideCommand? = nil) -> String? {
        for other in GuideCommand.allCases where other != command {
            let binding = self[other]
            guard binding.flags == combo.flags else { continue }
            let isDefault = overrides[other.rawValue] == nil
            let sameLetter = isDefault && other.globalID == nil && binding.key.count == 1 && binding.key == combo.key
            let keypadSubmit = isDefault && other == .submitEdit && combo.code == kVK_ANSI_KeypadEnter
            if binding.code == combo.code || sameLetter || keypadSubmit {
                return "Already used by \(other.title)."
            }
        }
        return nil
    }

    // Called while app hotkeys are suspended for recording. Try new global
    // registrations before saving, so a failed change keeps the old binding.
    func assign(_ recording: KeyCombo?, to command: GuideCommand, actions: [ShelfAction]) -> String? {
        let override = recording.flatMap(command.overrideForRecording)
        let combo = override ?? command.standard
        if let problem = override?.problem { return problem }
        if let problem = conflict(combo, except: command) { return problem }
        if actions.contains(where: { combo.matches($0.keyCode, $0.flags) }) {
            return "Already used by a shortcut in Actions."
        }
        var updated = overrides
        updated[command.rawValue] = override
        guard let data = try? PropertyListEncoder().encode(updated) else { return "Couldn’t save this shortcut." }
        if command.globalID != nil && !(command == .history && override == nil) {
            guard register(combo, for: command) else { return "That global shortcut is unavailable. Try another." }
        }
        defaults.set(data, forKey: Self.storageKey)
        overrides = updated
        return nil
    }

    func start() {
        var failed = Set<GuideCommand>()
        for command in [GuideCommand.history, .groups] where registered[command] == nil {
            if command == .history && usesLeftShift { continue }
            if !register(self[command], for: command) { failed.insert(command) }
        }
        if failed != unavailable { unavailable = failed }
    }

    private func register(_ combo: KeyCombo, for command: GuideCommand) -> Bool {
        guard let id = command.globalID, registered[command] == nil else { return false }
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(UInt32(combo.code), combo.carbonFlags,
            EventHotKeyID(signature: 0x43505348, id: id), GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else { return false }
        registered[command] = ref
        return true
    }

    func stop() {
        for ref in registered.values { UnregisterEventHotKey(ref) }
        registered.removeAll()
    }

    deinit { stop() }
}
