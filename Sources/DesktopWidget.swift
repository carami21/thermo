//  DesktopWidget.swift — a square glass tile that lives on the desktop.
//
//  Why not WidgetKit? A real macOS widget runs in a sandboxed extension whose
//  timeline refreshes are budgeted by the system — minutes apart, not seconds
//  — and the sandbox blocks the IOKit/SMC access this app depends on. A
//  temperature readout that lags several minutes is worse than none. So the
//  widget is an ordinary window pinned to the desktop window level: it sits
//  above the wallpaper and below every application window, so it is visible
//  when you look at the desktop and covered the moment anything is in front.
//  With click-through on it cannot intercept a single mouse event.

import AppKit

// MARK: - The tile

final class WidgetView: NSView {
    var reading = Reading()
    var unit: TempUnit = .celsius

    /// Tapped without dragging — opens the diagnostics panel.
    var onClick: (() -> Void)?
    /// Finished a drag; the owner persists the new position.
    var onMoved: (() -> Void)?
    var isDraggable = false

    private var dragAnchor: NSPoint?
    private var didDrag = false

    override var isFlipped: Bool { false }

    // Dragging is handled here rather than with isMovableByWindowBackground
    // so a click can be told apart from a drag and still open the panel.
    override func mouseDown(with event: NSEvent) {
        didDrag = false
        dragAnchor = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggable, let anchor = dragAnchor, let window else { return }
        let now = NSEvent.mouseLocation
        if abs(now.x - anchor.x) > 3 || abs(now.y - anchor.y) > 3 { didDrag = true }
        guard didDrag else { return }
        window.setFrameOrigin(NSPoint(x: window.frame.origin.x + (now.x - anchor.x),
                                      y: window.frame.origin.y + (now.y - anchor.y)))
        dragAnchor = now
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchor = nil
        didDrag ? onMoved?() : onClick?()
    }

    private var side: CGFloat { min(bounds.width, bounds.height) }
    private var cornerRadius: CGFloat { side * 0.22 }

    private var shape: NSBezierPath {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawGlass()
        drawRing()
        drawValue()
        drawRim()
    }

    private func drawGlass() {
        NSColor(white: 0.07, alpha: 0.32).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.04).setFill()
        shape.fill()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.18),
                            NSColor.white.withAlphaComponent(0.03),
                            NSColor.clear],
                   atLocations: [0, 0.4, 1], colorSpace: .sRGB)?
            .draw(in: NSRect(x: 0, y: bounds.height * 0.5,
                             width: bounds.width, height: bounds.height * 0.5), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawRim() {
        let inset = bounds.insetBy(dx: 0.5, dy: 0.5)
        let rim = NSBezierPath(roundedRect: inset,
                               xRadius: cornerRadius - 0.5, yRadius: cornerRadius - 0.5)
        rim.lineWidth = 1
        NSColor.white.withAlphaComponent(0.15).setStroke()
        rim.stroke()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: bounds.height * 0.55,
                                  width: bounds.width, height: bounds.height * 0.45)).addClip()
        NSColor.white.withAlphaComponent(0.32).setStroke()
        rim.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawRing() {
        let center = NSPoint(x: bounds.midX, y: bounds.height - side * 0.355)
        let radius = side * 0.185
        let lineWidth = side * 0.052
        let start: CGFloat = 234, sweep: CGFloat = 268

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius,
                        startAngle: start, endAngle: start - sweep, clockwise: true)
        track.lineWidth = lineWidth
        track.lineCapStyle = .round
        Theme.trackFill.setStroke()
        track.stroke()

        if let celsius = reading.coreAverage {
            let fraction = Theme.fraction(celsius)
            let total = sweep * CGFloat(fraction)
            if total > 0.5 {
                let steps = max(2, Int(total / 2))
                let step = total / CGFloat(steps)
                for i in 0 ..< steps {
                    let seg = NSBezierPath()
                    seg.appendArc(withCenter: center, radius: radius,
                                  startAngle: start - step * CGFloat(i),
                                  endAngle: start - step * CGFloat(i + 1) - 0.35,
                                  clockwise: true)
                    seg.lineWidth = lineWidth
                    seg.lineCapStyle = .butt
                    Theme.heat(fraction * Double(i) / Double(steps)).setStroke()
                    seg.stroke()
                }
                func cap(_ angle: CGFloat, _ color: NSColor, glow: Bool) {
                    let r = angle * .pi / 180
                    let p = NSPoint(x: center.x + cos(r) * radius, y: center.y + sin(r) * radius)
                    let dot = NSBezierPath(ovalIn: NSRect(x: p.x - lineWidth / 2,
                                                          y: p.y - lineWidth / 2,
                                                          width: lineWidth, height: lineWidth))
                    color.setFill()
                    if glow {
                        NSGraphicsContext.saveGraphicsState()
                        let s = NSShadow()
                        s.shadowColor = color.withAlphaComponent(0.7)
                        s.shadowBlurRadius = side * 0.05
                        s.shadowOffset = .zero
                        s.set()
                        dot.fill()
                        NSGraphicsContext.restoreGraphicsState()
                    } else { dot.fill() }
                }
                cap(start, Theme.heat(0), glow: false)
                cap(start - total, Theme.heat(fraction), glow: true)
            }
        }

        // Thermometer glyph at the centre of the ring, as in the concept.
        let glyphSize = side * 0.125
        let config = NSImage.SymbolConfiguration(pointSize: glyphSize, weight: .regular)
        if let symbol = NSImage(systemSymbolName: "thermometer.medium",
                                accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            let tintedGlyph = NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                NSColor.white.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tintedGlyph.draw(in: NSRect(x: center.x - symbol.size.width / 2,
                                        y: center.y - symbol.size.height / 2,
                                        width: symbol.size.width, height: symbol.size.height))
        }
    }

    private func drawValue() {
        let text: String
        if let celsius = reading.coreAverage {
            text = String(format: "%.0f", unit.convert(celsius).rounded())
        } else {
            text = "––"
        }
        let number = NSAttributedString(string: text, attributes: [
            .font: Theme.mono(side * 0.215, .light),
            .foregroundColor: NSColor.white,
        ])
        let suffix = NSAttributedString(string: unit.suffix, attributes: [
            .font: NSFont.systemFont(ofSize: side * 0.095, weight: .regular),
            .foregroundColor: NSColor.white,
        ])
        let ns = number.size(), ss = suffix.size()
        let totalWidth = ns.width + ss.width + side * 0.012
        let y = bounds.height - side * 0.80

        number.draw(at: NSPoint(x: bounds.midX - totalWidth / 2, y: y))
        suffix.draw(at: NSPoint(x: bounds.midX - totalWidth / 2 + ns.width + side * 0.012,
                                y: y + (ns.height - ss.height) * 0.42))
    }
}

