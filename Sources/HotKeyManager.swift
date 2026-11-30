import Carbon
import Foundation

/// Registers system-wide Carbon hotkeys ONLY while Affinity is the active frontmost application,
/// enabling instant Golden Ratio (1.618) typography scaling and font-size shortcuts without affecting other apps.
final class HotKeyManager {
    enum HotKeyID: UInt32 {
        case goldenScaleUp = 1    // Ctrl + Opt + Up
        case goldenScaleDown = 2  // Ctrl + Opt + Down
        case duplicateGolden = 3  // Ctrl + Opt + D
        case fontStepUp = 4       // Ctrl + Opt + Right
        case fontStepDown = 5     // Ctrl + Opt + Left
    }

    var onHotKey: ((HotKeyID) -> Void)?

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var isRegistered = false
    private let signature: OSType = 0x41465442 // 'AFTB'

    init() {
        installEventHandler()
    }

    deinit {
        unregisterAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

    func setActive(_ active: Bool) {
        if active && !isRegistered {
            registerAll()
        } else if !active && isRegistered {
            unregisterAll()
        }
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return noErr }
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr, let kind = HotKeyID(rawValue: hkID.id) else { return noErr }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onHotKey?(kind)
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &handlerRef
        )
    }

    private func registerAll() {
        let mods = UInt32(controlKey | optionKey)
        let specs: [(HotKeyID, UInt32)] = [
            (.goldenScaleUp, UInt32(kVK_UpArrow)),
            (.goldenScaleDown, UInt32(kVK_DownArrow)),
            (.duplicateGolden, UInt32(kVK_ANSI_D)),
            (.fontStepUp, UInt32(kVK_RightArrow)),
            (.fontStepDown, UInt32(kVK_LeftArrow))
        ]
        for (kind, vk) in specs {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: kind.rawValue)
            if RegisterEventHotKey(vk, mods, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeyRefs.append(ref)
            }
        }
        isRegistered = true
    }

    private func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        isRegistered = false
    }
}
