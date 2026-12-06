import Foundation
import AVFoundation
import CoreImage
import CoreMedia
import Vision
import UIKit

enum ProcessorError: LocalizedError {
    case noVideo
    case compositionFailed
    case exportFailed(String)
    case allFailed([String])

    var errorDescription: String? {
        switch self {
        case .noVideo: return "That file has no video track. Pick a normal video from Photos."
        case .compositionFailed: return "Could not prepare the video for editing."
        case .exportFailed(let m): return "Export failed: \(m)"
        case .allFailed(let log): return "Could not export this video, even with the basic fallback.\n" + (log.last ?? "")
        }
    }

    var details: String {
        if case .allFailed(let log) = self { return log.joined(separator: "\n\n") }
        return describeError(self)
    }
}

struct ProcessResult {
    let url: URL
    let params: CopyParams
    let size: CGSize
    let notes: [String]
    let levelIndex: Int
    let levelName: String
    let cutCount: Int
    let cutSeconds: Double
    let log: [String]            // one entry per failed attempt
    let stats: EncodeStats?
}

struct LevelFeatures: Equatable {
    var tint = true
    var hook = true
    var cut = true
    var longTrim = true
    var drops = true
    var fps = true
    var audioFX = true
    var light = false
}

final class VideoProcessor {

    /// Test hook: pretend the first N ladder levels failed.
    var forceFailLevels = 0

    static let levels: [(name: String, f: LevelFeatures)] = [
        ("full effects", LevelFeatures()),
        ("without clothing tint", LevelFeatures(tint: false)),
        ("without hook text, auto-cut and long trim", LevelFeatures(tint: false, hook: false, cut: false, longTrim: false)),
        ("without frame drops and fps change", LevelFeatures(tint: false, hook: false, cut: false, longTrim: false, drops: false, fps: false)),
        ("without audio effects", LevelFeatures(tint: false, hook: false, cut: false, longTrim: false, drops: false, fps: false, audioFX: false)),
        ("basic Light changes", LevelFeatures(tint: false, hook: false, cut: false, longTrim: false, drops: false, fps: false, audioFX: false, light: true)),
        ("basic re-encode (trim only)", LevelFeatures(tint: false, hook: false, cut: false, longTrim: false, drops: false, fps: false, audioFX: false, light: true))
    ]

