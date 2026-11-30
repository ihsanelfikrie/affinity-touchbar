import AppKit
import Foundation
import ObjectiveC

/// Safe runtime bridge to private macOS NSTouchBar & DFRFoundation symbols.
/// Supports macOS 10.12–10.13 (FunctionBar) through macOS 10.14–27 (TouchBar)
/// on both Intel (x86_64) and Apple Silicon (arm64) Macs.
enum TouchBarBridge {
    private static let dfrHandle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
        RTLD_LAZY
    )

    static var isSupported: Bool {
        let cls: AnyClass = NSTouchBar.self
        let hasPlacement = cls.responds(to: NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"))
        let hasLegacy = cls.responds(to: NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:"))
        let hasFunctionBar = cls.responds(to: NSSelectorFromString("presentSystemModalFunctionBar:systemTrayItemIdentifier:"))
        return hasPlacement || hasLegacy || hasFunctionBar
    }

    static func setSystemModalShowsCloseBox(_ shows: Bool) {
        guard let handle = dfrHandle,
              let sym = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        typealias Fn = @convention(c) (Bool) -> Void
        let fn = unsafeBitCast(sym, to: Fn.self)
        fn(shows)
    }

    static func setControlStripPresence(identifier: NSTouchBarItem.Identifier, present: Bool) {
        guard let handle = dfrHandle,
              let sym = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        typealias Fn = @convention(c) (CFString, Bool) -> Void
        let fn = unsafeBitCast(sym, to: Fn.self)
        fn(identifier.rawValue as CFString, present)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        let cls: AnyClass = NSTouchBarItem.self
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard cls.responds(to: sel), let method = class_getClassMethod(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        fn(cls, sel, item)
    }

    static func removeSystemTrayItem(_ item: NSTouchBarItem) {
        let cls: AnyClass = NSTouchBarItem.self
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        guard cls.responds(to: sel), let method = class_getClassMethod(cls, sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
        fn(cls, sel, item)
    }

    static func presentSystemModal(
        _ touchBar: NSTouchBar,
        placement: Int64,
        trayIdentifier: NSTouchBarItem.Identifier?
    ) {
        let cls: AnyClass = NSTouchBar.self
        let selWithPlacement = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        if cls.responds(to: selWithPlacement), let method = class_getClassMethod(cls, selWithPlacement) {
            typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString?) -> Void
            let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
            fn(cls, selWithPlacement, touchBar, placement, trayIdentifier?.rawValue as NSString?)
            return
        }

        for fallback in ["presentSystemModalTouchBar:systemTrayItemIdentifier:", "presentSystemModalFunctionBar:systemTrayItemIdentifier:"] {
            let sel = NSSelectorFromString(fallback)
            if cls.responds(to: sel), let method = class_getClassMethod(cls, sel) {
                typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar, NSString?) -> Void
                let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
                fn(cls, sel, touchBar, trayIdentifier?.rawValue as NSString?)
                return
            }
        }
    }

    static func dismissSystemModal(_ touchBar: NSTouchBar) {
        let cls: AnyClass = NSTouchBar.self
        for name in ["dismissSystemModalTouchBar:", "dismissSystemModalFunctionBar:"] {
            let sel = NSSelectorFromString(name)
            if cls.responds(to: sel), let method = class_getClassMethod(cls, sel) {
                typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
                let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
                fn(cls, sel, touchBar)
                return
            }
        }
    }

    static func minimizeSystemModal(_ touchBar: NSTouchBar) {
        let cls: AnyClass = NSTouchBar.self
        for name in ["minimizeSystemModalTouchBar:", "minimizeSystemModalFunctionBar:"] {
            let sel = NSSelectorFromString(name)
            if cls.responds(to: sel), let method = class_getClassMethod(cls, sel) {
                typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
                let fn = unsafeBitCast(method_getImplementation(method), to: Fn.self)
                fn(cls, sel, touchBar)
                return
            }
        }
    }
}
