//  GlassPanel.swift — the floating glass popover under the menu bar item.
//
//  An NSMenu cannot host a genuinely translucent surface: it paints its own
//  background behind whatever view you give it. So the panel is a borderless
//  NSPanel whose content is an NSVisualEffectView (the real blur), masked to
//  rounded corners, with PanelView drawing the glass treatment on top.

import AppKit

final class GlassPanelController {
    let content = PanelView()

    private let panel: NSPanel
    private let effect = NSVisualEffectView()
    private let gear = NSButton()
    private var outsideClickMonitor: Any?

    /// Called when the gear is pressed; the delegate shows the settings menu.
    var onSettings: ((NSButton) -> Void)?

    var isVisible: Bool { panel.isVisible }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 400),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        applyCornerMask()

        // Vibrancy would wash out the hand-drawn gradient; keep it literal.
        effect.appearance = NSAppearance(named: .vibrantDark)

        gear.image = NSImage(systemSymbolName: "gearshape",
                             accessibilityDescription: "Settings")
        gear.isBordered = false
        gear.imageScaling = .scaleProportionallyUpOrDown
        gear.contentTintColor = NSColor.white.withAlphaComponent(0.45)
        gear.target = self
        gear.action = #selector(settingsPressed)

        effect.addSubview(content)
        effect.addSubview(gear)
        panel.contentView = effect
    }

    private func applyCornerMask() {
        let r = PanelView.cornerRadius
        let side = r * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        effect.maskImage = mask
    }

    @objc private func settingsPressed() { onSettings?(gear) }

    /// Push a fresh sample into the view and resize if the row count changed.
    func update(reading: Reading, history: [Double], unit: TempUnit, note: String?) {
        content.reading = reading
        content.history = history
        content.unit = unit
        content.statusNote = note

        let height = content.fittingHeight
        let size = NSSize(width: PanelView.width, height: height)
        if panel.frame.size != size {
            panel.setContentSize(size)
            content.frame = NSRect(origin: .zero, size: size)
            gear.frame = NSRect(x: size.width - 36, y: size.height - 30, width: 18, height: 18)
        }
        content.needsDisplay = true
    }

    // MARK: Presentation

    func toggle(relativeTo button: NSStatusBarButton) {
        isVisible ? hide() : show(relativeTo: button)
    }

    func show(relativeTo button: NSStatusBarButton) {
        guard let barWindow = button.window else { return }
        show(anchor: barWindow.convertToScreen(button.convert(button.bounds, to: nil)))
    }

    func toggle(anchor: NSRect) {
        isVisible ? hide() : show(anchor: anchor)
    }

    func show(anchor onScreen: NSRect) {
        let size = panel.frame.size

        var x = onScreen.midX - size.width / 2
        var y = onScreen.minY - size.height - 6

        // Keep the panel fully on whichever screen the menu bar item lives on.
        if let visible = (NSScreen.screens.first { $0.frame.intersects(onScreen) }
                          ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
            if y < visible.minY + 8 { y = visible.minY + 8 }
        }

        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        startWatchingForOutsideClicks()
    }

    func hide() {
        stopWatchingForOutsideClicks()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.10
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
        })
    }

    /// The panel never becomes key (that would steal focus), so dismissal is
    /// driven by watching for clicks that land in any other application.
    private func startWatchingForOutsideClicks() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.hide()
            }
    }

    private func stopWatchingForOutsideClicks() {
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m) }
        outsideClickMonitor = nil
    }
}
