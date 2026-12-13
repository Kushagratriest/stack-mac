import Cocoa
import SwiftUI
import WebKit
import UserNotifications
import Carbon

/// A system-wide shortcut (Carbon hot keys need no Accessibility permission).
final class HotKey {
    private var ref: EventHotKeyRef?
    private static var actions: [UInt32: () -> Void] = [:]
    private static var installed = false
    private static var nextID: UInt32 = 1
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        if !HotKey.installed {
            HotKey.installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                DispatchQueue.main.async { HotKey.actions[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        let n = HotKey.nextID; HotKey.nextID += 1
        let id = EventHotKeyID(signature: OSType(0x5354_4B31), id: n)
        guard RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        HotKey.actions[n] = action
    }
}

/// The notch island: outline progress at rest; hover opens iPhone-style cards (timer, music),
/// ⌥Space opens quick capture, and notifications drop out as a wide pill with buttons.
