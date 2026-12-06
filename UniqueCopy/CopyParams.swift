import Foundation
import CoreGraphics

enum Strength: String, CaseIterable, Identifiable {
    case light = "Light"
    case medium = "Medium"
    case strong = "Strong"
    var id: String { rawValue }
}

struct CopyOptions {
    var strength: Strength = .strong
    var noise: Bool = true
    var mirror: Bool = false
    var clothingTint: Bool = true
    var autoCut: Bool = true
    var hookText: Bool = false
    var hookString: String = ""
}

/// One randomized set of subtle changes. Every run draws a fresh set.
struct CopyParams {
    var zoom: CGFloat          // final zoom (rotation coverage already included by the processor)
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
    // Strong-only (zero / false on Light and Medium)
    var rotation: CGFloat      // radians, ±0.3–0.8°
    var sharpen: Double
    var vignette: Double
    var nudgeFrameRate: Bool
    var dropFrameCount: Int
    var enhanceAudio: Bool
    // Clothing tint (applied only if a person is found)
    var tintHue: CGFloat       // radians, 8–18° either way
    var tintSat: CGFloat       // saturation multiplier close to 1

    static func random(for o: CopyOptions, subject: CGRect? = nil) -> CopyParams {
        func r(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b) }
        func sign() -> Double { Bool.random() ? 1 : -1 }

        let zoom: Double
        let speedDev: Double
        let bright, contr, sat, hue, trim: Double
        let grain: CGFloat
        switch o.strength {
        case .light:
            zoom = r(0.02, 0.03); speedDev = r(0.008, 0.015)
            bright = 0.015; contr = 0.015; sat = 0.02; hue = 2.0; trim = r(0.05, 0.12)
            grain = 0.010
        case .medium:
            zoom = r(0.02, 0.04); speedDev = r(0.010, 0.020)
            bright = 0.025; contr = 0.025; sat = 0.035; hue = 3.0; trim = r(0.08, 0.20)
            grain = 0.015
        case .strong:
            zoom = r(0.02, 0.04); speedDev = r(0.010, 0.020)
            bright = 0.025; contr = 0.025; sat = 0.035; hue = 3.0
            trim = r(0.15, 0.60)          // varied opening frame (capped at 5% of the clip later)
            grain = 0.015
        }
        let strong = (o.strength == .strong)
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
            noiseAlpha: o.noise ? grain : 0,
            mirror: o.mirror,
            rotation: strong ? CGFloat(sign() * r(0.3, 0.8) * Double.pi / 180) : 0,
            sharpen: strong ? r(0.18, 0.32) : 0,
            vignette: strong ? r(0.12, 0.22) : 0,
            nudgeFrameRate: strong,
            dropFrameCount: strong ? Int.random(in: 2...5) : 0,
            enhanceAudio: strong,
            tintHue: CGFloat(sign() * r(8, 18) * Double.pi / 180),
            tintSat: CGFloat(1 + sign() * r(0.03, 0.08))
        )
    }
}

/// Chooses the zoom/crop window so the detected subject (normalized rect, origin bottom-left like Core Image)
/// stays fully inside the cropped frame whenever that is possible.
enum FramePlanner {
    struct Choice { var zoom: CGFloat; var offsetX: CGFloat; var offsetY: CGFloat }

    static func choose(zoom: CGFloat, subject: CGRect?, minZoom: CGFloat = 1.02) -> Choice {
        func rnd(_ a: Double, _ b: Double) -> CGFloat { CGFloat(Double.random(in: min(a, b)...max(a, b))) }
        let floorZ = max(minZoom, 1.02)
        let startZ = max(zoom, floorZ)
        let fallback = Choice(zoom: startZ, offsetX: rnd(0.3, 0.7), offsetY: rnd(0.3, 0.7))
        guard let s = subject, s.width > 0, s.height > 0 else { return fallback }
        let margin: CGFloat = 0.01

        var z = startZ
        while z >= floorZ - 0.0001 {
            if let ox = pick(z: z, lo: s.minX - margin, hi: s.maxX + margin),
               let oy = pick(z: z, lo: s.minY - margin, hi: s.maxY + margin) {
                return Choice(zoom: z, offsetX: ox, offsetY: oy)
            }
            z -= 0.01
        }
        let z0 = floorZ
        func center(_ mid: CGFloat) -> CGFloat {
            let left = mid - 0.5 / z0
            let maxLeft = (z0 - 1) / z0
            guard maxLeft > 0 else { return 0.5 }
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
