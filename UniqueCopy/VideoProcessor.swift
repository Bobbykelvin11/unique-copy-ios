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

    var errorDescription: String? {
        switch self {
        case .noVideo: return "That file has no video track. Pick a normal video from Photos."
        case .compositionFailed: return "Could not prepare the video for editing."
        case .exportFailed(let m): return "Export failed: \(m)"
        }
    }
}

struct ProcessResult {
    let url: URL
    let params: CopyParams
    let size: CGSize
    let notes: [String]
}

final class VideoProcessor {

    func process(inputURL: URL,
                 options: CopyOptions,
                 progress: @escaping (Double) -> Void) async throws -> ProcessResult {

        let asset = AVURLAsset(url: inputURL)
        progress(0.01)
        // On-device Apple Vision: find where the subject is so the crop keeps it in frame.
        let subject = await SubjectDetector.detect(asset: asset)
        var params = CopyParams.random(for: options, subject: subject)
        var notes: [String] = []
        progress(0.05)

        let duration = try await asset.load(.duration)
        guard let srcV = try await asset.loadTracks(withMediaType: .video).first else { throw ProcessorError.noVideo }
        let srcA = try await asset.loadTracks(withMediaType: .audio).first
        let natural = try await srcV.load(.naturalSize)
        let transform = try await srcV.load(.preferredTransform)
        let vRange = try await srcV.load(.timeRange)
        let nominal = (try? await srcV.load(.nominalFrameRate)) ?? 0

        // --- Trim a few frames from the start ---------------------------------------------------
        let maxTrim = max(0, duration.seconds * 0.1)
        let trim = min(params.trim, maxTrim)
        let start = CMTime(seconds: trim, preferredTimescale: 600)
        let end = CMTimeMinimum(duration, vRange.end)
        guard CMTimeCompare(end, start) > 0 else { throw ProcessorError.compositionFailed }

        let comp = AVMutableComposition()
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ProcessorError.compositionFailed
        }
        try cv.insertTimeRange(CMTimeRange(start: start, end: end), of: srcV, at: .zero)
        cv.preferredTransform = transform

