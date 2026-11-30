import AppKit

/// Subtle non-activating floating pill HUD shown briefly when Touch Bar sliders or actions fire.
/// Optimized to update in-place without forcing full window relayout during rapid slider drags.
final class HUDOverlayController {
    private var panel: NSPanel?
    private var labelField: NSTextField?
    private var iconView: NSImageView?
    private var hideWorkItem: DispatchWorkItem?
    private var currentSymbolName: String?
    var isEnabled: Bool = true

    func show(text: String, symbolName: String? = nil) {
        guard isEnabled else { return }
        if Thread.isMainThread {
            present(text: text, symbolName: symbolName)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.present(text: text, symbolName: symbolName)
            }
        }
    }

    private func present(text: String, symbolName: String?) {
        let panel = ensurePanel()
        labelField?.stringValue = text

        if currentSymbolName != symbolName {
            currentSymbolName = symbolName
            if let img = SafeSymbol.image(symbolName, pointSize: 13, weight: .semibold) {
                iconView?.image = img
                iconView?.isHidden = false
            } else {
                iconView?.isHidden = true
            }
        }

        if !panel.isVisible || panel.alphaValue < 0.99 {
            let textW = (text as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            ]).width
            let hasIcon = iconView?.isHidden == false
            let desiredWidth = min(380, max(210, ceil(textW) + (hasIcon ? 56 : 34)))
            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let frame = screen.visibleFrame
                let height: CGFloat = 34
                let x = frame.midX - (desiredWidth / 2.0)
                let y = frame.minY + 26
                panel.setFrame(NSRect(x: x, y: y, width: desiredWidth, height: height), display: false)
            }
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        } else if let textField = labelField {
            let textW = (textField.stringValue as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            ]).width
            let hasIcon = iconView?.isHidden == false
            let needed = min(380, max(210, ceil(textW) + (hasIcon ? 56 : 34)))
            if needed > panel.frame.width, let screen = NSScreen.main ?? NSScreen.screens.first {
                let frame = screen.visibleFrame
                panel.setFrame(NSRect(x: frame.midX - needed / 2.0, y: frame.minY + 26, width: needed, height: 34), display: false)
            }
        }

        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                self?.panel?.animator().alphaValue = 0.0
            } completionHandler: {
                if self?.panel?.alphaValue == 0.0 {
                    self?.panel?.orderOut(nil)
                }
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel { return existing }

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 34),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]

        let blur = NSVisualEffectView(frame: p.contentView!.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 17
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.5
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false

        let iv = NSImageView()
        iv.contentTintColor = .white
        iv.setContentHuggingPriority(.required, for: .horizontal)

        let tf = NSTextField(labelWithString: "")
        tf.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        tf.textColor = .white
        tf.alignment = .center
        tf.lineBreakMode = .byTruncatingTail

        stack.addArrangedSubview(iv)
        stack.addArrangedSubview(tf)

        blur.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: blur.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: blur.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: blur.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: blur.trailingAnchor, constant: -14)
        ])

        p.contentView = blur
        self.panel = p
        self.iconView = iv
        self.labelField = tf
        return p
    }
}