    func process(inputURL: URL,
                 options: CopyOptions,
                 progress: @escaping (Double) -> Void) async throws -> ProcessResult {

        let asset = AVURLAsset(url: inputURL)
        progress(0.01)
        let duration = try await asset.load(.duration)
        guard let srcV = try await asset.loadTracks(withMediaType: .video).first else { throw ProcessorError.noVideo }
        let srcA = try await asset.loadTracks(withMediaType: .audio).first
        let natural = try await srcV.load(.naturalSize)
        let transform = try await srcV.load(.preferredTransform)
        let vRange = try await srcV.load(.timeRange)
        let nominal = Double((try? await srcV.load(.nominalFrameRate)) ?? 30)
        let srcRate = Double((try? await srcV.load(.estimatedDataRate)) ?? 0)
        let fps = (nominal > 1 && nominal <= 120) ? nominal : 30.0
        let end = min(duration.seconds, vRange.end.seconds)
        guard end.isFinite, end > 0.5 else { throw ProcessorError.compositionFailed }

        let oriented = natural.applying(transform)
        let size = CGSize(width: Self.evenDown(abs(oriented.width)), height: Self.evenDown(abs(oriented.height)))
        guard size.width >= 16, size.height >= 16 else { throw ProcessorError.compositionFailed }

        // ---- analysis (done once, reused by every ladder level) ----
        var baseNotes: [String] = []
        var pcm: PCMAudio?
        if let srcA = srcA {
            pcm = try? await Task.detached(priority: .userInitiated) {
                try AudioStudio.readSync(asset: asset, track: srcA)
            }.value
            if pcm == nil { baseNotes.append("audio unreadable, exported without sound") }
        }
        progress(0.04)
        let info = await SubjectDetector.detect(asset: asset)
        let strong = options.strength == .strong
        let baseParams = CopyParams.random(for: options, subject: info.rect)

        var cutPlan: CutPlan?
        if options.autoCut, let pcm = pcm {
            let trim0 = min(baseParams.trim, end * (strong ? 0.05 : 0.10))
            let motion = await AutoCut.motionTrack(asset: asset, start: trim0, end: end)
            let plan = AutoCut.plan(pcm: pcm, start: trim0, end: end, motion: motion)
            if !plan.removed.isEmpty { cutPlan = plan }
        }
        progress(0.08)

        let hook = options.hookText ? options.hookString.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        func effective(_ f: LevelFeatures) -> LevelFeatures {
            var e = f
            e.tint = f.tint && options.clothingTint && info.hasPerson
            e.hook = f.hook && !hook.isEmpty
            e.cut = f.cut && cutPlan != nil
            e.longTrim = f.longTrim && strong
            e.drops = f.drops && strong
            e.fps = f.fps && strong
            e.audioFX = f.audioFX && strong && pcm != nil
            if f.light { e = LevelFeatures(tint: false, hook: false, cut: false, longTrim: false, drops: false, fps: false, audioFX: false, light: true) }
            return e
        }

        var log: [String] = []
        var lastSig: LevelFeatures?

        for (idx, level) in Self.levels.enumerated() {
            let isLast = idx == Self.levels.count - 1
            let eff = effective(level.f)
            if !isLast {
                if let l = lastSig, l == eff { continue }       // identical to the attempt that just failed
                lastSig = eff
            }
            if idx < forceFailLevels {
                log.append("L\(idx) \(level.name): simulated failure (test)")
                continue
            }
            let outURL = Self.randomOutputURL()
            do {
                if isLast {
                    try await Self.legacyExport(asset: asset, srcV: srcV, srcA: srcA, start: min(baseParams.trim, 0.2),
                                                end: end, outURL: outURL, progress: { progress(0.1 + 0.9 * $0) })
                    return ProcessResult(url: outURL, params: baseParams, size: size,
                                         notes: baseNotes + ["basic re-encode"], levelIndex: idx, levelName: level.name,
                                         cutCount: 0, cutSeconds: 0, log: log, stats: nil)
                }

                var p = baseParams
                if eff.light {
                    var lo = CopyOptions(strength: .light, noise: options.noise, mirror: options.mirror)
                    lo.clothingTint = false
                    p = CopyParams.random(for: lo, subject: info.rect)
                } else {
                    if !eff.longTrim { p.trim = Double.random(in: 0.08...0.20) }
                    if !eff.drops { p.dropFrameCount = 0 }
                }
                let trimCap = (strong && eff.longTrim) ? 0.05 : 0.10
                let trim = min(p.trim, end * trimCap)
                let kept: [KeptRange] = (eff.cut ? cutPlan?.kept : nil) ?? [KeptRange(start: trim, end: end)]

                var notes = baseNotes
                if p.rotation != 0 {
                    let cover = FrameRenderer.rotationCover(width: size.width, height: size.height, radians: p.rotation)
                    let f = FramePlanner.choose(zoom: p.zoom + (cover - 1), subject: info.rect, minZoom: cover)
                    p.zoom = f.zoom; p.offsetX = f.offsetX; p.offsetY = f.offsetY
                    notes.append(String(format: "rotate %.2f°", Double(p.rotation) * 180 / Double.pi))
                }
                var rate = p.speed
                if eff.fps { rate *= Self.fpsNudge(fps) }

                let keptTotal = kept.reduce(0) { $0 + $1.length }
                let plan = RenderPlan(
                    params: p, kept: kept, rate: rate, size: size, fps: fps,
                    bitrate: Self.bitrate(size: size, fps: fps, srcRate: srcRate),
                    audio: pcm, audioFX: eff.audioFX, tint: eff.tint,
                    hookText: eff.hook ? hook : nil,
                    dropFrames: (eff.drops && keptTotal / rate > 1.5) ? p.dropFrameCount : 0)

                let stats = try await Self.runEncode(asset: asset, srcV: srcV, plan: plan, outURL: outURL) {
                    progress(0.1 + 0.9 * $0)
                }

                if eff.cut, let cp = cutPlan {
                    notes.append(String(format: "cut %d dead spot%@ (%.1fs)", cp.removed.count, cp.removed.count == 1 ? "" : "s", cp.removedSeconds))
                }
                if stats.framesDropped > 0 { notes.append("dropped \(stats.framesDropped) frame\(stats.framesDropped == 1 ? "" : "s")") }
                notes.append(String(format: "fps %.2f→%.2f", fps, fps * rate))
                if eff.tint {
                    notes.append(stats.tintFrames > 0
                                 ? String(format: "clothing tint on %d frames (Vision %.1fs)", stats.tintFrames, stats.tintVisionSeconds)
                                 : "clothing tint skipped (no clothes found)")
                }
                if eff.hook { notes.append("hook text") }
                if eff.audioFX { notes.append("audio EQ + room tone") }
                return ProcessResult(url: outURL, params: p, size: size, notes: notes, levelIndex: idx, levelName: level.name,
                                     cutCount: eff.cut ? (cutPlan?.removed.count ?? 0) : 0,
                                     cutSeconds: eff.cut ? (cutPlan?.removedSeconds ?? 0) : 0,
                                     log: log, stats: stats)
            } catch {
                try? FileManager.default.removeItem(at: outURL)
                log.append("L\(idx) \(level.name) failed:\n   " + describeError(error).replacingOccurrences(of: "\n", with: "\n   "))
            }
        }
        throw ProcessorError.allFailed(log)
    }

