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
}

final class VideoProcessor {

    func process(inputURL: URL,
                 options: CopyOptions,
                 progress: @escaping (Double) -> Void) async throws -> ProcessResult {

        let asset = AVURLAsset(url: inputURL)
        progress(0.01)
        // On-device Apple Vision: find where the subject is so the crop keeps it in frame.
        let subject = await SubjectDetector.detect(asset: asset)
        let params = CopyParams.random(for: options, subject: subject)
        progress(0.05)

        let duration = try await asset.load(.duration)
        guard let srcV = try await asset.loadTracks(withMediaType: .video).first else { throw ProcessorError.noVideo }
        let srcA = try await asset.loadTracks(withMediaType: .audio).first
        let natural = try await srcV.load(.naturalSize)
        let transform = try await srcV.load(.preferredTransform)
        let vRange = try await srcV.load(.timeRange)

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

        // --- Speed change (video + audio together) ----------------------------------------------
        let total = comp.duration
        let newDuration = CMTimeMultiplyByFloat64(total, multiplier: 1.0 / params.speed)
        comp.scaleTimeRange(CMTimeRange(start: .zero, duration: total), toDuration: newDuration)

        // --- Output size = original oriented size (kept 9:16 if the source is) ------------------
        let oriented = natural.applying(transform)
        let size = CGSize(width: Self.even(abs(oriented.width)), height: Self.even(abs(oriented.height)))

        // --- Per-frame Core Image: zoom + crop, mirror, color, hue, grain -----------------------
        let p = params
        let vc = AVMutableVideoComposition(asset: comp) { request in
            request.finish(with: Self.render(request.sourceImage, p), context: nil)
        }
        vc.renderSize = size
        // keep the original frame rate
        let nominal = (try? await srcV.load(.nominalFrameRate)) ?? 0
        if nominal > 1 {
            vc.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((Double(nominal) * 1000).rounded()))
        }

        // --- Export H.264 + AAC .mp4 ------------------------------------------------------------
        let outURL = Self.randomOutputURL()
        do {
            try await export(comp, vc, to: outURL, withMetadata: true, progress: progress)
        } catch {
            // Some container/metadata combinations are rejected on some iOS versions: retry clean.
            try? FileManager.default.removeItem(at: outURL)
            try await export(comp, vc, to: outURL, withMetadata: false, progress: progress)
        }
        return ProcessResult(url: outURL, params: params, size: size)
    }

    // MARK: - Frame rendering

    static func render(_ source: CIImage, _ p: CopyParams) -> CIImage {
        let ext = source.extent
        let w = ext.width, h = ext.height
        // normalize to origin (0,0)
        var img = source.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY))

        if p.mirror {
            img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
        }

        // zoom, then crop back to original size with a small offset
        let slackX = w * (p.zoom - 1)
        let slackY = h * (p.zoom - 1)
        let t = CGAffineTransform(scaleX: p.zoom, y: p.zoom)
            .concatenating(CGAffineTransform(translationX: -slackX * p.offsetX, y: -slackY * p.offsetY))
        img = img.transformed(by: t)
        let outRect = CGRect(x: 0, y: 0, width: w, height: h)
        img = img.cropped(to: outRect)

        // color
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

        // tiny film grain (different every frame)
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
        session.shouldOptimizeForNetworkUse = true          // +faststart
        session.audioTimePitchAlgorithm = .varispeed        // pitch follows the speed change (~±2%)
        if withMetadata { session.metadata = [Self.freshCreationDate()] }

        let poller = Task {
            while !Task.isCancelled {
                progress(0.05 + 0.95 * Double(session.progress))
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

    private static func even(_ v: CGFloat) -> CGFloat {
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
