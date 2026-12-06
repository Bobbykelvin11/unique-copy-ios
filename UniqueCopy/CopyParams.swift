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
    var zoom: CGFloat          // 1.02 ... 1.05  (crop back to original size)
    var offsetX: CGFloat       // 0...1 position of the crop window inside the zoomed frame
    var offsetY: CGFloat
    var speed: Double          // 0.97 ... 1.03  (audio follows, so pitch moves by about the same %)
    var trim: Double           // seconds removed from the start
    var brightness: Double
    var contrast: Double
    var saturation: Double
    var hueRadians: Double
    var noiseAlpha: CGFloat    // 0 = off
    var mirror: Bool

    static func random(for o: CopyOptions) -> CopyParams {
        func r(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b) }
        func sign() -> Double { Bool.random() ? 1 : -1 }

        let light = (o.strength == .light)
        let zoom = light ? r(0.02, 0.035) : r(0.03, 0.05)
        let speedDev = light ? r(0.010, 0.020) : r(0.015, 0.030)
        let bright = light ? 0.02 : 0.04
        let contr = light ? 0.02 : 0.04
        let sat = light ? 0.03 : 0.06
        let hue = light ? 3.0 : 6.0
        let trim = light ? r(0.05, 0.12) : r(0.08, 0.20)

        return CopyParams(
            zoom: CGFloat(1 + zoom),
            offsetX: CGFloat(r(0.25, 0.75)),
            offsetY: CGFloat(r(0.25, 0.75)),
            speed: 1 + sign() * speedDev,
            trim: trim,
            brightness: sign() * r(bright * 0.3, bright),
            contrast: 1 + sign() * r(contr * 0.3, contr),
            saturation: 1 + sign() * r(sat * 0.3, sat),
            hueRadians: sign() * r(hue * 0.3, hue) * Double.pi / 180,
            noiseAlpha: o.noise ? CGFloat(light ? 0.02 : 0.035) : 0,
            mirror: o.mirror
        )
    }
}
