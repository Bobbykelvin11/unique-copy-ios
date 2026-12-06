import Foundation
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import UIKit

// MARK: - Errors

enum PipelineError: LocalizedError {
    case reader(String)
    case writer(String)
    case setup(String)
    var errorDescription: String? {
        switch self {
        case .reader(let m): return "Reader: " + m
        case .writer(let m): return "Writer: " + m
        case .setup(let m): return "Setup: " + m
        }
    }
}

/// "Domain code N: message" plus every NSUnderlyingError down the chain.
func describeError(_ e: Error?) -> String {
    guard let e = e else { return "unknown error" }
    let ns = e as NSError
    var s = "\(ns.domain) code \(ns.code): \(ns.localizedDescription)"
    if let r = ns.localizedFailureReason, !r.isEmpty { s += " (\(r))" }
    var cur = ns
    var depth = 0
    while let u = cur.userInfo[NSUnderlyingErrorKey] as? NSError, depth < 5 {
        s += "\n   underlying: \(u.domain) code \(u.code): \(u.localizedDescription)"
        cur = u
        depth += 1
    }
    return s
}

// MARK: - Plan

struct TimeMap {
    let kept: [KeptRange]
    let rate: Double
    let total: Double
    private let cum: [Double]

    init(kept: [KeptRange], rate: Double) {
        var c: [Double] = []
        var acc = 0.0
        for k in kept { c.append(acc); acc += max(0, k.end - k.start) }
        self.kept = kept
        self.rate = rate
        self.cum = c
        self.total = acc
    }

    /// Output time (seconds) for a source time, or nil if that moment was cut.
    func outTime(_ t: Double) -> Double? {
        for (i, k) in kept.enumerated() where t >= k.start - 1e-6 && t < k.end {
            return (cum[i] + (t - k.start)) / rate
        }
        return nil
    }
}

struct RenderPlan {
    var params: CopyParams
    var kept: [KeptRange]
    var rate: Double
    var size: CGSize
    var fps: Double
    var bitrate: Int
    var audio: PCMAudio?
    var audioFX: Bool
    var tint: Bool
    var hookText: String?
    var dropFrames: Int
}

struct EncodeStats {
    var framesWritten = 0
    var framesDropped = 0
    var tintFrames = 0
    var tintRefreshes = 0
    var tintVisionSeconds = 0.0
    var seconds = 0.0
    var audioWritten = false
    var readerVariant = ""
    var readerAttempts: [String] = []
}

// MARK: - Reader -> Core Image -> Writer

enum ReEncoder {

