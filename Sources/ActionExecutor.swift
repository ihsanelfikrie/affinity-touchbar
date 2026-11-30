import AppKit
import ApplicationServices
import Foundation

/// Executes Affinity actions using hybrid CGEvent keystrokes, Accessibility (AXUIElement) menus,
/// debounced 2-digit opacity bursts, and multi-step typography sequences.
final class ActionExecutor {
    private let hud: HUDOverlayController
    private let axQueue = DispatchQueue(label: "com.ihsanelfikrie.AffinityTouchBar.ax", qos: .userInteractive)
    private var menuCache: [pid_t: [String: [String]]] = [:]

    private var lastBrushEventTime: CFTimeInterval = 0
    private var queuedBrushSteps: Int = 0
    private var brushFlushScheduled = false

    private var lastFontEventTime: CFTimeInterval = 0
    private var queuedFontSteps: Int = 0
    private var queuedFontFine = false
    private var fontFlushScheduled = false

    // Opacity debouncing & Affinity 2-digit buffer isolation (520ms cooldown prevents 9 -> 8 merging into 98%)
    private var opacityDebounceWork: DispatchWorkItem?
    private var opacityCooldownWork: DispatchWorkItem?
    private var pendingOpacityTarget: Int?
    private var lastOpacityBurstTime: CFTimeInterval = 0

    private var hasPromptedAccessibility = false

    init(hud: HUDOverlayController) {
        self.hud = hud
    }

    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    static var isPostEventGranted: Bool {
        CGPreflightPostEventAccess()
    }

    static func promptAccessibilityIfNeeded() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func invalidateMenuCache(for pid: pid_t? = nil) {
        axQueue.async { [weak self] in
            if let pid {
                self?.menuCache.removeValue(forKey: pid)
            } else {
                self?.menuCache.removeAll()
            }
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func ensureAccessibilityOrNotify() -> Bool {
        if Self.isAccessibilityGranted { return true }
        hud.show(text: "Perlu izin Accessibility (cek menu bar)", symbolName: "lock.shield")
        if !hasPromptedAccessibility {
            hasPromptedAccessibility = true
            Self.promptAccessibilityIfNeeded()
        }
        return false
    }

    private func ensureKeystrokeAccessOrNotify() -> Bool {
        if Self.isAccessibilityGranted || Self.isPostEventGranted { return true }
        return ensureAccessibilityOrNotify()
    }

    func execute(_ action: AffinityAction, targetPID: pid_t?, symbolHint: String? = nil) {
        guard let pid = targetPID else {
            hud.show(text: action.hudLabel ?? "Buka Affinity untuk eksekusi", symbolName: symbolHint ?? "info.circle")
            return
        }

        switch action.type {
        case .keystroke:
            guard ensureKeystrokeAccessOrNotify() else { return }
            if let key = action.key {
                postKeystroke(key: key, modifiers: action.modifiers ?? [])
                if let label = action.hudLabel { hud.show(text: label, symbolName: symbolHint) }
            }

        case .menu:
            guard ensureAccessibilityOrNotify() else { return }
            let paths = action.menuPaths ?? []
            let fallbacks = action.fallbackTitles ?? []
            let label = action.hudLabel
            axQueue.async { [weak self] in
                guard let self else { return }
                let ok = self.triggerMenu(paths: paths, fallbackTitles: fallbacks, pid: pid)
                if ok {
                    if let label { self.hud.show(text: label, symbolName: symbolHint) }
                } else {
                    self.hud.show(text: "Menu tidak tersedia di mode ini", symbolName: "exclamationmark.triangle")
                }
            }

        case .menuOrKey:
            guard ensureKeystrokeAccessOrNotify() else { return }
            let paths = action.menuPaths ?? []
            let fallbacks = action.fallbackTitles ?? []
            let fallbackKey = action.key
            let fallbackMods = action.modifiers ?? []
            let label = action.hudLabel
            axQueue.async { [weak self] in
                guard let self else { return }
                let ok = Self.isAccessibilityGranted
                    ? self.triggerMenu(paths: paths, fallbackTitles: fallbacks, pid: pid)
                    : false
                if !ok, let key = fallbackKey {
                    DispatchQueue.main.async {
                        self.postKeystroke(key: key, modifiers: fallbackMods)
                    }
                }
                if let label { self.hud.show(text: label, symbolName: symbolHint) }
            }

        case .sequence:
            guard ensureKeystrokeAccessOrNotify() else { return }
            let steps = action.steps ?? []
            let delayUs = useconds_t(max(20, action.stepDelayMs ?? 45)) * 1000
            if let label = action.hudLabel { hud.show(text: label, symbolName: symbolHint) }
            axQueue.async { [weak self] in
                guard let self else { return }
                for (idx, step) in steps.enumerated() {
                    if idx > 0 { usleep(delayUs) }
                    self.executeStepSynchronouslyOnAxQueue(step, targetPID: pid)
                }
            }

        case .url:
            if let urlStr = action.url, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
                if let label = action.hudLabel { hud.show(text: label, symbolName: symbolHint) }
            }

        case .shellScript:
            if let cmd = action.command, !cmd.isEmpty {
                runShellCommand(cmd)
                if let label = action.hudLabel { hud.show(text: label, symbolName: symbolHint) }
            }

        case .createArtboard:
            guard ensureKeystrokeAccessOrNotify() else { return }
            let spec = action.artboard ?? ArtboardSpec(width: 1080, height: 1350, slides: 1, gap: 100, target: "currentDoc", carouselMode: "seamless")
            createArtboard(spec, hudLabel: action.hudLabel, pid: pid, symbolHint: symbolHint ?? "rectangle.badge.plus")
        }
    }

    func testActionFromDashboard(_ action: AffinityAction, targetPID: pid_t?, symbolHint: String? = nil) {
        guard let pid = targetPID,
              let app = NSRunningApplication(processIdentifier: pid) else {
            hud.show(text: "Buka Affinity terlebih dahulu untuk mengetes aksi", symbolName: "exclamationmark.triangle")
            return
        }
        app.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.execute(action, targetPID: pid, symbolHint: symbolHint)
        }
    }

