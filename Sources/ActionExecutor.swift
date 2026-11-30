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
            let spec = action.artboard ?? ArtboardSpec(width: 1080, height: 1440, slides: 1, gap: 100, target: "currentDoc", carouselMode: "seamless")
            createArtboard(spec, hudLabel: action.hudLabel, pid: pid, symbolHint: symbolHint ?? "rectangle.badge.plus")

        case .createSafeArea:
            guard ensureKeystrokeAccessOrNotify() else { return }
            let spec = action.safeArea ?? SafeAreaSpec(preset: "feed34", width: 1080, height: 1440)
            createSafeArea(spec, hudLabel: action.hudLabel, pid: pid, symbolHint: symbolHint ?? "viewfinder")

        case .affinityScript:
            guard ensureKeystrokeAccessOrNotify() else { return }
            runAffinityScript(
                scriptName: action.scriptName,
                scriptCode: action.scriptCode,
                hudLabel: action.hudLabel,
                pid: pid,
                symbolHint: symbolHint ?? "list.number"
            )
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
        let isOrderedGrid = (slides > 1 && spec.resolvedCarouselMode == "grid")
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

        if isOrderedGrid, Self.isAccessibilityGranted, supportsAffinityScripting(pid: pid) {
            let js = Self.buildOrderedGridScript(spec: spec)
            axQueue.async { [weak self] in
                self?.runAffinityScriptOnAxQueue(scriptSource: js, hudLabel: nil, pid: pid, symbolHint: nil)
            }
            return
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

    private func createSafeArea(_ spec: SafeAreaSpec, hudLabel: String?, pid: pid_t, symbolHint: String?, showHUD: Bool = true) {
        if showHUD {
            let displayLabel: String = {
                if let hudLabel, !hudLabel.isEmpty { return hudLabel }
                let wInt = Int(spec.width.rounded())
                let hInt = Int(spec.height.rounded())
                return "Safe Area \(wInt)×\(hInt)"
            }()
            hud.show(text: displayLabel, symbolName: symbolHint)
        }
        if Self.isAccessibilityGranted && supportsAffinityScripting(pid: pid) {
            let js = Self.buildSafeAreaScript(spec: spec)
            let lockAfter = spec.resolvedLockLayer
            axQueue.async { [weak self] in
                guard let self else { return }
                self.runAffinityScriptOnAxQueue(scriptSource: js, hudLabel: nil, pid: pid, symbolHint: nil)
                if lockAfter {
                    usleep(80_000)
                    _ = self.triggerMenu(paths: [["Layer", "Lock"]], fallbackTitles: ["Lock"], pid: pid)
                }
            }
            return
        }
        let pdfData = Self.buildSafeAreaPDFData(spec: spec)
        axQueue.async { [weak self] in
            self?.runSafeAreaSequenceOnAxQueue(
                pdfData: pdfData,
                lockLayer: spec.resolvedLockLayer,
                pid: pid
            )
        }
    }

    private func runAffinityScript(scriptName: String?, scriptCode: String?, hudLabel: String?, pid: pid_t, symbolHint: String?) {
        let resolvedSource: String? = {
            if let code = scriptCode, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return code
            }
            if let name = scriptName {
                return Self.loadBundledScript(named: name)
            }
            return nil
        }()

        guard let source = resolvedSource else {
            hud.show(text: "Script tidak ditemukan: \(scriptName ?? "-")", symbolName: "exclamationmark.triangle")
            return
        }

        if let label = hudLabel, !label.isEmpty {
            hud.show(text: label, symbolName: symbolHint)
        }

        axQueue.async { [weak self] in
            self?.runAffinityScriptOnAxQueue(scriptSource: source, hudLabel: hudLabel, pid: pid, symbolHint: symbolHint)
        }
    }

    private func capturePasteboard() -> [[(NSPasteboard.PasteboardType, Data)]] {
        let pb = NSPasteboard.general
        return (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in
                guard let d = item.data(forType: t) else { return nil }
                return (t, d)
            }
        }
    }

    private func restorePasteboard(_ savedItems: [[(NSPasteboard.PasteboardType, Data)]], expectedChangeCount: Int) {
        DispatchQueue.main.async {
            let pb = NSPasteboard.general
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

    private func runArtboardSequenceOnAxQueue(
        pdfData: Data,
        isNewDoc: Bool,
        shouldConvertSingle: Bool,
        pid: pid_t
    ) {
        var savedItems: [[(NSPasteboard.PasteboardType, Data)]] = []
        var expectedChangeCount = 0

        DispatchQueue.main.sync {
            let pb = NSPasteboard.general
            savedItems = self.capturePasteboard()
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
        restorePasteboard(savedItems, expectedChangeCount: expectedChangeCount)
    }

    private func runSafeAreaSequenceOnAxQueue(pdfData: Data, lockLayer: Bool, pid: pid_t) {
        var savedItems: [[(NSPasteboard.PasteboardType, Data)]] = []
        var expectedChangeCount = 0

        DispatchQueue.main.sync {
            let pb = NSPasteboard.general
            savedItems = self.capturePasteboard()
            pb.clearContents()
            pb.setData(pdfData, forType: .pdf)
            expectedChangeCount = pb.changeCount
        }

        usleep(80_000)

        // Do not deselect beforehand so the overlay pastes inside the selected Artboard when active
        let pasted = Self.isAccessibilityGranted && triggerMenu(
            paths: [["Edit", "Paste", "Paste"], ["Edit", "Paste"]],
            fallbackTitles: [],
            pid: pid
        )
        if !pasted {
            DispatchQueue.main.sync {
                self.postKeystroke(key: "v", modifiers: ["cmd"])
            }
        }
        usleep(280_000)

        // Wrap overlay elements into a single Layer Group only when Edit > Paste succeeded cleanly
        if pasted && Self.isAccessibilityGranted {
            _ = triggerMenu(
                paths: [["Layer", "Group"], ["Arrange", "Group"]],
                fallbackTitles: ["Group"],
                pid: pid
            )
            usleep(80_000)

            if lockLayer {
                _ = triggerMenu(
                    paths: [["Layer", "Lock"]],
                    fallbackTitles: ["Lock"],
                    pid: pid
                )
            }
        }

        usleep(100_000)
        restorePasteboard(savedItems, expectedChangeCount: expectedChangeCount)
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
            let spec = step.artboard ?? ArtboardSpec(width: 1080, height: 1440, slides: 1, gap: 100, target: "currentDoc", carouselMode: "seamless")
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
        case .createSafeArea:
            let spec = step.safeArea ?? SafeAreaSpec(preset: "feed34", width: 1080, height: 1440)
            runSafeAreaSequenceOnAxQueue(pdfData: Self.buildSafeAreaPDFData(spec: spec), lockLayer: spec.resolvedLockLayer, pid: targetPID)
        case .affinityScript:
            let src = step.scriptCode ?? (step.scriptName.flatMap { Self.loadBundledScript(named: $0) })
            if let src {
                runAffinityScriptOnAxQueue(scriptSource: src, hudLabel: step.hudLabel, pid: targetPID, symbolHint: nil)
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

    // MARK: - Safe Area Vector PDF Generator

    static func buildSafeAreaPDFData(spec: SafeAreaSpec) -> Data {
        let w = CGFloat(max(16, min(16000, spec.width)))
        let h = CGFloat(max(16, min(16000, spec.height)))
        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: w, height: h)

        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        ctx.beginPDFPage(nil)
        drawCornerTicks(in: ctx, width: w, height: h)

        let cyan = CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.92)
        let dangerTint = CGColor(red: 1.0, green: 0.18, blue: 0.36, alpha: 0.15)
        let softCyanFill = CGColor(red: 0.0, green: 0.72, blue: 1.0, alpha: 0.08)
        let amber = CGColor(red: 0.96, green: 0.62, blue: 0.04, alpha: 0.90)
        let magenta = CGColor(red: 0.93, green: 0.28, blue: 0.60, alpha: 0.90)

        switch spec.preset {
        case "reels916":
            let sx = w / 1080.0
            let sy = h / 1920.0
            let topDanger = CGFloat(spec.marginTop ?? Double(220.0 * sy))
            let bottomDanger = CGFloat(spec.marginBottom ?? Double(380.0 * sy))
            let leftMargin = CGFloat(spec.marginLeft ?? Double(60.0 * sx))
            let rightIcons = CGFloat(spec.marginRight ?? Double(150.0 * sx))
            let safeTopY = h - topDanger
            let safeH = max(40, safeTopY - bottomDanger)
            let rightIconsH = min(safeH, 760.0 * sy)

            ctx.setFillColor(dangerTint)
            ctx.fill(CGRect(x: 0, y: safeTopY, width: w, height: topDanger))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: bottomDanger))
            ctx.fill(CGRect(x: w - rightIcons, y: bottomDanger, width: rightIcons, height: rightIconsH))
            if rightIconsH < safeH {
                ctx.fill(CGRect(x: w - leftMargin, y: bottomDanger + rightIconsH, width: leftMargin, height: safeH - rightIconsH))
            }
            ctx.fill(CGRect(x: 0, y: bottomDanger, width: leftMargin, height: safeH))

            drawDashedRect(in: ctx, rect: CGRect(x: leftMargin, y: bottomDanger, width: max(20, w - leftMargin - rightIcons), height: safeH), color: cyan, lineWidth: 2.0, dash: [14, 10])
            drawCenterCrosshair(in: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h))

        case "feed34":
            let mTop = CGFloat(spec.marginTop ?? Double(60.0 * h / 1440.0))
            let mRight = CGFloat(spec.marginRight ?? Double(60.0 * w / 1080.0))
            let mBottom = CGFloat(spec.marginBottom ?? Double(60.0 * h / 1440.0))
            let mLeft = CGFloat(spec.marginLeft ?? Double(60.0 * w / 1080.0))

            fillOuterMarginBands(in: ctx, width: w, height: h, top: mTop, right: mRight, bottom: mBottom, left: mLeft, color: softCyanFill)
            drawDashedRect(in: ctx, rect: CGRect(x: mLeft, y: mBottom, width: max(20, w - mLeft - mRight), height: max(20, h - mTop - mBottom)), color: cyan, lineWidth: 2.0, dash: [14, 10])

            // 1:1 IG Profile Grid crop preview centered vertically
            if h > w {
                let cropSide = w
                let cropY = (h - cropSide) / 2.0
                drawDashedRect(in: ctx, rect: CGRect(x: 0.5, y: cropY, width: w - 1.0, height: cropSide), color: amber, lineWidth: 1.8, dash: [12, 8])
            }
            drawGridLines(in: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), columns: spec.columns ?? 3, rows: spec.rows ?? 3)
            drawCenterCrosshair(in: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h))

        case "carousel3x":
            let slideCount = max(2, spec.columns ?? max(2, Int((w / 1080.0).rounded())))
            let slideW = w / CGFloat(slideCount)
            let padX = CGFloat(spec.marginLeft ?? 60.0)
            let padY = CGFloat(spec.marginTop ?? 60.0)

            for i in 0..<slideCount {
                let sx = CGFloat(i) * slideW
                let slideRect = CGRect(x: sx, y: 0, width: slideW, height: h)
                drawDashedRect(in: ctx, rect: CGRect(x: sx + padX, y: padY, width: max(20, slideW - 2 * padX), height: max(20, h - 2 * padY)), color: cyan, lineWidth: 1.8, dash: [14, 10])
                drawCenterCrosshair(in: ctx, rect: slideRect)
                if i > 0 {
                    ctx.saveGState()
                    ctx.setStrokeColor(magenta)
                    ctx.setLineWidth(2.4)
                    ctx.setLineDash(phase: 0, lengths: [16, 10])
                    ctx.move(to: CGPoint(x: sx, y: 0))
                    ctx.addLine(to: CGPoint(x: sx, y: h))
                    ctx.strokePath()
                    ctx.restoreGState()
                }
            }

        default:
            let mTop = CGFloat(spec.marginTop ?? 60.0)
            let mRight = CGFloat(spec.marginRight ?? 60.0)
            let mBottom = CGFloat(spec.marginBottom ?? 60.0)
            let mLeft = CGFloat(spec.marginLeft ?? 60.0)
            fillOuterMarginBands(in: ctx, width: w, height: h, top: mTop, right: mRight, bottom: mBottom, left: mLeft, color: softCyanFill)
            drawDashedRect(in: ctx, rect: CGRect(x: mLeft, y: mBottom, width: max(20, w - mLeft - mRight), height: max(20, h - mTop - mBottom)), color: cyan, lineWidth: 2.0, dash: [14, 10])
            drawGridLines(in: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), columns: spec.columns ?? 3, rows: spec.rows ?? 3)
            drawCenterCrosshair(in: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h))
        }

        ctx.endPDFPage()
        ctx.closePDF()
        return pdfData as Data
    }

    private static func drawCornerTicks(in ctx: CGContext, width w: CGFloat, height h: CGFloat) {
        let len = min(22.0, min(w, h) * 0.04)
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.55))
        ctx.setLineWidth(1.5)
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: 0.5, y: len), CGPoint(x: 0.5, y: 0.5), CGPoint(x: len, y: 0.5)),
            (CGPoint(x: w - len, y: 0.5), CGPoint(x: w - 0.5, y: 0.5), CGPoint(x: w - 0.5, y: len)),
            (CGPoint(x: 0.5, y: h - len), CGPoint(x: 0.5, y: h - 0.5), CGPoint(x: len, y: h - 0.5)),
            (CGPoint(x: w - len, y: h - 0.5), CGPoint(x: w - 0.5, y: h - 0.5), CGPoint(x: w - 0.5, y: h - len))
        ]
        for (a, b, c) in corners {
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.addLine(to: c)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func fillOuterMarginBands(
        in ctx: CGContext,
        width w: CGFloat,
        height h: CGFloat,
        top: CGFloat,
        right: CGFloat,
        bottom: CGFloat,
        left: CGFloat,
        color: CGColor
    ) {
        ctx.setFillColor(color)
        if top > 0 { ctx.fill(CGRect(x: 0, y: h - top, width: w, height: top)) }
        if bottom > 0 { ctx.fill(CGRect(x: 0, y: 0, width: w, height: bottom)) }
        let midH = max(0, h - top - bottom)
        if left > 0 && midH > 0 { ctx.fill(CGRect(x: 0, y: bottom, width: left, height: midH)) }
        if right > 0 && midH > 0 { ctx.fill(CGRect(x: w - right, y: bottom, width: right, height: midH)) }
    }

    private static func drawDashedRect(in ctx: CGContext, rect: CGRect, color: CGColor, lineWidth: CGFloat, dash: [CGFloat]) {
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineDash(phase: 0, lengths: dash)
        ctx.stroke(rect)
        ctx.restoreGState()
    }

    private static func drawGridLines(in ctx: CGContext, rect: CGRect, columns: Int, rows: Int) {
        guard columns > 1 || rows > 1 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.34))
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [6, 6])
        if columns > 1 {
            for c in 1..<columns {
                let x = rect.minX + rect.width * CGFloat(c) / CGFloat(columns)
                ctx.move(to: CGPoint(x: x, y: rect.minY))
                ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
        }
        if rows > 1 {
            for r in 1..<rows {
                let y = rect.minY + rect.height * CGFloat(r) / CGFloat(rows)
                ctx.move(to: CGPoint(x: rect.minX, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCenterCrosshair(in ctx: CGContext, rect: CGRect) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.42))
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [5, 7])
        ctx.move(to: CGPoint(x: rect.midX, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.move(to: CGPoint(x: rect.minX, y: rect.midY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - Affinity v3 Scripting Runner & Ordered Artboard Generator

    static func buildOrderedGridScript(spec: ArtboardSpec) -> String {
        let w = Int(max(16, min(16000, spec.width)).rounded())
        let h = Int(max(16, min(16000, spec.height)).rounded())
        let slides = spec.resolvedSlides
        let gap = Int(max(0, spec.resolvedGap).rounded())
        let isNewDoc = (spec.resolvedTarget == "newDoc")

        return """
        (() => {
            const { Document, NewDocumentOptions } = require('/document.js');
            const { UnitType } = require('/units.js');
            const { CompoundCommandBuilder, DocumentCommand, NodeMoveType } = require('/commands.js');
            const { NodeChildType } = require('affinity:dom');
            const { ShapeNodeDefinition } = require('/nodes.js');
            const { ShapeRectangle } = require('/shapes.js');
            const { Rectangle } = require('/geometry.js');
            const { Selection } = require('/selections.js');

            const w = \(w), h = \(h), slides = \(slides), gap = \(gap), isNewDoc = \(isNewDoc ? "true" : "false");
            let doc = Document.current;
            if (isNewDoc || !doc) {
                const opts = NewDocumentOptions.createDefault();
                opts.units = UnitType.Pixel;
                opts.width = w;
                opts.height = h;
                opts.dpi = 300;
                opts.createArtboard = false;
                doc = Document.createFromOptions(opts);
            }
            if (!doc || doc.isMultiPage) return;

            const existing = Array.from(doc.artboards || []);
            const beforeNodes = existing.map(ab => ab.node);
            let startX = 0;
            let startY = 0;
            if (existing.length > 0) {
                const boxes = existing.map(ab => ab.node.getSpreadBaseBox());
                startX = Math.max(...boxes.map(b => b.x + b.width)) + gap;
                startY = Math.min(...boxes.map(b => b.y));
            }

            const builder = CompoundCommandBuilder.create();
            for (let i = 0; i < slides; i++) {
                const def = ShapeNodeDefinition.createDefault();
                def.shape = ShapeRectangle.create();
                def.setBoundingRectangle(new Rectangle(startX + i * (w + gap), startY, w, h));
                builder.addCommand(DocumentCommand.createAddArtboard(def));
            }
            doc.executeCommand(builder.createCommand());

            const added = Array.from(doc.artboards || [])
                .filter(ab => !beforeNodes.some(bn => bn.isSameNode(ab.node)))
                .sort((a, b) => a.node.getSpreadBaseBox().x - b.node.getSpreadBaseBox().x);
            if (added.length === 0) return;

            const total = existing.length + added.length;
            const padLen = Math.max(2, String(total).length);
            const rb = CompoundCommandBuilder.create();
            for (let i = 0; i < added.length; i++) {
                const label = 'Slide ' + String(existing.length + i + 1).padStart(padLen, '0');
                rb.addCommand(DocumentCommand.createSetDescription(Selection.create(doc, added[i].node), label));
            }

            // Place new slides cleanly after the last existing top-level artboard in Layers / Export order
            if (beforeNodes.length > 0) {
                const sortedExisting = [...existing].sort((a, b) => {
                    const ba = a.node.getSpreadBaseBox(), bb = b.node.getSpreadBaseBox();
                    const rowTol = Math.min(ba.height, bb.height) * 0.45;
                    if (Math.abs(ba.y - bb.y) > rowTol) return ba.y - bb.y;
                    return ba.x - bb.x;
                });
                let anchorNode = sortedExisting[sortedExisting.length - 1].node;
                for (const item of added) {
                    rb.addCommand(DocumentCommand.createMoveNodes(Selection.create(doc, item.node), anchorNode, NodeMoveType.After, NodeChildType.Main));
                    anchorNode = item.node;
                }
            }
            doc.executeCommand(rb.createCommand());
        })();
        """
    }

    static func buildSafeAreaScript(spec: SafeAreaSpec) -> String {
        let preset = spec.preset
        let defW = max(16.0, min(16000.0, spec.width))
        let defH = max(16.0, min(16000.0, spec.height))
        let cols = max(1, min(12, spec.columns ?? (preset == "carousel3x" ? 3 : (preset == "reels916" ? 1 : 3))))
        let rows = max(1, min(12, spec.rows ?? (preset == "reels916" || preset == "carousel3x" ? 1 : 3)))
        let mTop = spec.marginTop ?? -1
        let mRight = spec.marginRight ?? -1
        let mBottom = spec.marginBottom ?? -1
        let mLeft = spec.marginLeft ?? -1
        let groupTitle: String = {
            switch preset {
            case "reels916": return "[SAFE] Reels / TikTok 9:16"
            case "feed34": return "[SAFE] IG Feed 3:4"
            case "square11": return "[SAFE] Square 1:1"
            case "carousel3x": return "[SAFE] Carousel 3×"
            default: return "[SAFE] Custom Grid"
            }
        }()

        return """
        (() => {
            const { Document } = require('/document.js');
            const { AddChildNodesCommandBuilder, InsertionMode } = require('/commands.js');
            const { ContainerNodeDefinition, PolyCurveNodeDefinition, ShapeNodeDefinition } = require('/nodes.js');
            const { ShapeRectangle } = require('/shapes.js');
            const { CurveBuilder, PolyCurve, Rectangle } = require('/geometry.js');
            const { FillDescriptor, SolidFill } = require('/fills.js');
            const { BlendMode } = require('/blendmodeinterface.js');
            const { RGBA8 } = require('/colours.js');
            const { LineStyle, LineStyleDescriptor, LineType } = require('/linestyle.js');
            const { Selection } = require('/selections.js');

            const doc = Document.current;
            if (!doc) return;

            const artboards = Array.from(doc.artboards || []);
            let targetAbNode = null;
            if (artboards.length > 0) {
                const selNodes = doc.selection ? doc.selection.nodes.toArray() : [];
                for (const sn of selNodes) {
                    let cur = sn;
                    while (cur) {
                        const hit = artboards.find(a => a.node.isSameNode(cur));
                        if (hit) { targetAbNode = hit.node; break; }
                        cur = cur.parent;
                    }
                    if (targetAbNode) break;
                }
                if (!targetAbNode) targetAbNode = artboards[0].node;
            }

            let ax = 0, ay = 0, aw = \(Int(defW.rounded())), ah = \(Int(defH.rounded()));
            if (targetAbNode) {
                const b = targetAbNode.getSpreadBaseBox();
                ax = b.x; ay = b.y; aw = b.width; ah = b.height;
            }

            const before = targetAbNode && targetAbNode.children
                ? Array.from(targetAbNode.children.all)
                : (doc.layers ? doc.layers.toArray() : []);

            const cbGroup = AddChildNodesCommandBuilder.create();
            if (targetAbNode) {
                cbGroup.setInsertionTarget(targetAbNode);
                cbGroup.setInsertionMode(InsertionMode.Inside_AtBack);
            } else {
                cbGroup.setInsertionMode(InsertionMode.Top);
            }
            cbGroup.addContainerNode(ContainerNodeDefinition.create('\(groupTitle)'));
            doc.executeCommand(cbGroup.createCommand());

            const after = targetAbNode && targetAbNode.children
                ? Array.from(targetAbNode.children.all)
                : (doc.layers ? doc.layers.toArray() : []);
            const grpNode = after.find(n => !before.some(b => b.isSameNode(n)));
            if (!grpNode) return;

            const noneFill = FillDescriptor.createNone();
            const makeFill = (r, g, b, a) => FillDescriptor.createSolid(SolidFill.create(RGBA8(r, g, b, a)), BlendMode.Normal);
            const makeDash = (weight, dash) => LineStyleDescriptor.create(LineStyle.create({ type: LineType.Dash, weight, dashPattern: dash }));

            const addRect = (bld, x, y, w, h, r, g, bl, a) => {
                if (w <= 0 || h <= 0) return;
                bld.addShapeNode(ShapeNodeDefinition.create(ShapeRectangle.create(), new Rectangle(x, y, w, h), makeFill(r, g, bl, a), noneFill, null, null));
            };
            const addStrokeRect = (bld, x, y, w, h, r, g, bl, a, weight, dash) => {
                if (w <= 0 || h <= 0) return;
                bld.addShapeNode(ShapeNodeDefinition.create(ShapeRectangle.create(), new Rectangle(x, y, w, h), noneFill, makeFill(r, g, bl, a), makeDash(weight, dash), null));
            };
            const addLine = (bld, x1, y1, x2, y2, r, g, bl, a, weight, dash) => {
                const c = CurveBuilder.create().beginXY(x1, y1).lineToXY(x2, y2).createCurve(false);
                const pc = PolyCurve.create();
                pc.addCurve(c);
                bld.addPolyCurveNode(PolyCurveNodeDefinition.create(pc, noneFill, makeFill(r, g, bl, a), makeDash(weight, dash), noneFill));
            };

            const b = AddChildNodesCommandBuilder.create();
            b.setInsertionTarget(grpNode);
            b.setInsertionMode(InsertionMode.Inside_AtFront);

            const preset = '\(preset)';
            const cols = \(cols), rows = \(rows);
            const sx = aw / \(defW), sy = ah / \(defH);

            if (preset === 'reels916') {
                const mT = \(mTop) >= 0 ? \(mTop) * sy : 220 * (ah / 1920);
                const mB = \(mBottom) >= 0 ? \(mBottom) * sy : 380 * (ah / 1920);
                const mL = \(mLeft) >= 0 ? \(mLeft) * sx : 60 * (aw / 1080);
                const mR = \(mRight) >= 0 ? \(mRight) * sx : 150 * (aw / 1080);
                const safeH = Math.max(40, ah - mT - mB);
                const iconsH = Math.min(safeH, 760 * (ah / 1920));
                addRect(b, ax, ay, aw, mT, 255, 45, 92, 38);
                addRect(b, ax, ay + ah - mB, aw, mB, 255, 45, 92, 38);
                addRect(b, ax, ay + mT, mL, safeH, 255, 45, 92, 38);
                addRect(b, ax + aw - mR, ay + ah - mB - iconsH, mR, iconsH, 255, 45, 92, 38);
                if (iconsH < safeH) addRect(b, ax + aw - mL, ay + mT, mL, safeH - iconsH, 255, 45, 92, 38);
                addStrokeRect(b, ax + mL, ay + mT, aw - mL - mR, safeH, 0, 217, 255, 235, 3.0, [14, 10]);
                addLine(b, ax + aw / 2, ay, ax + aw / 2, ay + ah, 0, 217, 255, 130, 1.5, [6, 6]);
                addLine(b, ax, ay + ah / 2, ax + aw, ay + ah / 2, 0, 217, 255, 130, 1.5, [6, 6]);
            } else if (preset === 'carousel3x') {
                const slideCount = Math.max(2, cols || Math.max(2, Math.round(aw / 1080)));
                const sw = aw / slideCount;
                const px = \(mLeft) >= 0 ? \(mLeft) : 60;
                const py = \(mTop) >= 0 ? \(mTop) : 60;
                for (let i = 0; i < slideCount; i++) {
                    const cx = ax + i * sw;
                    addStrokeRect(b, cx + px, ay + py, Math.max(20, sw - 2 * px), Math.max(20, ah - 2 * py), 0, 217, 255, 225, 2.5, [14, 10]);
                    addLine(b, cx + sw / 2, ay, cx + sw / 2, ay + ah, 0, 217, 255, 110, 1.2, [6, 6]);
                    addLine(b, cx, ay + ah / 2, cx + sw, ay + ah / 2, 0, 217, 255, 110, 1.2, [6, 6]);
                    if (i > 0) addLine(b, cx, ay, cx, ay + ah, 236, 72, 153, 240, 3.0, [16, 10]);
                }
            } else {
                const mT = \(mTop) >= 0 ? \(mTop) : 60;
                const mR = \(mRight) >= 0 ? \(mRight) : 60;
                const mB = \(mBottom) >= 0 ? \(mBottom) : 60;
                const mL = \(mLeft) >= 0 ? \(mLeft) : 60;
                addRect(b, ax, ay, aw, mT, 0, 185, 255, 24);
                addRect(b, ax, ay + ah - mB, aw, mB, 0, 185, 255, 24);
                addRect(b, ax, ay + mT, mL, Math.max(0, ah - mT - mB), 0, 185, 255, 24);
                addRect(b, ax + aw - mR, ay + mT, mR, Math.max(0, ah - mT - mB), 0, 185, 255, 24);
                addStrokeRect(b, ax + mL, ay + mT, Math.max(20, aw - mL - mR), Math.max(20, ah - mT - mB), 0, 217, 255, 235, 3.0, [14, 10]);
                if (preset === 'feed34' && ah > aw) {
                    const cropY = ay + (ah - aw) / 2;
                    addStrokeRect(b, ax + 1.5, cropY, aw - 3, aw, 245, 158, 11, 235, 2.5, [12, 8]);
                }
                for (let c = 1; c < cols; c++) {
                    addLine(b, ax + aw * c / cols, ay, ax + aw * c / cols, ay + ah, 0, 217, 255, 105, 1.2, [6, 6]);
                }
                for (let r = 1; r < rows; r++) {
                    addLine(b, ax, ay + ah * r / rows, ax + aw, ay + ah * r / rows, 0, 217, 255, 105, 1.2, [6, 6]);
                }
                addLine(b, ax + aw / 2, ay, ax + aw / 2, ay + ah, 0, 217, 255, 130, 1.5, [6, 6]);
                addLine(b, ax, ay + ah / 2, ax + aw, ay + ah / 2, 0, 217, 255, 130, 1.5, [6, 6]);
            }

            doc.executeCommand(b.createCommand());
            doc.selection = Selection.create(doc, grpNode);
        })();
        """
    }

    static func loadBundledScript(named filename: String) -> String? {
        let clean = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let url = URL(fileURLWithPath: clean)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "js" : url.pathExtension

        if let resURL = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "AffinityScripts"),
           let text = try? String(contentsOf: resURL, encoding: .utf8) {
            return text
        }
        if let rootRes = Bundle.main.resourceURL?.appendingPathComponent("AffinityScripts/\(base).\(ext)"),
           let text = try? String(contentsOf: rootRes, encoding: .utf8) {
            return text
        }
        // Fallback when running standalone Swift checks in development tree
        let devURL = URL(fileURLWithPath: "/Users/macbook/AffinityTouchBar/AffinityScripts/\(base).\(ext)")
        if let text = try? String(contentsOf: devURL, encoding: .utf8) {
            return text
        }
        return nil
    }

    private func supportsAffinityScripting(pid: pid_t) -> Bool {
        let appEl = AXUIElementCreateApplication(pid)
        var menuBarObj: AnyObject?
        guard AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute as CFString, &menuBarObj) == .success,
              let menuBarObj else {
            return false
        }
        let menuBar = menuBarObj as! AXUIElement
        return findMenuItem(in: menuBar, path: ["Window", "Scripting", "Script Editor"]) != nil
    }

    private func runAffinityScriptOnAxQueue(scriptSource: String, hudLabel: String?, pid: pid_t, symbolHint: String?) {
        guard Self.isAccessibilityGranted else { return }
        let appEl = AXUIElementCreateApplication(pid)

        var menuBarObj: AnyObject?
        guard AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute as CFString, &menuBarObj) == .success,
              let menuBarObj else {
            DispatchQueue.main.async {
                self.hud.show(text: "Menu Scripting tidak tersedia (butuh Affinity v3)", symbolName: "exclamationmark.triangle")
            }
            return
        }
        let menuBar = menuBarObj as! AXUIElement

        guard let scriptEditorMenu = findMenuItem(in: menuBar, path: ["Window", "Scripting", "Script Editor"]) else {
            DispatchQueue.main.async {
                self.hud.show(text: "Fitur ini butuh Affinity v3 (Window > Scripting)", symbolName: "exclamationmark.triangle")
            }
            return
        }

        DispatchQueue.main.sync {
            _ = NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        }
        usleep(180_000)

        func findScriptEditorWindow() -> AXUIElement? {
            axWindows(of: appEl).first { win in
                axFindFirst(win) { el in
                    self.axRole(of: el) == "AXButton" && self.axTitle(of: el) == "Run"
                } != nil
            }
        }

        var scriptWin = findScriptEditorWindow()
        var openedByUs = false
        if scriptWin == nil {
            _ = pressMenuItem(scriptEditorMenu)
            openedByUs = true
            for _ in 0..<14 {
                usleep(50_000)
                if let found = findScriptEditorWindow() {
                    scriptWin = found
                    break
                }
            }
            // Allow embedded JS editor inside Script Editor to settle after initial appearance
            usleep(380_000)
        }

        guard let sw = scriptWin,
              let runBtn = axFindFirst(sw, where: { self.axRole(of: $0) == "AXButton" && self.axTitle(of: $0) == "Run" }),
              let swRect = axRect(of: sw),
              let runRect = axRect(of: runBtn) else {
            DispatchQueue.main.async {
                self.hud.show(text: "Gagal membuka Script Editor Affinity", symbolName: "exclamationmark.triangle")
            }
            return
        }

        AXUIElementPerformAction(sw, kAXRaiseAction as CFString)
        usleep(120_000)

        // Code editor resides in the upper split pane (between New Script button & Run button);
        // bottom AXTextArea is the read-only output console.
        let topAnchorY: CGFloat = {
            if let newBtn = axFindFirst(sw, where: { self.axRole(of: $0) == "AXButton" && self.axTitle(of: $0) == "New Script" }),
               let newRect = axRect(of: newBtn) {
                return newRect.maxY
            }
            return swRect.minY + 60
        }()
        let editorClickPt = CGPoint(x: swRect.midX, y: (topAnchorY + runRect.minY) / 2.0)

        DispatchQueue.main.sync {
            if let src = CGEventSource(stateID: .hidSystemState) {
                CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: editorClickPt, mouseButton: .left)?.post(tap: .cghidEventTap)
                CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: editorClickPt, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
        }
        usleep(120_000)

        var savedItems: [[(NSPasteboard.PasteboardType, Data)]] = []
        var expectedChangeCount = 0
        DispatchQueue.main.sync {
            let pb = NSPasteboard.general
            savedItems = self.capturePasteboard()
            pb.clearContents()
            pb.setString(scriptSource, forType: .string)
            expectedChangeCount = pb.changeCount
            self.postKeystroke(key: "a", modifiers: ["cmd"])
        }
        usleep(70_000)
        DispatchQueue.main.sync {
            self.postKeystroke(key: "v", modifiers: ["cmd"])
        }
        usleep(160_000)

        _ = AXUIElementPerformAction(runBtn, kAXPressAction as CFString)
        usleep(450_000)

        if openedByUs {
            // Clear editor contents cleanly without triggering New Script prompt, then toggle closed
            DispatchQueue.main.sync {
                self.postKeystroke(key: "a", modifiers: ["cmd"])
            }
            usleep(45_000)
            DispatchQueue.main.sync {
                self.postKeystroke(key: "delete", modifiers: [])
            }
            usleep(55_000)
            if let seMenuNow = findMenuItem(in: menuBar, path: ["Window", "Scripting", "Script Editor"]),
               isMenuItemChecked(seMenuNow) {
                _ = pressMenuItem(seMenuNow)
            }
        }

        usleep(80_000)
        restorePasteboard(savedItems, expectedChangeCount: expectedChangeCount)
    }

    private func axRect(of element: AXUIElement) -> CGRect? {
        var posVal: AnyObject?
        var sizeVal: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posVal) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeVal) == .success else {
            return nil
        }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &pt)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }

    private func axWindows(of appEl: AXUIElement) -> [AXUIElement] {
        var val: AnyObject?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &val) == .success,
              let list = val as? [AXUIElement] else {
            return []
        }
        return list
    }

    private func axFindFirst(_ element: AXUIElement, depth: Int = 0, where predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        guard depth <= 16 else { return nil }
        if predicate(element) { return element }
        for child in axChildren(of: element) {
            if let found = axFindFirst(child, depth: depth + 1, where: predicate) {
                return found
            }
        }
        return nil
    }

    private func isMenuItemChecked(_ item: AXUIElement) -> Bool {
        var markVal: AnyObject?
        if AXUIElementCopyAttributeValue(item, kAXMenuItemMarkCharAttribute as CFString, &markVal) == .success,
           let mark = markVal as? String, !mark.isEmpty {
            return true
        }
        return false
    }
}