    static func encode(asset: AVURLAsset, srcV: AVAssetTrack, plan: RenderPlan, outURL: URL,
                       progress: @escaping (Double) -> Void) throws -> EncodeStats {
        let t0 = Date()
        guard let firstKept = plan.kept.first, let lastKept = plan.kept.last else { throw PipelineError.setup("nothing to render") }
        try? FileManager.default.removeItem(at: outURL)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let W = Int(plan.size.width), H = Int(plan.size.height)

        // ---- reader: decodes ANY source (HEVC, 10-bit HDR, Dolby Vision) to 8-bit SDR, upright ----
        // Several reader set-ups are tried in order; the first one whose startReading() succeeds is used.
        let assetEnd = asset.duration.seconds
        let readEnd = assetEnd.isFinite && assetEnd > 0 ? min(lastKept.end + 0.05, assetEnd) : lastKept.end + 0.05
        var readerAttempts: [String] = []
        var setup: ReaderSetup?
        for variant in 0..<readerVariantCount {
            do {
                let s = try makeReader(asset: asset, srcV: srcV, size: plan.size,
                                       start: max(0, firstKept.start - 0.05), end: readEnd, variant: variant)
                if s.reader.startReading() {
                    setup = s
                    readerAttempts.append("\(s.variant): ok")
                    break
                }
                readerAttempts.append("\(s.variant): startReading failed: " + describeError(s.reader.error))
                s.reader.cancelReading()
            } catch {
                readerAttempts.append("reader variant \(variant): " + describeError(error))
            }
        }
        guard let rs = setup else {
            throw PipelineError.reader("could not start reading (tried \(readerAttempts.count) set-ups)\n" + readerAttempts.joined(separator: "\n"))
        }
        let reader = rs.reader
        let vOut = rs.output

        // ---- writer: H.264 8-bit High profile, AAC ----
        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let vin = try makeVideoInput(writer: writer, w: W, h: H, fps: plan.fps, bitrate: plan.bitrate)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vin,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                          kCVPixelBufferWidthKey as String: W,
                                          kCVPixelBufferHeightKey as String: H,
                                          kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
        guard writer.canAdd(vin) else { throw PipelineError.writer("cannot add video input") }
        writer.add(vin)

        // audio (fully prepared up front: assemble, speed, EQ, noise bed)
        var ain: AVAssetWriterInput?
        var audioOut: AudioStudio.Output?
        if let pcm = plan.audio {
            let o = AudioStudio.process(pcm: pcm, kept: plan.kept, rate: plan.rate, fx: plan.audioFX)
            if o.frames > 0, let fmt = AudioStudio.makeFormat(sampleRate: pcm.sampleRate, channels: o.channels) {
                var layout = AudioChannelLayout()
                layout.mChannelLayoutTag = o.channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
                let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
                let aset: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: pcm.sampleRate,
                    AVNumberOfChannelsKey: o.channels,
                    AVChannelLayoutKey: layoutData,
                    AVEncoderBitRateKey: o.channels == 1 ? 128_000 : 192_000
                ]
                guard writer.canApply(outputSettings: aset, forMediaType: .audio) else {
                    throw PipelineError.writer("AAC settings not accepted (sr \(pcm.sampleRate), ch \(o.channels))")
                }
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aset, sourceFormatHint: fmt)
                input.expectsMediaDataInRealTime = false
                guard writer.canAdd(input) else { throw PipelineError.writer("cannot add audio input") }
                writer.add(input)
                ain = input
                audioOut = o
            }
        }
        progress(0.02)

        // ---- per-frame helpers ----
        let ciCtx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let map = TimeMap(kept: plan.kept, rate: plan.rate)
        let hookImg: CIImage? = plan.hookText.flatMap { HookOverlay.image(text: $0, size: plan.size) }
        let tinter: ClothingTinter? = plan.tint
            ? ClothingTinter(hueRadians: plan.params.tintHue, saturation: plan.params.tintSat,
                             every: plan.fps > 45 ? 6 : 3, context: ciCtx)
            : nil
        let estFrames = max(1.0, map.total * plan.fps)
        let drops = chooseDrops(count: plan.dropFrames, estimatedFrames: Int(estFrames))

        guard writer.startWriting() else {
            reader.cancelReading()
            throw PipelineError.writer("startWriting: " + describeError(writer.error))
        }
        writer.startSession(atSourceTime: .zero)

        func fail(_ e: Error) -> Error {
            reader.cancelReading()
            writer.cancelWriting()
            return e
        }

        var stats = EncodeStats()
        stats.readerVariant = rs.variant
        stats.readerAttempts = readerAttempts
        var keptIndex = 0
        var lastT = CMTime(value: -1, timescale: 90000)
        var videoDone = false
        var audioDone = (ain == nil)
        var audioPos = 0
        let aChunk = 4096

        func newBuffer() -> CVPixelBuffer? {
            var pb: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            } else {
                let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
                CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            }
            return pb
        }

        while !(videoDone && audioDone) {
            var worked = false

            if !videoDone && vin.isReadyForMoreMediaData {
                worked = true
                do {
                    try autoreleasepool {
                        guard let sb = vOut.copyNextSampleBuffer() else {
                            if reader.status == .failed {
                                throw PipelineError.reader("video decode: " + describeError(reader.error))
                            }
                            vin.markAsFinished()
                            videoDone = true
                            return
                        }
                        let pts = CMSampleBufferGetPresentationTimeStamp(sb).seconds
                        guard pts.isFinite, let outT = map.outTime(pts) else { return }
                        keptIndex += 1
                        if drops.contains(keptIndex) { stats.framesDropped += 1; return }
                        guard let src = CMSampleBufferGetImageBuffer(sb) else { return }
                        guard let dst = newBuffer() else { throw PipelineError.writer("could not allocate output frame") }

                        var ci = CIImage(cvPixelBuffer: src, options: [.colorSpace: NSNull()])
                        if let o = rs.orientation { ci = ci.oriented(forExifOrientation: o) }
                        let img = FrameRenderer.render(source: ci, params: plan.params, size: plan.size,
                                                       tint: tinter, orientation: rs.orientation ?? 1,
                                                       buffer: src, frameIndex: keptIndex, outTime: outT, hook: hookImg)
                        ciCtx.render(img, to: dst)

                        let t = CMTime(seconds: outT, preferredTimescale: 90000)
                        if CMTimeCompare(t, lastT) <= 0 { return }
                        if !adaptor.append(dst, withPresentationTime: t) {
                            throw PipelineError.writer("append video frame \(stats.framesWritten): " + describeError(writer.error))
                        }
                        lastT = t
                        stats.framesWritten += 1
                        if stats.framesWritten % 5 == 0 {
                            progress(0.02 + 0.96 * min(1, Double(keptIndex) / estFrames))
                        }
                    }
                } catch { throw fail(error) }
            }

            if !audioDone, let input = ain, let a = audioOut, input.isReadyForMoreMediaData {
                worked = true
                if audioPos >= a.frames {
                    input.markAsFinished()
                    audioDone = true
                } else {
                    let n = min(aChunk, a.frames - audioPos)
                    let slice = a.samples[(audioPos * a.channels)..<((audioPos + n) * a.channels)]
                    guard let fmt = AudioStudio.makeFormat(sampleRate: plan.audio!.sampleRate, channels: a.channels),
                          let sb = AudioStudio.makeSampleBuffer(samples: slice, format: fmt, channels: a.channels,
                                                                sampleRate: plan.audio!.sampleRate, startFrame: Int64(audioPos)),
                          input.append(sb) else {
                        throw fail(PipelineError.writer("append audio at \(audioPos): " + describeError(writer.error)))
                    }
                    audioPos += n
                    stats.audioWritten = true
                }
            }

            if writer.status == .failed { throw fail(PipelineError.writer("writing: " + describeError(writer.error))) }
            if !worked { usleep(2000) }
        }

        guard stats.framesWritten > 0 else { throw fail(PipelineError.setup("no frames were written")) }

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        guard writer.status == .completed else {
            throw PipelineError.writer("finishWriting: " + describeError(writer.error))
        }
        if let t = tinter {
            stats.tintFrames = t.framesWithMask
            stats.tintRefreshes = t.refreshes
            stats.tintVisionSeconds = t.visionSeconds
        }
        stats.seconds = Date().timeIntervalSince(t0)
        progress(1)
        return stats
    }

    // MARK: reader set-ups

    struct ReaderSetup {
        let reader: AVAssetReader
        let output: AVAssetReaderOutput
        let orientation: Int32?       // set when frames come out un-rotated and must be oriented in Core Image
        let variant: String
    }

    static let readerVariantCount = 6

    static func exifOrientation(for t: CGAffineTransform) -> Int32 {
        let a = Int(t.a.rounded()), b = Int(t.b.rounded()), c = Int(t.c.rounded()), d = Int(t.d.rounded())
        switch (a, b, c, d) {
        case (0, 1, -1, 0): return 6
        case (-1, 0, 0, -1): return 3
        case (0, -1, 1, 0): return 8
        default: return 1
        }
    }

    /// 0: propertiesOf + BT.709 tags + renderSize   1: propertiesOf + renderSize   2: propertiesOf only
    /// 3: hand-built composition   4: plain track output (rotation done in Core Image, no tone-mapping)
    static func makeReader(asset: AVURLAsset, srcV: AVAssetTrack, size: CGSize, start: Double, end: Double,
                           variant: Int) throws -> ReaderSetup {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       end: CMTime(seconds: end, preferredTimescale: 600))
        let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                       kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        let out: AVAssetReaderOutput
        var orientation: Int32?
        var name = ""
        if variant <= 3 {
            let comp: AVMutableVideoComposition
            if variant == 3 {
                comp = AVMutableVideoComposition()
                let fr = srcV.nominalFrameRate
                comp.frameDuration = CMTime(value: 1, timescale: Int32(fr >= 1 ? fr.rounded() : 30))
                comp.renderSize = size
                let inst = AVMutableVideoCompositionInstruction()
                inst.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
                let li = AVMutableVideoCompositionLayerInstruction(assetTrack: srcV)
                li.setTransform(srcV.preferredTransform, at: .zero)
                inst.layerInstructions = [li]
                comp.instructions = [inst]
                name = "hand-built composition"
            } else {
                comp = AVMutableVideoComposition(propertiesOf: asset)
                if variant == 0 {
                    comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
                    comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
                    comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
                    comp.renderSize = size
                    name = "composition + BT.709 tags + renderSize"
                } else if variant == 1 {
                    comp.renderSize = size
                    name = "composition + renderSize"
                } else {
                    name = "composition (properties only)"
                }
            }
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: [srcV], videoSettings: settings)
            o.videoComposition = comp
            o.alwaysCopiesSampleData = false
            out = o
        } else {
            var s = settings
            if variant == 4 {
                // asks the decoder to convert HDR (HLG/PQ/Dolby Vision, BT.2020) to SDR BT.709
                s[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
            }
            let o = AVAssetReaderTrackOutput(track: srcV, outputSettings: s)
            o.alwaysCopiesSampleData = false
            out = o
            orientation = exifOrientation(for: srcV.preferredTransform)
            name = variant == 4 ? "plain track output + BT.709 conversion" : "plain track output"
        }
        guard reader.canAdd(out) else { throw PipelineError.reader("cannot add video output (variant \(variant))") }
        reader.add(out)
        return ReaderSetup(reader: reader, output: out, orientation: orientation, variant: name)
    }

    /// Tries High-profile H.264 with BT.709 tags first, then looser variants.
    private static func makeVideoInput(writer: AVAssetWriter, w: Int, h: Int, fps: Double, bitrate: Int) throws -> AVAssetWriterInput {
        let color: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]
        let fullComp: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoMaxKeyFrameIntervalKey: Int(max(30, fps * 2)),
            AVVideoExpectedSourceFrameRateKey: Int(fps.rounded())
        ]
        let looseComp: [String: Any] = [AVVideoAverageBitRateKey: bitrate, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
        let variants: [[String: Any]] = [
            [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
             AVVideoCompressionPropertiesKey: fullComp, AVVideoColorPropertiesKey: color],
            [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
             AVVideoCompressionPropertiesKey: fullComp],
            [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
             AVVideoCompressionPropertiesKey: looseComp],
            [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h]
        ]
        for v in variants where writer.canApply(outputSettings: v, forMediaType: .video) {
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: v)
            input.expectsMediaDataInRealTime = false
            return input
        }
        throw PipelineError.writer("no H.264 output settings accepted for \(w)x\(h)")
    }

    /// Indices (1-based, among kept frames) of single frames to skip, spread through the clip.
    static func chooseDrops(count: Int, estimatedFrames n: Int) -> Set<Int> {
        guard count > 0, n > 60 else { return [] }
        let lo = max(5, Int(Double(n) * 0.12))
        let hi = min(n - 5, Int(Double(n) * 0.88))
        guard hi - lo > count * 8 else { return [] }
        var chosen = Set<Int>()
        var guardN = 0
        while chosen.count < count && guardN < 200 {
            guardN += 1
            let i = Int.random(in: lo...hi)
            if chosen.contains(where: { abs($0 - i) < 8 }) { continue }
            chosen.insert(i)
        }
        return chosen
    }
}