    static func buildArtboardPDFData(spec: ArtboardSpec) -> Data {
        let w = CGFloat(max(16, min(16000, spec.width)))
        let h = CGFloat(max(16, min(16000, spec.height)))
        let slides = spec.resolvedSlides
        let isSeamless = slides > 1 && spec.resolvedCarouselMode == "seamless"
        let gap = CGFloat(spec.resolvedGap)
        let totalW: CGFloat = isSeamless ? (w * CGFloat(slides)) : (w * CGFloat(slides) + gap * CGFloat(max(0, slides - 1)))

        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: totalW, height: h)
        if let consumer = CGDataConsumer(data: pdfData as CFMutableData),
           let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            if isSeamless || slides <= 1 {
                ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: h))
            } else {
                for i in 0..<slides {
                    let x = CGFloat(i) * (w + gap)
                    ctx.fill(CGRect(x: x, y: 0, width: w, height: h))
                }
            }
            ctx.endPDFPage()
            ctx.closePDF()
        }
        return pdfData as Data
    }

    private func createArtboard(_ spec: ArtboardSpec, hudLabel: String?, pid: pid_t, symbolHint: String?, showHUD: Bool = true) {
        let isNewDoc = (spec.resolvedTarget == "newDoc")
        let slides = spec.resolvedSlides
        let shouldConvertSingle = (slides == 1 || spec.resolvedCarouselMode == "seamless")
        if showHUD {
            let displayLabel: String = {
                if let hudLabel, !hudLabel.isEmpty { return hudLabel }
                let wInt = Int(spec.width.rounded())
                let hInt = Int(spec.height.rounded())
                return slides > 1 ? "Carousel \(slides)× \(wInt)×\(hInt)" : "Artboard \(wInt)×\(hInt)"
            }()
            hud.show(text: displayLabel, symbolName: symbolHint)
        }

        let pdfData = Self.buildArtboardPDFData(spec: spec)

        axQueue.async { [weak self] in
            guard let self else { return }
            self.runArtboardSequenceOnAxQueue(
                pdfData: pdfData,
                isNewDoc: isNewDoc,
                shouldConvertSingle: shouldConvertSingle,
                pid: pid
            )
        }
    }

    private func runArtboardSequenceOnAxQueue(
        pdfData: Data,
        isNewDoc: Bool,
        shouldConvertSingle: Bool,
        pid: pid_t
    ) {
        let pb = NSPasteboard.general
        var savedItems: [[(NSPasteboard.PasteboardType, Data)]] = []
        var expectedChangeCount = 0

        DispatchQueue.main.sync {
            savedItems = (pb.pasteboardItems ?? []).map { item in
                item.types.compactMap { t in
                    guard let d = item.data(forType: t) else { return nil }
                    return (t, d)
                }
            }
            pb.clearContents()
            pb.setData(pdfData, forType: .pdf)
            expectedChangeCount = pb.changeCount
        }

        usleep(80_000)

        var pasted = false
        if isNewDoc {
            pasted = Self.isAccessibilityGranted && triggerMenu(
                paths: [["File", "New from Clipboard"]],
                fallbackTitles: ["New from Clipboard"],
                pid: pid
            )
            if !pasted {
                DispatchQueue.main.sync {
                    self.postKeystroke(key: "n", modifiers: ["cmd", "opt", "shift"])
                }
            }
            usleep(420_000)
        } else {
            // Deselect active Artboard/Layer first so the pasted Artboard lands at top-level rather than nested inside a selected Artboard
            if Self.isAccessibilityGranted {
                _ = triggerMenu(
                    paths: [["Edit", "Deselect"], ["Layer", "Select", "Deselect Layers"]],
                    fallbackTitles: ["Deselect Layers", "Deselect"],
                    pid: pid
                )
                usleep(45_000)
            }
            pasted = Self.isAccessibilityGranted && triggerMenu(
                paths: [["Edit", "Paste", "Paste"], ["Edit", "Paste"]],
                fallbackTitles: [],
                pid: pid
            )
            if !pasted {
                DispatchQueue.main.sync {
                    self.postKeystroke(key: "v", modifiers: ["cmd"])
                }
            }
            usleep(260_000)
        }

        if shouldConvertSingle && Self.isAccessibilityGranted {
            _ = triggerMenu(
                paths: [["Vector", "Convert Object to Artboard"], ["Layer", "Convert Object to Artboard"]],
                fallbackTitles: ["Convert Object to Artboard"],
                pid: pid
            )
            usleep(120_000)
        }

        usleep(140_000)
        DispatchQueue.main.async {
            if pb.changeCount == expectedChangeCount && !savedItems.isEmpty {
                pb.clearContents()
                let restored: [NSPasteboardItem] = savedItems.map { pairs in
                    let item = NSPasteboardItem()
                    for (t, d) in pairs { item.setData(d, forType: t) }
                    return item
                }
                pb.writeObjects(restored)
            }
        }
    }

    private func executeStepSynchronouslyOnAxQueue(_ step: AffinityAction, targetPID: pid_t) {
        switch step.type {
        case .keystroke:
            if let key = step.key {
                DispatchQueue.main.sync {
                    self.postKeystroke(key: key, modifiers: step.modifiers ?? [])
                }
            }
        case .menu:
            let paths = step.menuPaths ?? []
            let fallbacks = step.fallbackTitles ?? []
            if Self.isAccessibilityGranted {
                _ = triggerMenu(paths: paths, fallbackTitles: fallbacks, pid: targetPID)
            }
        case .menuOrKey:
            let paths = step.menuPaths ?? []
            let fallbacks = step.fallbackTitles ?? []
            let ok = Self.isAccessibilityGranted
                ? triggerMenu(paths: paths, fallbackTitles: fallbacks, pid: targetPID)
                : false
            if !ok, let key = step.key {
                DispatchQueue.main.sync {
                    self.postKeystroke(key: key, modifiers: step.modifiers ?? [])
                }
            }
        case .createArtboard:
            let spec = step.artboard ?? ArtboardSpec(width: 1080, height: 1350, slides: 1, gap: 100, target: "currentDoc", carouselMode: "seamless")
            runArtboardSequenceOnAxQueue(
                pdfData: Self.buildArtboardPDFData(spec: spec),
                isNewDoc: spec.resolvedTarget == "newDoc",
                shouldConvertSingle: spec.resolvedSlides == 1 || spec.resolvedCarouselMode == "seamless",
                pid: targetPID
            )
        case .url:
            if let urlStr = step.url, let url = URL(string: urlStr) {
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(url)
                }
            }
        case .shellScript:
            if let cmd = step.command, !cmd.isEmpty {
                runShellCommand(cmd)
            }
        case .sequence:
            break
        }
    }

    // MARK: - Brush Size & Font Size Scrubbers

    func stepBrushSize(steps: Int, targetPID: pid_t?) {
        guard steps != 0 else { return }
        guard targetPID != nil else {
            hud.show(text: steps > 0 ? "Preview: Brush Size +" : "Preview: Brush Size -", symbolName: "paintbrush.pointed")
            return
        }
        guard ensureKeystrokeAccessOrNotify() else { return }

        queuedBrushSteps += steps
        let now = CACurrentMediaTime()
        let elapsed = now - lastBrushEventTime
        if elapsed >= 0.016 {
            flushBrushSteps()
        } else if !brushFlushScheduled {
            brushFlushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.016 - elapsed)) { [weak self] in
                self?.brushFlushScheduled = false
                self?.flushBrushSteps()
            }
        }
    }

    private func flushBrushSteps() {
        let delta = queuedBrushSteps
        queuedBrushSteps = 0
        guard delta != 0 else { return }
        lastBrushEventTime = CACurrentMediaTime()

        let key = delta > 0 ? "]" : "["
        let count = min(abs(delta), 3)
        for _ in 0..<count {
            postKeystroke(key: key, modifiers: [])
        }
        hud.show(text: delta > 0 ? "Brush Size +" : "Brush Size -", symbolName: "paintbrush.pointed")
    }

    func stepFontSize(steps: Int, fine: Bool = false, targetPID: pid_t?) {
        guard steps != 0 else { return }
        guard targetPID != nil else {
            hud.show(text: steps > 0 ? "Preview: Font Bigger" : "Preview: Font Smaller", symbolName: "textformat.size")
            return
        }
        guard ensureKeystrokeAccessOrNotify() else { return }

        queuedFontSteps += steps
        queuedFontFine = fine
        let now = CACurrentMediaTime()
        let elapsed = now - lastFontEventTime
        if elapsed >= 0.022 {
            flushFontSteps()
        } else if !fontFlushScheduled {
            fontFlushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.022 - elapsed)) { [weak self] in
                self?.fontFlushScheduled = false
                self?.flushFontSteps()
            }
        }
    }

    private func flushFontSteps() {
        let delta = queuedFontSteps
        let fine = queuedFontFine
        queuedFontSteps = 0
        queuedFontFine = false
        guard delta != 0 else { return }
        lastFontEventTime = CACurrentMediaTime()

        // Affinity menu verified: Text > Size > Bigger [Cmd+Shift+.] / Smaller [Cmd+Shift+,]
        // Precise Bigger/Smaller adds Option modifier
        let key = delta > 0 ? "." : ","
        let mods = fine ? ["cmd", "opt", "shift"] : ["cmd", "shift"]
        let count = min(abs(delta), 3)
        for _ in 0..<count {
            postKeystroke(key: key, modifiers: mods)
        }
        let label = fine
            ? (delta > 0 ? "Font +1pt" : "Font -1pt")
            : (delta > 0 ? "Font Bigger" : "Font Smaller")
        hud.show(text: label, symbolName: "textformat.size")
    }

    // MARK: - Golden Ratio (1.618) Quick Typography Shortcuts

    func triggerGoldenRatioScaleUp(targetPID: pid_t?) {
        let step = AffinityAction(type: .keystroke, key: ".", modifiers: ["cmd", "shift"])
        let steps = Array(repeating: step, count: 8)
        let seq = AffinityAction(type: .sequence, hudLabel: "Font * 1.618 (Golden Ratio)", steps: steps, stepDelayMs: 22)
        execute(seq, targetPID: targetPID, symbolHint: "arrow.up.right")
    }

    func triggerGoldenRatioScaleDown(targetPID: pid_t?) {
        let step = AffinityAction(type: .keystroke, key: ",", modifiers: ["cmd", "shift"])
        let steps = Array(repeating: step, count: 8)
        let seq = AffinityAction(type: .sequence, hudLabel: "Font / 1.618 (Golden Ratio)", steps: steps, stepDelayMs: 22)
        execute(seq, targetPID: targetPID, symbolHint: "arrow.down.right")
    }

    func triggerDuplicateGoldenRatioDown(targetPID: pid_t?) {
        let dup = AffinityAction(type: .keystroke, key: "j", modifiers: ["cmd"])
        let step = AffinityAction(type: .keystroke, key: ",", modifiers: ["cmd", "shift"])
        let seq = AffinityAction(type: .sequence, hudLabel: "Duplikat Font / 1.618", steps: [dup] + Array(repeating: step, count: 8), stepDelayMs: 28)
        execute(seq, targetPID: targetPID, symbolHint: "plus.square.on.square")
    }

    // MARK: - Exact 1–100% Opacity & Flow (Buffer-Safe 2-Digit Bursts)

    func setOpacityPercent(_ percent: Int, targetPID: pid_t?, commitNow: Bool) {
        let clamped = max(1, min(100, percent))
        guard targetPID != nil else {
            hud.show(text: "Preview: Opacity \(clamped)%", symbolName: "circle.lefthalf.filled")
            return
        }
        guard ensureKeystrokeAccessOrNotify() else { return }

        hud.show(text: "Opacity \(clamped)%", symbolName: "circle.lefthalf.filled")
        pendingOpacityTarget = clamped
        opacityDebounceWork?.cancel()
        opacityCooldownWork?.cancel()

        if commitNow {
            scheduleOpacityBurstWithCooldown()
        } else {
            let work = DispatchWorkItem { [weak self] in
                self?.scheduleOpacityBurstWithCooldown()
            }
            opacityDebounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    private func scheduleOpacityBurstWithCooldown() {
        opacityCooldownWork?.cancel()
        let now = CACurrentMediaTime()
        let elapsed = now - lastOpacityBurstTime
        let minCooldown: CFTimeInterval = 0.52
        if elapsed >= minCooldown {
            flushPendingOpacityBurst()
        } else {
            let wait = minCooldown - elapsed
            let work = DispatchWorkItem { [weak self] in
                self?.flushPendingOpacityBurst()
            }
            opacityCooldownWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
        }
    }

    private func flushPendingOpacityBurst() {
        guard let target = pendingOpacityTarget else { return }
        pendingOpacityTarget = nil
        lastOpacityBurstTime = CACurrentMediaTime()

        if target >= 100 {
            postKeystroke(key: "0", modifiers: [])
            return
        }
        // Always send 2 digits (e.g., 05 for 5%, 50 for 50%) so Affinity locks exact % immediately
        let tens = target / 10
        let ones = target % 10
        postKeystroke(key: "\(tens)", modifiers: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { [weak self] in
            self?.postKeystroke(key: "\(ones)", modifiers: [])
        }
    }

    func setFlowPercent(_ percent: Int, targetPID: pid_t?) {
        let clamped = max(10, min(100, (percent / 10) * 10))
        guard targetPID != nil else {
            hud.show(text: "Preview: Flow \(clamped)%", symbolName: "drop.halffull")
            return
        }
        guard ensureKeystrokeAccessOrNotify() else { return }
        let key = clamped == 100 ? "0" : "\(clamped / 10)"
        postKeystroke(key: key, modifiers: ["shift"])
        hud.show(text: "Flow \(clamped)%", symbolName: "drop.halffull")
    }

    // MARK: - Keystroke Engine

    private func postKeystroke(key: String, modifiers: [String]) {
        guard let keyCode = virtualKeyCode(for: key.lowercased()) else { return }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        var flags: CGEventFlags = []
        for m in modifiers.map({ $0.lowercased() }) {
            switch m {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: break
            }
        }

        if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
           let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    private func virtualKeyCode(for key: String) -> CGKeyCode? {
        let map: [String: CGKeyCode] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06,
            "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E,
            "r": 0x0F, "y": 0x10, "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15,
            "6": 0x16, "5": 0x17, "=": 0x18, "+": 0x18, "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C,
            "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22, "p": 0x23,
            "return": 0x24, "enter": 0x24, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28,
            ";": 0x29, "\\": 0x2A, ",": 0x2B, "<": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E,
            ".": 0x2F, ">": 0x2F, "tab": 0x30, "space": 0x31, "`": 0x32,
            "delete": 0x33, "backspace": 0x33, "escape": 0x35, "esc": 0x35,
            "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61,
            "f7": 0x62, "f8": 0x64, "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
            "home": 0x73, "pageup": 0x74, "forwarddelete": 0x75, "end": 0x77, "pagedown": 0x79,
            "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E
        ]
        return map[key]
    }

    // MARK: - Accessibility Menu Engine (Runs on axQueue)

    private func triggerMenu(paths: [[String]], fallbackTitles: [String], pid: pid_t) -> Bool {
        let appEl = AXUIElementCreateApplication(pid)
        var menuBarObj: AnyObject?
        guard AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute as CFString, &menuBarObj) == .success,
              let menuBarObj else {
            return false
        }
        let menuBar = menuBarObj as! AXUIElement

        let cacheKey = (paths.first ?? fallbackTitles).joined(separator: ">")
        if let cachedPath = menuCache[pid]?[cacheKey],
           let item = findMenuItem(in: menuBar, path: cachedPath) {
            if isMenuItemSubmenuParent(item) == false {
                return pressMenuItem(item)
            }
        }

        for path in paths {
            if let item = findMenuItem(in: menuBar, path: path), !isMenuItemSubmenuParent(item) {
                menuCache[pid, default: [:]][cacheKey] = path
                return pressMenuItem(item)
            }
        }

        if !fallbackTitles.isEmpty {
            if let (resolvedPath, item) = searchMenuItemByTitle(in: menuBar, targets: fallbackTitles, depth: 0, maxDepth: 3, currentPath: []) {
                menuCache[pid, default: [:]][cacheKey] = resolvedPath
                return pressMenuItem(item)
            }
        }

        return false
    }

    private func isMenuItemSubmenuParent(_ item: AXUIElement) -> Bool {
        axChildren(of: item).contains { axRole(of: $0) == (kAXMenuRole as String) }
    }

    private func pressMenuItem(_ item: AXUIElement) -> Bool {
        var enabledObj: AnyObject?
        if AXUIElementCopyAttributeValue(item, kAXEnabledAttribute as CFString, &enabledObj) == .success,
           let enabled = enabledObj as? Bool, !enabled {
            return false
        }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    private func findMenuItem(in root: AXUIElement, path: [String]) -> AXUIElement? {
        var current: AXUIElement = root
        for (idx, step) in path.enumerated() {
            let children = axChildren(of: current)
            guard let matched = children.first(where: { titlesMatch(axTitle(of: $0), step) }) else {
                return nil
            }
            if idx == path.count - 1 {
                return matched
            }
            let subChildren = axChildren(of: matched)
            if let submenu = subChildren.first(where: { axRole(of: $0) == (kAXMenuRole as String) }) {
                current = submenu
            } else {
                current = matched
            }
        }
        return nil
    }

    private func searchMenuItemByTitle(
        in container: AXUIElement,
        targets: [String],
        depth: Int,
        maxDepth: Int,
        currentPath: [String]
    ) -> ([String], AXUIElement)? {
        guard depth <= maxDepth else { return nil }
        let skipMenus: Set<String> = ["apple", "services", "open recent", "help"]
        let children = axChildren(of: container)
        for child in children {
            let title = axTitle(of: child)
            let normalized = normalizeMenuTitle(title)
            if skipMenus.contains(normalized) { continue }

            let nextPath = title.isEmpty ? currentPath : (currentPath + [title])
            if !title.isEmpty, targets.contains(where: { titlesMatch(title, $0) }) {
                let sub = axChildren(of: child).first(where: { axRole(of: $0) == (kAXMenuRole as String) })
                if sub == nil {
                    return (nextPath, child)
                }
            }
            let subChildren = axChildren(of: child)
            if let submenu = subChildren.first(where: { axRole(of: $0) == (kAXMenuRole as String) }) {
                if let found = searchMenuItemByTitle(in: submenu, targets: targets, depth: depth + 1, maxDepth: maxDepth, currentPath: nextPath) {
                    return found
                }
            }
        }
        return nil
    }

    private func axChildren(of element: AXUIElement) -> [AXUIElement] {
        var val: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &val) == .success,
              let list = val as? [AXUIElement] else {
            return []
        }
        return list
    }

    private func axTitle(of element: AXUIElement) -> String {
        var val: AnyObject?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &val) == .success,
           let s = val as? String {
            return s
        }
        return ""
    }

    private func axRole(of element: AXUIElement) -> String {
        var val: AnyObject?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &val) == .success,
           let s = val as? String {
            return s
        }
        return ""
    }

    private func titlesMatch(_ lhs: String, _ rhs: String) -> Bool {
        normalizeMenuTitle(lhs) == normalizeMenuTitle(rhs)
    }

    private func normalizeMenuTitle(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "...", with: "")
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "centre", with: "center")
            .replacingOccurrences(of: "colour", with: "color")
            .replacingOccurrences(of: "rasterise", with: "rasterize")
    }

    private func runShellCommand(_ cmd: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", cmd]
            try? proc.run()
        }
    }
}
