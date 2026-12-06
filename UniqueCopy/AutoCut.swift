import Foundation
import AVFoundation
import CoreGraphics

struct KeptRange: Equatable {
    var start: Double
    var end: Double
    var length: Double { end - start }
}

/// Frame-difference score sampled a few times per second (diffs[0] is always 0).
struct MotionTrack {
    var times: [Double]
    var diffs: [Double]
}

struct CutPlan {
    var kept: [KeptRange]
    var removed: [KeptRange]
    var removedSeconds: Double { removed.reduce(0) { $0 + $1.length } }
}

/// Finds dead spots: stretches that are quiet AND low-motion (or silent for 0.8 s+), with 0.12 s of
/// padding left on each side, never more than 30% of the clip, nothing if the audio never goes quiet.
enum AutoCut {
    static let window = 0.05
    static let pad = 0.12
    static let maxRemoveFraction = 0.30
    static let minRun = 0.5
    static let hardSilence = 0.8

    static func mono(_ pcm: PCMAudio) -> [Float] {
        guard let first = pcm.channels.first else { return [] }
        if pcm.channels.count == 1 { return first }
        var m = [Float](repeating: 0, count: first.count)
        let k = 1 / Float(pcm.channels.count)
        for c in pcm.channels { for i in 0..<min(m.count, c.count) { m[i] += c[i] * k } }
        return m
    }

    static func plan(pcm: PCMAudio, start: Double, end: Double, motion: MotionTrack?) -> CutPlan {
        let whole = CutPlan(kept: [KeptRange(start: start, end: end)], removed: [])
        let sr = pcm.sampleRate
        let m = mono(pcm)
        let i0 = max(0, Int(((start - pcm.startTime) * sr).rounded()))
        let i1 = min(m.count, Int(((end - pcm.startTime) * sr).rounded()))
        guard sr > 0, i1 - i0 > Int(sr * 1.5) else { return whole }
        let w = max(1, Int(sr * window))

        var db: [Float] = []
        var idx = i0
        while idx + w <= i1 {
            var s: Float = 0
            for i in idx..<(idx + w) { s += m[i] * m[i] }
            let rms = (s / Float(w)).squareRoot()
            db.append(20 * log10(max(rms, 1e-6)))
            idx += w
        }
        guard db.count > 20 else { return whole }
        let median = db.sorted()[db.count / 2]
        let thr = min(median - 12, -30)

        // quiet runs
        var runs: [(a: Int, b: Int)] = []
        var a = -1
        for (i, v) in db.enumerated() {
            if v < thr { if a < 0 { a = i } }
            else if a >= 0 { runs.append((a, i)); a = -1 }
        }
        if a >= 0 { runs.append((a, db.count)) }

        // motion helpers
        var lowThr = 1.0
        if let mt = motion, mt.diffs.count > 4 {
            let d = Array(mt.diffs.dropFirst()).sorted()
            lowThr = max(1.0, 0.4 * d[d.count / 2])
        }
        func lowMotionFraction(_ t0: Double, _ t1: Double) -> Double? {
            guard let mt = motion else { return nil }
            var n = 0, low = 0
            for (i, t) in mt.times.enumerated() where i > 0 && t >= t0 && t <= t1 {
                n += 1
                if mt.diffs[i] < lowThr { low += 1 }
            }
            return n > 0 ? Double(low) / Double(n) : nil
        }

        var cands: [KeptRange] = []
        for r in runs {
            let tS = start + Double(r.a) * window
            let tE = start + Double(r.b) * window
            let len = tE - tS
            guard len >= minRun else { continue }
            let still = lowMotionFraction(tS, tE) ?? 0
            guard len >= hardSilence || still >= 0.8 else { continue }
            let rs = tS <= start + 0.06 ? start : tS + pad
            let re = tE >= end - 0.06 ? end : tE - pad
            if re - rs >= 0.15 { cands.append(KeptRange(start: rs, end: re)) }
        }
        guard !cands.isEmpty else { return whole }

        // cap at 30% of the clip, longest dead spots first
        let cap = (end - start) * maxRemoveFraction
        var chosen: [KeptRange] = []
        var total = 0.0
        for c in cands.sorted(by: { $0.length > $1.length }) where total + c.length <= cap {
            chosen.append(c); total += c.length
        }
        guard !chosen.isEmpty else { return whole }
        chosen.sort { $0.start < $1.start }

        var kept: [KeptRange] = []
        var cur = start
        for r in chosen {
            if r.start > cur + 0.001 { kept.append(KeptRange(start: cur, end: r.start)) }
            cur = max(cur, r.end)
        }
        if end > cur + 0.001 { kept.append(KeptRange(start: cur, end: end)) }
        return CutPlan(kept: kept, removed: chosen)
    }

    // MARK: - Motion sampling (downscaled frames, no decoding pipeline needed)

    static func motionTrack(asset: AVURLAsset, start: Double, end: Double) async -> MotionTrack? {
        await Task.detached(priority: .userInitiated) { () -> MotionTrack? in
            let dur = end - start
            guard dur > 1 else { return nil }
            let step = max(0.25, dur / 200)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 96, height: 96)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            var times: [Double] = [], diffs: [Double] = []
            var prev: [UInt8]?
            var t = start
            while t < end {
                if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil),
                   let g = gray32(cg) {
                    var d = 0.0
                    if let p = prev {
                        var s = 0
                        for i in 0..<g.count { s += abs(Int(g[i]) - Int(p[i])) }
                        d = Double(s) / Double(g.count)
                    }
                    times.append(t); diffs.append(d); prev = g
                }
                t += step
            }
            return times.count >= 4 ? MotionTrack(times: times, diffs: diffs) : nil
        }.value
    }

    static func gray32(_ cg: CGImage) -> [UInt8]? {
        let n = 32
        var buf = [UInt8](repeating: 0, count: n * n)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return ok ? buf : nil
    }
}
