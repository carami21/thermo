//  PanelView.swift — the glass panel contents.
//
//  macOS 15 has no Liquid Glass API (that landed in macOS 26), so the look is
//  assembled by hand: a real blur comes from the NSVisualEffectView behind
//  this view, and this view adds the parts the blur cannot give you — a tint
//  that lifts the surface off the desktop, a specular sheen along the top,
//  and a bright rim that reads as the edge of a piece of glass.
//
//  Colour rule: white type throughout; the heat gradient is the only colour.

import AppKit

final class PanelView: NSView {
    var reading = Reading()
    var history: [Double] = []
    var unit: TempUnit = .celsius
    var statusNote: String?

    static let width: CGFloat = 300
    static let cornerRadius: CGFloat = 24

    private let hPad: CGFloat = 20
    private let headerTop: CGFloat = 16
    private let ringTop: CGFloat = 46
    private let ringSize: CGFloat = 132
    private let captionTop: CGFloat = 190
    private let sparkTop: CGFloat = 210
    private let sparkHeight: CGFloat = 48
    private let rowsTop: CGFloat = 276
    private let rowHeight: CGFloat = 26
    private let sectionGap: CGFloat = 16
    private let appRowHeight: CGFloat = 23

    override var isFlipped: Bool { false }

    private func rect(top: CGFloat, left: CGFloat, width w: CGFloat, height h: CGFloat) -> NSRect {
        NSRect(x: left, y: bounds.height - top - h, width: w, height: h)
    }

    private func temp(_ c: Double) -> String {
        String(format: "%.0f%@", unit.convert(c).rounded(), "°")
    }

    // MARK: Rows

    private struct DetailRow {
        let title: String
        let value: String
        let fraction: Double
        /// Temperature rows carry the heat gradient; everything else stays white.
        let celsius: Double?
    }

    private var rows: [DetailRow] {
        var r: [DetailRow] = []
        if let peak = reading.corePeak {
            r.append(.init(title: "Hottest core", value: temp(peak),
                           fraction: Theme.fraction(peak), celsius: peak))
        }
        if let gpu = reading.gpu {
            r.append(.init(title: "GPU", value: temp(gpu),
                           fraction: Theme.fraction(gpu), celsius: gpu))
        }
        if let ssd = reading.storage {
            r.append(.init(title: "SSD", value: temp(ssd),
                           fraction: Theme.fraction(ssd), celsius: ssd))
        }
        if let batt = reading.battery {
            r.append(.init(title: "Battery", value: temp(batt),
                           fraction: Theme.fraction(batt), celsius: batt))
        }
        if let load = reading.cpuLoad {
            r.append(.init(title: "CPU load", value: "\(Int((load * 100).rounded()))%",
                           fraction: load, celsius: nil))
        }
        for fan in reading.fans {
            let text = fan.rpm < 1 ? "off" : "\(Int(fan.rpm.rounded())) rpm"
            r.append(.init(title: "Fan \(fan.index + 1)", value: text,
                           fraction: fan.fraction, celsius: nil))
        }
        return r
    }

    /// Shown only when the machine is actually hot — advice the rest of the
    /// time would just be noise.
    private var showsAdvice: Bool {
        guard let c = reading.coreAverage, reading.topApps.first?.isApp == true else { return false }
        return c >= 82 || reading.pressure == .serious || reading.pressure == .critical
    }

    private var sectionHeight: CGFloat {
        guard !reading.topApps.isEmpty else { return 0 }
        return sectionGap + 16 + CGFloat(reading.topApps.count) * appRowHeight
             + (showsAdvice ? 20 : 0)
    }

    var fittingHeight: CGFloat {
        rowsTop + CGFloat(rows.count) * rowHeight + sectionHeight
            + (statusNote == nil ? 18 : 36)
    }

    // MARK: Draw

    override func draw(_ dirtyRect: NSRect) {
        drawGlassBase()
        drawSheen()
        drawHeader()
        drawRing()
        drawSparkline()
        drawRows()
        drawHeatSources()
        drawStatusNote()
        drawRim()        // always last: the rim sits on top of everything
    }

    private var shape: NSBezierPath {
        NSBezierPath(roundedRect: bounds,
                     xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
    }

    /// A faint tint over the blur. Without it the panel dissolves into a
    /// bright desktop and the white type loses contrast.
    private func drawGlassBase() {
        NSColor(white: 0.07, alpha: 0.30).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.04).setFill()
        shape.fill()
    }