        if let srcA = srcA,
           let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let aRange = try await srcA.load(.timeRange)
            let aEnd = CMTimeMinimum(end, aRange.end)
            if CMTimeCompare(aEnd, start) > 0 {
                try? ca.insertTimeRange(CMTimeRange(start: start, end: aEnd), of: srcA, at: .zero)
            }
        }

        // --- Drop 2–5 isolated frames (same ranges on video + audio so they stay in sync) ------
        if params.dropFrameCount > 0 {
            let dropped = Self.dropFrames(in: comp, count: params.dropFrameCount, fps: nominal > 1 ? Double(nominal) : 30)
            if dropped > 0 { notes.append("dropped \(dropped) frame\(dropped == 1 ? "" : "s")") }
            else { notes.append("frame-drop skipped") }
        }

        // --- Speed change (video + audio together) ----------------------------------------------
        let total = comp.duration
        let newDuration = CMTimeMultiplyByFloat64(total, multiplier: 1.0 / params.speed)
        comp.scaleTimeRange(CMTimeRange(start: .zero, duration: total), toDuration: newDuration)

        // --- Output size = original oriented size (kept 9:16 if the source is) ------------------
        let oriented = natural.applying(transform)
        let size = CGSize(width: Self.even(abs(oriented.width)), height: Self.even(abs(oriented.height)))

        // Rotation needs a little extra zoom so the corners stay covered; re-place the crop if we can.
        if params.rotation != 0 {
            let cover = Self.rotationCover(width: size.width, height: size.height, radians: params.rotation)
            let needed = params.zoom + (cover - 1)
            let frame = FramePlanner.choose(zoom: needed, subject: subject, minZoom: cover)
            params.zoom = frame.zoom
            params.offsetX = frame.offsetX
            params.offsetY = frame.offsetY
            notes.append(String(format: "rotate %.2f°", Double(params.rotation) * 180 / Double.pi))
        }

        // --- Strong audio: gentle EQ + faint pink-noise bed (graceful if it fails) --------------
        if params.enhanceAudio, comp.tracks(withMediaType: .audio).isEmpty == false {
            progress(0.08)
            if let processed = await AudioStudio.enhance(composition: comp) {
                Self.replaceAudio(in: comp, with: processed)
                notes.append("audio EQ + room tone")
            } else {
                notes.append("audio enhance skipped")
            }
        }
        progress(0.15)

        // --- Per-frame Core Image: zoom + crop, optional rotate, color, hue, sharpen, vignette, grain
        let p = params
        let vc = AVMutableVideoComposition(asset: comp) { request in
            request.finish(with: Self.render(request.sourceImage, p, outputSize: size), context: nil)
        }
        vc.renderSize = size
        if params.nudgeFrameRate, let nudged = Self.nudgedFrameDuration(nominal: nominal) {
            vc.frameDuration = nudged
            notes.append(String(format: "fps %.3f", 1.0 / nudged.seconds))
        } else if nominal > 1 {
            vc.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((Double(nominal) * 1000).rounded()))
        }

        // --- Export H.264 + AAC .mp4 ------------------------------------------------------------
        let outURL = Self.randomOutputURL()
        do {
            try await export(comp, vc, to: outURL, withMetadata: true, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: outURL)
            try await export(comp, vc, to: outURL, withMetadata: false, progress: progress)
        }
        return ProcessResult(url: outURL, params: params, size: size, notes: notes)
    }

    // MARK: - Frame rendering

    static func rotationCover(width w: CGFloat, height h: CGFloat, radians: CGFloat) -> CGFloat {
        let c = abs(cos(radians)), s = abs(sin(radians))
        return max((w * c + h * s) / w, (w * s + h * c) / h)
    }

    static func render(_ source: CIImage, _ p: CopyParams, outputSize: CGSize) -> CIImage {
        let ext = source.extent
        let w = outputSize.width > 0 ? outputSize.width : ext.width
        let h = outputSize.height > 0 ? outputSize.height : ext.height
        var img = source.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))

        if p.mirror {
            img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
        }

        let cover = p.rotation == 0 ? 1 : rotationCover(width: w, height: h, radians: p.rotation)
        let z = p.zoom + (cover - 1)
        let slackX = w * (z - 1)
        let slackY = h * (z - 1)
        let crop = CGAffineTransform(scaleX: z, y: z)
            .concatenating(CGAffineTransform(translationX: -slackX * p.offsetX, y: -slackY * p.offsetY))
        img = img.transformed(by: crop)

        if p.rotation != 0 {
            let cx = w / 2, cy = h / 2
            img = img.transformed(by: CGAffineTransform(translationX: -cx, y: -cy))
            img = img.transformed(by: CGAffineTransform(rotationAngle: p.rotation))
            img = img.transformed(by: CGAffineTransform(translationX: cx, y: cy))
        }

        let outRect = CGRect(x: 0, y: 0, width: w, height: h)
        img = img.cropped(to: outRect)

        if let f = CIFilter(name: "CIColorControls") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(p.brightness, forKey: kCIInputBrightnessKey)
            f.setValue(p.contrast, forKey: kCIInputContrastKey)
            f.setValue(p.saturation, forKey: kCIInputSaturationKey)
            if let o = f.outputImage { img = o }
        }
        if let f = CIFilter(name: "CIHueAdjust") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(p.hueRadians, forKey: kCIInputAngleKey)
            if let o = f.outputImage { img = o }
        }
        if p.sharpen > 0, let f = CIFilter(name: "CISharpenLuminance") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(p.sharpen, forKey: kCIInputSharpnessKey)
            if let o = f.outputImage { img = o }
        }
        if p.vignette > 0, let f = CIFilter(name: "CIVignette") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(p.vignette, forKey: kCIInputIntensityKey)
            f.setValue(1.2, forKey: kCIInputRadiusKey)
            if let o = f.outputImage { img = o }
        }

        if p.noiseAlpha > 0,
           let rg = CIFilter(name: "CIRandomGenerator")?.outputImage,
           let cm = CIFilter(name: "CIColorMatrix") {
            cm.setValue(rg, forKey: kCIInputImageKey)
            cm.setValue(CIVector(x: 1, y: 0, z: 0, w: 0), forKey: "inputRVector")
            cm.setValue(CIVector(x: 1, y: 0, z: 0, w: 0), forKey: "inputGVector")
            cm.setValue(CIVector(x: 1, y: 0, z: 0, w: 0), forKey: "inputBVector")
            cm.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputAVector")
            cm.setValue(CIVector(x: 0, y: 0, z: 0, w: p.noiseAlpha), forKey: "inputBiasVector")
            if let grain = cm.outputImage {
                let moved = grain
                    .transformed(by: CGAffineTransform(translationX: CGFloat.random(in: 0...800),
                                                       y: CGFloat.random(in: 0...800)))
                    .cropped(to: outRect)
                img = moved.composited(over: img)
            }
        }
        return img.cropped(to: outRect)
    }

    // MARK: - Frame dropping

    /// Removes isolated one-frame ranges from every track, last-to-first so earlier times stay valid.
    @discardableResult
    static func dropFrames(in comp: AVMutableComposition, count: Int, fps: Double) -> Int {
        let fd = CMTime(seconds: 1.0 / max(fps, 1), preferredTimescale: 60000)
        let dur = comp.duration
        guard dur.seconds > 1.2, count > 0 else { return 0 }
        let frames = Int(dur.seconds * max(fps, 1))
        let lo = max(3, Int(Double(frames) * 0.12))
        let hi = min(frames - 4, Int(Double(frames) * 0.88))
        guard hi - lo > count + 4 else { return 0 }

        var chosen: Set<Int> = []
        var guardLoops = 0
        while chosen.count < count && guardLoops < 80 {
            guardLoops += 1
            let i = Int.random(in: lo...hi)
            if chosen.contains(where: { abs($0 - i) < 8 }) { continue }   // keep them spread out
            chosen.insert(i)
        }
        var dropped = 0
        for idx in chosen.sorted(by: >) {
            let start = CMTimeMultiply(fd, multiplier: Int32(idx))
            let range = CMTimeRange(start: start, duration: fd)
            guard CMTimeRangeContainsTimeRange(CMTimeRange(start: .zero, duration: comp.duration), otherRange: range) else { continue }
            for track in comp.tracks {
                track.removeTimeRange(range)
            }
            dropped += 1
        }
        return dropped
    }

    static func nudgedFrameDuration(nominal: Float) -> CMTime? {
        let f = Double(nominal)
        if abs(f - 30) < 0.4 { return CMTime(value: 1001, timescale: 30000) }      // 29.97
        if abs(f - 60) < 0.4 { return CMTime(value: 1001, timescale: 60000) }      // 59.94
        if abs(f - 24) < 0.4 { return CMTime(value: 1001, timescale: 24000) }      // 23.976
        guard f > 1 else { return nil }
        let nudged = f * 0.999
        return CMTime(value: 1000, timescale: CMTimeScale((nudged * 1000).rounded()))
    }

    static func replaceAudio(in comp: AVMutableComposition, with url: URL) {
        let src = AVURLAsset(url: url)
        guard let track = src.tracks(withMediaType: .audio).first,
              let dest = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return
        }
        let dur = CMTimeMinimum(src.duration, comp.duration)
        do {
            try dest.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: track, at: .zero)
            for t in comp.tracks(withMediaType: .audio) where t !== dest { comp.removeTrack(t) }
        } catch {
            comp.removeTrack(dest)
        }
    }

    // MARK: - Export

    private func export(_ comp: AVMutableComposition,
                        _ vc: AVMutableVideoComposition,
                        to url: URL,
                        withMetadata: Bool,
                        progress: @escaping (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw ProcessorError.exportFailed("could not create export session")
        }
        session.videoComposition = vc
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.audioTimePitchAlgorithm = .varispeed
        if withMetadata { session.metadata = [Self.freshCreationDate()] }

        let poller = Task {
            while !Task.isCancelled {
                progress(0.15 + 0.85 * Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        poller.cancel()
        if session.status != .completed {
            throw ProcessorError.exportFailed(session.error?.localizedDescription ?? "unknown error")
        }
        progress(1)
    }

    // MARK: - Helpers

    /// Only new metadata: a fresh creation date. Nothing from the original file is carried over,
    /// because the composition is built from raw tracks and no source metadata is copied.
    private static func freshCreationDate() -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = .commonIdentifierCreationDate
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = ISO8601DateFormatter().string(from: Date()) as NSString
        return item
    }

    private static func randomOutputURL() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("UniqueCopyOut", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hex = (0..<6).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let url = dir.appendingPathComponent("vid_\(hex).mp4")
        try? FileManager.default.removeItem(at: url)
        return url
    }

    static func even(_ v: CGFloat) -> CGFloat {
        let n = Int((v / 2).rounded()) * 2
        return CGFloat(max(2, n))
    }
}


// MARK: - Subject detection (Apple Vision, on device, free)

enum SubjectDetector {
    /// Samples a few frames and returns the union of the people / faces / salient regions found
    /// as a normalized rect (origin bottom-left). Returns nil if nothing useful was found.
    static func detect(asset: AVURLAsset) async -> CGRect? {
        await Task.detached(priority: .userInitiated) { () -> CGRect? in
            let seconds = asset.duration.seconds
            guard seconds.isFinite, seconds > 0 else { return nil }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 640, height: 640)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

            var union: CGRect?
            for f in [0.1, 0.3, 0.5, 0.7, 0.9] {
                let t = CMTime(seconds: seconds * f, preferredTimescale: 600)
                guard let cg = try? gen.copyCGImage(at: t, actualTime: nil) else { continue }
                if let r = subjectRect(in: cg) { union = union.map { $0.union(r) } ?? r }
            }
            return union
        }.value
    }

    private static func subjectRect(in image: CGImage) -> CGRect? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([faces, humans, saliency])

        var boxes: [CGRect] = []
        boxes += (humans.results ?? []).map { $0.boundingBox }
        boxes += (faces.results ?? []).map { $0.boundingBox }
        if boxes.isEmpty {
            boxes += (saliency.results?.first?.salientObjects ?? []).map { $0.boundingBox }
        }
        guard var u = boxes.first else { return nil }
        for b in boxes.dropFirst() { u = u.union(b) }
        return u
    }
}
