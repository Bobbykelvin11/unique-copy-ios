# Unique Copy (iOS)

SwiftUI app — pick one of your own videos from Photos and export a slightly different copy.
Everything runs on-device with AVFoundation, Core Image and Apple Vision. Nothing is uploaded.

**Auto** (default) uses **Strong** mode: subject-aware zoom/crop, 2–4% zoom, ±1–2% speed with matching
audio pitch, small color/hue shifts, light grain, a few frames trimmed from the start, a 0.3–0.8°
micro-rotation (zoom raised to hide corners), light sharpening, a soft vignette, a slight frame-rate
nudge (e.g. 30 → 29.97), 2–5 isolated frames dropped from video and audio together, plus a gentle
on-device EQ and a faint pink-noise bed. Light / Medium / grain / mirror live under **Advanced**.

**Caption helper** builds a fresh caption and hashtag set from your keywords (large template pools,
randomized structure, synonym swaps; it remembers recent hooks and hashtag orders so consecutive
captions rarely repeat). Copy or regenerate any time, including after export.

Build: GitHub Actions (`build-ipa`) produces an **unsigned** IPA (release asset + artifact). Sign it with your own cert.

## v2.1

- New export engine: `AVAssetReader` + Core Image + `AVAssetWriter` (H.264 8-bit, AAC 192k) replaces `AVAssetExportSession`; HDR / Dolby Vision / HEVC 10-bit clips are tone-mapped to SDR BT.709.
- Automatic fallback ladder (never just fails) and a **Copy error details** button (NSError domain / code / underlying error).
- Clothing tint, optional Hook text, longer start trim, Auto cut of dead spots.
- Much richer caption helper (works with no keywords, has Regenerate).
- CI also runs an iOS-simulator XCTest job that exports synthetic SDR and HDR clips at every strength.

## v2.2

- **On-device Video Analyzer** (`VideoAnalyzer.swift`): samples 6 frames with Apple Vision (`VNClassifyImageRequest`, `VNRecognizeTextRequest`, `VNDetectFaceRectanglesRequest`), optionally transcribes up to 30s of speech on-device (`SFSpeechRecognizer`), and extracts ranked topics & keywords with `NaturalLanguage` (`NLTagger`).
- **Video-aware Caption Generator** (`CaptionGenerator.swift`): 7 distinct caption styles, topic/OCR/speech-grounded hooks, 18-category niche hashtag pools (5–8 tags), and deep `UserDefaults` anti-repeat ring buffers so Generate / Regenerate never repeat captions.
- Keeps all v2.1 reader/writer export, fallback ladder, auto-cut, hook text, and clothing tint features intact.
