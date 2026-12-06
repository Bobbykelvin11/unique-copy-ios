# Unique Copy (iOS)

SwiftUI app — pick one of your own videos from Photos and export a slightly different copy
(zoom 2–5% + re-crop, speed ±1–3% with matching audio pitch shift, small color/hue shifts, optional film grain,
a few frames trimmed from the start, optional mirror, fresh creation date, no original metadata, H.264 + AAC).
Everything runs on-device with AVFoundation + Core Image.

Build: GitHub Actions (`build-ipa`) produces an **unsigned** IPA (release asset + artifact). Sign it with your own cert.