    /// Specular highlight: light falling on the top face of the glass.
    private func drawSheen() {
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let sheen = NSGradient(colors: [NSColor.white.withAlphaComponent(0.16),
                                        NSColor.white.withAlphaComponent(0.03),
                                        NSColor.clear],
                               atLocations: [0, 0.35, 1],
                               colorSpace: .sRGB)
        sheen?.draw(in: NSRect(x: 0, y: bounds.height * 0.52,
                               width: bounds.width, height: bounds.height * 0.48),
                    angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Bright edge, brightest along the top, as light catches the bevel.
    private func drawRim() {
        let inset = bounds.insetBy(dx: 0.5, dy: 0.5)
        let rim = NSBezierPath(roundedRect: inset,
                               xRadius: Self.cornerRadius - 0.5,
                               yRadius: Self.cornerRadius - 0.5)
        rim.lineWidth = 1
        NSColor.white.withAlphaComponent(0.14).setStroke()
        rim.stroke()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: bounds.height * 0.55,
                                  width: bounds.width, height: bounds.height * 0.45)).addClip()
        NSColor.white.withAlphaComponent(0.30).setStroke()
        rim.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawHeader() {
        let pressure = reading.pressure
        let text = attributed(pressure.label.uppercased(),
                              font: .systemFont(ofSize: 9, weight: .semibold),
                              color: Theme.textSecondary, kern: 0.9)
        let size = text.size()
        let pill = rect(top: headerTop - 2, left: hPad, width: size.width + 24, height: 18)

        NSColor.white.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 9, yRadius: 9).fill()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9).stroke()