// MARK: - Per-frame Core Image look

enum FrameRenderer {
    static func rotationCover(width w: CGFloat, height h: CGFloat, radians: CGFloat) -> CGFloat {
        let c = abs(cos(radians)), s = abs(sin(radians))
        return max((w * c + h * s) / w, (w * s + h * c) / h) + 0.004
    }

    static func render(source: CIImage, params p: CopyParams, size: CGSize, tint: ClothingTinter?, orientation: Int32 = 1,
                       buffer: CVPixelBuffer, frameIndex: Int, outTime: Double, hook: CIImage?) -> CIImage {
        let w = size.width, h = size.height
        let outRect = CGRect(x: 0, y: 0, width: w, height: h)
        let ext = source.extent
        var img = source.transformed(by: CGAffineTransform(translationX: -ext.minX, y: -ext.minY)).cropped(to: outRect)

        // clothing tint first (mask is in source orientation), then mirror
        if let t = tint { img = t.tint(img, buffer: buffer, index: frameIndex, orientation: orientation) }
        if p.mirror {
            img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
        }

        // zoom + crop (+ micro-rotation, offsets clamped so corners never show)
        let z = max(1.0, p.zoom)
        let slackX = w * (z - 1), slackY = h * (z - 1)
        var ox = p.offsetX, oy = p.offsetY
        if p.rotation != 0 && slackX > 0 && slackY > 0 {
            let c = abs(cos(p.rotation)), s = abs(sin(p.rotation))
            let mx = ((w * c + h * s) - w) / 2, my = ((w * s + h * c) - h) / 2
            let lx = min(0.5, mx / slackX), ly = min(0.5, my / slackY)
            ox = min(max(ox, lx), 1 - lx)
            oy = min(max(oy, ly), 1 - ly)
        }
        img = img.transformed(by: CGAffineTransform(scaleX: z, y: z)
            .concatenating(CGAffineTransform(translationX: -slackX * ox, y: -slackY * oy)))
        if p.rotation != 0 {
            let cx = w / 2, cy = h / 2
            img = img.transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(rotationAngle: p.rotation))
                .concatenating(CGAffineTransform(translationX: cx, y: cy)))
        }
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
        if let hook = hook {
            let a = HookOverlay.alpha(at: outTime)
            if a > 0.01 {
                let faded = hook.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(a))])
                img = faded.composited(over: img)
            }
        }
        return img.cropped(to: outRect)
    }
}

