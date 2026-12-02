import AppKit
import Carbon

enum PathShortcut: UInt32, CaseIterable {
    case copy = 1, edit

    var label: String {
        switch self {
        case .copy: return NSLocalizedString("Copy Paths", comment: "")
        case .edit: return NSLocalizedString("Edit Path", comment: "")
        }
    }

    fileprivate var defaultsKey: String { self == .copy ? "copyShortcut" : "editShortcut" }
    fileprivate var fallback: ShortcutChoice {
        ShortcutChoice(code: self == .copy ? kVK_ANSI_C : kVK_ANSI_E, modifiers: controlKey | optionKey | cmdKey)
    }
}

private struct ShortcutChoice: Equatable {
    var code: Int // -1 means Off
    var modifiers: Int

    static let modifiersMenu = [
        (controlKey | optionKey | cmdKey, "⌃⌥⌘"), (controlKey | optionKey, "⌃⌥"),
        (controlKey | cmdKey, "⌃⌘"), (optionKey | cmdKey, "⌥⌘"),
        (shiftKey | cmdKey, "⇧⌘"), (controlKey | shiftKey, "⌃⇧"),
        (controlKey | shiftKey | cmdKey, "⌃⇧⌘"), (shiftKey | optionKey | cmdKey, "⌥⇧⌘")
    ]
    static let letterCodes = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
        kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
        kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
        kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z
    ]

    // Key codes denote keyboard positions. Label them in the user's current ASCII layout.
    static func letters() -> [(Int, String)] {
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
            .map { Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue() }
        return letterCodes.enumerated().map { index, code in
            let fallback = String(UnicodeScalar(65 + index)!)
            guard let data, let bytes = CFDataGetBytePtr(data) else { return (code, fallback) }
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            var dead: UInt32 = 0
            var length = 0
            var output = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                        &dead, output.count, &length, &output)
            let label = status == noErr && length > 0 ? String(utf16CodeUnits: output, count: length).uppercased() : fallback
            return (code, label)
        }.sorted { $0.1 < $1.1 }
    }

    static func load(_ action: PathShortcut) -> Self {
        guard let dict = UserDefaults.standard.dictionary(forKey: action.defaultsKey) as? [String: Int],
              let code = dict["code"], code == -1 || letterCodes.contains(code),
              let mods = dict["modifiers"], modifiersMenu.contains(where: { $0.0 == mods }) else { return action.fallback }
        return Self(code: code, modifiers: mods)
    }
}

final class KeyboardShortcuts {
    private let signature: OSType = 0x46504272 // FPBr
    private var handler: EventHandlerRef?
    private var active = false
    private var registered = [EventHotKeyRef]()
    var onAction: ((PathShortcut) -> Void)?
    var onConflict: ((Bool) -> Void)?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<KeyboardShortcuts>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, owner.active, id.signature == owner.signature,
                  let action = PathShortcut(rawValue: id.id) else { return OSStatus(eventNotHandledErr) }
            owner.onAction?(action)
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }

    private func unregister() {
        for ref in registered { UnregisterEventHotKey(ref) }
        registered.removeAll()
    }

    private func register(_ choice: ShortcutChoice, for action: PathShortcut) -> Bool {
        guard choice.code >= 0 else { return true }
        guard handler != nil else { return false }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: action.rawValue)
        let status = RegisterEventHotKey(UInt32(choice.code), UInt32(choice.modifiers), id,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { return false }
        registered.append(ref)
        return true
    }

    func setAvailable(_ value: Bool) {
        guard active != value else { return }
        active = value
        unregister()
        if value {
            let results = PathShortcut.allCases.map { register(.load($0), for: $0) }
            onConflict?(results.contains(false))
        }
    }

    func configure() {
        setAvailable(false)
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Keyboard Shortcuts", comment: "")
        let explanation = NSLocalizedString("Shortcuts are active while the Finder path bar is ready. Choose Off to disable an action.", comment: "")
        let conflict = NSLocalizedString("A shortcut is already in use. Choose a different combination.", comment: "")
        alert.informativeText = explanation
        let allKeys = [(-1, NSLocalizedString("Off", comment: ""))] + ShortcutChoice.letters()
        func picker(_ entries: [(Int, String)], selected: Int, label: String) -> NSPopUpButton {
            let control = NSPopUpButton()
            for (tag, title) in entries {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.tag = tag
                control.menu?.addItem(item)
            }
            control.selectItem(withTag: selected)
            control.setAccessibilityLabel(label)
            return control
        }
        let modifiersTitle = NSLocalizedString("Modifiers", comment: "")
        let keyTitle = NSLocalizedString("Key", comment: "")
        var rows: [[NSView]] = [[NSView(), NSTextField(labelWithString: modifiersTitle), NSTextField(labelWithString: keyTitle)]]
        var controls = [(action: PathShortcut, mods: NSPopUpButton, key: NSPopUpButton)]()
        for action in PathShortcut.allCases {
            let choice = ShortcutChoice.load(action)
            let mods = picker(ShortcutChoice.modifiersMenu, selected: choice.modifiers, label: action.label + " " + modifiersTitle)
            let key = picker(allKeys, selected: choice.code, label: action.label + " " + keyTitle)
            rows.append([NSTextField(labelWithString: action.label), mods, key])
            controls.append((action, mods, key))
        }
        let grid = NSGridView(views: rows)
        grid.rowAlignment = .firstBaseline
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.addButton(withTitle: NSLocalizedString("Save", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            let choices = controls.map { ShortcutChoice(code: $0.key.selectedTag(), modifiers: $0.mods.selectedTag()) }
            let duplicate = choices[0].code >= 0 && choices[0] == choices[1]
            let available = !duplicate && zip(controls, choices).allSatisfy { register($1, for: $0.action) }
            unregister()
            guard available else { alert.informativeText = conflict; continue }
            for (control, choice) in zip(controls, choices) {
                UserDefaults.standard.set(["code": choice.code, "modifiers": choice.modifiers], forKey: control.action.defaultsKey)
            }
            onConflict?(false)
            break
        }
    }
}
