import XCTest
import CoreImage
import CoreVideo
import CoreGraphics
import AVFoundation
import UIKit
@testable import UniqueCopy

final class UnitTests: XCTestCase {

    // MARK: Auto cut analysis

    func synthPCM(seconds: Double, speaking: (Double) -> Bool, sr: Double = 44100) -> PCMAudio {
        let n = Int(seconds * sr)
        var x = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sr
            if speaking(t) { x[i] = Float(0.3 * sin(2 * .pi * 300 * t) * (0.7 + 0.3 * sin(2 * .pi * 4 * t))) }
        }
        return PCMAudio(channels: [x], sampleRate: sr, startTime: 0)
    }

    func testAutoCut_removesSilenceWithPadding() {
        let pcm = synthPCM(seconds: 5) { !($0 >= 1.5 && $0 < 3.0) }
        let motion = MotionTrack(times: stride(from: 0.0, to: 5.0, by: 0.25).map { $0 },
                                 diffs: stride(from: 0.0, to: 5.0, by: 0.25).map { ($0 >= 1.5 && $0 < 3.0) ? 0.2 : 9 })
        let plan = AutoCut.plan(pcm: pcm, start: 0.1, end: 5.0, motion: motion)
        Report.log("UNIT autocut: removed \(plan.removed.map { String(format: "%.2f-%.2f", $0.start, $0.end) }) kept \(plan.kept.count)")
        XCTAssertEqual(plan.removed.count, 1)
        let r = plan.removed[0]
        XCTAssertEqual(r.start, 1.5 + AutoCut.pad, accuracy: 0.12)
        XCTAssertEqual(r.end, 3.0 - AutoCut.pad, accuracy: 0.12)
        XCTAssertEqual(plan.kept.count, 2)
    }

    func testAutoCut_nothingWhenMusicThroughout() {
        let pcm = synthPCM(seconds: 6) { _ in true }
        let plan = AutoCut.plan(pcm: pcm, start: 0.1, end: 6.0, motion: nil)
        XCTAssertTrue(plan.removed.isEmpty)
    }

    func testAutoCut_neverRemovesMoreThan30Percent() {
        let pcm = synthPCM(seconds: 12) { $0 < 1.0 || ($0 >= 6.0 && $0 < 7.0) }     // mostly silence
        let plan = AutoCut.plan(pcm: pcm, start: 0.1, end: 12.0, motion: nil)
        Report.log("UNIT autocut cap: removed \(String(format: "%.2f", plan.removedSeconds))s of 11.9s")
        XCTAssertLessThanOrEqual(plan.removedSeconds, 11.9 * 0.30 + 0.001)
    }

    func testAutoCut_shortSilenceWithMotionIsKept() {
        let pcm = synthPCM(seconds: 5) { !($0 >= 2.0 && $0 < 2.6) }          // 0.6 s pause, but lots of motion
        let motion = MotionTrack(times: stride(from: 0.0, to: 5.0, by: 0.25).map { $0 }, diffs: Array(repeating: 12, count: 20))
        let plan = AutoCut.plan(pcm: pcm, start: 0.1, end: 5.0, motion: motion)
        XCTAssertTrue(plan.removed.isEmpty)
    }

    // MARK: Clothing mask (skin + face excluded, clothes kept)

    func testClothesMask_keepsShirtDropsSkinAndFace() {
        let w = 64, h = 64
        var bgra = [UInt8](repeating: 0, count: w * h * 4)
        var person = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            let inPerson = x > 12 && x < 52 && y > 8
            if inPerson { person[i] = 255 }
            var (r, g, b): (UInt8, UInt8, UInt8) = (20, 20, 20)
            if inPerson {
                if y < 24 { (r, g, b) = (224, 172, 105) }      // head / skin
                else if x > 44 { (r, g, b) = (224, 172, 105) } // arm skin
                else { (r, g, b) = (30, 60, 200) }             // blue shirt
            }
            bgra[i * 4] = b; bgra[i * 4 + 1] = g; bgra[i * 4 + 2] = r; bgra[i * 4 + 3] = 255
        } }
        // face rect (Vision coords: origin bottom-left): head occupies image rows 8...24 (top-left coords)
        let face = CGRect(x: 0.30, y: 1 - 24.0 / 64, width: 0.40, height: 16.0 / 64)
        let m = ClothingTinter.clothesMask(bgra: bgra, w: w, h: h, person: person, faces: [face])
        let shirt = Int(m[40 * w + 28])
        let skinArm = Int(m[40 * w + 48])
        let head = Int(m[16 * w + 32])
        let background = Int(m[40 * w + 4])
        Report.log("UNIT clothes mask: shirt \(shirt) arm \(skinArm) head \(head) bg \(background)")
        XCTAssertGreaterThan(shirt, 200)
        XCTAssertLessThan(skinArm, 60)
        XCTAssertLessThan(head, 40)
        XCTAssertLessThan(background, 10)
    }

    // MARK: Clothing tint blend (mask applied, outside untouched)

    func testClothingTintBlend_changesOnlyInsideMask() {
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let rect = CGRect(x: 0, y: 0, width: 64, height: 64)
        let base = CIImage(color: CIColor(red: 0.10, green: 0.30, blue: 0.80, alpha: 1)).cropped(to: rect)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 1)).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 64))
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: rect)
        let mask = white.composited(over: black)
        let tinter = ClothingTinter(hueRadians: 15 * .pi / 180, saturation: 1.05, every: 3, context: ctx)
        tinter.forcedMask = mask
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
        let out = tinter.tint(base, buffer: pb!, index: 0)
        var px = [UInt8](repeating: 0, count: 64 * 64 * 4)
        ctx.render(out, toBitmap: &px, rowBytes: 64 * 4, bounds: rect, format: .BGRA8, colorSpace: nil)
        func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * 64 + x) * 4; return (Int(px[i + 2]), Int(px[i + 1]), Int(px[i])) }
        let inside = rgb(8, 32), outside = rgb(56, 32)
        Report.log("UNIT tint blend: inside \(inside) outside \(outside) (source 26,77,204)")
        XCTAssertGreaterThan(abs(inside.0 - 26) + abs(inside.1 - 77) + abs(inside.2 - 204), 12)
        XCTAssertLessThan(abs(outside.0 - 26) + abs(outside.1 - 77) + abs(outside.2 - 204), 4)
    }

    // MARK: Caption grammar / variety

    func testCaptions_areCompleteAndVaried() {
        let keywordSets = ["", "travel", "gym, fitness motivation", "cats dogs"]
        var lastHook = ""
        var seenHooks = Set<String>()
        var samples: [String] = []
        for _ in 0..<1500 {
            for kws in keywordSets {
                let cap = CaptionGenerator.generate(keywords: kws)
                XCTAssertFalse(cap.contains("{"), "placeholder left: \(cap)")
                XCTAssertFalse(cap.contains("  "), "double space: \(cap)")
                let lines = cap.components(separatedBy: "\n").filter { !$0.isEmpty }
                let tagLines = lines.filter { $0.hasPrefix("#") }
                XCTAssertEqual(tagLines.count, 1, "one hashtag line: \(cap)")
                let tags = tagLines[0].split(separator: " ").map(String.init)
                XCTAssertTrue((4...8).contains(tags.count), "4-8 hashtags: \(cap)")
                XCTAssertEqual(Set(tags).count, tags.count, "unique hashtags: \(cap)")
                for l in lines where !l.hasPrefix("#") {
                    let trimmed = l.trimmingCharacters(in: .whitespaces)
                    // every text line must end with sentence punctuation, an emoji, or be a complete sentence + emoji
                    let ok = trimmed.hasSuffix(".") || trimmed.hasSuffix("?") || trimmed.hasSuffix("!") || trimmed.hasSuffix("…")
                        || (trimmed.unicodeScalars.last(where: { $0.value != 0xFE0F && $0.value != 0x200D })?.properties.isEmoji ?? false)
                    XCTAssertTrue(ok, "line is not a complete sentence: '\(trimmed)' in \(cap)")
                    XCTAssertGreaterThan(trimmed.split(separator: " ").count, 2, "too short: '\(trimmed)'")
                }
                XCTAssertNotEqual(CaptionGenerator.lastHook, lastHook, "consecutive hooks must differ")
                lastHook = CaptionGenerator.lastHook
                seenHooks.insert(lastHook)
                if samples.count < 6 && kws.isEmpty { samples.append(cap) }
            }
        }
        Report.log("UNIT captions: 6000 generated, distinct hooks used \(seenHooks.count)")
        for s in samples { Report.log("UNIT caption sample (no keywords):\n" + s + "\n---") }
        XCTAssertGreaterThan(seenHooks.count, 40)
    }

    func testFramePlanner_subjectStaysInside() {
        let subject = CGRect(x: 0.35, y: 0.3, width: 0.3, height: 0.4)
        for _ in 0..<500 {
            let c = FramePlanner.choose(zoom: 1.04, subject: subject)
            let z = c.zoom
            let left = (z - 1) * c.offsetX / z, bottom = (z - 1) * c.offsetY / z
            XCTAssertLessThanOrEqual(left, subject.minX + 0.0001)
            XCTAssertGreaterThanOrEqual(left + 1 / z, subject.maxX - 0.0001)
            XCTAssertLessThanOrEqual(bottom, subject.minY + 0.0001)
            XCTAssertGreaterThanOrEqual(bottom + 1 / z, subject.maxY - 0.0001)
        }
    }

    // MARK: v2.2 On-Device Video Analyzer (Vision OCR + Classification + NLP)

    private func makeTextOverlayVideo(url: URL, lines: [String]) throws {
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let w = 480, h = 640, fps = 15, totalFrames = 30
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let vset: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_000_000]
        ]
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: vset)
        vin.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vin,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h
            ]
        )
        writer.add(vin)
        guard writer.startWriting() else { throw FixtureError("startWriting failed") }
        writer.startSession(atSourceTime: .zero)

        // Render high-contrast text banner once via UIKit + Core Image
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let uiImg = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 42, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: style
            ]
            for (idx, line) in lines.enumerated() {
                let rect = CGRect(x: 24, y: 180 + idx * 80, width: w - 48, height: 64)
                (line as NSString).draw(in: rect, withAttributes: attrs)
            }
        }
        let ciCtx = CIContext()
        let baseCI = CIImage(cgImage: uiImg.cgImage!)

        for f in 0..<totalFrames {
            while !vin.isReadyForMoreMediaData { usleep(2000) }
            var pb: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            }
            guard let buf = pb else { throw FixtureError("no pixel buffer") }
            ciCtx.render(baseCI, to: buf)
            let pts = CMTime(value: Int64(f), timescale: Int32(fps))
            guard adaptor.append(buf, withPresentationTime: pts) else {
                throw FixtureError("append failed at frame \(f)")
            }
        }
        vin.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        guard writer.status == .completed else { throw FixtureError("finish failed") }
    }

    func testVideoAnalyzer_detectsBurnedInTextAndTopics() async throws {
        let url = URL(fileURLWithPath: "/tmp/uc-test-out/analyzer-text-fixture.mp4")
        try makeTextOverlayVideo(url: url, lines: ["MORNING WORKOUT", "GYM FITNESS TIPS"])
        let analysis = await VideoAnalyzer.analyze(url: url, allowSpeech: false)
        Report.log("UNIT analyzer: category=\(analysis.category.rawValue) ocr=\(analysis.ocrLines) visual=\(analysis.visualLabels) topics=\(analysis.topics) keywords=\(analysis.suggestedKeywords) chips=\(analysis.summaryChips)")
        XCTAssertFalse(analysis.ocrLines.isEmpty, "OCR should detect burned-in text")
        let joinedOCR = analysis.ocrLines.joined(separator: " ").lowercased()
        XCTAssertTrue(joinedOCR.contains("workout") || joinedOCR.contains("gym") || joinedOCR.contains("fitness"),
                      "OCR should contain workout/gym/fitness, got: \(analysis.ocrLines)")
        XCTAssertFalse(analysis.topics.isEmpty, "topics should not be empty")
        XCTAssertFalse(analysis.suggestedKeywords.isEmpty, "suggestedKeywords should not be empty")
        XCTAssertEqual(analysis.category, .fitness, "category should be Fitness")
    }

    // MARK: v2.2 Video-Aware & Non-Repetitive Captions (100 Consecutive Runs)

    func testCaptions_videoAwareAndNonRepetitive100() {
        CaptionGenerator.resetHistory()
        let analysis = VideoAnalysis(
            topics: ["push day", "workout", "gym", "dumbbells", "chest", "fitness"],
            visualLabels: ["gym", "dumbbell", "weightlifting"],
            ocrLines: ["PUSH DAY ROUTINE"],
            spokenSnippet: "Three chest exercises that actually grew my upper chest",
            isTalkingHead: true,
            faceCountAvg: 1.0,
            category: .fitness,
            suggestedKeywords: ["push day", "workout", "gym", "chest", "dumbbells", "fitness"],
            summaryChips: ["Fitness", "Push Day", "Workout", "Gym", "Talking head"]
        )

        let expectedTerms = ["push day", "workout", "gym", "dumbbells", "chest", "fitness", "routine", "exercises"]
        let fitnessNiche = Set((CaptionGenerator.categoryHashtags[.fitness] ?? []).map { "#" + $0.lowercased() }
                               + ["#pushday", "#workout", "#gym", "#chest", "#dumbbells", "#fitness"])

        var prevCap = ""
        var prevStyle: CaptionStyle?
        var allCaptions: [String] = []
        var seenStyles = Set<CaptionStyle>()
        var topicMentions = 0
        var relevantTagLines = 0

        for i in 0..<100 {
            let cap = CaptionGenerator.generate(keywords: "", analysis: analysis)
            let style = CaptionGenerator.lastStyle
            XCTAssertFalse(cap.contains("{"), "placeholder left at \(i): \(cap)")
            XCTAssertFalse(cap.contains("  "), "double space at \(i): \(cap)")
            XCTAssertNotEqual(cap, prevCap, "consecutive duplicate caption at \(i)")
            if let ps = prevStyle {
                XCTAssertNotEqual(style, ps, "consecutive duplicate style at \(i)")
            }
            prevCap = cap
            prevStyle = style
            allCaptions.append(cap)
            seenStyles.insert(style)

            let lines = cap.components(separatedBy: "\n").filter { !$0.isEmpty }
            let tagLines = lines.filter { $0.hasPrefix("#") }
            XCTAssertEqual(tagLines.count, 1, "expected 1 hashtag line at \(i): \(cap)")
            let tags = tagLines[0].split(separator: " ").map(String.init)
            XCTAssertTrue((5...8).contains(tags.count), "expected 5-8 hashtags at \(i), got \(tags.count): \(cap)")
            XCTAssertEqual(Set(tags).count, tags.count, "duplicate hashtag at \(i): \(cap)")

            let bodyLower = lines.filter { !$0.hasPrefix("#") }.joined(separator: " ").lowercased()
            if expectedTerms.contains(where: { bodyLower.contains($0) }) {
                topicMentions += 1
            }
            if tags.contains(where: { fitnessNiche.contains($0.lowercased()) }) {
                relevantTagLines += 1
            }
        }

        let uniqueCount = Set(allCaptions).count
        Report.log("UNIT v2.2 captions (100 w/ VideoAnalysis): unique=\(uniqueCount)/100 styles=\(seenStyles.count)/7 topicMentions=\(topicMentions)/100 relevantTagLines=\(relevantTagLines)/100")
        for s in allCaptions.prefix(5) {
            Report.log("UNIT v2.2 sample:\n" + s + "\n---")
        }

        XCTAssertGreaterThanOrEqual(uniqueCount, 90, "expected >= 90 unique captions out of 100")
        XCTAssertGreaterThanOrEqual(seenStyles.count, 6, "expected >= 6 distinct styles")
        XCTAssertGreaterThanOrEqual(topicMentions, 85, "expected >= 85 captions referencing video content")
        XCTAssertGreaterThanOrEqual(relevantTagLines, 95, "expected >= 95 hashtag lines with niche/topic tags")

        // Also verify 100 consecutive captions with NO analysis & NO keywords still never repeat consecutively
        CaptionGenerator.resetHistory()
        var prevEmpty = ""
        var emptyCaps: [String] = []
        for i in 0..<100 {
            let c = CaptionGenerator.generate(keywords: "", analysis: nil)
            XCTAssertNotEqual(c, prevEmpty, "consecutive duplicate (no analysis) at \(i)")
            prevEmpty = c
            emptyCaps.append(c)
        }
        Report.log("UNIT v2.2 captions (100 empty): unique=\(Set(emptyCaps).count)/100")
        XCTAssertGreaterThanOrEqual(Set(emptyCaps).count, 80)
    }

    // MARK: v2.2.2 generic/unsafe labels never leak into topics, captions or hashtags

    func testGenericLabelsNeverLeak() {
        let banned = ["adult", "adults", "person", "people", "indoor"]
        for b in banned { XCTAssertTrue(VideoAnalyzer.isBlocked(b), "\(b) must be blocked") }
        let leaky = VideoAnalysis(
            topics: ["adult", "adults", "people", "indoor"], visualLabels: ["adult", "person", "indoor"],
            ocrLines: [], spokenSnippet: "", isTalkingHead: true, faceCountAvg: 1,
            category: .general, suggestedKeywords: ["adults", "person", "people"], summaryChips: ["Talking clip"])
        CaptionGenerator.resetHistory()
        var prev = ""
        for i in 0..<100 {
            let cap = CaptionGenerator.generate(keywords: "", analysis: leaky)
            XCTAssertNotEqual(cap, prev, "duplicate at \(i)"); prev = cap
            let words = cap.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            for b in banned { XCTAssertFalse(words.contains(b), "'\(b)' leaked at \(i): \(cap)") }
            let tags = cap.components(separatedBy: "\n").filter { $0.hasPrefix("#") }.first?.split(separator: " ").map(String.init) ?? []
            XCTAssertTrue((5...8).contains(tags.count), "5-8 tags at \(i): \(cap)")
            XCTAssertEqual(Set(tags).count, tags.count)
            XCTAssertFalse(cap.contains("{"))
            if i < 4 { Report.log("UNIT v2.2.2 talking-head sample:\n" + cap + "\n---") }
        }
        Report.log("UNIT v2.2.2 generic-label leak test: 100 captions, none contain adult/adults/person/people/indoor")
    }
}
