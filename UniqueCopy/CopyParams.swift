import Foundation
import CoreGraphics

enum Strength: String, CaseIterable, Identifiable {
    case light = "Light"
    case medium = "Medium"
    var id: String { rawValue }
}

struct CopyOptions {
    var strength: Strength = .medium
    var noise: Bool = true
    var mirror: Bool = false
}

/// One randomized set of subtle changes. Every run draws a fresh set.
struct CopyParams {
    var zoom: CGFloat          // 1.02 ... 1.04  (crop back to original size)
    var offsetX: CGFloat       // 0...1 position of the crop window inside the zoomed frame
    var offsetY: CGFloat
    var speed: Double          // 0.98 ... 1.02  (audio follows, so pitch moves by about the same %)
    var trim: Double           // seconds removed from the start
    var brightness: Double
    var contrast: Double
    var saturation: Double
    var hueRadians: Double
    var noiseAlpha: CGFloat    // 0 = off
    var mirror: Bool

    static func random(for o: CopyOptions, subject: CGRect? = nil) -> CopyParams {
        func r(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b) }
        func sign() -> Double { Bool.random() ? 1 : -1 }

        let light = (o.strength == .light)
        let zoom = light ? r(0.02, 0.03) : r(0.02, 0.04)
        let speedDev = light ? r(0.008, 0.015) : r(0.010, 0.020)   // audio pitch moves by the same ~1-2%
        let bright = light ? 0.015 : 0.025
        let contr = light ? 0.015 : 0.025
        let sat = light ? 0.02 : 0.035
        let hue = light ? 2.0 : 3.0
        let trim = light ? r(0.05, 0.12) : r(0.08, 0.20)

        let frame = FramePlanner.choose(zoom: CGFloat(1 + zoom), subject: subject)

        return CopyParams(
            zoom: frame.zoom,
            offsetX: frame.offsetX,
            offsetY: frame.offsetY,
            speed: 1 + sign() * speedDev,
            trim: trim,
            brightness: sign() * r(bright * 0.3, bright),
            contrast: 1 + sign() * r(contr * 0.3, contr),
            saturation: 1 + sign() * r(sat * 0.3, sat),
            hueRadians: sign() * r(hue * 0.3, hue) * Double.pi / 180,
            noiseAlpha: o.noise ? CGFloat(light ? 0.010 : 0.015) : 0,
            mirror: o.mirror
        )
    }
}

/// Chooses the zoom/crop window so the detected subject (normalized rect, origin bottom-left like Core Image)
/// stays fully inside the cropped frame whenever that is possible.
enum FramePlanner {
    struct Choice { var zoom: CGFloat; var offsetX: CGFloat; var offsetY: CGFloat }

    static func choose(zoom: CGFloat, subject: CGRect?) -> Choice {
        func rnd(_ a: Double, _ b: Double) -> CGFloat { CGFloat(Double.random(in: min(a, b)...max(a, b))) }
        let fallback = Choice(zoom: zoom, offsetX: rnd(0.25, 0.75), offsetY: rnd(0.25, 0.75))
        guard let s = subject, s.width > 0, s.height > 0 else { return fallback }
        let margin: CGFloat = 0.01

        // try the requested zoom first, then smaller ones
        var z = zoom
        while z >= 1.02 - 0.0001 {
            if let ox = pick(z: z, lo: s.minX - margin, hi: s.maxX + margin),
               let oy = pick(z: z, lo: s.minY - margin, hi: s.maxY + margin) {
                return Choice(zoom: z, offsetX: ox, offsetY: oy)
            }
            z -= 0.01
        }
        // subject too big / too close to the edges: keep a minimal 2% zoom centered on the subject
        let z0: CGFloat = 1.02
        func center(_ mid: CGFloat) -> CGFloat {
            let left = mid - 0.5 / z0
            let maxLeft = (z0 - 1) / z0
            return min(max(left, 0), maxLeft) * z0 / (z0 - 1)
        }
        return Choice(zoom: z0, offsetX: center(s.midX), offsetY: center(s.midY))
    }

    /// window covers [left, left + 1/z] in source-normalized coords; left is in [0, (z-1)/z].
    private static func pick(z: CGFloat, lo: CGFloat, hi: CGFloat) -> CGFloat? {
        let maxLeft = (z - 1) / z
        let minL = max(0, hi - 1 / z)
        let maxL = min(maxLeft, lo)
        guard minL <= maxL else { return nil }
        let left = CGFloat.random(in: minL...maxL)
        return min(max(left * z / (z - 1), 0), 1)
    }
}
