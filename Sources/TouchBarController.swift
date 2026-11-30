import AppKit
import Foundation

/// Direct-touch infinite horizontal jog scrubber used for both Brush Size ([ / ]) and Font Size (Cmd+Shift+,/.).
/// Uses NSTouch directly with NSObjectProtocol.isEqual identity matching and zero NSScrollView conflict.
private final class JogScrubberView: NSView {
    var labelText: String = "Size"
    var accentColor: NSColor = .systemPurple
    var pointsPerStep: CGFloat = 6.5
    var onStep: ((Int) -> Void)?
    var onEdgeTap: ((Int) -> Void)?

    private var activeTouchIdentity: (any NSObjectProtocol & NSCopying)?
    private var lastX: CGFloat = 0
    private var accumulatedDelta: CGFloat = 0
    private var totalMoved: CGFloat = 0
    private var tickPhase: CGFloat = 0
    private var isTouching: Bool = false

    private let tickSpacing: CGFloat = 7.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 120, height: 30)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            activeTouchIdentity = nil
            accumulatedDelta = 0
            totalMoved = 0
            isTouching = false
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor(white: isTouching ? 0.22 : 0.16, alpha: 1.0).setFill()
        path.fill()

        NSColor.white.withAlphaComponent(isTouching ? 0.30 : 0.12).setStroke()
        path.lineWidth = 1.0
        path.stroke()

        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.85)
        ]
        let label = labelText as NSString
        let labelSize = label.size(withAttributes: labelAttrs)
        label.draw(at: NSPoint(x: 7, y: (rect.height - labelSize.height) / 2.0), withAttributes: labelAttrs)

        let trackLeft = labelSize.width + 12
        let trackRight = rect.width - 7
        let trackRect = NSRect(x: trackLeft, y: 4, width: max(20, trackRight - trackLeft), height: rect.height - 8)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: trackRect, xRadius: 4, yRadius: 4).addClip()

        NSColor(white: 0.10, alpha: 0.92).setFill()
        trackRect.fill()

        let phase = tickPhase.truncatingRemainder(dividingBy: tickSpacing)
        let normalizedOffset = phase >= 0 ? phase : (phase + tickSpacing)
        var x = trackRect.minX + normalizedOffset
        let midX = trackRect.midX

        while x <= trackRect.maxX {
            let dist = abs(x - midX) / max(1.0, trackRect.width / 2.0)
            let alpha = max(0.18, 0.92 - dist * 0.65)
            let lineColor = isTouching ? accentColor.withAlphaComponent(alpha) : NSColor.white.withAlphaComponent(alpha * 0.65)
            lineColor.setStroke()

            let h: CGFloat = (abs(x - midX) < tickSpacing * 0.65) ? 14 : 9
            let line = NSBezierPath()
            line.lineWidth = 1.5
            line.move(to: NSPoint(x: x, y: trackRect.midY - h / 2.0))
            line.line(to: NSPoint(x: x, y: trackRect.midY + h / 2.0))
            line.stroke()

            x += tickSpacing
        }

        let needle = NSBezierPath()
        (isTouching ? accentColor : NSColor.white.withAlphaComponent(0.45)).setStroke()
        needle.lineWidth = 1.5
        needle.move(to: NSPoint(x: midX, y: trackRect.minY + 1))
        needle.line(to: NSPoint(x: midX, y: trackRect.maxY - 1))
        needle.stroke()

        NSGraphicsContext.restoreGraphicsState()
    }

    override func touchesBegan(with event: NSEvent) {
        guard activeTouchIdentity == nil,
              let touch = event.touches(matching: .began, in: self).first else { return }
        activeTouchIdentity = touch.identity
        lastX = touch.location(in: self).x
        accumulatedDelta = 0
        totalMoved = 0
        isTouching = true
        needsDisplay = true
    }

    override func touchesMoved(with event: NSEvent) {
        guard let targetId = activeTouchIdentity,
              let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(targetId) }) else {
            return
        }
        let x = touch.location(in: self).x
        let dx = x - lastX
        lastX = x
        totalMoved += abs(dx)
        tickPhase += dx
        accumulatedDelta += dx

        let steps = Int(accumulatedDelta / pointsPerStep)
        if steps != 0 {
            accumulatedDelta -= CGFloat(steps) * pointsPerStep
            onStep?(steps)
        }
        needsDisplay = true
    }

    override func touchesEnded(with event: NSEvent) {
        finishTouch(event: event)
    }

    override func touchesCancelled(with event: NSEvent) {
        finishTouch(event: event)
    }

    private func finishTouch(event: NSEvent) {
        guard let targetId = activeTouchIdentity else { return }
        if let touch = event.allTouches().first(where: { $0.identity.isEqual(targetId) }), totalMoved < 4.0 {
            let dir = touch.location(in: self).x < bounds.midX ? -1 : 1
            if let onEdgeTap {
                onEdgeTap(dir)
            } else {
                onStep?(dir)
            }
        }
        activeTouchIdentity = nil
        isTouching = false
        needsDisplay = true
    }
}

