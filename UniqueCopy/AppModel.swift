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

    @Published var keywords: String = ""
    @Published var caption: String = ""
    @Published var captionCopied = false
    @Published var hookText: String = ""

    private let processor = VideoProcessor()

    func didPick(url: URL?, error: String?) {
        if let error = error { errorText = error; return }
        guard let url = url else { return }
        pickedURL = url
        outputURL = nil
        savedToPhotos = false
        saveMessage = nil
        errorText = nil
        errorDetails = ""
        levelNote = ""
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let asset = AVURLAsset(url: url)
        let secs = asset.duration.seconds
        let dur = secs.isFinite ? String(format: "%d:%02d", Int(secs) / 60, Int(secs) % 60) : "?"
        pickedInfo = "Video ready · \(dur) · \(String(format: "%.1f", Double(size) / 1_048_576)) MB"
        if secs.isFinite && secs > 90 { pickedInfo += "\nLong video — export may take a while." }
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
        var opts = options
        opts.hookString = hookText
        let t0 = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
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
                if result.cutCount > 0 {
                    // already in notes as "cut X dead spots (Y s)"
                }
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
        let header = "Unique Copy 2.1 error details\n\(errorText ?? "")\n\n"
        UIPasteboard.general.string = header + errorDetails
        detailsCopied = true
    }

    func generateCaption() {
        caption = CaptionGenerator.generate(keywords: keywords)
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
