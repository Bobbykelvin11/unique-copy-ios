import SwiftUI
import AVKit

private let bg = Color(red: 0.055, green: 0.059, blue: 0.075)
private let card = Color(red: 0.09, green: 0.098, blue: 0.133)
private let line = Color(red: 0.15, green: 0.165, blue: 0.22)
private let accent = Color(red: 0.145, green: 0.957, blue: 0.933)
private let hot = Color(red: 0.996, green: 0.172, blue: 0.333)
private let muted = Color(red: 0.557, green: 0.576, blue: 0.651)

struct BigButton: ButtonStyle {
    var color: Color
    var textColor: Color = Color(red: 0.02, green: 0.03, blue: 0.04)
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .bold))
            .foregroundColor(textColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(color.opacity(configuration.isPressed ? 0.75 : 1))
            .cornerRadius(14)
    }
}

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var showPicker = false
    @State private var showShare = false

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Bobby Media Co — Unique Copy")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.top, 8)
                    Text("Makes a slightly different copy of your own video. Runs fully on your iPhone — nothing is uploaded.")
                        .font(.system(size: 14))
                        .foregroundColor(muted)

                    // Pick
                    VStack(alignment: .leading, spacing: 10) {
                        Button { showPicker = true } label: { Text("📁  Pick video") }
                            .buttonStyle(BigButton(color: accent))
                            .disabled(model.isWorking)
                        Text(model.pickedInfo)
                            .font(.system(size: 14))
                            .foregroundColor(muted)
                        if model.isAnalyzing {
                            HStack(spacing: 8) {
                                ProgressView().tint(accent).scaleEffect(0.85)
                                Text("Analyzing video…")
                                    .font(.system(size: 13))
                                    .foregroundColor(accent)
                            }
                        } else if let a = model.analysis {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Detected: " + a.summaryChips.joined(separator: " · "))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(accent)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(a.summaryChips, id: \.self) { chip in
                                            Text(chip)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4)
                                                .background(bg)
                                                .cornerRadius(999)
                                                .overlay(RoundedRectangle(cornerRadius: 999).stroke(line))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16).background(card).cornerRadius(16)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(line))

                    // One-tap flow
                    Button { model.startAuto() } label: { Text("✨  Auto — make unique copy") }
                        .buttonStyle(BigButton(color: hot, textColor: .white))
                        .disabled(model.pickedURL == nil || model.isWorking)
                        .opacity(model.pickedURL == nil || model.isWorking ? 0.4 : 1)
                    Text("Auto uses Strong mode: keeps the subject in frame, applies a fresh set of subtle changes (including clothing tint and dead-spot cuts), and saves the result to Photos. Best under about 60 seconds.")
                        .font(.system(size: 12)).foregroundColor(muted)

                    CaptionHelperCard(model: model)

                    // Advanced
                    DisclosureGroup("Advanced") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("STRENGTH")
                                .font(.system(size: 12, weight: .semibold)).foregroundColor(muted)
                            Picker("Strength", selection: $model.options.strength) {
                                ForEach(Strength.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)

                            Toggle(isOn: $model.options.noise) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add tiny film grain").foregroundColor(.white)
                                    Text("Invisible at normal viewing, changes every frame.")
                                        .font(.system(size: 12)).foregroundColor(muted)
                                }
                            }.tint(accent)

                            Toggle(isOn: $model.options.mirror) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Mirror horizontally").foregroundColor(.white)
                                    Text("Off by default. Any text in the video will appear flipped.")
                                        .font(.system(size: 12)).foregroundColor(muted)
                                }
                            }.tint(accent)

                            Toggle(isOn: $model.options.clothingTint) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Clothing tint").foregroundColor(.white)
                                    Text("Slightly shifts the color of clothes only (skin and face untouched). Skipped if no person is found.")
                                        .font(.system(size: 12)).foregroundColor(muted)
                                }
                            }.tint(accent)

                            Toggle(isOn: $model.options.autoCut) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Auto cut dead spots").foregroundColor(.white)
                                    Text("Removes long quiet, motionless stretches (never more than 30%).")
                                        .font(.system(size: 12)).foregroundColor(muted)
                                }
                            }.tint(accent)

                            Toggle(isOn: $model.options.hookText) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Hook text on the first 2 seconds").foregroundColor(.white)
                                    Text("Off by default. Burned in with a soft fade in and out.")
                                        .font(.system(size: 12)).foregroundColor(muted)
                                }
                            }.tint(accent)
                            if model.options.hookText {
                                TextField("Hook text", text: $model.hookText)
                                    .foregroundColor(.white)
                                    .padding(10)
                                    .background(bg)
                                    .cornerRadius(10)
                            }

                            Button { model.start() } label: { Text("Make copy with these settings") }
                                .buttonStyle(BigButton(color: accent))
                                .disabled(model.pickedURL == nil || model.isWorking)
                                .opacity(model.pickedURL == nil || model.isWorking ? 0.4 : 1)
                        }
                        .padding(.top, 10)
                    }
                    .accentColor(accent)
                    .foregroundColor(.white)
                    .padding(16).background(card).cornerRadius(16)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(line))
                    .disabled(model.isWorking)

                    if model.isWorking || model.status == "Failed" {
                        VStack(alignment: .leading, spacing: 8) {
                            ProgressView(value: model.progress)
                                .tint(accent)
                            Text("\(model.status) · \(Int(model.progress * 100))%")
                                .font(.system(size: 14)).foregroundColor(muted)
                        }
                        .padding(16).background(card).cornerRadius(16)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(line))
                    }

                    if let err = model.errorText {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(err).font(.system(size: 14)).foregroundColor(Color(red: 1, green: 0.48, blue: 0.56))
                            if !model.errorDetails.isEmpty {
                                Button { model.copyErrorDetails() } label: {
                                    Text(model.detailsCopied ? "Copied ✓" : "Copy error details")
                                }
                                .buttonStyle(BigButton(color: card, textColor: .white))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(line))
                            }
                        }
                    }

                    if let out = model.outputURL {
                        VStack(alignment: .leading, spacing: 12) {
                            ResultPlayer(url: out).id(out)
                                .frame(height: 380)
                                .cornerRadius(12)
                            if let msg = model.saveMessage {
                                Text(msg).font(.system(size: 14)).foregroundColor(.white)
                            }
                            if !model.savedToPhotos {
                                Button { Task { await model.saveToPhotos() } } label: { Text("⬇️  Save to Photos") }
                                    .buttonStyle(BigButton(color: accent))
                            }
                            Button { showShare = true } label: { Text("Share / Save video") }
                                .buttonStyle(BigButton(color: card, textColor: .white))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(line))

                            if !model.caption.isEmpty {
                                Text(model.caption)
                                    .font(.system(size: 14))
                                    .foregroundColor(.white)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(bg)
                                    .cornerRadius(10)
                                HStack(spacing: 10) {
                                    Button { model.copyCaption() } label: {
                                        Text(model.captionCopied ? "Copied ✓" : "Copy caption")
                                    }
                                    .buttonStyle(BigButton(color: accent))
                                    Button { model.generateCaption() } label: { Text("Regenerate") }
                                        .buttonStyle(BigButton(color: card, textColor: .white))
                                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(line))
                                }
                            } else {
                                Button { model.generateCaption() } label: { Text("Generate caption") }
                                    .buttonStyle(BigButton(color: accent))
                            }

                            Text(model.summary).font(.system(size: 12)).foregroundColor(muted)
                            if !model.levelNote.isEmpty {
                                Text(model.levelNote).font(.system(size: 12)).foregroundColor(muted)
                            }
                            if !model.errorDetails.isEmpty && model.errorText == nil {
                                Button { model.copyErrorDetails() } label: {
                                    Text(model.detailsCopied ? "Copied ✓" : "Copy error details")
                                }
                                .buttonStyle(BigButton(color: card, textColor: .white))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(line))
                            }
                            Text("Tip: use a different caption, first line and sound on the second account too.")
                                .font(.system(size: 12)).foregroundColor(muted)
                        }
                        .padding(16).background(card).cornerRadius(16)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(line))
                    }
                }
                .padding(18)
            }
        }
        .sheet(isPresented: $showPicker) {
            MediaPicker { url, err in
                showPicker = false
                model.didPick(url: url, error: err)
            }
        }
        .sheet(isPresented: $showShare) {
            if let out = model.outputURL { ShareSheet(items: [out]) }
        }
    }
}

