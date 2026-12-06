import Foundation
import AVFoundation

/// Offline AVAudioEngine pass: a gentle 3-band EQ plus a faint pink-noise / room-tone bed at about -45 dB.
/// Returns nil on any failure so the caller can keep the unprocessed audio.
enum AudioStudio {

    static func enhance(composition: AVMutableComposition) async -> URL? {
        do {
            let raw = try await exportAudio(from: composition)
            let out = FileManager.default.temporaryDirectory
                .appendingPathComponent("uc_audio_\(UUID().uuidString).caf")
            try process(input: raw, output: out)
            try? FileManager.default.removeItem(at: raw)
            return out
        } catch {
            return nil
        }
    }

    private static func exportAudio(from asset: AVAsset) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("uc_src_\(UUID().uuidString).m4a")
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ProcessorError.exportFailed("no audio export session")
        }
        session.outputURL = url
        session.outputFileType = .m4a
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        guard session.status == .completed else {
            throw ProcessorError.exportFailed(session.error?.localizedDescription ?? "audio export failed")
        }
        return url
    }

    private static func process(input: URL, output: URL) throws {
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let eq = AVAudioUnitEQ(numberOfBands: 3)
        configureEQ(eq)

        engine.attach(player)
        engine.attach(eq)
        engine.connect(player, to: eq, format: format)
        engine.connect(eq, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 1

        let maxFrames: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
        try engine.start()
        player.scheduleFile(file, at: nil)
        player.play()

        try? FileManager.default.removeItem(at: output)
        let outFile = try AVAudioFile(forWriting: output, settings: format.settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                            frameCapacity: maxFrames) else {
            throw ProcessorError.exportFailed("no render buffer")
        }

        var pink = PinkNoise()
        let bed: Float = 0.005623  // 10^(-45/20) ≈ -45 dBFS
        let total = AVAudioFramePosition((Double(file.length) * format.sampleRate / file.fileFormat.sampleRate).rounded())
        while engine.manualRenderingSampleTime < total {
            let remaining = AVAudioFrameCount(total - engine.manualRenderingSampleTime)
            let frames = min(maxFrames, remaining)
            let status = try engine.renderOffline(frames, to: buffer)
            if status != .success { break }
            mixPink(into: buffer, noise: &pink, amplitude: bed)
            try outFile.write(from: buffer)
        }
        player.stop()
        engine.stop()
    }

    private static func configureEQ(_ eq: AVAudioUnitEQ) {
        func band(_ i: Int, type: AVAudioUnitEQFilterType, freq: Float, gain: Float, bw: Float = 1.0) {
            let b = eq.bands[i]
            b.filterType = type
            b.frequency = freq
            b.gain = gain
            b.bandwidth = bw
            b.bypass = false
        }
        // Subtle, randomized once per run so two exports don't share the same curve.
        band(0, type: .lowShelf,  freq: Float.random(in: 80...180),   gain: Float.random(in: -1.4...1.4))
        band(1, type: .parametric, freq: Float.random(in: 800...1800), gain: Float.random(in: -1.2...1.2), bw: 1.2)
        band(2, type: .highShelf, freq: Float.random(in: 6000...10000), gain: Float.random(in: -1.4...1.4))
        eq.globalGain = 0
    }

    private static func mixPink(into buffer: AVAudioPCMBuffer, noise: inout PinkNoise, amplitude: Float) {
        guard let ch = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        for i in 0..<n {
            let s = noise.next() * amplitude
            for c in 0..<channels {
                let v = ch[c][i] + s
                ch[c][i] = max(-1, min(1, v))
            }
        }
    }
}

/// Paul Kellet's economy-method pink noise (very cheap, good enough for a faint bed).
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