    // MARK: - Encoding on a background thread

    private static func runEncode(asset: AVURLAsset, srcV: AVAssetTrack, plan: RenderPlan, outURL: URL,
                                  progress: @escaping (Double) -> Void) async throws -> EncodeStats {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<EncodeStats, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do { cont.resume(returning: try ReEncoder.encode(asset: asset, srcV: srcV, plan: plan, outURL: outURL, progress: progress)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    // MARK: - Last resort: plain AVAssetExportSession (trim + re-encode only)

    private static func legacyExport(asset: AVURLAsset, srcV: AVAssetTrack, srcA: AVAssetTrack?, start: Double, end: Double,
                                     outURL: URL, progress: @escaping (Double) -> Void) async throws {
        let comp = AVMutableComposition()
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ProcessorError.compositionFailed
        }
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                end: CMTime(seconds: end, preferredTimescale: 600))
        try cv.insertTimeRange(range, of: srcV, at: .zero)
        cv.preferredTransform = try await srcV.load(.preferredTransform)
        if let srcA = srcA, let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? ca.insertTimeRange(range, of: srcA, at: .zero)
        }
        var lastError = "no preset worked"
        for preset in [AVAssetExportPresetHighestQuality, AVAssetExportPresetMediumQuality, AVAssetExportPreset1280x720] {
            try? FileManager.default.removeItem(at: outURL)
            guard let s = AVAssetExportSession(asset: comp, presetName: preset) else { continue }
            s.outputURL = outURL
            s.outputFileType = .mp4
            s.shouldOptimizeForNetworkUse = true
            let poller = Task {
                while !Task.isCancelled { progress(Double(s.progress)); try? await Task.sleep(nanoseconds: 250_000_000) }
            }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in s.exportAsynchronously { c.resume() } }
            poller.cancel()
            if s.status == .completed { progress(1); return }
            lastError = "\(preset): " + describeError(s.error)
        }
        throw ProcessorError.exportFailed(lastError)
    }

    // MARK: - Helpers

    static func fpsNudge(_ fps: Double) -> Double {
        if abs(fps - 30) < 0.4 || abs(fps - 60) < 0.4 || abs(fps - 24) < 0.4 { return 1 / 1.001 }   // 30→29.97, 60→59.94
        return 0.999
    }

    static func bitrate(size: CGSize, fps: Double, srcRate: Double) -> Int {
        let px = Double(size.width * size.height)
        var b = 12_000_000.0 * px / (1920.0 * 1080.0)
        if fps > 45 { b *= 1.4 }
        if srcRate > 0 { b = max(b, min(srcRate * 0.9, 25_000_000)) }
        return Int(min(max(b, 4_000_000), 25_000_000))
    }

    static func randomOutputURL() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("UniqueCopyOut", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hex = (0..<6).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let url = dir.appendingPathComponent("vid_\(hex).mp4")
        try? FileManager.default.removeItem(at: url)
        return url
    }

    static func evenDown(_ v: CGFloat) -> CGFloat {
        CGFloat(max(2, Int(v) / 2 * 2))
    }
}

// MARK: - Subject detection (Apple Vision, on device, free)

struct SubjectInfo {
    var rect: CGRect?
    var hasPerson: Bool
}

enum SubjectDetector {
    /// Samples a few frames: union of people / faces / salient regions (normalized, origin bottom-left),
    /// plus whether any person or face was seen (gates the clothing tint).
    static func detect(asset: AVURLAsset) async -> SubjectInfo {
        await Task.detached(priority: .userInitiated) { () -> SubjectInfo in
            let seconds = asset.duration.seconds
            guard seconds.isFinite, seconds > 0 else { return SubjectInfo(rect: nil, hasPerson: false) }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 640, height: 640)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

            var union: CGRect?
            var person = false
            for f in [0.1, 0.3, 0.5, 0.7, 0.9] {
                let t = CMTime(seconds: seconds * f, preferredTimescale: 600)
                guard let cg = try? gen.copyCGImage(at: t, actualTime: nil) else { continue }
                let (r, p) = subjectRect(in: cg)
                if p { person = true }
                if let r = r { union = union.map { $0.union(r) } ?? r }
            }
            return SubjectInfo(rect: union, hasPerson: person)
        }.value
    }

    private static func subjectRect(in image: CGImage) -> (CGRect?, Bool) {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([faces, humans, saliency])

        var boxes: [CGRect] = []
        boxes += (humans.results ?? []).map { $0.boundingBox }
        boxes += (faces.results ?? []).map { $0.boundingBox }
        let person = !boxes.isEmpty
        if boxes.isEmpty {
            boxes += (saliency.results?.first?.salientObjects ?? []).map { $0.boundingBox }
        }
        guard var u = boxes.first else { return (nil, person) }
        for b in boxes.dropFirst() { u = u.union(b) }
        return (u, person)
    }
}
