import Foundation
import AVFoundation
import CoreVideo
import CoreGraphics
import VideoToolbox
@testable import UniqueCopy

struct FixtureError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

enum Report {
    static let path = "/tmp/uc-test-report.txt"
    static func log(_ s: String) {
        print("[UC-TEST] " + s)
        let line = s + "\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}

/// Synthetic clips: moving square + gradient, a tone with a 1.4 s dead-silent, motionless stretch in the middle.
enum Fixtures {
    static let silenceStart = 1.2
    static let silenceEnd = 2.6

    static func motionTime(_ t: Double) -> Double {
        if t < silenceStart { return t }
        if t < silenceEnd { return silenceStart }
        return t - (silenceEnd - silenceStart)
    }

    static func make(hdr: Bool, fps: Int, seconds: Double, width: Int = 360, height: Int = 640, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        var vset: [String: Any]
        if hdr {
            vset = [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
                    AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                                                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                                                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020],
                    AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                                                      AVVideoAverageBitRateKey: 3_000_000]]
        } else {
            vset = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_000_000,
                                                      AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]
        }
        guard writer.canApply(outputSettings: vset, forMediaType: .video) else { throw FixtureError("writer rejects \(hdr ? "HEVC Main10 HLG" : "H.264") settings") }
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: vset)
        vin.expectsMediaDataInRealTime = false
        let pf = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vin, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: pf, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(vin)

        let sr = 44100.0
        guard let afmt = AudioStudio.makeFormat(sampleRate: sr, channels: 2) else { throw FixtureError("audio format") }
        let ain = AVAssetWriterInput(mediaType: .audio,
                                     outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr,
                                                      AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000],
                                     sourceFormatHint: afmt)
        ain.expectsMediaDataInRealTime = false
        writer.add(ain)

        guard writer.startWriting() else { throw FixtureError("startWriting: " + describeError(writer.error)) }
        writer.startSession(atSourceTime: .zero)

        let totalV = Int(seconds * Double(fps)), totalA = Int(seconds * sr)
        var f = 0, apos = 0
        var vdone = false, adone = false
        while !(vdone && adone) {
            var did = false
            if !vdone && vin.isReadyForMoreMediaData {
                did = true
                if f >= totalV { vin.markAsFinished(); vdone = true }
                else {
                    var pb: CVPixelBuffer?
                    if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) }
                    guard let buf = pb else { throw FixtureError("no pixel buffer") }
                    let t = Double(f) / Double(fps)
                    if hdr { fillP010(buf, width, height, motionTime(t)) } else { fillBGRA(buf, width, height, motionTime(t)) }
                    if !adaptor.append(buf, withPresentationTime: CMTime(value: Int64(f), timescale: Int32(fps))) {
                        throw FixtureError("append frame \(f): " + describeError(writer.error))
                    }
                    f += 1
                }
            }
            if !adone && ain.isReadyForMoreMediaData {
                did = true
                if apos >= totalA { ain.markAsFinished(); adone = true }
                else {
                    let n = min(4096, totalA - apos)
                    var s = [Int16](repeating: 0, count: n * 2)
                    for i in 0..<n {
                        let t = Double(apos + i) / sr
                        let speaking = !(t >= silenceStart && t < silenceEnd)
                        let v: Double = speaking ? 0.3 * sin(2 * .pi * 440 * t) * (0.6 + 0.4 * sin(2 * .pi * 3 * t)) : 0
                        let noise = Int16.random(in: -1...1)
                        let q = Int16(v * 32767) &+ noise
                        s[i * 2] = q; s[i * 2 + 1] = q
                    }
                    guard let sb = AudioStudio.makeSampleBuffer(samples: s[...], format: afmt, channels: 2, sampleRate: sr, startFrame: Int64(apos)),
                          ain.append(sb) else { throw FixtureError("append audio: " + describeError(writer.error)) }
                    apos += n
                }
            }
            if writer.status == .failed { throw FixtureError("writer failed: " + describeError(writer.error)) }
            if !did { usleep(2000) }
        }
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        guard writer.status == .completed else { throw FixtureError("finish: " + describeError(writer.error)) }
    }

    private static func fillBGRA(_ pb: CVPixelBuffer, _ w: Int, _ h: Int, _ t: Double) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        for i in 0..<8 {
            ctx.setFillColor(CGColor(red: 0.15 + 0.08 * CGFloat(i), green: 0.35 + 0.04 * CGFloat(i), blue: 0.7 - 0.05 * CGFloat(i), alpha: 1))
            ctx.fill(CGRect(x: 0, y: i * h / 8, width: w, height: h / 8 + 1))
        }
        ctx.setFillColor(CGColor(red: 0.88, green: 0.68, blue: 0.5, alpha: 1))             // skin-ish patch (static)
        ctx.fill(CGRect(x: w / 2 - 40, y: h / 2 + 60, width: 80, height: 90))
        let x = CGFloat(Int(t * 90) % (w - 60))
        ctx.setFillColor(CGColor(red: 0.95, green: 0.2, blue: 0.25, alpha: 1))
        ctx.fill(CGRect(x: x, y: CGFloat(h) * 0.2, width: 60, height: 60))
    }

    private static func fillP010(_ pb: CVPixelBuffer, _ w: Int, _ h: Int, _ t: Double) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let yb = CVPixelBufferGetBaseAddressOfPlane(pb, 0), let cb = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else { return }
        let ybpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0), cbpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        let bx = Int(t * 90) % (w - 60)
        for y in 0..<h {
            let row = yb.advanced(by: y * ybpr).assumingMemoryBound(to: UInt16.self)
            for x in 0..<w {
                var v = 150 + (x * 500) / w + (y / 40 % 2) * 60
                if x >= bx && x < bx + 60 && y > h / 5 && y < h / 5 + 60 { v = 800 }
                row[x] = UInt16(min(940, max(64, v))) << 6
            }
        }
        for y in 0..<(h / 2) {
            let row = cb.advanced(by: y * cbpr).assumingMemoryBound(to: UInt16.self)
            for x in 0..<(w / 2) {
                row[x * 2] = UInt16(480 + (x * 60) / w) << 6
                row[x * 2 + 1] = UInt16(520 - (y * 60) / h) << 6
            }
        }
    }
}