private final class ActionButton: NSButton {
    var controlConfig: TouchBarControl?
}

private final class ActionSegmentedControl: NSSegmentedControl {
    var subControls: [TouchBarControl] = []
}

private final class TouchBarStripScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hasHorizontalScroller = false
        hasVerticalScroller = false
        drawsBackground = false
        backgroundColor = .clear
        borderType = .noBorder
        horizontalScrollElasticity = .automatic
        verticalScrollElasticity = .none
        usesPredominantAxisScrolling = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Manages a compact, flicker-free system-modal NSTouchBar for Affinity with horizontal scrolling & pinned sliders.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let store: PresetStore
    private let executor: ActionExecutor
    private let monitor: AffinityMonitor
    private let hud: HUDOverlayController

    private var activeModeId: String
    private var modalTouchBar: NSTouchBar?
    private weak var modeSegmentedControl: NSSegmentedControl?
    private var trayItem: NSCustomTouchBarItem?
    private var isTrayInstalled = false
    private var isBarPresented = false
    private var isManuallyCollapsed = false
    private var reassertWorkItem: DispatchWorkItem?

    private var itemConfigMap: [NSTouchBarItem.Identifier: TouchBarControl] = [:]
    private var scrollControlsForIdentifier: [NSTouchBarItem.Identifier: ([TouchBarControl], CGFloat)] = [:]
    private var barRevision: Int = 0
    private var flowModalTouchBar: NSTouchBar?
    private var activeSliderValues: [String: Int] = ["opacity": 100, "flow": 100]
    private weak var opacityValueLabel: NSTextField?
    private weak var flowPopoverValueLabel: NSTextField?
    private weak var flowPopoverItem: NSPopoverTouchBarItem?
    private weak var flowScrollButton: NSButton?

    var isPreviewPinned: Bool = false {
        didSet { updateVisibility() }
    }

    var currentModeId: String { activeModeId }
    var onModeChanged: ((String) -> Void)?

    private enum IDs {
        static let tray = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.tray")
        static let softEsc = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.softEsc")
        static let modeTabs = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.modeTabs")
        static let utilities = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.utilities")
        static let overflow = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.overflow")
        static let flowSliderItem = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.flowSlider")
        static let flowDoneItem = NSTouchBarItem.Identifier("com.ihsanelfikrie.AffinityTouchBar.flowDone")
        static let scrollPrefix = "com.ihsanelfikrie.AffinityTouchBar.scroll."
        static let itemPrefix = "com.ihsanelfikrie.AffinityTouchBar.ctrl."
        static let popPrefix = "com.ihsanelfikrie.AffinityTouchBar.pop."
    }

    init(store: PresetStore, executor: ActionExecutor, monitor: AffinityMonitor, hud: HUDOverlayController) {
        self.store = store
        self.executor = executor
        self.monitor = monitor
        self.hud = hud
        self.activeModeId = store.config.modes.first?.id ?? "studios"
        super.init()
        TouchBarBridge.setSystemModalShowsCloseBox(false)
    }

    func start() {
        updateVisibility()
    }

    func handleSystemWake() {
        isTrayInstalled = false
        trayItem = nil
        isBarPresented = false
        updateVisibility()
    }

    func selectMode(_ modeId: String, showHUD: Bool = false) {
        guard store.config.modes.contains(where: { $0.id == modeId }) else { return }
        activeModeId = modeId
        onModeChanged?(modeId)
        if showHUD, let mode = currentMode() {
            hud.show(text: "Mode: \(mode.title)", symbolName: mode.sfSymbol)
        }
        updateTouchBarInPlace()
    }

    func reloadPresets() {
        barRevision += 1
        if !store.config.modes.contains(where: { $0.id == activeModeId }) {
            activeModeId = store.config.modes.first?.id ?? "studios"
        }
        if let oldBar = modalTouchBar, isBarPresented {
            TouchBarBridge.dismissSystemModal(oldBar)
            isBarPresented = false
        }
        modalTouchBar = nil
        updateVisibility()
        if isBarPresented || monitor.state.frontmostPID != nil || isPreviewPinned {
            presentBar(scheduleReassert: false)
        }
    }

    func updateVisibility() {
        let state = monitor.state
        let allowTray = store.config.showControlStripTray ?? true
        let shouldShowTray = allowTray && (state.isAffinityRunning || isPreviewPinned)
        let shouldPresentBar = !isManuallyCollapsed && (state.frontmostPID != nil || isPreviewPinned)

        if state.frontmostPID == nil && !isPreviewPinned {
            isManuallyCollapsed = false
        }

        if shouldShowTray {
            installTrayItemIfNeeded()
        } else {
            removeTrayItemIfNeeded()
        }

        if shouldPresentBar {
            presentBar(scheduleReassert: state.frontmostPID != nil)
        } else {
            dismissBar()
        }
    }

    // MARK: - System Modal Presentation

    private func installTrayItemIfNeeded() {
        guard TouchBarBridge.isSupported, !isTrayInstalled else { return }
        let item = NSCustomTouchBarItem(identifier: IDs.tray)
        let btn = NSButton(title: "", target: self, action: #selector(trayButtonTapped))
        if let img = symbolImage("paintbrush.pointed.fill", pointSize: 15)
            ?? symbolImage("paintbrush.pointed", pointSize: 15) {
            btn.image = img
        } else {
            btn.title = "Aff"
        }
        btn.bezelColor = NSColor(hex: "#2563EB")
        item.view = btn
        self.trayItem = item

        TouchBarBridge.addSystemTrayItem(item)
        TouchBarBridge.setControlStripPresence(identifier: IDs.tray, present: true)
        isTrayInstalled = true
    }

    private func removeTrayItemIfNeeded() {
        guard isTrayInstalled, let item = trayItem else { return }
        TouchBarBridge.setControlStripPresence(identifier: IDs.tray, present: false)
        TouchBarBridge.removeSystemTrayItem(item)
        trayItem = nil
        isTrayInstalled = false
    }

    private func presentBar(scheduleReassert: Bool) {
        guard TouchBarBridge.isSupported else { return }
        if modalTouchBar == nil {
            modalTouchBar = buildTouchBar()
        }
        guard let bar = modalTouchBar else { return }

        TouchBarBridge.presentSystemModal(
            bar,
            placement: Int64(store.config.placement),
            trayIdentifier: isTrayInstalled ? IDs.tray : nil
        )
        isBarPresented = true

        reassertWorkItem?.cancel()
        if scheduleReassert {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let stillActive = self.monitor.state.frontmostPID != nil || self.isPreviewPinned
                guard stillActive, !self.isManuallyCollapsed, let bar = self.modalTouchBar else { return }
                TouchBarBridge.presentSystemModal(
                    bar,
                    placement: Int64(self.store.config.placement),
                    trayIdentifier: self.isTrayInstalled ? IDs.tray : nil
                )
            }
            reassertWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    private func dismissBar() {
        reassertWorkItem?.cancel()
        guard isBarPresented, let bar = modalTouchBar else { return }
        TouchBarBridge.dismissSystemModal(bar)
        isBarPresented = false
    }

    private func updateTouchBarInPlace() {
        syncModeSegmentedSelection()
        if let bar = modalTouchBar {
            bar.defaultItemIdentifiers = computeIdentifiersAndRegisterItems()
        } else {
            modalTouchBar = buildTouchBar()
        }

        if isBarPresented || monitor.state.frontmostPID != nil || isPreviewPinned {
            isManuallyCollapsed = false
            presentBar(scheduleReassert: false)
        }
    }

    private func syncModeSegmentedSelection() {
        guard let seg = modeSegmentedControl else { return }
        for (idx, mode) in store.config.modes.enumerated() where mode.id == activeModeId {
            seg.selectedSegment = idx
            seg.selectedSegmentBezelColor = NSColor(hex: mode.accentHex) ?? .systemBlue
            break
        }
    }

    // MARK: - NSTouchBar Layout Construction

    private func buildTouchBar() -> NSTouchBar {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = computeIdentifiersAndRegisterItems()
        return bar
    }

    private func isContinuousSlider(_ kind: ControlKind) -> Bool {
        kind == .brushSizeSlider || kind == .fontSizeSlider || kind == .opacitySlider || kind == .flowSlider
    }

    static func flattenedScrollControls(from items: [TouchBarControl]) -> [TouchBarControl] {
        var result: [TouchBarControl] = []
        for ctrl in items {
            if ctrl.kind == .popoverGroup, let subs = ctrl.subItems, !subs.isEmpty {
                if !result.isEmpty && result.last?.kind != .divider {
                    result.append(TouchBarControl(id: "sep_\(ctrl.id)", kind: .divider, title: "|", width: 8))
                }
                result.append(contentsOf: subs)
            } else {
                result.append(ctrl)
            }
        }
        return result
    }

    private func computeIdentifiersAndRegisterItems() -> [NSTouchBarItem.Identifier] {
        itemConfigMap.removeAll()
        scrollControlsForIdentifier.removeAll()
        var identifiers: [NSTouchBarItem.Identifier] = []

        if store.config.placement == 1 && !TouchBarHardware.hasPhysicalEscapeKey {
            identifiers.append(IDs.softEsc)
        }
        identifiers.append(IDs.modeTabs)
        identifiers.append(.flexibleSpace)

        if let mode = currentMode() {
            let maxCenterWidth = TouchBarHardware.recommendedCenterWidth(placement: store.config.placement)
            let useScroll = store.config.scrollEnabled ?? true

            if useScroll {
                let pinnedSliders = mode.items.filter { isContinuousSlider($0.kind) }
                let otherItems = mode.items.filter { !isContinuousSlider($0.kind) }
                var pinnedWidth: CGFloat = 0

                for slider in pinnedSliders {
                    let w = estimatedWidth(for: slider)
                    if pinnedWidth + w <= maxCenterWidth || pinnedWidth == 0 {
                        let id = NSTouchBarItem.Identifier("\(IDs.itemPrefix)\(mode.id).r\(barRevision).\(slider.id)")
                        itemConfigMap[id] = slider
                        identifiers.append(id)
                        pinnedWidth += w + 6
                    }
                }

                let scrollItems = Self.flattenedScrollControls(from: otherItems)
                if !scrollItems.isEmpty {
                    let spacing: CGFloat = 5
                    let totalDocWidth = scrollItems.reduce(CGFloat(0)) { $0 + estimatedWidth(for: $1) + spacing }
                        - spacing + 8
                    let remainingWidth = max(92, maxCenterWidth - pinnedWidth)
                    let viewportWidth = min(max(44, totalDocWidth), remainingWidth)
                    let scrollId = NSTouchBarItem.Identifier("\(IDs.scrollPrefix)\(mode.id).r\(barRevision)")
                    scrollControlsForIdentifier[scrollId] = (scrollItems, viewportWidth)
                    identifiers.append(scrollId)
                }
            } else {
                var usedWidth: CGFloat = 0
                var overflowItems: [TouchBarControl] = []

                for ctrl in mode.items {
                    let w = estimatedWidth(for: ctrl)
                    if usedWidth + w <= maxCenterWidth || (overflowItems.isEmpty && usedWidth == 0) {
                        let id = NSTouchBarItem.Identifier("\(IDs.itemPrefix)\(mode.id).r\(barRevision).\(ctrl.id)")
                        itemConfigMap[id] = ctrl
                        identifiers.append(id)
                        usedWidth += w + 6
                    } else {
                        overflowItems.append(ctrl)
                    }
                }

                if !overflowItems.isEmpty {
                    let overflowId = NSTouchBarItem.Identifier("\(IDs.overflow.rawValue).\(mode.id).r\(barRevision)")
                    let overflowCtrl = TouchBarControl(
                        id: "overflow_\(mode.id)",
                        kind: .popoverGroup,
                        title: "",
                        sfSymbol: "ellipsis",
                        width: 34,
                        iconOnly: true,
                        subItems: overflowItems
                    )
                    itemConfigMap[overflowId] = overflowCtrl
                    identifiers.append(overflowId)
                }
            }
        }

        identifiers.append(.flexibleSpace)
        identifiers.append(IDs.utilities)
        return identifiers
    }

    private func estimatedWidth(for ctrl: TouchBarControl) -> CGFloat {
        if let explicit = ctrl.width { return CGFloat(explicit) }
        switch ctrl.kind {
        case .brushSizeSlider, .fontSizeSlider: return 120
        case .opacitySlider: return 178
        case .flowSlider: return 148
        case .flowPopoverSlider: return 72
        case .popoverGroup: return (ctrl.iconOnly == true) ? 36 : 64
        case .segmentedGroup:
            let subs = ctrl.subItems ?? []
            return subs.reduce(0) { sum, s in
                if let sw = s.width { return sum + CGFloat(sw) }
                let iconOnly = (s.iconOnly == true) || s.title.isEmpty
                let hasIcon = (s.sfSymbol?.isEmpty == false)
                let w: CGFloat = iconOnly ? 29 : max(36, CGFloat(s.title.count) * 7.2 + (hasIcon ? 24 : 12))
                return sum + w
            } + 8
        case .button:
            return (ctrl.iconOnly == true || ctrl.title.isEmpty) ? 30 : max(52, CGFloat(ctrl.title.count) * 7.5 + 24)
        case .divider:
            return 8
        }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == IDs.softEsc {
            let item = NSCustomTouchBarItem(identifier: identifier)
            let escBtn = NSButton(title: "esc", target: self, action: #selector(softEscTapped))
            escBtn.bezelStyle = .rounded
            escBtn.bezelColor = NSColor(white: 0.22, alpha: 1.0)
            escBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            escBtn.translatesAutoresizingMaskIntoConstraints = false
            escBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
            escBtn.heightAnchor.constraint(equalToConstant: 30).isActive = true
            item.view = escBtn
            return item
        }

        if identifier == IDs.modeTabs {
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = makeCompactModeSegmentedView()
            return item
        }

        if identifier == IDs.utilities {
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = makeCompactUtilitiesView()
            return item
        }

        if identifier == IDs.flowSliderItem {
            return makeFlowSliderTouchBarItem(identifier: identifier)
        }

        if identifier == IDs.flowDoneItem {
            let item = NSCustomTouchBarItem(identifier: identifier)
            let doneBtn = NSButton(title: "✓ Kembali", target: self, action: #selector(closeFlowSheet))
            doneBtn.bezelStyle = .rounded
            doneBtn.bezelColor = NSColor(hex: currentMode()?.accentHex ?? "#7C3AED") ?? .systemPurple
            doneBtn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            doneBtn.translatesAutoresizingMaskIntoConstraints = false
            doneBtn.heightAnchor.constraint(equalToConstant: 30).isActive = true
            doneBtn.widthAnchor.constraint(equalToConstant: 82).isActive = true
            item.view = doneBtn
            return item
        }

        if let (scrollItems, viewportWidth) = scrollControlsForIdentifier[identifier] {
            return makeScrollStripItem(controls: scrollItems, viewportWidth: viewportWidth, identifier: identifier)
        }

        if let ctrl = itemConfigMap[identifier] {
            return makeTouchBarItem(for: ctrl, identifier: identifier)
        }

        return nil
    }

    private func makeScrollStripItem(
        controls: [TouchBarControl],
        viewportWidth: CGFloat,
        identifier: NSTouchBarItem.Identifier
    ) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let scrollView = TouchBarStripScrollView(frame: NSRect(x: 0, y: 0, width: viewportWidth, height: 30))
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.widthAnchor.constraint(equalToConstant: viewportWidth).isActive = true
        scrollView.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let spacing: CGFloat = 5
        var views: [NSView] = []
        var totalContentWidth: CGFloat = 6

        for ctrl in controls {
            let view: NSView
            switch ctrl.kind {
            case .button:
                view = makeActionButtonView(ctrl)
            case .segmentedGroup:
                view = makeSegmentedGroupView(ctrl)
            case .flowPopoverSlider:
                let currentFlow = activeSliderValues["flow"] ?? 100
                let flwBtn = NSButton(title: "Flw \(currentFlow)%", target: self, action: #selector(openFlowSheet))
                flwBtn.bezelStyle = .rounded
                flwBtn.bezelColor = NSColor(white: 0.20, alpha: 1.0)
                flwBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
                flwBtn.translatesAutoresizingMaskIntoConstraints = false
                flwBtn.heightAnchor.constraint(equalToConstant: 30).isActive = true
                flwBtn.widthAnchor.constraint(equalToConstant: CGFloat(ctrl.width ?? 68)).isActive = true
                self.flowScrollButton = flwBtn
                view = flwBtn
            case .divider:
                let box = NSBox()
                box.boxType = .separator
                box.translatesAutoresizingMaskIntoConstraints = false
                box.widthAnchor.constraint(equalToConstant: 1).isActive = true
                box.heightAnchor.constraint(equalToConstant: 20).isActive = true
                view = box
            default:
                continue
            }
            views.append(view)
            totalContentWidth += estimatedWidth(for: ctrl) + spacing
        }
        totalContentWidth = max(viewportWidth, totalContentWidth - spacing + 6)

        let docContainer = NSView(frame: NSRect(x: 0, y: 0, width: totalContentWidth, height: 30))
        docContainer.translatesAutoresizingMaskIntoConstraints = true

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        docContainer.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: docContainer.leadingAnchor, constant: 2),
            stack.topAnchor.constraint(equalTo: docContainer.topAnchor),
            stack.bottomAnchor.constraint(equalTo: docContainer.bottomAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: docContainer.trailingAnchor, constant: -4)
        ])
        docContainer.layoutSubtreeIfNeeded()

        scrollView.documentView = docContainer
        item.view = scrollView
        return item
    }

    @objc private func openFlowSheet() {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [IDs.flowDoneItem, .flexibleSpace, IDs.flowSliderItem, .flexibleSpace]
        flowModalTouchBar = bar
        TouchBarBridge.presentSystemModal(bar, placement: Int64(store.config.placement), trayIdentifier: nil)
    }

    @objc private func closeFlowSheet() {
        if let fbar = flowModalTouchBar {
            TouchBarBridge.dismissSystemModal(fbar)
            flowModalTouchBar = nil
        }
        presentBar(scheduleReassert: false)
    }

    private func currentMode() -> TouchBarMode? {
        store.config.modes.first(where: { $0.id == activeModeId }) ?? store.config.modes.first
    }

    // MARK: - Compact Mode Tabs & Utilities

    private func makeCompactModeSegmentedView() -> NSView {
        let modes = store.config.modes
        let seg = NSSegmentedControl()
        seg.segmentCount = modes.count
        seg.trackingMode = .selectOne
        seg.segmentStyle = .rounded
        seg.target = self
        seg.action = #selector(modeSegmentChanged(_:))
        seg.translatesAutoresizingMaskIntoConstraints = false

        var selectedIdx = 0
        let segWidth: CGFloat = modes.count <= 6 ? 24 : max(19, floor(154.0 / CGFloat(modes.count)))
        for (idx, mode) in modes.enumerated() {
            if let img = symbolImage(mode.sfSymbol, pointSize: 11.5) {
                seg.setImage(img, forSegment: idx)
            } else {
                seg.setLabel(String(mode.title.prefix(3)), forSegment: idx)
            }
            seg.setWidth(segWidth, forSegment: idx)
            if mode.id == activeModeId {
                selectedIdx = idx
                seg.selectedSegmentBezelColor = NSColor(hex: mode.accentHex) ?? .systemBlue
            }
        }
        seg.selectedSegment = selectedIdx
        seg.heightAnchor.constraint(equalToConstant: 30).isActive = true
        self.modeSegmentedControl = seg
        return seg
    }

    private func makeCompactUtilitiesView() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        let undoRedo = NSSegmentedControl()
        undoRedo.segmentCount = 2
        undoRedo.trackingMode = .momentary
        undoRedo.segmentStyle = .rounded
        undoRedo.target = self
        undoRedo.action = #selector(undoRedoSegmentTapped(_:))
        undoRedo.translatesAutoresizingMaskIntoConstraints = false

        if let uImg = symbolImage("arrow.uturn.backward", pointSize: 11) {
            undoRedo.setImage(uImg, forSegment: 0)
        } else {
            undoRedo.setLabel("↩", forSegment: 0)
        }
        if let rImg = symbolImage("arrow.uturn.forward", pointSize: 11) {
            undoRedo.setImage(rImg, forSegment: 1)
        } else {
            undoRedo.setLabel("↪", forSegment: 1)
        }
        undoRedo.setWidth(24, forSegment: 0)
        undoRedo.setWidth(24, forSegment: 1)
        undoRedo.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let collapseBtn = NSButton(title: "", target: self, action: #selector(collapseTapped))
        collapseBtn.image = symbolImage("chevron.down", pointSize: 11)
        if collapseBtn.image == nil { collapseBtn.title = "⌄" }
        collapseBtn.bezelStyle = .rounded
        collapseBtn.bezelColor = NSColor(white: 0.16, alpha: 1.0)
        collapseBtn.translatesAutoresizingMaskIntoConstraints = false
        collapseBtn.widthAnchor.constraint(equalToConstant: 24).isActive = true
        collapseBtn.heightAnchor.constraint(equalToConstant: 30).isActive = true

        stack.addArrangedSubview(undoRedo)
        stack.addArrangedSubview(collapseBtn)
        return stack
    }

    // MARK: - Item Builders

    private func makeTouchBarItem(for ctrl: TouchBarControl, identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let accent = currentMode()?.accentHex ?? "#2563EB"

        switch ctrl.kind {
        case .button:
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = makeActionButtonView(ctrl)
            return item

        case .segmentedGroup:
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = makeSegmentedGroupView(ctrl)
            return item

        case .popoverGroup:
            return makePopoverGroupItem(ctrl, identifier: identifier)

        case .brushSizeSlider:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let w = CGFloat(ctrl.width ?? 128)
            let scrubber = JogScrubberView(frame: NSRect(x: 0, y: 0, width: w, height: 30))
            scrubber.labelText = ctrl.title.isEmpty ? "Size" : ctrl.title
            scrubber.accentColor = NSColor(hex: accent) ?? .systemPurple
            scrubber.pointsPerStep = CGFloat(max(2.5, min(16.0, store.config.brushStepPoints ?? 6.5)))
            scrubber.translatesAutoresizingMaskIntoConstraints = false
            scrubber.widthAnchor.constraint(equalToConstant: w).isActive = true
            scrubber.heightAnchor.constraint(equalToConstant: 30).isActive = true
            scrubber.onStep = { [weak self] steps in
                guard let self else { return }
                self.executor.stepBrushSize(steps: steps, targetPID: self.monitor.state.frontmostPID)
            }
            item.view = scrubber
            return item

        case .fontSizeSlider:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let w = CGFloat(ctrl.width ?? 116)
            let scrubber = JogScrubberView(frame: NSRect(x: 0, y: 0, width: w, height: 30))
            scrubber.labelText = ctrl.title.isEmpty ? "Font" : ctrl.title
            scrubber.accentColor = NSColor(hex: accent) ?? .systemOrange
            scrubber.pointsPerStep = 9.0
            scrubber.translatesAutoresizingMaskIntoConstraints = false
            scrubber.widthAnchor.constraint(equalToConstant: w).isActive = true
            scrubber.heightAnchor.constraint(equalToConstant: 30).isActive = true
            scrubber.onStep = { [weak self] steps in
                guard let self else { return }
                self.executor.stepFontSize(steps: steps, fine: false, targetPID: self.monitor.state.frontmostPID)
            }
            scrubber.onEdgeTap = { [weak self] dir in
                guard let self else { return }
                self.executor.stepFontSize(steps: dir, fine: true, targetPID: self.monitor.state.frontmostPID)
            }
            item.view = scrubber
            return item

        case .opacitySlider:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let val = activeSliderValues["opacity"] ?? 100
            let slider = NSSlider(value: Double(val), minValue: 1, maxValue: 100, target: self, action: #selector(opacityChanged(_:)))
            slider.isContinuous = true
            let pill = makeBoundSliderView(
                title: ctrl.title.isEmpty ? "Op" : ctrl.title,
                slider: slider,
                valueText: "\(val)%",
                width: CGFloat(ctrl.width ?? 186),
                accentHex: accent
            )
            self.opacityValueLabel = pill.valueLabel
            item.view = pill.view
            return item

        case .flowSlider:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let val = activeSliderValues["flow"] ?? 100
            let slider = NSSlider(value: Double(val), minValue: 10, maxValue: 100, target: self, action: #selector(flowInlineChanged(_:)))
            slider.isContinuous = true
            let pill = makeBoundSliderView(
                title: ctrl.title,
                slider: slider,
                valueText: "\(val)%",
                width: CGFloat(ctrl.width ?? 148),
                accentHex: accent
            )
            item.view = pill.view
            return item

        case .flowPopoverSlider:
            return makeFlowPopoverItem(ctrl, identifier: identifier)

        case .divider:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let box = NSBox()
            box.boxType = .separator
            box.translatesAutoresizingMaskIntoConstraints = false
            box.widthAnchor.constraint(equalToConstant: 1).isActive = true
            box.heightAnchor.constraint(equalToConstant: 20).isActive = true
            item.view = box
            return item
        }
    }

    private func makeActionButtonView(_ ctrl: TouchBarControl) -> NSView {
        let iconOnly = (ctrl.iconOnly == true) || ctrl.title.isEmpty
        let btn = ActionButton(title: iconOnly ? "" : ctrl.title, target: self, action: #selector(controlButtonTapped(_:)))
        btn.controlConfig = ctrl
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.setButtonType(.momentaryPushIn)
        btn.bezelStyle = .rounded
        btn.font = NSFont.systemFont(ofSize: 11, weight: .medium)

        if let sym = ctrl.sfSymbol, let img = symbolImage(sym, pointSize: 12) {
            btn.image = img
            btn.imagePosition = iconOnly ? .imageOnly : .imageLeading
            btn.imageHugsTitle = true
        }

        if let hex = ctrl.tintHex, let color = NSColor(hex: hex) {
            btn.bezelColor = color.withAlphaComponent(0.88)
        } else {
            btn.bezelColor = NSColor(white: 0.20, alpha: 1.0)
        }

        btn.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let autoWidth: CGFloat = iconOnly ? 30 : max(52, CGFloat(ctrl.title.count) * 7.5 + 24)
        let w = CGFloat(ctrl.width.map { CGFloat($0) } ?? autoWidth)
        btn.widthAnchor.constraint(equalToConstant: w).isActive = true
        return btn
    }

    private func makeSegmentedGroupView(_ ctrl: TouchBarControl) -> NSView {
        let subs = ctrl.subItems ?? []
        let seg = ActionSegmentedControl()
        seg.subControls = subs
        seg.segmentCount = subs.count
        seg.trackingMode = .momentary
        seg.segmentStyle = .rounded
        seg.target = self
        seg.action = #selector(segmentedGroupTapped(_:))
        seg.translatesAutoresizingMaskIntoConstraints = false

        for (idx, sub) in subs.enumerated() {
            let iconOnly = (sub.iconOnly == true) || sub.title.isEmpty
            let hasIcon = (sub.sfSymbol?.isEmpty == false)
            if let sym = sub.sfSymbol, let img = symbolImage(sym, pointSize: 11.5) {
                seg.setImage(img, forSegment: idx)
            }
            if !iconOnly {
                seg.setLabel(sub.title, forSegment: idx)
            }
            let segWidth: CGFloat
            if let explicitW = sub.width {
                segWidth = CGFloat(explicitW)
            } else {
                segWidth = iconOnly ? 29 : max(36, CGFloat(sub.title.count) * 7.2 + (hasIcon ? 24 : 12))
            }
            seg.setWidth(segWidth, forSegment: idx)
        }

        seg.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return seg
    }

    private func makePopoverGroupItem(_ ctrl: TouchBarControl, identifier: NSTouchBarItem.Identifier) -> NSPopoverTouchBarItem {
        let pop = NSPopoverTouchBarItem(identifier: identifier)
        pop.showsCloseButton = true
        if ctrl.iconOnly != true, !ctrl.title.isEmpty {
            pop.collapsedRepresentationLabel = ctrl.title
        } else {
            pop.collapsedRepresentationLabel = ""
        }
        if let sym = ctrl.sfSymbol, let img = symbolImage(sym, pointSize: 12) {
            pop.collapsedRepresentationImage = img
        }

        let subBar = NSTouchBar()
        subBar.delegate = self
        var subIds: [NSTouchBarItem.Identifier] = []
        for sub in (ctrl.subItems ?? []) {
            let sid = NSTouchBarItem.Identifier("\(IDs.popPrefix)\(ctrl.id).\(sub.id)")
            itemConfigMap[sid] = sub
            subIds.append(sid)
        }
        subBar.defaultItemIdentifiers = subIds
        pop.popoverTouchBar = subBar
        return pop
    }

    private func makeFlowPopoverItem(_ ctrl: TouchBarControl, identifier: NSTouchBarItem.Identifier) -> NSPopoverTouchBarItem {
        let pop = NSPopoverTouchBarItem(identifier: identifier)
        let currentFlow = activeSliderValues["flow"] ?? 100
        pop.collapsedRepresentationLabel = "Flw \(currentFlow)%"
        pop.showsCloseButton = true

        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [IDs.flowSliderItem]

        pop.popoverTouchBar = bar
        pop.pressAndHoldTouchBar = bar
        self.flowPopoverItem = pop
        return pop
    }

    private func makeFlowSliderTouchBarItem(identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        let val = activeSliderValues["flow"] ?? 100
        let accent = currentMode()?.accentHex ?? "#7C3AED"
        let slider = NSSlider(value: Double(val), minValue: 10, maxValue: 100, target: self, action: #selector(flowInlineChanged(_:)))
        slider.isContinuous = true
        let pill = makeBoundSliderView(
            title: "Flow",
            slider: slider,
            valueText: "\(val)%",
            width: 320,
            accentHex: accent
        )
        self.flowPopoverValueLabel = pill.valueLabel
        item.view = pill.view
        return item
    }

    private func makeBoundSliderView(
        title: String,
        slider: NSSlider,
        valueText: String,
        width: CGFloat,
        accentHex: String
    ) -> (view: NSView, valueLabel: NSTextField) {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(white: 0.16, alpha: 1.0).cgColor
        container.layer?.cornerRadius = 6

        let titleLbl = NSTextField(labelWithString: title)
        titleLbl.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        titleLbl.textColor = NSColor.white.withAlphaComponent(0.80)
        titleLbl.setContentHuggingPriority(.required, for: .horizontal)

        let valLbl = NSTextField(labelWithString: valueText)
        valLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        valLbl.textColor = NSColor(hex: accentHex) ?? .systemPurple
        valLbl.alignment = .right
        valLbl.setContentHuggingPriority(.required, for: .horizontal)
        valLbl.widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true

        slider.trackFillColor = NSColor(hex: accentHex) ?? .systemPurple
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let stack = NSStackView(views: [titleLbl, slider, valLbl])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: width),
            container.heightAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        return (container, valLbl)
    }

    private func symbolImage(_ name: String, pointSize: CGFloat) -> NSImage? {
        SafeSymbol.image(name, pointSize: pointSize, weight: .medium)
    }

    @objc private func softEscTapped() {
        let action = AffinityAction(type: .keystroke, key: "escape", modifiers: [], hudLabel: "Esc")
        executor.execute(action, targetPID: monitor.state.frontmostPID, symbolHint: "escape")
    }

    // MARK: - Actions

    @objc private func trayButtonTapped() {
        isManuallyCollapsed = false
        presentBar(scheduleReassert: false)
    }

    @objc private func collapseTapped() {
        isManuallyCollapsed = true
        if let bar = modalTouchBar {
            TouchBarBridge.minimizeSystemModal(bar)
            isBarPresented = false
        }
    }

    @objc private func modeSegmentChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < store.config.modes.count else { return }
        selectMode(store.config.modes[idx].id, showHUD: true)
    }

    @objc private func undoRedoSegmentTapped(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            let action = AffinityAction(type: .keystroke, key: "z", modifiers: ["cmd"], hudLabel: "Undo")
            executor.execute(action, targetPID: monitor.state.frontmostPID, symbolHint: "arrow.uturn.backward")
        } else {
            let action = AffinityAction(type: .keystroke, key: "z", modifiers: ["cmd", "shift"], hudLabel: "Redo")
            executor.execute(action, targetPID: monitor.state.frontmostPID, symbolHint: "arrow.uturn.forward")
        }
    }

    @objc private func controlButtonTapped(_ sender: ActionButton) {
        guard let ctrl = sender.controlConfig, let action = ctrl.action else { return }
        executor.execute(action, targetPID: monitor.state.frontmostPID, symbolHint: ctrl.sfSymbol)
    }

    @objc private func segmentedGroupTapped(_ sender: ActionSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < sender.subControls.count else { return }
        let sub = sender.subControls[idx]
        guard let action = sub.action else { return }
        executor.execute(action, targetPID: monitor.state.frontmostPID, symbolHint: sub.sfSymbol)
    }

    @objc private func opacityChanged(_ sender: NSSlider) {
        let val = max(1, min(100, Int(sender.doubleValue.rounded())))
        let event = NSApp.currentEvent
        let phaseEnded = event?.phase.contains(.ended) == true || event?.phase.contains(.cancelled) == true
        let isEnded = (event?.type == .leftMouseUp) || phaseEnded
        if val != activeSliderValues["opacity"] || isEnded {
            activeSliderValues["opacity"] = val
            opacityValueLabel?.stringValue = "\(val)%"
            executor.setOpacityPercent(val, targetPID: monitor.state.frontmostPID, commitNow: isEnded)
        }
    }

    @objc private func flowInlineChanged(_ sender: NSSlider) {
        applyFlowSliderValue(sender.doubleValue)
    }

    private func applyFlowSliderValue(_ rawValue: Double) {
        let snapped = max(10, min(100, Int((rawValue / 10.0).rounded()) * 10))
        if snapped != activeSliderValues["flow"] {
            activeSliderValues["flow"] = snapped
            flowPopoverValueLabel?.stringValue = "\(snapped)%"
            flowPopoverItem?.collapsedRepresentationLabel = "Flw \(snapped)%"
            flowScrollButton?.title = "Flw \(snapped)%"
            executor.setFlowPercent(snapped, targetPID: monitor.state.frontmostPID)
        }
    }
}