// MARK: - Hook text (TikTok-style: white heavy text on a soft dark pill, upper third, fade in/out)

enum HookOverlay {
    static func alpha(at t: Double) -> Double {
        let a = 0.15, b = 2.3, fin = 0.3, fout = 0.35
        if t < a || t > b { return 0 }
        return min(min(1, (t - a) / fin), (b - t) / fout)
    }

    static func image(text: String, size: CGSize) -> CIImage? {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))
        guard !clean.isEmpty, size.width > 50, size.height > 50 else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: fmt)
        let img = renderer.image { _ in
            let fs = max(18, size.width * 0.06)
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byWordWrapping
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
            shadow.shadowOffset = CGSize(width: 0, height: fs * 0.05)
            shadow.shadowBlurRadius = fs * 0.12
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fs, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: para,
                .shadow: shadow
            ]
            let maxW = size.width * 0.78
            let ns = clean as NSString
            let bound = ns.boundingRect(with: CGSize(width: maxW, height: size.height * 0.3),
                                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                                        attributes: attrs, context: nil)
            let tw = ceil(bound.width), th = ceil(bound.height)
            let padX = fs * 0.7, padY = fs * 0.4
            let pill = CGRect(x: (size.width - tw) / 2 - padX, y: size.height * 0.15,
                              width: tw + 2 * padX, height: th + 2 * padY)
            UIColor.black.withAlphaComponent(0.38).setFill()
            UIBezierPath(roundedRect: pill, cornerRadius: min(pill.height / 2, fs * 0.9)).fill()
            ns.draw(in: CGRect(x: pill.minX + padX, y: pill.minY + padY, width: tw, height: th), withAttributes: attrs)
        }
        guard let cg = img.cgImage else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
    }
}
