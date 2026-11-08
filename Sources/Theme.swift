//  Theme.swift — the single colour rule for the whole app.
//
//  Design constraint: the ONLY colour in Thermo is the heat gradient, which
//  runs blue (cool) to red (hot). Every piece of text is white. Anything that
//  is not a temperature — CPU load, fan speed — is drawn in plain translucent
//  white so colour always means heat and nothing else.

import AppKit

enum Theme {
    // MARK: Scale

    /// Floor and ceiling for the gauge arc, bars and sparkline.
    /// Apple Silicon idles near 30 and begins throttling near 100.
    static let scaleMin: Double = 30
    static let scaleMax: Double = 100

    static func fraction(_ celsius: Double) -> Double {
        min(max((celsius - scaleMin) / (scaleMax - scaleMin), 0), 1)
    }

    // MARK: Heat gradient

    private static let stops: [(at: Double, color: NSColor)] = [
        (0.00, NSColor(srgbRed: 0.04, green: 0.42, blue: 1.00, alpha: 1)),  // blue
        (0.26, NSColor(srgbRed: 0.13, green: 0.78, blue: 0.96, alpha: 1)),  // cyan
        (0.52, NSColor(srgbRed: 0.98, green: 0.80, blue: 0.30, alpha: 1)),  // amber
        (0.76, NSColor(srgbRed: 1.00, green: 0.50, blue: 0.12, alpha: 1)),  // orange
        (1.00, NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1)),  // red
    ]

    /// Colour for a position along the scale, 0 = coolest, 1 = hottest.
    static func heat(_ fraction: Double) -> NSColor {
        let f = min(max(fraction, 0), 1)
        var lower = stops[0], upper = stops[stops.count - 1]
        for i in 0 ..< stops.count - 1 where f >= stops[i].at && f <= stops[i + 1].at {
            lower = stops[i]
            upper = stops[i + 1]
            break
        }
        let span = upper.at - lower.at
        let t = span <= 0 ? 0 : (f - lower.at) / span
        return blend(lower.color, upper.color, CGFloat(t))
    }

    static func heat(celsius: Double) -> NSColor { heat(fraction(celsius)) }

    /// A gradient running from the cool end up to `fraction`, sampled through
    /// the same stops as the ring. A plain two-stop blue-to-red gradient
    /// passes through purple, which the arc never does — this keeps bars and
    /// arc telling the same colour story.
    static func heatGradient(to fraction: Double) -> NSGradient? {
        let f = min(max(fraction, 0), 1)
        guard f > 0.0001 else { return nil }
        let steps = 8
        var colors: [NSColor] = []
        var locations: [CGFloat] = []
        for i in 0 ... steps {
            let t = Double(i) / Double(steps)
            colors.append(heat(f * t))
            locations.append(CGFloat(t))
        }
        return NSGradient(colors: colors, atLocations: locations, colorSpace: .sRGB)
    }

    private static func blend(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let x = a.usingColorSpace(.sRGB) ?? a
        let y = b.usingColorSpace(.sRGB) ?? b
        return NSColor(srgbRed: x.redComponent   + (y.redComponent   - x.redComponent)   * t,
                       green:   x.greenComponent + (y.greenComponent - x.greenComponent) * t,
                       blue:    x.blueComponent  + (y.blueComponent  - x.blueComponent)  * t,
                       alpha: 1)
    }

    // MARK: Neutrals

    /// Text is always white; only the opacity changes with importance.
    static let textPrimary   = NSColor.white
    static let textSecondary = NSColor.white.withAlphaComponent(0.72)
    static let textTertiary  = NSColor.white.withAlphaComponent(0.42)

    /// Non-temperature data (CPU load, fans) — white, never coloured.
    static let neutralFill   = NSColor.white.withAlphaComponent(0.55)
    static let trackFill     = NSColor.white.withAlphaComponent(0.10)

    static func label(for celsius: Double) -> String {
        switch celsius {
        case ..<55:  return "Cool"
        case ..<70:  return "Comfortable"
        case ..<82:  return "Warm"
        case ..<95:  return "Hot"
        default:     return "Very hot"
        }
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}
