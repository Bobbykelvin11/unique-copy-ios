import XCTest
import AVFoundation
import CoreImage
@testable import UniqueCopy

final class PipelineTests: XCTestCase {
    let outDir = URL(fileURLWithPath: "/tmp/uc-test-out", isDirectory: true)

    override func setUp() {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    // MARK: helpers

    func fixture(hdr: Bool, fps: Int, seconds: Double) throws -> URL {
        let url = outDir.appendingPathComponent("source-\(hdr ? "hdr10-hevc" : "sdr-h264")-\(fps)fps.mp4")
        if !FileManager.default.fileExists(atPath: url.path) {
            try Fixtures.make(hdr: hdr, fps: fps, seconds: seconds, to: url)
        }
        return url
    }

    func lumaStats(_ url: URL, at seconds: Double) throws -> (mean: Double, std: Double) {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        let cg = try gen.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        let n = 64
        var buf = [UInt8](repeating: 0, count: n * n)
        buf.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        let mean = buf.reduce(0.0) { $0 + Double($1) } / Double(buf.count)
        let v = buf.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / Double(buf.count)
        return (mean, v.squareRoot())
    }

    /// Returns a one-line description and asserts the file is a valid, playable H.264 + AAC mp4.
    func validate(_ url: URL, label: String, expectAudio: Bool = true) async throws -> String {
        let a = AVURLAsset(url: url)
        let dur = try await a.load(.duration).seconds
        XCTAssertGreaterThan(dur, 1.0, "\(label): duration")
        let vts = try await a.loadTracks(withMediaType: .video)
        let vt = try XCTUnwrap(vts.first, "\(label): video track")
        let descs = try await vt.load(.formatDescriptions)
        let codec = CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descs.first))
        XCTAssertEqual(codec, kCMVideoCodecType_H264, "\(label): codec must be H.264")
        let sz = try await vt.load(.naturalSize)
        XCTAssertEqual(Int(sz.width) % 2, 0, "\(label): even width")
        XCTAssertEqual(Int(sz.height) % 2, 0, "\(label): even height")
        let fps = try await vt.load(.nominalFrameRate)
        let rate = try await vt.load(.estimatedDataRate)
        let ats = try await a.loadTracks(withMediaType: .audio)
        if expectAudio { XCTAssertEqual(ats.count, 1, "\(label): audio track") }
        let st = try lumaStats(url, at: dur / 2)
        XCTAssertGreaterThan(st.mean, 8, "\(label): frame not black")
        XCTAssertLessThan(st.mean, 247, "\(label): frame not white")
        XCTAssertGreaterThan(st.std, 4, "\(label): frame not flat")
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return String(format: "dur %.2fs %dx%d %.2ffps %.1fMbps %@ audio=%@ luma mean %.0f sd %.0f size %dKB",
                      dur, Int(sz.width), Int(sz.height), fps, Double(rate) / 1e6, "avc1", ats.isEmpty ? "no" : "yes", st.mean, st.std, bytes / 1024)
    }

    func runCase(_ name: String, hdr: Bool, fps: Int, seconds: Double, options: CopyOptions, forceFail: Int = 0,
                 expectLevel: Int? = nil) async throws {
        let src: URL
        do { src = try fixture(hdr: hdr, fps: fps, seconds: seconds) }
        catch {
            Report.log("SKIP \(name): fixture could not be generated: \(error)")
            throw XCTSkip("fixture: \(error)")
        }
        let proc = VideoProcessor()
        proc.forceFailLevels = forceFail
        let t0 = Date()
        do {
            let r = try await proc.process(inputURL: src, options: options) { _ in }
            let secs = Date().timeIntervalSince(t0)
            let dest = outDir.appendingPathComponent("out-\(name).mp4")
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: r.url, to: dest)
            let desc = try await validate(r.url, label: name)
            Report.log("PASS \(name): level \(r.levelIndex) (\(r.levelName)) in \(String(format: "%.1f", secs))s | \(desc) | notes: \(r.notes.joined(separator: "; "))")
            if let s = r.stats {
                Report.log("   stats: reader=\(s.readerVariant) frames written \(s.framesWritten) dropped \(s.framesDropped) tintFrames \(s.tintFrames) refreshes \(s.tintRefreshes) visionSec \(String(format: "%.2f", s.tintVisionSeconds)) encodeSec \(String(format: "%.2f", s.seconds))")
                for a in s.readerAttempts { Report.log("   reader attempt: \(a)") }
            }
            for l in r.log { Report.log("   attempt log: \(l)") }
            if let e = expectLevel { XCTAssertEqual(r.levelIndex, e, "\(name): ladder level") }
        } catch {
            let details = (error as? ProcessorError)?.details ?? describeError(error)
            Report.log("FAIL \(name): \(details)")
            XCTFail("\(name): \(details)")
        }
    }

    // MARK: Reader set-up diagnostics (which reader variants work on SDR and HDR sources)

    func testReaderVariants() throws {
        for hdr in [false, true] {
            let src: URL
            do { src = try fixture(hdr: hdr, fps: hdr ? 60 : 30, seconds: hdr ? 2.5 : 3.6) } catch { throw XCTSkip("fixture \(error)") }
            let asset = AVURLAsset(url: src)
            let srcV = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
            let size = CGSize(width: 360, height: 640)
            for v in 0..<ReEncoder.readerVariantCount {
                do {
                    let s = try ReEncoder.makeReader(asset: asset, srcV: srcV, size: size, start: 0, end: 2.0, variant: v)
                    let ok = s.reader.startReading()
                    var frame = "-"
                    var count = 0
                    if ok {
                        while let sb = s.output.copyNextSampleBuffer() {
                            if count == 0, let ib = CMSampleBufferGetImageBuffer(sb) {
                                frame = "\(CVPixelBufferGetWidth(ib))x\(CVPixelBufferGetHeight(ib)) fmt \(CVPixelBufferGetPixelFormatType(ib))"
                            }
                            count += 1
                        }
                    }
                    Report.log("READER \(hdr ? "HDR" : "SDR") variant \(v) [\(s.variant)]: startReading=\(ok) frames=\(count) first=\(frame) status=\(s.reader.status.rawValue) err=\(ok ? "-" : describeError(s.reader.error))")
                } catch {
                    Report.log("READER \(hdr ? "HDR" : "SDR") variant \(v): threw \(describeError(error))")
                }
            }
        }
    }

    // MARK: SDR H.264 source at every strength (full pipeline must succeed at level 0)

    func testSDR_Light() async throws {
        var o = CopyOptions(); o.strength = .light
        try await runCase("sdr-light", hdr: false, fps: 30, seconds: 3.6, options: o, expectLevel: 0)
    }
    func testSDR_Medium() async throws {
        var o = CopyOptions(); o.strength = .medium
        try await runCase("sdr-medium", hdr: false, fps: 30, seconds: 3.6, options: o, expectLevel: 0)
    }
    func testSDR_Strong_withHookAndCut() async throws {
        var o = CopyOptions(); o.strength = .strong; o.hookText = true; o.hookString = "Wait for the end."
        try await runCase("sdr-strong", hdr: false, fps: 30, seconds: 3.6, options: o, expectLevel: 0)
    }

    // MARK: 10-bit HDR HEVC (HLG, 60 fps) source

    func testHDR_Light() async throws {
        var o = CopyOptions(); o.strength = .light
        try await runCase("hdr-light", hdr: true, fps: 60, seconds: 2.5, options: o, expectLevel: 0)
    }
    func testHDR_Medium() async throws {
        var o = CopyOptions(); o.strength = .medium
        try await runCase("hdr-medium", hdr: true, fps: 60, seconds: 2.5, options: o, expectLevel: 0)
    }
    func testHDR_Strong() async throws {
        var o = CopyOptions(); o.strength = .strong
        try await runCase("hdr-strong", hdr: true, fps: 60, seconds: 2.5, options: o, expectLevel: 0)
    }

    // MARK: Fallback ladder (levels forced to fail, next level must produce a valid file)

    func testLadder_ForcedFailures() async throws {
        let o = CopyOptions()
        try await runCase("ladder-fail3", hdr: false, fps: 30, seconds: 3.6, options: o, forceFail: 3)
        try await runCase("ladder-fail5", hdr: false, fps: 30, seconds: 3.6, options: o, forceFail: 5)
        try await runCase("ladder-fail6-legacy", hdr: false, fps: 30, seconds: 3.6, options: o, forceFail: 6)
    }

    // MARK: Auto-cut really shortens a clip with a dead stretch

    func testAutoCutShortensClip() async throws {
        let src = try fixture(hdr: false, fps: 30, seconds: 3.6)
        var withCut = CopyOptions(); withCut.strength = .medium; withCut.autoCut = true
        var noCut = withCut; noCut.autoCut = false
        let a = try await VideoProcessor().process(inputURL: src, options: withCut) { _ in }
        let b = try await VideoProcessor().process(inputURL: src, options: noCut) { _ in }
        let da = try await AVURLAsset(url: a.url).load(.duration).seconds
        let db = try await AVURLAsset(url: b.url).load(.duration).seconds
        Report.log("AUTOCUT: with cut \(String(format: "%.2f", da))s (cut \(a.cutCount) spots, \(String(format: "%.2f", a.cutSeconds))s) vs without \(String(format: "%.2f", db))s")
        XCTAssertGreaterThan(a.cutCount, 0)
        XCTAssertLessThan(da, db - 0.5)
    }
}
