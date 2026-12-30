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
    /// Asks the owner where this drag is allowed to land: it keeps the tile
    /// on a screen and snaps it to edges and centre lines.
    var settle: ((NSPoint, NSSize, Bool) -> NSPoint)?

    var isDraggable = false {
        didSet {
            guard isDraggable != oldValue else { return }
            needsDisplay = true
        }
    }

    /// Where in the tile the drag began. Holding the grab point rather than
    /// accumulating deltas means clamping at a screen edge cannot desync the
    /// tile from the cursor — it picks the drag back up exactly.
    private var grabOffset: NSSize?
    private var pressedAt: NSPoint?
    private var didDrag = false
    /// Internal rather than private so the self-test can render the hover
    /// state offscreen — a cursor cannot be faked in a headless run.
    var isHovered = false {
        didSet { needsDisplay = true }
    }
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { false }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if isDraggable { NSCursor.openHand.set() }
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
        needsDisplay = true
    }

    // Dragging is handled here rather than with isMovableByWindowBackground
    // so a click can be told apart from a drag and still open the panel.
    override func mouseDown(with event: NSEvent) {
        didDrag = false
        let mouse = NSEvent.mouseLocation
        pressedAt = mouse
        if let window {
            grabOffset = NSSize(width: mouse.x - window.frame.origin.x,
                                height: mouse.y - window.frame.origin.y)
        }
        if isDraggable { NSCursor.closedHand.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggable, let offset = grabOffset, let start = pressedAt,
              let window else { return }
        let now = NSEvent.mouseLocation
        if abs(now.x - start.x) > 3 || abs(now.y - start.y) > 3 { didDrag = true }
        guard didDrag else { return }
        let proposed = NSPoint(x: now.x - offset.width, y: now.y - offset.height)
        // Option-drag places it to the pixel, with no snapping.
        let freeform = event.modifierFlags.contains(.option)
        window.setFrameOrigin(settle?(proposed, window.frame.size, freeform) ?? proposed)
    }

    override func mouseUp(with event: NSEvent) {
        grabOffset = nil
        pressedAt = nil
        if isDraggable { (isHovered ? NSCursor.openHand : NSCursor.arrow).set() }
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
        drawGrabHint()
    }

    /// Hovering an unlocked tile brightens the rim and shows a move glyph —
    /// without it there is nothing on screen to say the tile can be dragged,
    /// which is exactly how the first version read as nailed down.
    private func drawGrabHint() {
        guard isDraggable, isHovered else { return }

        let inset = bounds.insetBy(dx: 0.75, dy: 0.75)
        let rim = NSBezierPath(roundedRect: inset,
                               xRadius: cornerRadius - 0.75, yRadius: cornerRadius - 0.75)
        rim.lineWidth = 1.5
        NSColor.white.withAlphaComponent(0.4).setStroke()
        rim.stroke()

        let config = NSImage.SymbolConfiguration(pointSize: side * 0.1, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right",
                                   accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let glyph = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            NSColor.white.withAlphaComponent(0.8).set()
            rect.fill(using: .sourceAtop)
            return true
        }
        glyph.draw(in: NSRect(x: bounds.midX - symbol.size.width / 2,
                              y: side * 0.065,
                              width: symbol.size.width, height: symbol.size.height))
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

extension DesktopWidgetController {
    /// Renders the tile offscreen at a given state. Used by the self-test to
    /// prove the hover affordance actually draws.
    func renderPNG(hovered: Bool, to path: String) -> Bool {
        let side = panel.frame.width
        let shot = WidgetView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        shot.reading = view.reading
        shot.unit = view.unit
        shot.isDraggable = true
        shot.isHovered = hovered
        guard let rep = shot.bitmapImageRepForCachingDisplay(in: shot.bounds) else { return false }
        shot.cacheDisplay(in: shot.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}

// MARK: - Where the tile sits

/// A remembered position. The absolute origin alone is not enough: unplug a
/// display or change its resolution and those coordinates can land nowhere,
/// so the fraction across the screen is kept alongside it as a fallback.
struct WidgetPlacement {
    var displayID: Int
    var relX: Double
    var relY: Double
    var originX: Double
    var originY: Double
}

// MARK: - The window

final class DesktopWidgetController {
    enum Size: Int, CaseIterable {
        case small = 0, medium = 1, large = 2, extraLarge = 3
        var side: CGFloat { [170, 210, 250, 300][rawValue] }
        var title: String { ["Small", "Medium", "Large", "Extra large"][rawValue] }
    }

    /// How close to an edge or centre line a drag snaps, and how far the
    /// snapped tile sits from the edge it caught.
    private static let snapThreshold: CGFloat = 14
    private static let edgeMargin: CGFloat = 24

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
        view.settle = { [weak self] proposed, size, freeform in
            self?.settle(proposed, size: size, freeform: freeform) ?? proposed
        }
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
        // A bigger tile pinned near an edge would otherwise hang off it.
        reclampIntoScreens()
    }

    /// 0.2–1.0. Below about 0.2 the tile is invisible and unfindable, so the
    /// range stops short of transparent.
    func setOpacity(_ value: Double) {
        panel.alphaValue = CGFloat(min(max(value, 0.2), 1.0))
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
        let m = Self.edgeMargin
        let origin: NSPoint
        switch corner {
        case .topLeft:     origin = NSPoint(x: area.minX + m, y: area.maxY - s.height - m)
        case .topRight:    origin = NSPoint(x: area.maxX - s.width - m, y: area.maxY - s.height - m)
        case .bottomLeft:  origin = NSPoint(x: area.minX + m, y: area.minY + m)
        case .bottomRight: origin = NSPoint(x: area.maxX - s.width - m, y: area.minY + m)
        case .centre:      origin = NSPoint(x: area.midX - s.width / 2, y: area.midY - s.height / 2)
        }
        panel.setFrameOrigin(Self.clamp(origin, size: s, into: area))
    }

    // MARK: Dragging

    /// Decides where a drag may land: snap to the edges and centre lines of
    /// whichever screen the cursor is over, then clamp so the whole tile
    /// stays on that screen. Clamping is what makes free placement safe —
    /// a tile dragged off the edge would otherwise be unreachable.
    func settle(_ proposed: NSPoint, size: NSSize, freeform: Bool) -> NSPoint {
        let area = screenForDrag(proposed: proposed, size: size).visibleFrame
        var p = proposed

        if !freeform {
            let m = Self.edgeMargin
            let xs = [area.minX + m, area.maxX - size.width - m, area.midX - size.width / 2]
            let ys = [area.minY + m, area.maxY - size.height - m, area.midY - size.height / 2]
            if let x = xs.min(by: { abs($0 - p.x) < abs($1 - p.x) }),
               abs(x - p.x) <= Self.snapThreshold { p.x = x }
            if let y = ys.min(by: { abs($0 - p.y) < abs($1 - p.y) }),
               abs(y - p.y) <= Self.snapThreshold { p.y = y }
        }

        return Self.clamp(p, size: size, into: area)
    }

    /// The bounds a drag at this point is held to — the self-test works out
    /// what to expect from the same screen the drag itself would use.
    func dragArea(for proposed: NSPoint, size: NSSize) -> NSRect {
        screenForDrag(proposed: proposed, size: size).visibleFrame
    }

    /// The screen under the cursor, so dragging onto a second display hands
    /// the tile to that display's bounds rather than the one it came from.
    private func screenForDrag(proposed: NSPoint, size: NSSize) -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) { return screen }
        let centre = NSPoint(x: proposed.x + size.width / 2, y: proposed.y + size.height / 2)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { return screen }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    static func clamp(_ p: NSPoint, size: NSSize, into area: NSRect) -> NSPoint {
        NSPoint(x: min(max(p.x, area.minX), max(area.minX, area.maxX - size.width)),
                y: min(max(p.y, area.minY), max(area.minY, area.maxY - size.height)))
    }

    // MARK: Persisting the position

    private static func displayID(of screen: NSScreen) -> Int {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
            .intValue ?? 0
    }

    private func screenHoldingWidget() -> NSScreen? {
        let centre = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        return NSScreen.screens.first { $0.frame.contains(centre) } ?? NSScreen.main
    }

    var placement: WidgetPlacement? {
        guard let screen = screenHoldingWidget() else { return nil }
        let area = screen.visibleFrame
        let o = panel.frame.origin, s = panel.frame.size
        let spanX = max(1, area.width - s.width)
        let spanY = max(1, area.height - s.height)
        return WidgetPlacement(displayID: Self.displayID(of: screen),
                               relX: Double((o.x - area.minX) / spanX),
                               relY: Double((o.y - area.minY) / spanY),
                               originX: Double(o.x),
                               originY: Double(o.y))
    }

    func restore(_ placement: WidgetPlacement?) {
        let size = panel.frame.size
        guard let placement else { move(to: .topRight); return }

        // 1. The display it was left on, if that display is still attached.
        if let screen = NSScreen.screens.first(where: {
            Self.displayID(of: $0) == placement.displayID
        }) {
            panel.setFrameOrigin(Self.place(placement, size: size, on: screen))
            return
        }
        // 2. Failing that, the exact spot, if it still lands on a screen.
        let exact = NSPoint(x: placement.originX, y: placement.originY)
        if NSScreen.screens.contains(where: {
            $0.visibleFrame.contains(NSRect(origin: exact, size: size))
        }) {
            panel.setFrameOrigin(exact)
            return
        }
        // 3. The display is gone: same relative spot on the main screen.
        panel.setFrameOrigin(
            Self.place(placement, size: size, on: NSScreen.main ?? NSScreen.screens[0]))
    }

    private static func place(_ p: WidgetPlacement, size: NSSize, on screen: NSScreen) -> NSPoint {
        let area = screen.visibleFrame
        return clamp(NSPoint(x: area.minX + max(0, area.width - size.width) * CGFloat(p.relX),
                             y: area.minY + max(0, area.height - size.height) * CGFloat(p.relY)),
                     size: size, into: area)
    }

    /// A display was added, removed or resized. If the tile no longer sits
    /// wholly on a screen, pull it back onto one.
    func reclampIntoScreens() {
        let size = panel.frame.size
        let rect = NSRect(origin: panel.frame.origin, size: size)
        if NSScreen.screens.contains(where: { $0.visibleFrame.contains(rect) }) { return }
        let area = (screenHoldingWidget() ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        panel.setFrameOrigin(Self.clamp(rect.origin, size: size, into: area))
    }

    var currentOrigin: NSPoint { panel.frame.origin }
}
