import Foundation
import AVFoundation
import CoreMedia
import AudioToolbox

/// Decoded audio kept in memory as Float channels (non-interleaved).
struct PCMAudio {
    var channels: [[Float]]
    var sampleRate: Double
    var startTime: Double            // source time of sample 0
    var frameCount: Int { channels.first?.count ?? 0 }
    var duration: Double { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }
}

/// Pure-Swift audio pipeline (no AVAudioEngine, no offline render, no temp files):
/// read -> assemble kept ranges with short fades -> varispeed resample -> gentle EQ -> faint pink noise -> Int16.
enum AudioStudio {

    // MARK: - Reading

    static func readSync(asset: AVURLAsset, track: AVAssetTrack) throws -> PCMAudio {
        var sr = 44100.0
        var ch = 2
        if let d = track.formatDescriptions.first {
            let fd = d as! CMFormatDescription
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                if asbd.mSampleRate >= 8000 { sr = asbd.mSampleRate }
                ch = Int(min(max(asbd.mChannelsPerFrame, 1), 2))
            }
        }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: ch
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw PipelineError.reader("cannot add audio output") }
        reader.add(out)
        guard reader.startReading() else {
            throw PipelineError.reader("audio reader: " + describeError(reader.error))
        }
        var chans = [[Float]](repeating: [], count: ch)
        var first = true
        var start = 0.0
        while let sb = out.copyNextSampleBuffer() {
            if first {
                let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
                start = t.isFinite ? t : 0
                first = false
            }
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            if len < 2 { continue }
            var data = [Int16](repeating: 0, count: len / 2)
            let st = data.withUnsafeMutableBytes { p -> OSStatus in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: p.baseAddress!)
            }
            if st != kCMBlockBufferNoErr { continue }
            let frames = (len / 2) / ch
            for c in 0..<ch { chans[c].reserveCapacity(chans[c].count + frames) }
            for i in 0..<frames {
                for c in 0..<ch { chans[c].append(Float(data[i * ch + c]) / 32768.0) }
            }
        }
        if reader.status == .failed {
            throw PipelineError.reader("audio reader: " + describeError(reader.error))
        }
        guard (chans.first?.count ?? 0) > 0 else { throw PipelineError.reader("no audio samples") }
        return PCMAudio(channels: chans, sampleRate: sr, startTime: start)
    }

    // MARK: - Processing

    struct Output {
        var samples: [Int16]     // interleaved
        var channels: Int
        var frames: Int
    }

    static func process(pcm: PCMAudio, kept: [KeptRange], rate: Double, fx: Bool) -> Output {
        var ch = assemble(pcm, kept: kept)
        ch = resample(ch, rate: rate)
        if fx {
            ch = equalize(ch, sampleRate: pcm.sampleRate)
            addPink(&ch, amplitude: 0.005623)   // ≈ -45 dBFS
        }
        let n = ch.first?.count ?? 0
        let c = ch.count
        var out = [Int16](repeating: 0, count: n * c)
        for i in 0..<n {
            for k in 0..<c {
                let v = max(-1, min(1, ch[k][i]))
                out[i * c + k] = Int16(v * 32767)
            }
        }
        return Output(samples: out, channels: c, frames: n)
    }

    /// Concatenates the kept ranges (source seconds) with 8 ms fades at every join.
    static func assemble(_ pcm: PCMAudio, kept: [KeptRange]) -> [[Float]] {
        let sr = pcm.sampleRate
        let n = pcm.frameCount
        let fade = max(8, Int(0.008 * sr))
        var out = [[Float]](repeating: [], count: pcm.channels.count)
        for k in kept {
            let i0 = max(0, min(n, Int(((k.start - pcm.startTime) * sr).rounded())))
            let i1 = max(0, min(n, Int(((k.end - pcm.startTime) * sr).rounded())))
            guard i1 - i0 > 16 else { continue }
            let f = min(fade, (i1 - i0) / 2)
            for c in 0..<pcm.channels.count {
                var seg = Array(pcm.channels[c][i0..<i1])
                for j in 0..<f {
                    let g = Float(j) / Float(f)
                    seg[j] *= g
                    seg[seg.count - 1 - j] *= g
                }
                out[c].append(contentsOf: seg)
            }
        }
        return out
    }

    /// Varispeed: reading faster/slower moves pitch by the same percentage (±1–2%).
    static func resample(_ ch: [[Float]], rate: Double) -> [[Float]] {
        guard abs(rate - 1) > 1e-6 else { return ch }
        return ch.map { x in
            let n = x.count
            guard n > 2 else { return x }
            let outN = Int(Double(n) / rate)
            var y = [Float](repeating: 0, count: max(outN, 0))
            for i in 0..<outN {
                let pos = Double(i) * rate
                let i0 = min(Int(pos), n - 1)
                let f = Float(pos - Double(i0))
                let a = x[i0]
                let b = i0 + 1 < n ? x[i0 + 1] : a
                y[i] = a + (b - a) * f
            }
            return y
        }
    }

    // MARK: EQ (RBJ biquads, randomized every run, ±1.4 dB at most)

    struct Biquad {
        var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    static func lowShelf(fs: Double, f0: Double, gainDB: Double) -> Biquad {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * f0 / fs
        let cs = cos(w0), sn = sin(w0), alpha = sn / 2 * 2.0.squareRoot()
        let t = 2 * A.squareRoot() * alpha
        let a0 = (A + 1) + (A - 1) * cs + t
        return Biquad(b0: A * ((A + 1) - (A - 1) * cs + t) / a0,
                      b1: 2 * A * ((A - 1) - (A + 1) * cs) / a0,
                      b2: A * ((A + 1) - (A - 1) * cs - t) / a0,
                      a1: -2 * ((A - 1) + (A + 1) * cs) / a0,
                      a2: ((A + 1) + (A - 1) * cs - t) / a0)
    }

    static func highShelf(fs: Double, f0: Double, gainDB: Double) -> Biquad {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * f0 / fs
        let cs = cos(w0), sn = sin(w0), alpha = sn / 2 * 2.0.squareRoot()
        let t = 2 * A.squareRoot() * alpha
        let a0 = (A + 1) - (A - 1) * cs + t
        return Biquad(b0: A * ((A + 1) + (A - 1) * cs + t) / a0,
                      b1: -2 * A * ((A - 1) + (A + 1) * cs) / a0,
                      b2: A * ((A + 1) + (A - 1) * cs - t) / a0,
                      a1: 2 * ((A - 1) - (A + 1) * cs) / a0,
                      a2: ((A + 1) - (A - 1) * cs - t) / a0)
    }

    static func peaking(fs: Double, f0: Double, gainDB: Double, q: Double) -> Biquad {
        let A = pow(10, gainDB / 40), w0 = 2 * Double.pi * f0 / fs
        let cs = cos(w0), alpha = sin(w0) / (2 * q)
        let a0 = 1 + alpha / A
        return Biquad(b0: (1 + alpha * A) / a0, b1: -2 * cs / a0, b2: (1 - alpha * A) / a0,
                      a1: -2 * cs / a0, a2: (1 - alpha / A) / a0)
    }

    static func equalize(_ ch: [[Float]], sampleRate fs: Double) -> [[Float]] {
        let ls = lowShelf(fs: fs, f0: Double.random(in: 80...180), gainDB: Double.random(in: -1.4...1.4))
        let pk = peaking(fs: fs, f0: Double.random(in: 800...1800), gainDB: Double.random(in: -1.2...1.2), q: 1.2)
        let hs = highShelf(fs: fs, f0: Double.random(in: 6000...min(10000, fs * 0.4)), gainDB: Double.random(in: -1.4...1.4))
        return ch.map { x in
            var a = ls, b = pk, c = hs
            var y = [Float](repeating: 0, count: x.count)
            for i in 0..<x.count {
                y[i] = Float(c.run(b.run(a.run(Double(x[i])))))
            }
            return y
        }
    }

    static func addPink(_ ch: inout [[Float]], amplitude: Float) {
        for c in 0..<ch.count {
            var pink = PinkNoise()
            for i in 0..<ch[c].count {
                ch[c][i] += pink.next() * amplitude
            }
        }
    }

    // MARK: - CMSampleBuffer helpers

    static func makeFormat(sampleRate: Double, channels: Int) -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(2 * channels), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(2 * channels), mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 16, mReserved: 0)
        var fmt: CMAudioFormatDescription?
        let st = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0,
                                                layout: nil, magicCookieSize: 0, magicCookie: nil,
                                                extensions: nil, formatDescriptionOut: &fmt)
        return st == noErr ? fmt : nil
    }

    static func makeSampleBuffer(samples: ArraySlice<Int16>, format: CMAudioFormatDescription,
                                 channels: Int, sampleRate: Double, startFrame: Int64) -> CMSampleBuffer? {
        let frames = samples.count / channels
        let bytes = samples.count * 2
        guard frames > 0 else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                 blockLength: bytes, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == kCMBlockBufferNoErr,
              let b = block else { return nil }
        let st = samples.withUnsafeBytes { p -> OSStatus in
            CMBlockBufferReplaceDataBytes(with: p.baseAddress!, blockBuffer: b, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard st == kCMBlockBufferNoErr else { return nil }
        var sb: CMSampleBuffer?
        let pts = CMTime(value: startFrame, timescale: Int32(sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: b, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sb) == noErr else { return nil }
        return sb
    }
}

/// Paul Kellet's economy-method pink noise.
struct PinkNoise {
    private var b0: Float = 0, b1: Float = 0, b2: Float = 0, b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0

    mutating func next() -> Float {
        let white = Float.random(in: -1...1)
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        let pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
        return max(-1, min(1, pink * 0.11))
    }
}