// MARK: - The window

final class DesktopWidgetController {
    enum Size: Int, CaseIterable {
        case small = 0, medium = 1, large = 2
        var side: CGFloat { [170, 210, 250][rawValue] }
        var title: String { ["Small", "Medium", "Large"][rawValue] }
    }

    enum Corner: Int, CaseIterable {
        case topLeft = 0, topRight = 1, bottomLeft = 2, bottomRight = 3, centre = 4
        var title: String {
            ["Top left", "Top right", "Bottom left", "Bottom right", "Centre"][rawValue]
        }
    }

    private let panel: NSPanel
    private let effect = NSVisualEffectView()
    private let view = WidgetView()

    var isVisible: Bool { panel.isVisible }
    /// Exposed so the self-test can prove the window really sits on the desktop.
    var windowLevel: Int { panel.level.rawValue }
    var frame: NSRect { panel.frame }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 210, height: 210),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false

        // Above the wallpaper, below every application window. This is what
        // keeps it out of the way: anything you open simply covers it.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.addSubview(view)
        panel.contentView = effect
        applySize(.medium)
    }

    private func applyCornerMask(side: CGFloat) {
        let r = side * 0.22
        let box = r * 2 + 1
        let mask = NSImage(size: NSSize(width: box, height: box), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        effect.maskImage = mask
    }

    func applySize(_ size: Size) {
        let side = size.side
        panel.setContentSize(NSSize(width: side, height: side))
        view.frame = NSRect(x: 0, y: 0, width: side, height: side)
        applyCornerMask(side: side)
        view.needsDisplay = true
    }

    /// Locked means "cannot be dragged", not "cannot be clicked" — clicking
    /// still opens the diagnostics panel.
    func setLocked(_ locked: Bool) {
        view.isDraggable = !locked
    }

    /// Full click-through: the widget becomes pure decoration and cannot
    /// intercept any mouse event at all.
    func setClickable(_ clickable: Bool) {
        panel.ignoresMouseEvents = !clickable
    }

    var onClick: (() -> Void)? {
        get { view.onClick }
        set { view.onClick = newValue }
    }

    var onMoved: (() -> Void)? {
        get { view.onMoved }
        set { view.onMoved = newValue }
    }

    func update(reading: Reading, unit: TempUnit) {
        view.reading = reading
        view.unit = unit
        view.needsDisplay = true
    }

    func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }

    func move(to corner: Corner) {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        let s = panel.frame.size
        let m: CGFloat = 24
        let origin: NSPoint
        switch corner {
        case .topLeft:     origin = NSPoint(x: area.minX + m, y: area.maxY - s.height - m)
        case .topRight:    origin = NSPoint(x: area.maxX - s.width - m, y: area.maxY - s.height - m)
        case .bottomLeft:  origin = NSPoint(x: area.minX + m, y: area.minY + m)
        case .bottomRight: origin = NSPoint(x: area.maxX - s.width - m, y: area.minY + m)
        case .centre:      origin = NSPoint(x: area.midX - s.width / 2, y: area.midY - s.height / 2)
        }
        panel.setFrameOrigin(origin)
    }

    func restore(origin: NSPoint?) {
        guard let origin, NSScreen.screens.contains(where: {
            $0.visibleFrame.intersects(NSRect(origin: origin, size: panel.frame.size))
        }) else {
            move(to: .topRight)
            return
        }
        panel.setFrameOrigin(origin)
    }

    var currentOrigin: NSPoint { panel.frame.origin }
}
