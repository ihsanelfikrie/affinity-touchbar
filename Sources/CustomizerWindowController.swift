import AppKit
import Foundation
import UniformTypeIdentifiers
import WebKit

/// Native macOS window hosting the interactive Visual Touch Bar Customizer (WKWebView).
final class CustomizerWindowController: NSWindowController, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private let store: PresetStore
    private let touchBarController: TouchBarController
    private let executor: ActionExecutor
    private let monitor: AffinityMonitor
    private var webView: WKWebView!

    var onConfigSaved: ((PresetConfig) -> Void)?

    init(store: PresetStore, touchBarController: TouchBarController, executor: ActionExecutor, monitor: AffinityMonitor) {
        self.store = store
        self.touchBarController = touchBarController
        self.executor = executor
        self.monitor = monitor

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AffinityTouchBar — Dashboard & Customizer"
        window.minSize = NSSize(width: 920, height: 580)
        window.backgroundColor = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()

        super.init(window: window)
        window.delegate = self
        setupWebView()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showCustomizer() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        pushInitialState()
    }

    func windowWillClose(_ notification: Notification) {
        // Restore accessory (menu-bar-only) policy when Customizer window closes
        NSApp.setActivationPolicy(.accessory)
    }

    private func setupWebView() {
        guard let contentView = window?.contentView else { return }

        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "customizer")

        webView = WKWebView(frame: contentView.bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        contentView.addSubview(webView)

        if let htmlURL = Bundle.main.url(forResource: "customizer", withExtension: "html") {
            webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        } else {
            let fallbackURL = URL(fileURLWithPath: "/Users/macbook/AffinityTouchBar/assets/customizer.html")
            if FileManager.default.fileExists(atPath: fallbackURL.path) {
                webView.loadFileURL(fallbackURL, allowingReadAccessTo: fallbackURL.deletingLastPathComponent())
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pushInitialState()
    }

    private func pushInitialState() {
        guard let webView else { return }
        let encoder = JSONEncoder()
        guard let cfgData = try? encoder.encode(store.config),
              let cfgJson = String(data: cfgData, encoding: .utf8) else { return }

        let hwInfo: [String: Any] = [
            "model": TouchBarHardware.modelIdentifier,
            "arch": TouchBarHardware.architectureLabel,
            "physicalEsc": TouchBarHardware.hasPhysicalEscapeKey,
            "touchBarSupported": TouchBarBridge.isSupported,
            "accessibilityGranted": ActionExecutor.isAccessibilityGranted,
            "affinityRunning": monitor.state.isAffinityRunning,
            "activeModeId": touchBarController.currentModeId,
            "presetsPath": store.userPresetsURL.path
        ]
        guard let hwData = try? JSONSerialization.data(withJSONObject: hwInfo),
              let hwJson = String(data: hwData, encoding: .utf8) else { return }

        let js = "window.__initCustomizer && window.__initCustomizer(\(cfgJson), \(hwJson));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func refreshRuntimeStatus() {
        guard let webView, window?.isVisible == true else { return }
        let hwInfo: [String: Any] = [
            "model": TouchBarHardware.modelIdentifier,
            "arch": TouchBarHardware.architectureLabel,
            "physicalEsc": TouchBarHardware.hasPhysicalEscapeKey,
            "touchBarSupported": TouchBarBridge.isSupported,
            "accessibilityGranted": ActionExecutor.isAccessibilityGranted,
            "affinityRunning": monitor.state.isAffinityRunning,
            "activeModeId": touchBarController.currentModeId,
            "presetsPath": store.userPresetsURL.path
        ]
        guard let hwData = try? JSONSerialization.data(withJSONObject: hwInfo),
              let hwJson = String(data: hwData, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.__updateRuntimeStatus && window.__updateRuntimeStatus(\(hwJson));", completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "saveConfig":
            guard let jsonStr = body["configJson"] as? String,
                  let data = jsonStr.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(PresetConfig.self, from: data) else {
                sendToast("Gagal membaca konfigurasi JSON", isError: true)
                return
            }
            if store.saveConfig(decoded) {
                onConfigSaved?(decoded)
                sendToast("Konfigurasi disimpan & diterapkan ke Touch Bar!", isError: false)
            } else {
                sendToast("Gagal menyimpan file presets.json", isError: true)
            }

        case "previewMode":
            if let modeId = body["modeId"] as? String {
                touchBarController.selectMode(modeId, showHUD: false)
            }

        case "resetDefaults":
            let alert = NSAlert()
            alert.messageText = "Reset ke Preset Default?"
            alert.informativeText = "Semua kustomisasi Touch Bar saat ini akan dikembalikan ke preset bawaan AffinityTouchBar."
            alert.addButton(withTitle: "Reset")
            alert.addButton(withTitle: "Batal")
            if let win = window {
                alert.beginSheetModal(for: win) { [weak self] resp in
                    guard resp == .alertFirstButtonReturn, let self else { return }
                    if self.store.resetToDefaults() {
                        self.onConfigSaved?(self.store.config)
                        self.pushInitialState()
                        self.sendToast("Preset dikembalikan ke default", isError: false)
                    }
                }
            }

        case "exportPresets":
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "AffinityTouchBar-Preset.json"
            if #available(macOS 11.0, *) {
                panel.allowedContentTypes = [.json]
            } else {
                panel.allowedFileTypes = ["json"]
            }
            if let win = window {
                panel.beginSheetModal(for: win) { [weak self] resp in
                    guard resp == .OK, let url = panel.url, let self else { return }
                    if self.store.exportPresets(to: url) {
                        self.sendToast("Preset berhasil di-export!", isError: false)
                    } else {
                        self.sendToast("Gagal export preset", isError: true)
                    }
                }
            }

        case "importPresets":
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            if #available(macOS 11.0, *) {
                panel.allowedContentTypes = [.json]
            } else {
                panel.allowedFileTypes = ["json"]
            }
            if let win = window {
                panel.beginSheetModal(for: win) { [weak self] resp in
                    guard resp == .OK, let url = panel.url, let self else { return }
                    if self.store.importPresets(from: url) {
                        self.onConfigSaved?(self.store.config)
                        self.pushInitialState()
                        self.sendToast("Preset berhasil di-import & diterapkan!", isError: false)
                    } else {
                        self.sendToast("File JSON preset tidak valid", isError: true)
                    }
                }
            }

        case "openAccessibility":
            ActionExecutor.promptAccessibilityIfNeeded()
            ActionExecutor.openAccessibilitySettings()

        case "togglePreview":
            touchBarController.isPreviewPinned.toggle()
            sendToast(
                touchBarController.isPreviewPinned ? "Preview Touch Bar dipin (selalu tampil)" : "Preview Touch Bar kembali otomatis saat Affinity aktif",
                isError: false
            )

        case "testAction":
            guard let actionJson = body["actionJson"] as? String,
                  let data = actionJson.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(AffinityAction.self, from: data) else {
                sendToast("Format aksi tidak valid untuk dites", isError: true)
                return
            }
            guard let pid = monitor.runningAffinityPID else {
                sendToast("Buka Affinity dulu agar aksi bisa langsung dicoba", isError: true)
                return
            }
            let sym = body["sfSymbol"] as? String
            executor.testActionFromDashboard(decoded, targetPID: pid, symbolHint: sym)
            sendToast("Menjalankan di Affinity: \(decoded.hudLabel ?? "Aksi")", isError: false)

        case "revealPresets":
            NSWorkspace.shared.activateFileViewerSelecting([store.userPresetsURL])

        default:
            break
        }
    }

    private func sendToast(_ msg: String, isError: Bool) {
        let escaped = msg
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        webView?.evaluateJavaScript("window.__showToast && window.__showToast(\"\(escaped)\", \(isError));", completionHandler: nil)
    }
}
