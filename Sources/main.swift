import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: PresetStore!
    private var hud: HUDOverlayController!
    private var executor: ActionExecutor!
    private var monitor: AffinityMonitor!
    private var touchBarController: TouchBarController!
    private var menuBarController: MenuBarController!
    private var hotKeyManager: HotKeyManager!
    private var customizerController: CustomizerWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenuForTextEditing()

        store = PresetStore()
        hud = HUDOverlayController()
        hud.isEnabled = store.config.showHUD
        executor = ActionExecutor(hud: hud)
        monitor = AffinityMonitor(targetBundleIds: store.config.targetBundleIds)
        touchBarController = TouchBarController(
            store: store,
            executor: executor,
            monitor: monitor,
            hud: hud
        )
        menuBarController = MenuBarController(
            store: store,
            monitor: monitor,
            touchBarController: touchBarController,
            hud: hud
        )
        hotKeyManager = HotKeyManager()
        hotKeyManager.onHotKey = { [weak self] kind in
            guard let self, let pid = self.monitor.state.frontmostPID else { return }
            switch kind {
            case .goldenScaleUp:
                self.executor.triggerGoldenRatioScaleUp(targetPID: pid)
            case .goldenScaleDown:
                self.executor.triggerGoldenRatioScaleDown(targetPID: pid)
            case .duplicateGolden:
                self.executor.triggerDuplicateGoldenRatioDown(targetPID: pid)
            case .fontStepUp:
                self.executor.stepFontSize(steps: 1, fine: false, targetPID: pid)
            case .fontStepDown:
                self.executor.stepFontSize(steps: -1, fine: false, targetPID: pid)
            }
        }

        monitor.onStateChanged = { [weak self] state in
            guard let self else { return }
            if !state.isAffinityRunning {
                self.executor.invalidateMenuCache()
            }
            self.touchBarController.updateVisibility()
            self.menuBarController.rebuildMenu()
            self.syncHotKeys(with: state)
            self.customizerController?.refreshRuntimeStatus()
        }
        monitor.onSystemWake = { [weak self] in
            self?.touchBarController.handleSystemWake()
            self?.menuBarController.rebuildMenu()
        }
        touchBarController.onModeChanged = { [weak self] _ in
            self?.menuBarController.rebuildMenu()
        }
        menuBarController.onOpenCustomizer = { [weak self] in
            self?.openCustomizer()
        }
        menuBarController.onAccessibilityChanged = { [weak self] in
            self?.customizerController?.refreshRuntimeStatus()
        }

        touchBarController.start()
        syncHotKeys(with: monitor.state)

        if !ActionExecutor.isAccessibilityGranted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                ActionExecutor.promptAccessibilityIfNeeded()
            }
        }
    }

    private func syncHotKeys(with state: AffinityState) {
        let enabled = (store.config.enableTextHotkeys ?? true) && (state.frontmostPID != nil)
        hotKeyManager.setActive(enabled)
    }

    private func openCustomizer() {
        if customizerController == nil {
            let ctrl = CustomizerWindowController(
                store: store,
                touchBarController: touchBarController,
                executor: executor,
                monitor: monitor
            )
            ctrl.onConfigSaved = { [weak self] newCfg in
                guard let self else { return }
                self.hud.isEnabled = newCfg.showHUD
                self.monitor.updateTargetBundleIds(newCfg.targetBundleIds)
                self.touchBarController.reloadPresets()
                self.menuBarController.rebuildMenu()
                self.syncHotKeys(with: self.monitor.state)
            }
            customizerController = ctrl
        }
        customizerController?.showCustomizer()
    }

    private func installMainMenuForTextEditing() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit AffinityTouchBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let winMenuItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenuItem.submenu = winMenu
        mainMenu.addItem(winMenuItem)

        NSApp.mainMenu = mainMenu
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
