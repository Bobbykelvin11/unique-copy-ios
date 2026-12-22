import SwiftUI
import Photos
import AVFoundation

@MainActor
final class AppModel: ObservableObject {
    @Published var pickedURL: URL?
    @Published var pickedInfo: String = "No video selected"
    @Published var options = CopyOptions()
    @Published var isWorking = false
    @Published var progress: Double = 0
    @Published var status: String = ""
    @Published var errorText: String?
    @Published var errorDetails: String = ""
    @Published var detailsCopied = false
    @Published var outputURL: URL?
    @Published var summary: String = ""
    @Published var levelNote: String = ""
    @Published var savedToPhotos = false
    @Published var saveMessage: String?

    @Published var analysis: VideoAnalysis?
    @Published var isAnalyzing = false
    @Published var listenToAudio = false

    @Published var keywords: String = ""
    @Published var caption: String = ""
    @Published var captionCopied = false
    @Published var hookText: String = ""

    private let processor = VideoProcessor()
    private var analysisTask: Task<Void, Never>?

    func didPick(url: URL?, error: String?) {
        if let error = error { errorText = error; return }
        guard let url = url else { return }
        analysisTask?.cancel()
        analysisTask = nil
        pickedURL = url
        outputURL = nil
        savedToPhotos = false
        saveMessage = nil
        errorText = nil
        errorDetails = ""
        levelNote = ""
        analysis = nil
        isAnalyzing = false
        caption = ""
        captionCopied = false
        hookText = ""

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let mb = String(format: "%.1f", Double(size) / 1_048_576)
        pickedInfo = "Video ready · \(mb) MB"

        // Load duration asynchronously (avoid blocking main thread) and guard against NaN/Inf/huge values.
        Task {
            let asset = AVURLAsset(url: url)
            let secs = (try? await asset.load(.duration).seconds) ?? .nan
            guard self.pickedURL == url else { return }
            if secs.isFinite && secs >= 0 && secs < 86400 {
                let totalSec = Int(secs)
                let dur = String(format: "%d:%02d", totalSec / 60, totalSec % 60)
                self.pickedInfo = "Video ready · \(dur) · \(mb) MB"
                if secs > 90 { self.pickedInfo += "\nLong video — export may take a while." }
            }
            self.startAnalysis(for: url)
        }
    }

    func startAnalysis(for url: URL) {
        guard !isWorking else { return }
        analysisTask?.cancel()
        isAnalyzing = true
        let useSpeech = listenToAudio
        analysisTask = Task {
            let result = await VideoAnalyzer.analyze(url: url, allowSpeech: useSpeech)
            guard !Task.isCancelled, self.pickedURL == url else {
                if self.pickedURL == url { self.isAnalyzing = false }
                return
            }
            self.analysis = result
            self.isAnalyzing = false
            if self.caption.isEmpty {
                let fresh = CaptionGenerator.generate(keywords: self.keywords, analysis: result)
                self.caption = fresh
                if self.hookText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.hookText = String(CaptionGenerator.lastHook.prefix(90))
                }
            }
        }
    }

    func onListenToAudioChanged() {
        guard listenToAudio, let url = pickedURL, !isWorking else { return }
        startAnalysis(for: url)
    }

    /// One-tap mode: Strong, grain, clothing tint and auto-cut on, no mirror; keeps your hook-text choice.
    func startAuto() {
        options = CopyOptions(strength: .strong, noise: true, mirror: false, clothingTint: true, autoCut: true,
                              hookText: options.hookText, hookString: hookText)
        start()
    }

    func start() {
        guard let input = pickedURL, !isWorking else { return }
        isWorking = true
        errorText = nil
        errorDetails = ""
        detailsCopied = false
        outputURL = nil
        savedToPhotos = false
        saveMessage = nil
        levelNote = ""
        progress = 0
        status = "Analyzing, then processing… keep the app open"
        let t0 = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            // Never run VideoAnalyzer concurrently with VideoProcessor (prevents Jetsam OOM on real iPhones).
            if let task = analysisTask {
                if options.hookText && hookText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await task.value
                } else {
                    task.cancel()
                    await task.value
                }
                analysisTask = nil
                isAnalyzing = false
            }
            if options.hookText && hookText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fresh = CaptionGenerator.generate(keywords: keywords, analysis: analysis)
                if caption.isEmpty { caption = fresh }
                hookText = String(CaptionGenerator.lastHook.prefix(90))
            }

            var opts = options
            opts.hookString = hookText
            do {
                let result = try await processor.process(inputURL: input, options: opts) { p in
                    Task { @MainActor in self.progress = max(self.progress, min(p, 1)) }
                }
                outputURL = result.url
                let p = result.params
                var bits = [String(format: "Done in %ds", Int(Date().timeIntervalSince(t0))),
                            String(format: "%dx%d", Int(result.size.width), Int(result.size.height)),
                            String(format: "zoom %.1f%%", Double(p.zoom - 1) * 100),
                            String(format: "speed %.3fx", p.speed)]
                bits.append(contentsOf: result.notes)
                summary = bits.joined(separator: " · ")
                if result.levelIndex == 0 {
                    levelNote = "All effects applied."
                } else {
                    levelNote = "Saved using fallback level \(result.levelIndex): \(result.levelName). Some effects were skipped for this video."
                    errorDetails = result.log.joined(separator: "\n\n")
                }
                progress = 1
                status = "Done"
                if caption.isEmpty { generateCaption() }
                await saveToPhotos()
            } catch {
                errorText = error.localizedDescription
                errorDetails = (error as? ProcessorError)?.details ?? describeError(error)
                status = "Failed"
            }
            isWorking = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func copyErrorDetails() {
        let header = "Unique Copy 2.2.1 error details\n\(errorText ?? "")\n\n"
        UIPasteboard.general.string = header + errorDetails
        detailsCopied = true
    }

    func generateCaption() {
        if let url = pickedURL, analysis == nil, !isWorking {
            if !isAnalyzing { startAnalysis(for: url) }
            Task {
                if let task = analysisTask { await task.value }
                applyFreshCaption()
            }
            return
        }
        applyFreshCaption()
    }

    private func applyFreshCaption() {
        caption = CaptionGenerator.generate(keywords: keywords, analysis: analysis)
        hookText = String(CaptionGenerator.lastHook.prefix(90))
        captionCopied = false
    }

    func copyCaption() {
        guard !caption.isEmpty else { return }
        UIPasteboard.general.string = caption
        captionCopied = true
    }

    func saveToPhotos() async {
        guard let url = outputURL else { return }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            saveMessage = "Photos access is off. Use Share → Save Video, or allow Photos access in Settings."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .video, fileURL: url, options: nil)
                req.creationDate = Date()
            }
            savedToPhotos = true
            saveMessage = "Saved to Photos ✅"
        } catch {
            saveMessage = "Could not save to Photos: \(error.localizedDescription)"
        }
    }
}