        // The dot is the one coloured element here — it tracks current heat.
        let dotColor = reading.coreAverage.map { Theme.heat(celsius: $0) } ?? Theme.neutralFill
        dotColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: pill.minX + 9, y: pill.midY - 2.5,
                                    width: 5, height: 5)).fill()
        text.draw(at: NSPoint(x: pill.minX + 18, y: pill.midY - size.height / 2))
    }

    // MARK: Ring

    private func drawRing() {
        let center = NSPoint(x: bounds.midX, y: bounds.height - ringTop - ringSize / 2)
        let radius = ringSize / 2 - 9
        let lineWidth: CGFloat = 11
        let start: CGFloat = 234, sweep: CGFloat = 268

        // Track
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius,
                        startAngle: start, endAngle: start - sweep, clockwise: true)
        track.lineWidth = lineWidth
        track.lineCapStyle = .round
        Theme.trackFill.setStroke()
        track.stroke()

        guard let headline = reading.coreAverage else {
            let dash = attributed("––", font: .systemFont(ofSize: 40, weight: .thin),
                                  color: Theme.textTertiary)
            let s = dash.size()
            dash.draw(at: NSPoint(x: center.x - s.width / 2, y: center.y - s.height / 2))
            return
        }

        let fraction = Theme.fraction(headline)
        drawGradientArc(center: center, radius: radius, lineWidth: lineWidth,
                        start: start, sweep: sweep, fraction: fraction)
        drawRingLabels(center: center, celsius: headline)

        let caption = attributed("AVERAGE SOC TEMPERATURE",
                                 font: .systemFont(ofSize: 8.5, weight: .medium),
                                 color: Theme.textTertiary, kern: 1.0)
        let cs = caption.size()
        caption.draw(at: NSPoint(x: bounds.midX - cs.width / 2,
                                 y: bounds.height - captionTop - cs.height))
    }

    /// AppKit has no conic gradient, so the arc is stroked as many short
    /// segments, each tinted for its own position on the temperature scale.
    private func drawGradientArc(center: NSPoint, radius: CGFloat, lineWidth: CGFloat,
                                 start: CGFloat, sweep: CGFloat, fraction: Double) {
        guard fraction > 0.001 else { return }
        let total = sweep * CGFloat(fraction)
        let steps = max(2, Int(total / 2))
        let step = total / CGFloat(steps)

        for i in 0 ..< steps {
            let a0 = start - step * CGFloat(i)
            // Overlap slightly so no seams show between butt-capped segments.
            let a1 = start - step * CGFloat(i + 1) - 0.35
            let seg = NSBezierPath()
            seg.appendArc(withCenter: center, radius: radius,
                          startAngle: a0, endAngle: a1, clockwise: true)
            seg.lineWidth = lineWidth
            seg.lineCapStyle = .butt
            Theme.heat(fraction * Double(i) / Double(steps)).setStroke()
            seg.stroke()
        }

        func cap(_ angle: CGFloat, _ color: NSColor, glow: Bool) {
            let r = angle * .pi / 180
            let p = NSPoint(x: center.x + cos(r) * radius, y: center.y + sin(r) * radius)
            let dot = NSBezierPath(ovalIn: NSRect(x: p.x - lineWidth / 2, y: p.y - lineWidth / 2,
                                                  width: lineWidth, height: lineWidth))
            color.setFill()
            if glow {
                NSGraphicsContext.saveGraphicsState()
                let s = NSShadow()
                s.shadowColor = color.withAlphaComponent(0.7)
                s.shadowBlurRadius = 10
                s.shadowOffset = .zero
                s.set()
                dot.fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                dot.fill()
            }
        }
        cap(start, Theme.heat(0), glow: false)
        cap(start - total, Theme.heat(fraction), glow: true)
    }

    private func drawRingLabels(center: NSPoint, celsius: Double) {
        let valueText = String(format: "%.0f", unit.convert(celsius).rounded())
        let value = attributed(valueText, font: Theme.mono(44, .light), color: Theme.textPrimary)
        let unitText = attributed(unit.suffix, font: .systemFont(ofSize: 13, weight: .regular),
                                  color: Theme.textSecondary)
        let vs = value.size(), us = unitText.size()
        let totalWidth = vs.width + us.width + 3
        let baseline = center.y - vs.height / 2 + 5

        value.draw(at: NSPoint(x: center.x - totalWidth / 2, y: baseline))
        unitText.draw(at: NSPoint(x: center.x - totalWidth / 2 + vs.width + 3,
                                  y: baseline + vs.height - us.height - 8))

        let word = attributed(Theme.label(for: celsius).uppercased(),
                              font: .systemFont(ofSize: 8.5, weight: .semibold),
                              color: Theme.textTertiary, kern: 1.1)
        let ws = word.size()
        word.draw(at: NSPoint(x: center.x - ws.width / 2, y: baseline - 14))
    }

    // MARK: Sparkline

    private func drawSparkline() {
        let area = rect(top: sparkTop, left: hPad,
                        width: bounds.width - hPad * 2, height: sparkHeight)
        let shape = NSBezierPath(roundedRect: area, xRadius: 10, yRadius: 10)
        NSColor.white.withAlphaComponent(0.06).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.08).setStroke()
        NSBezierPath(roundedRect: area.insetBy(dx: 0.5, dy: 0.5),
                     xRadius: 10, yRadius: 10).stroke()

        let series = Array(history.suffix(90))
        guard series.count >= 2 else {
            let msg = attributed("collecting history…", font: .systemFont(ofSize: 10),
                                 color: Theme.textTertiary)
            let s = msg.size()
            msg.draw(at: NSPoint(x: area.midX - s.width / 2, y: area.midY - s.height / 2))
            return
        }

        // Autoscale with an 8-degree floor so idle noise is not dramatised.
        let lo = series.min()!, hi = series.max()!
        let span = max(hi - lo, 8)
        let mid = (hi + lo) / 2
        let top = mid + span / 2, bottom = mid - span / 2
        let inset = area.insetBy(dx: 8, dy: 8)

        func point(_ i: Int, _ v: Double) -> NSPoint {
            let x = inset.minX + inset.width * CGFloat(i) / CGFloat(series.count - 1)
            let t = (v - bottom) / (top - bottom)
            return NSPoint(x: x, y: inset.minY + inset.height * CGFloat(min(max(t, 0), 1)))
        }

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()

        let last = series.last!
        let fill = NSBezierPath()
        fill.move(to: NSPoint(x: inset.minX, y: area.minY))
        for (i, v) in series.enumerated() { fill.line(to: point(i, v)) }
        fill.line(to: NSPoint(x: inset.maxX, y: area.minY))
        fill.close()
        let tint = Theme.heat(celsius: last)
        NSGradient(colors: [tint.withAlphaComponent(0.28), tint.withAlphaComponent(0.01)])?
            .draw(in: fill, angle: 90)

        // Stroke segment by segment so the line itself carries the gradient.
        for i in 0 ..< series.count - 1 {
            let seg = NSBezierPath()
            seg.move(to: point(i, series[i]))
            seg.line(to: point(i + 1, series[i + 1]))
            seg.lineWidth = 1.8
            seg.lineCapStyle = .round
            Theme.heat(celsius: (series[i] + series[i + 1]) / 2).setStroke()
            seg.stroke()
        }

        let head = point(series.count - 1, last)
        Theme.heat(celsius: last).setFill()
        NSBezierPath(ovalIn: NSRect(x: head.x - 2.5, y: head.y - 2.5, width: 5, height: 5)).fill()
        NSGraphicsContext.restoreGraphicsState()

        let minutes = max(1, series.count * 2 / 60)
        let range = attributed(String(format: "%.0f–%.0f° · last %d min",
                                      unit.convert(lo).rounded(), unit.convert(hi).rounded(),
                                      minutes),
                               font: .systemFont(ofSize: 9), color: Theme.textTertiary)
        range.draw(at: NSPoint(x: area.minX + 2, y: area.minY - 13))
    }

    // MARK: Rows

    private func drawRows() {
        for (i, row) in rows.enumerated() {
            let top = rowsTop + CGFloat(i) * rowHeight
            let frame = rect(top: top, left: hPad, width: bounds.width - hPad * 2, height: rowHeight)

            attributed(row.title, font: .systemFont(ofSize: 11, weight: .regular),
                       color: Theme.textSecondary)
                .draw(at: NSPoint(x: frame.minX, y: frame.maxY - 14))

            let value = attributed(row.value, font: Theme.mono(11, .medium),
                                   color: Theme.textPrimary)
            let vs = value.size()
            value.draw(at: NSPoint(x: frame.maxX - vs.width, y: frame.maxY - 14))

            let bar = NSRect(x: frame.minX, y: frame.maxY - 20, width: frame.width, height: 3)
            Theme.trackFill.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()

            let filled = NSRect(x: bar.minX, y: bar.minY,
                                width: max(bar.width * CGFloat(row.fraction), 3), height: 3)
            let path = NSBezierPath(roundedRect: filled, xRadius: 1.5, yRadius: 1.5)
            if row.celsius != nil {
                // Temperature: same gradient as the ring, truncated at this value.
                Theme.heatGradient(to: row.fraction)?.draw(in: path, angle: 0)
            } else {
                Theme.neutralFill.setFill()
                path.fill()
            }
        }
    }

    /// Ranked apps by sustained CPU. The leader is tinted with the current
    /// heat colour to point at the likely culprit; the rest stay white,
    /// because colour in this app only ever means temperature.
    private func drawHeatSources() {
        let apps = reading.topApps
        guard !apps.isEmpty else { return }

        var top = rowsTop + CGFloat(rows.count) * rowHeight + sectionGap
        let width = bounds.width - hPad * 2

        let header = attributed("SUSTAINED CPU · LAST 60s",
                                font: .systemFont(ofSize: 8.5, weight: .semibold),
                                color: Theme.textTertiary, kern: 1.0)
        header.draw(at: NSPoint(x: hPad, y: bounds.height - top - 10))
        top += 16

        let leaderTint = reading.coreAverage.map { Theme.heat(celsius: $0) } ?? Theme.neutralFill
        let peak = apps.first?.cores ?? 1

        for (i, app) in apps.enumerated() {
            let frame = rect(top: top + CGFloat(i) * appRowHeight, left: hPad,
                             width: width, height: appRowHeight)

            let valueText = String(format: "%.0f%%", app.cores * 100)
            let value = attributed(valueText, font: Theme.mono(10.5, .medium),
                                   color: Theme.textPrimary)
            let vs = value.size()
            value.draw(at: NSPoint(x: frame.maxX - vs.width, y: frame.maxY - 13))

            let name = attributed(truncate(app.name, toFit: width - vs.width - 12,
                                           font: .systemFont(ofSize: 10.5)),
                                  font: .systemFont(ofSize: 10.5),
                                  color: i == 0 ? Theme.textPrimary : Theme.textSecondary)
            name.draw(at: NSPoint(x: frame.minX, y: frame.maxY - 13))

            let bar = NSRect(x: frame.minX, y: frame.maxY - 18, width: width, height: 2.5)
            Theme.trackFill.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.25, yRadius: 1.25).fill()

            let share = peak > 0 ? CGFloat(app.cores / peak) : 0
            let filled = NSRect(x: bar.minX, y: bar.minY,
                                width: max(width * share, 3), height: 2.5)
            (i == 0 ? leaderTint : Theme.neutralFill).setFill()
            NSBezierPath(roundedRect: filled, xRadius: 1.25, yRadius: 1.25).fill()
        }

        if showsAdvice, let leader = apps.first {
            let y = top + CGFloat(apps.count) * appRowHeight + 2
            let advice = attributed("Quitting \(leader.name) should cool it down.",
                                    font: .systemFont(ofSize: 9.5, weight: .medium),
                                    color: leaderTint)
            advice.draw(at: NSPoint(x: hPad, y: bounds.height - y - 11))
        }
    }

    private func truncate(_ text: String, toFit width: CGFloat, font: NSFont) -> String {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        guard (text as NSString).size(withAttributes: attrs).width > width else { return text }
        var result = text
        while !result.isEmpty,
              ((result + "…") as NSString).size(withAttributes: attrs).width > width {
            result.removeLast()
        }
        return result + "…"
    }

    private func drawStatusNote() {
        guard let note = statusNote else { return }
        attributed(note, font: .systemFont(ofSize: 9.5), color: Theme.textTertiary)
            .draw(at: NSPoint(x: hPad, y: 12))
    }

    private func attributed(_ s: String, font: NSFont, color: NSColor,
                            kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            .font: font, .foregroundColor: color, .kern: kern,
        ])
    }
}
