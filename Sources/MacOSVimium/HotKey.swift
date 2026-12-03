import AppKit
import Carbon.HIToolbox

/// A global shortcut registered with Carbon's hot-key API. Unlike an event tap
/// this needs no Input Monitoring permission and does not swallow keystrokes.
struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: UInt   // NSEvent.ModifierFlags.rawValue

    static let defaultClick = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue)
    static let defaultScroll = KeyCombo(keyCode: UInt32(kVK_ANSI_J), modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue)

    var carbonModifiers: UInt32 {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        return carbon
    }

    var displayString: String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var parts = ""
        if flags.contains(.control) { parts += "⌃" }
        if flags.contains(.option) { parts += "⌥" }
        if flags.contains(.shift) { parts += "⇧" }
        if flags.contains(.command) { parts += "⌘" }
        return parts + KeyCombo.keyName(for: keyCode)
    }

    static func keyName(for keyCode: UInt32) -> String {
        let map: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Escape: "Esc",
            kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→",
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "Home", kVK_End: "End",
            kVK_PageUp: "PgUp", kVK_PageDown: "PgDn", kVK_F1: "F1", kVK_F2: "F2",
            kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = map[Int(keyCode)] { return name }
        // Fall back to the character the key produces on the current layout.
        if let source = CGEventSource(stateID: .hidSystemState),
           let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true),
           let characters = event.copiesOfKeyEvent() {
            return characters.uppercased()
        }
        return "key\(keyCode)"
    }
}

extension CGEvent {
    /// `characters` is not exposed to Swift; go through the unicode string field.
    func copiesOfKeyEvent() -> String? {
        var length: Int = 0
        var buffer = [UniChar](repeating: 0, count: 4)
        keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &buffer)
        guard length > 0 else { return nil }
        return String(utf16CodeUnits: buffer, count: length)
    }
}

final class HotKey {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var installed = false

    private var hotKeyRef: EventHotKeyRef?
    private let id: UInt32

    init?(_ combo: KeyCombo, action: @escaping () -> Void) {
        HotKey.installHandlerIfNeeded()
        let id = HotKey.nextID
        HotKey.nextID += 1
        self.id = id

        var eventHotKey: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F50524F), id: id)  // 'OPRO'
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &eventHotKey
        )
        guard status == noErr, let eventHotKey else { return nil }
        hotKeyRef = eventHotKey
        HotKey.handlers[id] = action
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        HotKey.handlers[id] = nil
    }

    private static func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if let handler = HotKey.handlers[hotKeyID.id] {
                DispatchQueue.main.async { handler() }
            }
            return noErr
        }, 1, &eventType, nil, nil)
    }
}