struct CaptionHelperCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CAPTION HELPER")
                .font(.system(size: 12, weight: .semibold)).foregroundColor(muted)
            Text("Analyzes your video on-device for scenes, on-screen text, and speech, then writes a fresh caption & relevant hashtags. Add optional keywords below.")
                .font(.system(size: 12)).foregroundColor(muted)
            if model.isAnalyzing {
                HStack(spacing: 8) {
                    ProgressView().tint(accent).scaleEffect(0.8)
                    Text("Analyzing video for topics & hashtags…")
                        .font(.system(size: 12))
                        .foregroundColor(accent)
                }
            } else if let a = model.analysis, a.hasContent {
                Text("Using video topics: " + a.summaryChips.joined(separator: ", "))
                    .font(.system(size: 12))
                    .foregroundColor(accent)
            }
            Toggle(isOn: $model.listenToAudio) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listen to audio for captions")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                    Text("Optional on-device speech transcription (off by default to save memory).")
                        .font(.system(size: 11))
                        .foregroundColor(muted)
                }
            }
            .tint(accent)
            .disabled(model.isWorking)
            .onChange(of: model.listenToAudio) { _ in model.onListenToAudioChanged() }
            TextField("Optional extra keywords (comma or space separated)", text: $model.keywords)
                .foregroundColor(.white)
                .padding(10)
                .background(bg)
                .cornerRadius(10)
                .disableAutocorrection(true)
                .textInputAutocapitalization(.never)
            HStack(spacing: 10) {
                Button { model.generateCaption() } label: { Text("Generate") }
                    .buttonStyle(BigButton(color: accent))
                if !model.caption.isEmpty {
                    Button { model.generateCaption() } label: { Text("Regenerate") }
                        .buttonStyle(BigButton(color: card, textColor: .white))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(line))
                }
            }
            if !model.caption.isEmpty {
                Text(model.caption)
                    .font(.system(size: 14))
                    .foregroundColor(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(bg)
                    .cornerRadius(10)
                Button { model.copyCaption() } label: {
                    Text(model.captionCopied ? "Copied ✓" : "Copy caption")
                }
                .buttonStyle(BigButton(color: accent))
            }
        }
        .padding(16).background(card).cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(line))
    }
}

struct ResultPlayer: View {
    let url: URL
    @State private var player: AVPlayer
    init(url: URL) {
        self.url = url
        _player = State(initialValue: AVPlayer(url: url))
    }
    var body: some View {
        VideoPlayer(player: player)
            .background(Color.black)
    }
}
