import AppKit
import Foundation

/// Controls the macOS status bar menu for AffinityTouchBar.
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let store: PresetStore
    private let monitor: AffinityMonitor
    private let touchBarController: TouchBarController
    private let hud: HUDOverlayController

    private let launchAgentLabel = "com.ihsanelfikrie.AffinityTouchBar"
    private var axPollTimer: Timer?

    var onOpenCustomizer: (() -> Void)?
    var onAccessibilityChanged: (() -> Void)?

    init(
        store: PresetStore,
        monitor: AffinityMonitor,
        touchBarController: TouchBarController,
        hud: HUDOverlayController
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.store = store
        self.monitor = monitor
        self.touchBarController = touchBarController
        self.hud = hud
        super.init()
        setupStatusButton()
        observeAccessibilityChanges()
        startPollingAccessibilityIfNeeded()
        rebuildMenu()
    }

    deinit {
        axPollTimer?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private func startPollingAccessibilityIfNeeded() {
        guard !ActionExecutor.isAccessibilityGranted else { return }
        axPollTimer?.invalidate()
        axPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if ActionExecutor.isAccessibilityGranted {
                timer.invalidate()
                self.axPollTimer = nil
                self.rebuildMenu()
                self.onAccessibilityChanged?()
                self.hud.show(text: "Izin Accessibility aktif! Siap dipakai di Affinity.", symbolName: "checkmark.shield")
            }
        }
    }

    private func observeAccessibilityChanges() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(accessibilityStatusChanged),
            name: NSNotification.Name("com.apple.accessibility.api"),
            object: nil
        )
    }

    @objc private func accessibilityStatusChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.rebuildMenu()
            if ActionExecutor.isAccessibilityGranted {
                self?.hud.show(text: "Izin Accessibility aktif!", symbolName: "checkmark.shield")
            }
        }
    }

    private func setupStatusButton() {
        if let button = statusItem.button {
            if let img = SafeSymbol.image("paintbrush.pointed.fill", pointSize: 14)
                ?? SafeSymbol.image("square.3.layers.3d", pointSize: 14) {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "AffTB"
            }
            button.toolTip = "AffinityTouchBar"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func rebuildMenu() {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()

        // Status Header
        let state = monitor.state
        let statusTitle: String
        if let name = state.frontmostName {
            statusTitle = "Aktif di: \(name)"
        } else if state.isAffinityRunning {
            statusTitle = "Affinity berjalan di background"
        } else {
            statusTitle = "Menunggu Affinity dibuka..."
        }
        let statusEntry = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)

        if !TouchBarBridge.isSupported {
            let unsupported = NSMenuItem(title: "Touch Bar API tidak terdeteksi di sistem ini", action: nil, keyEquivalent: "")
            unsupported.isEnabled = false
            menu.addItem(unsupported)
        }

        if ActionExecutor.isAccessibilityGranted {
            let axItem = NSMenuItem(title: "Izin Accessibility: Aktif", action: nil, keyEquivalent: "")
            axItem.isEnabled = false
            menu.addItem(axItem)
        } else {
            let axItem = NSMenuItem(title: "Perlu Izin Accessibility (Klik untuk Perbaiki)...", action: #selector(grantAccessibility), keyEquivalent: "")
            axItem.target = self
            menu.addItem(axItem)
        }

        menu.addItem(.separator())

        // Modes
        let modeHeader = NSMenuItem(title: "Mode Touch Bar", action: nil, keyEquivalent: "")
        modeHeader.isEnabled = false
        menu.addItem(modeHeader)

        for mode in store.config.modes {
            let item = NSMenuItem(title: mode.title, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.id
            item.state = (mode.id == touchBarController.currentModeId) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // Toggles
        let previewItem = NSMenuItem(title: "Selalu Tampilkan Preview di Touch Bar", action: #selector(togglePreview), keyEquivalent: "p")
        previewItem.keyEquivalentModifierMask = [.command, .option]
        previewItem.target = self
        previewItem.state = touchBarController.isPreviewPinned ? .on : .off
        menu.addItem(previewItem)

        let hudItem = NSMenuItem(title: "Tampilkan HUD Overlay di Layar", action: #selector(toggleHUD), keyEquivalent: "")
        hudItem.target = self
        hudItem.state = hud.isEnabled ? .on : .off
        menu.addItem(hudItem)

        let loginItem = NSMenuItem(title: "Jalankan Otomatis Saat Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLaunchAgentInstalled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        // Presets & Customizer
        let openCustomizerItem = NSMenuItem(title: "Buka Dashboard & Customizer...", action: #selector(openCustomizerAction), keyEquivalent: ",")
        openCustomizerItem.target = self
        menu.addItem(openCustomizerItem)

        let openPresets = NSMenuItem(title: "Edit Presets JSON (Raw)...", action: #selector(openPresets), keyEquivalent: "")
        openPresets.target = self
        menu.addItem(openPresets)

        let reloadPresets = NSMenuItem(title: "Muat Ulang Presets", action: #selector(reloadPresetsAction), keyEquivalent: "r")
        reloadPresets.target = self
        menu.addItem(reloadPresets)

        let resetPresets = NSMenuItem(title: "Reset Presets ke Default", action: #selector(resetPresetsAction), keyEquivalent: "")
        resetPresets.target = self
        menu.addItem(resetPresets)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(title: "Tentang AffinityTouchBar", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let revealItem = NSMenuItem(title: "Tunjukkan App di Finder...", action: #selector(revealAppInFinder), keyEquivalent: "")
        revealItem.target = self
        menu.addItem(revealItem)

        if !Bundle.main.bundleURL.path.hasPrefix("/Applications/") {
            let installItem = NSMenuItem(title: "Pasang ke /Applications...", action: #selector(installToApplications), keyEquivalent: "")
            installItem.target = self
            menu.addItem(installItem)
        }

        let restartItem = NSMenuItem(title: "Restart AffinityTouchBar", action: #selector(restartApp), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        let quitItem = NSMenuItem(title: "Keluar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func grantAccessibility() {
        ActionExecutor.promptAccessibilityIfNeeded()
        ActionExecutor.openAccessibilitySettings()
        startPollingAccessibilityIfNeeded()

        let alert = NSAlert()
        alert.messageText = "Cara Mengatasi Accessibility yang Masih Meminta Izin"
        alert.informativeText = "Di macOS, menyalakan-mematikan toggle lama tidak memperbarui izin setelah app diperbarui (ad-hoc build).\n\nLakukan 1x langkah ini:\n1. Di System Settings > Accessibility, klik 'AffinityTouchBar' lalu tekan tombol minus (-) untuk menghapus entri lama.\n2. Klik tombol plus (+) dan pilih file AffinityTouchBar.app yang sekarang.\n3. Atau salin perintah reset di bawah lalu jalankan di Terminal, kemudian Restart app."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Tunjukkan App di Finder")
        alert.addButton(withTitle: "Salin Perintah Reset TCC")
        alert.addButton(withTitle: "Restart App")
        alert.addButton(withTitle: "Tutup")
        NSApp.activate(ignoringOtherApps: true)
        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn {
            revealAppInFinder()
        } else if resp == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("tccutil reset Accessibility com.ihsanelfikrie.AffinityTouchBar", forType: .string)
            hud.show(text: "Perintah tccutil disalin ke Clipboard", symbolName: "doc.on.clipboard")
        } else if resp == .alertThirdButtonReturn {
            restartApp()
        }
    }

    @objc private func installToApplications() {
        let src = Bundle.main.bundleURL
        let dst = URL(fileURLWithPath: "/Applications/AffinityTouchBar.app")
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.copyItem(at: src, to: dst)
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: dst, configuration: config) { _, _ in
                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Gagal menyalin ke /Applications"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    @objc private func restartApp() {
        let appURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        touchBarController.selectMode(id, showHUD: true)
    }

    @objc private func togglePreview() {
        touchBarController.isPreviewPinned.toggle()
        hud.show(
            text: touchBarController.isPreviewPinned ? "Preview Touch Bar: Aktif" : "Preview Touch Bar: Auto Affinity",
            symbolName: "rectangle.compress.vertical"
        )
    }

    @objc private func toggleHUD() {
        hud.isEnabled.toggle()
        if hud.isEnabled {
            hud.show(text: "HUD Feedback: Aktif", symbolName: "sparkles")
        }
    }

    @objc private func openCustomizerAction() {
        onOpenCustomizer?()
    }

    @objc private func openPresets() {
        store.openUserPresetsFile()
    }

    @objc private func reloadPresetsAction() {
        if store.reload() {
            monitor.updateTargetBundleIds(store.config.targetBundleIds)
            touchBarController.reloadPresets()
            hud.show(text: "Presets dimuat ulang", symbolName: "arrow.clockwise")
        } else {
            hud.show(text: "Format presets.json tidak valid", symbolName: "exclamationmark.triangle")
        }
    }

    @objc private func resetPresetsAction() {
        if store.resetToDefaults() {
            monitor.updateTargetBundleIds(store.config.targetBundleIds)
            touchBarController.reloadPresets()
            hud.show(text: "Presets dikembalikan ke default", symbolName: "checkmark.circle")
        }
    }

    @objc private func showAbout() {
        let escDesc = TouchBarHardware.hasPhysicalEscapeKey ? "Physical Esc" : "Software Esc"
        let alert = NSAlert()
        alert.messageText = "AffinityTouchBar v1.5.0"
        alert.informativeText = "Open-source Touch Bar companion untuk Affinity (v3 by Canva & v1/v2) di semua MacBook Pro Touch Bar (Intel & Apple Silicon).\n\nPerangkat: \(TouchBarHardware.modelIdentifier) (\(TouchBarHardware.architectureLabel), \(escDesc))\nPreset aktif: \(store.userPresetsURL.path)"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - LaunchAgent Helper (Compatible with macOS 12+ Intel & Apple Silicon)

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(launchAgentLabel).plist")
    }

    private func isLaunchAgentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    @objc private func toggleLaunchAtLogin() {
        let fm = FileManager.default
        if isLaunchAgentInstalled() {
            try? fm.removeItem(at: launchAgentURL)
            hud.show(text: "Auto-Launch dinonaktifkan", symbolName: "power")
            return
        }

        let executablePath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
        let plist: [String: Any] = [
            "Label": launchAgentLabel,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        try? fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL, options: .atomic)
            hud.show(text: "Auto-Launch aktif saat login", symbolName: "power")
        }
    }
}
