import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import Vision
import Speech
import NaturalLanguage

enum VideoCategory: String, CaseIterable, Equatable {
    case fitness = "Fitness"
    case food = "Food"
    case fashion = "Fashion"
    case tech = "Tech"
    case cars = "Cars"
    case comedy = "Comedy"
    case lifestyle = "Lifestyle"
    case music = "Music"
    case beauty = "Beauty"
    case travel = "Travel"
    case business = "Business"
    case motivation = "Motivation"
    case pets = "Pets"
    case gaming = "Gaming"
    case sports = "Sports"
    case art = "Art"
    case nature = "Nature"
    case education = "Education"
    case general = "General"
}

struct VideoAnalysis: Equatable {
    var topics: [String]
    var visualLabels: [String]
    var ocrLines: [String]
    var spokenSnippet: String
    var isTalkingHead: Bool
    var faceCountAvg: Double
    var category: VideoCategory
    var suggestedKeywords: [String]
    var summaryChips: [String]

    var hasContent: Bool {
        !topics.isEmpty || !ocrLines.isEmpty || !spokenSnippet.isEmpty || !suggestedKeywords.isEmpty
    }

    static let empty = VideoAnalysis(
        topics: [], visualLabels: [], ocrLines: [], spokenSnippet: "",
        isTalkingHead: false, faceCountAvg: 0, category: .general,
        suggestedKeywords: [], summaryChips: []
    )
}

/// 100% on-device video analyzer using Apple Vision (classification, OCR, faces),
/// Apple Speech (optional on-device transcription), and NaturalLanguage (keyword extraction).
enum VideoAnalyzer {

    /// Generic / demographic / anatomical / unsafe words that must never become topics, captions or hashtags.
    static let blockedWords: Set<String> = ["adult", "adults", "apparel", "architecture", "area", "areas", "arm", "arms", "attire", "babies", "baby", "background", "backgrounds", "bikini", "bodies", "body", "boy", "boys", "building", "buildings", "ceiling", "chair", "child", "children", "circle", "cloth", "clothes", "clothing", "cloud", "color", "colors", "colour", "conveyance", "crowd", "crowds", "darkness", "daytime", "design", "device", "devices", "diagram", "door", "elderly", "equipment", "event", "events", "explicit", "eye", "eyes", "fabric", "face", "faces", "female", "females", "floor", "floors", "font", "fonts", "furniture", "garment", "garments", "girl", "girls", "glass", "graphic", "graphics", "ground", "group", "groups", "hair", "hand", "hands", "head", "heads", "human", "human face", "humans", "image", "images", "individual", "individuals", "indoor", "indoors", "kid", "kids", "leg", "legs", "light", "lighting", "lights", "line", "lingerie", "location", "locations", "logo", "logos", "machine", "machines", "male", "males", "man", "material", "materials", "men", "metal", "mouth", "naked", "night", "nude", "nudity", "object", "objects", "outdoor", "outdoors", "paper", "pattern", "patterns", "people", "person", "persons", "photo", "photograph", "photographs", "photos", "picture", "pictures", "place", "places", "plastic", "portrait", "portraits", "rectangle", "room", "rooms", "scene", "scenes", "screenshot", "screenshots", "selfie", "selfies", "senior", "seniors", "sexy", "shadow", "shadows", "shape", "sign", "signs", "sitting", "skin", "sky", "smile", "smiles", "square", "standing", "structure", "structures", "surface", "swimwear", "symbol", "symbols", "table", "teen", "teenager", "teenagers", "teens", "text", "texts", "texture", "textures", "underwear", "wall", "walls", "window", "woman", "women", "wood", "youth"]

    /// True if a label/keyword/phrase is generic or unsafe (any word in it is blocked).
    static func isBlocked(_ raw: String) -> Bool {
        let s = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || blockedWords.contains(s) { return true }
        let parts = s.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        if parts.isEmpty { return true }
        if parts.contains(where: { blockedWords.contains($0) }) { return true }
        let joined = parts.joined()
        return blockedWords.contains(joined)
    }

    private static var genericLabels: Set<String> { blockedWords }

    private static let stopWords: Set<String> = [
        "this", "that", "these", "those", "with", "from", "have", "has", "had", "just", "really",
        "very", "like", "your", "yours", "about", "what", "when", "where", "which", "while",
        "there", "their", "they", "them", "been", "were", "will", "would", "could", "should",
        "make", "made", "makes", "thing", "things", "video", "watch", "wait", "look", "more",
        "some", "into", "over", "than", "then", "here", "also", "only", "even", "most", "much",
        "such", "many", "well", "back", "good", "best", "time", "know", "want", "need", "going",
        "doing", "being", "getting", "dont", "cant", "wont", "didnt", "isnt", "arent", "wasnt",
        "youre", "theyre", "thats", "heres", "whats", "because", "before", "after", "again",
        "still", "never", "always", "every", "other", "another", "first", "second", "third",
        "little", "right", "left", "down", "around", "through", "under", "between", "actually",
        "literally", "basically", "honestly", "pretty", "super", "gonna", "wanna", "gotta",
        "kinda", "sorta", "yeah", "okay", "alright", "hello", "guys", "everyone", "somebody",
        "anyone", "nothing", "everything", "something", "today", "tomorrow", "yesterday", "part"
    ]

    // Keyword -> Category mapping for niche hashtag & caption targeting.
    private static let categoryKeywords: [(VideoCategory, [String])] = [
        (.fitness, ["gym", "workout", "fitness", "exercise", "weights", "dumbbell", "barbell", "muscle",
                    "cardio", "squat", "deadlift", "bench", "push", "pull", "legs", "abs", "core",
                    "training", "lifting", "gains", "protein", "treadmill", "yoga", "pilates", "run",
                    "running", "marathon", "crossfit", "calisthenics", "chest", "biceps", "glutes", "athlete"]),
        (.food, ["food", "recipe", "cooking", "cook", "kitchen", "meal", "dinner", "lunch", "breakfast",
                 "snack", "dessert", "cake", "pasta", "pizza", "burger", "salad", "chicken", "steak",
                 "coffee", "latte", "matcha", "bake", "baking", "chef", "restaurant", "eat", "eating",
                 "taste", "delicious", "dish", "cuisine", "drink", "smoothie", "bread", "chocolate", "sushi"]),
        (.fashion, ["fashion", "outfit", "ootd", "style", "streetwear", "fit", "sneakers", "shoes",
                    "jacket", "dress", "jeans", "hoodie", "wardrobe", "thrifting", "thrift", "vintage",
                    "denim", "accessories", "bag", "jewelry", "luxury", "haul", "menswear", "lookbook"]),
        (.beauty, ["makeup", "skincare", "beauty", "hair", "hairstyle", "glow", "serum", "lipstick",
                   "foundation", "eyeshadow", "nails", "manicure", "routine", "grwm", "cosmetics",
                   "fragrance", "perfume", "cleanser", "moisturizer", "lashes", "brows", "salon"]),
        (.tech, ["tech", "iphone", "apple", "macbook", "laptop", "computer", "phone", "app", "software",
                 "code", "coding", "programming", "developer", "ai", "gadget", "setup", "desk",
                 "keyboard", "monitor", "camera", "headphones", "techreview", "android", "robot", "cyber"]),
        (.cars, ["car", "cars", "automotive", "engine", "supercar", "porsche", "ferrari", "bmw",
                 "mercedes", "tesla", "truck", "motorcycle", "bike", "drift", "racing", "exhaust",
                 "wheel", "tire", "driving", "drive", "vehicle", "sedan", "coupe", "suv", "garage"]),
        (.travel, ["travel", "trip", "vacation", "flight", "airport", "hotel", "beach", "ocean",
                   "mountain", "city", "europe", "paris", "tokyo", "london", "bali", "island",
                   "roadtrip", "adventure", "explore", "passport", "resort", "cruise", "view", "sunset"]),
        (.music, ["music", "song", "guitar", "piano", "drums", "beat", "beats", "studio", "singer",
                  "singing", "vocals", "rap", "hiphop", "concert", "dj", "vinyl", "producer",
                  "melody", "chord", "band", "acoustic", "microphone", "track", "album", "remix"]),
        (.business, ["business", "money", "finance", "investing", "invest", "startup", "entrepreneur",
                     "marketing", "sales", "brand", "client", "income", "wealth", "sidehustle",
                     "ecommerce", "dropshipping", "real estate", "crypto", "stocks", "profit",
                     "ceo", "agency", "freelance", "productivity", "career", "hustle"]),
        (.motivation, ["mindset", "motivation", "discipline", "grind", "focus", "success", "goals",
                       "habits", "consistency", "growth", "selfimprovement", "confidence", "win",
                       "winning", "believe", "dream", "dreams", "inspiration", "morning", "stoic"]),
        (.pets, ["dog", "puppy", "cat", "kitten", "pet", "pets", "golden", "retriever", "bulldog",
                 "poodle", "feline", "canine", "paw", "animal", "bird", "parrot", "hamster", "bunny"]),
        (.gaming, ["gaming", "game", "gamer", "playstation", "xbox", "nintendo", "pc", "esports",
                   "stream", "twitch", "controller", "fortnite", "minecraft", "valorant", "cod",
                   "fps", "rpg", "console", "gameplay", "clutch", "lobby"]),
        (.sports, ["basketball", "football", "soccer", "baseball", "tennis", "golf", "boxing", "mma",
                   "ufc", "skate", "skateboard", "surf", "surfing", "snowboard", "ski", "stadium",
                   "court", "field", "ball", "goal", "dunk", "match", "tournament", "championship"]),
        (.comedy, ["funny", "comedy", "joke", "prank", "meme", "laugh", "hilarious", "skit", "parody",
                   "roast", "fails", "fail", "awkward", "relatable", "pov", "sarcasm", "humor"]),
        (.art, ["art", "painting", "paint", "drawing", "draw", "sketch", "canvas", "sculpture",
                "pottery", "craft", "diy", "illustration", "tattoo", "photography", "photo",
                "filmmaking", "cinema", "editing", "creative", "artist", "watercolor", "acrylic"]),
        (.nature, ["nature", "forest", "trees", "flower", "flowers", "garden", "wildlife", "river",
                   "lake", "waterfall", "hiking", "hike", "camping", "camp", "trail", "park",
                   "sunrise", "landscape", "outdoors", "plant", "plants", "botanical"]),
        (.education, ["learn", "learning", "study", "school", "college", "university", "science",
                      "history", "math", "physics", "book", "books", "reading", "facts", "fact",
                      "tutorial", "howto", "guide", "explain", "explained", "lesson", "tips", "hack"]),
        (.lifestyle, ["vlog", "routine", "morning", "night", "aesthetic", "home", "decor", "apartment",
                      "clean", "cleaning", "organize", "weekend", "dayinmylife", "ditl", "cozy",
                      "minimalist", "shopping", "errands", "coffee", "selfcare", "wellness", "journal"])
    ]

    /// Full on-device analysis of a video file. Never throws; gracefully degrades when Vision/Speech
    /// features are unavailable (e.g. simulator or denied permission).
    static func analyze(url: URL, allowSpeech: Bool = false) async -> VideoAnalysis {
        let asset = AVURLAsset(url: url)
        // Strictly sequential: finish visual analysis and free Vision buffers BEFORE optional speech recognition.
        let vis = await analyzeVisual(asset: asset)
        guard !Task.isCancelled else { return .empty }
        let spoken = allowSpeech ? await transcribeAudio(asset: asset) : ""
        guard !Task.isCancelled else { return .empty }

        let nlpKeywords = extractKeywords(ocrLines: vis.ocrLines, transcript: spoken)
        let combined = buildTopicsAndKeywords(
            ocrLines: vis.ocrLines,
            nlpKeywords: nlpKeywords,
            visualLabels: vis.labels
        )
        let category = detectCategory(
            topics: combined.topics,
            keywords: combined.keywords,
            ocrLines: vis.ocrLines,
            transcript: spoken,
            visualLabels: vis.labels
        )
        let chips = buildSummaryChips(
            category: category,
            topics: combined.topics,
            ocrLines: vis.ocrLines,
            isTalkingHead: vis.isTalkingHead,
            faceCountAvg: vis.faceCountAvg,
            hasSpeech: !spoken.isEmpty
        )

        return VideoAnalysis(
            topics: combined.topics,
            visualLabels: vis.labels,
            ocrLines: vis.ocrLines,
            spokenSnippet: cleanSnippet(spoken),
            isTalkingHead: vis.isTalkingHead,
            faceCountAvg: vis.faceCountAvg,
            category: category,
            suggestedKeywords: combined.keywords,
            summaryChips: chips
        )
    }

    // MARK: - Visual Analysis (5-6 evenly sampled frames)

    private struct VisualResult {
        var labels: [String]
        var ocrLines: [String]
        var isTalkingHead: Bool
        var faceCountAvg: Double
    }

    private static func analyzeVisual(asset: AVURLAsset) async -> VisualResult {
        let loadedDur = (try? await asset.load(.duration).seconds) ?? 0
        return await Task.detached(priority: .utility) {
            let sampleTimes: [CMTime]
            if loadedDur.isFinite && loadedDur > 0.4 && loadedDur < 86400 {
                // Only 3 evenly spaced frames (20%, 50%, 80%) to keep peak RAM minimal on real iPhones.
                sampleTimes = [0.20, 0.50, 0.80].map { frac in
                    CMTime(seconds: loadedDur * frac, preferredTimescale: 600)
                }
            } else {
                sampleTimes = [.zero]
            }

            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 384, height: 384)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

            var labelScores: [String: Double] = [:]
            var fallbackScores: [String: Double] = [:]
            var ocrSeen: [String: String] = [:]
            var ocrOrder: [String] = []
            var framesAnalyzed = 0
            var framesWithFace = 0
            var totalFaces = 0

            for t in sampleTimes {
                if Task.isCancelled { break }
                autoreleasepool {
                    guard let cg = try? gen.copyCGImage(at: t, actualTime: nil) else { return }
                    framesAnalyzed += 1

                    // 1. Image classification (inside its own autoreleasepool)
                    autoreleasepool {
                        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                        let classify = VNClassifyImageRequest()
                        if (try? handler.perform([classify])) != nil, let obs = classify.results {
                            for o in obs.prefix(10) where o.confidence >= 0.35 {
                                let clean = normalizeLabel(o.identifier)
                                guard clean.count >= 2 else { continue }
                                if isBlocked(clean) {
                                    fallbackScores[clean, default: 0] += Double(o.confidence)
                                } else {
                                    labelScores[clean, default: 0] += Double(o.confidence)
                                }
                            }
                        }
                    }

                    // 2. Fast OCR text recognition (lightweight model, avoids OOM)
                    autoreleasepool {
                        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                        let textReq = VNRecognizeTextRequest()
                        textReq.recognitionLevel = .fast
                        textReq.usesLanguageCorrection = false
                        if (try? handler.perform([textReq])) != nil, let obs = textReq.results {
                            for o in obs {
                                guard let cand = o.topCandidates(1).first, cand.confidence >= 0.35 else { continue }
                                let line = cleanOCRLine(cand.string)
                                guard line.count >= 2 else { continue }
                                let key = line.lowercased()
                                if ocrSeen[key] == nil {
                                    ocrSeen[key] = line
                                    ocrOrder.append(key)
                                }
                            }
                        }
                    }

                    // 3. Face detection
                    autoreleasepool {
                        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                        let faceReq = VNDetectFaceRectanglesRequest()
                        if (try? handler.perform([faceReq])) != nil, let obs = faceReq.results, !obs.isEmpty {
                            framesWithFace += 1
                            totalFaces += obs.count
                        }
                    }
                }
            }

            let rankedPrimary = labelScores.sorted { $0.value > $1.value }.map(\.key)
            let finalLabels = Array(rankedPrimary.prefix(8))   // never fall back to generic labels
            let ocrLines = ocrOrder.compactMap { ocrSeen[$0] }.prefix(8).map { $0 }
            let avgFaces = framesAnalyzed > 0 ? Double(totalFaces) / Double(framesAnalyzed) : 0
            let talkingHead = framesAnalyzed > 0 && (Double(framesWithFace) / Double(framesAnalyzed)) >= 0.4

            return VisualResult(
                labels: finalLabels,
                ocrLines: ocrLines,
                isTalkingHead: talkingHead,
                faceCountAvg: avgFaces
            )
        }.value
    }

    static func normalizeLabel(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func cleanOCRLine(_ raw: String) -> String {
        let collapsed = raw.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop lines that have fewer than 2 letters (e.g. timestamps "0:12" or pure symbols)
        let letters = collapsed.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 2 else { return "" }
        return String(collapsed.prefix(80))
    }

    // MARK: - On-Device Speech Transcription (optional & graceful)

    private static func transcribeAudio(asset: AVURLAsset) async -> String {
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio), !audioTracks.isEmpty else {
            return ""
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) ?? SFSpeechRecognizer(),
              recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            return ""
        }

        let auth = SFSpeechRecognizer.authorizationStatus()
        if auth == .denied || auth == .restricted { return "" }
        if auth == .notDetermined {
            let granted = await requestSpeechAuth()
            guard granted else { return "" }
        }

        // Export up to 30 seconds of audio to a temporary m4a file for on-device recognition.
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("uc-speech-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard await exportShortAudio(asset: asset, to: tempURL) else { return "" }
        return await recognizeFile(url: tempURL, recognizer: recognizer)
    }

    @MainActor
    private static func requestSpeechAuth() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    private static func exportShortAudio(asset: AVURLAsset, to url: URL) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return false
        }
        let dur = (try? await asset.load(.duration).seconds) ?? 0
        let clipLen = dur.isFinite && dur > 0 ? min(dur, 30.0) : 30.0
        session.outputURL = url
        session.outputFileType = .m4a
        session.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipLen, preferredTimescale: 600))
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        return session.status == .completed
    }

    private static func recognizeFile(url: URL, recognizer: SFSpeechRecognizer) async -> String {
        await withCheckedContinuation { cont in
            let req = SFSpeechURLRecognitionRequest(url: url)
            req.requiresOnDeviceRecognition = true
            req.shouldReportPartialResults = false

            let lock = NSLock()
            var finished = false
            var task: SFSpeechRecognitionTask?

            func finish(_ text: String) {
                lock.lock()
                let already = finished
                finished = true
                let t = task
                lock.unlock()
                if !already {
                    t?.cancel()
                    cont.resume(returning: text)
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10.0) {
                finish("")
            }

            task = recognizer.recognitionTask(with: req) { result, error in
                if let result = result, result.isFinal {
                    finish(result.bestTranscription.formattedString)
                } else if error != nil {
                    finish("")
                }
            }
        }
    }

    private static func cleanSnippet(_ raw: String) -> String {
        let s = raw.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 4 else { return "" }
        if s.count <= 140 { return s }
        let prefix = String(s.prefix(140))
        if let space = prefix.lastIndex(of: " ") {
            return String(prefix[..<space])
        }
        return prefix
    }

    // MARK: - NaturalLanguage Keyword & Topic Extraction

    static func extractKeywords(ocrLines: [String], transcript: String) -> [String] {
        var scores: [String: Double] = [:]

        func scoreText(_ text: String, weight: Double) {
            guard !text.isEmpty else { return }
            let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
            tagger.string = text
            let range = text.startIndex..<text.endIndex
            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]

            var prevNounOrAdj: String?
            tagger.enumerateTags(in: range, unit: .word, scheme: .lexicalClass, options: options) { tag, tokenRange in
                let rawWord = String(text[tokenRange]).lowercased()
                let cleaned = rawWord.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
                let word = String(String.UnicodeScalarView(cleaned))
                guard word.count >= 3, !stopWords.contains(word), !isBlocked(word) else {
                    prevNounOrAdj = nil
                    return true
                }

                let isGoodTag: Bool
                switch tag {
                case .noun, .personalName, .placeName, .organizationName:
                    isGoodTag = true
                    scores[word, default: 0] += weight * 1.4
                case .adjective:
                    isGoodTag = true
                    scores[word, default: 0] += weight * 0.9
                case .verb:
                    isGoodTag = true
                    scores[word, default: 0] += weight * 0.7
                default:
                    isGoodTag = false
                }

                // Capture clean 2-word phrases (e.g. "morning workout", "gym tips")
                if isGoodTag, let prev = prevNounOrAdj, prev != word {
                    let phrase = "\(prev) \(word)"
                    if phrase.count <= 24 {
                        scores[phrase, default: 0] += weight * 1.15
                    }
                }
                prevNounOrAdj = (tag == .noun || tag == .adjective) ? word : nil
                return true
            }
        }

        // OCR lines carry high weight because creators put their main hook/topic on screen.
        for line in ocrLines { scoreText(line, weight: 2.2) }
        scoreText(transcript, weight: 1.5)

        return scores.sorted { lhs, rhs in
            if abs(lhs.value - rhs.value) > 0.01 { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.map(\.key)
    }

    private static func buildTopicsAndKeywords(
        ocrLines: [String],
        nlpKeywords: [String],
        visualLabels: [String]
    ) -> (topics: [String], keywords: [String]) {
        var keywords: [String] = []
        var seen = Set<String>()

        func add(_ raw: String) {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard clean.count >= 2, !stopWords.contains(clean), !isBlocked(clean), !seen.contains(clean) else { return }
            seen.insert(clean)
            keywords.append(clean)
        }

        // Interleave top NLP keywords (OCR + speech) and Vision labels so both visual & text cues surface.
        for k in nlpKeywords.prefix(8) { add(k) }
        for v in visualLabels.prefix(6) { add(v) }
        for k in nlpKeywords.dropFirst(8).prefix(4) { add(k) }

        // If OCR has a clean short title (2-4 words) and isn't already represented, keep it near the front of topics.
        var topics: [String] = []
        var topicSeen = Set<String>()
        func addTopic(_ s: String) {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard clean.count >= 2, !isBlocked(clean), !topicSeen.contains(clean) else { return }
            topicSeen.insert(clean)
            topics.append(clean)
        }

        for k in keywords { addTopic(k) }
        for line in ocrLines {
            let words = line.split(separator: " ")
            if (1...4).contains(words.count) { addTopic(line) }
        }

        return (Array(topics.prefix(10)), Array(keywords.prefix(10)))
    }

    static func detectCategory(
        topics: [String],
        keywords: [String],
        ocrLines: [String],
        transcript: String,
        visualLabels: [String]
    ) -> VideoCategory {
        let corpus = (topics + keywords + visualLabels + ocrLines + [transcript])
            .joined(separator: " ")
            .lowercased()
        let tokenSet = Set(
            corpus.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        )

        var bestCat: VideoCategory = .general
        var bestScore = 0

        for (cat, words) in categoryKeywords {
            var score = 0
            for w in words {
                if w.contains(" ") {
                    if corpus.contains(w) { score += 2 }
                } else if tokenSet.contains(w) {
                    score += 1
                }
            }
            if score > bestScore {
                bestScore = score
                bestCat = cat
            }
        }
        return bestCat
    }

    private static func buildSummaryChips(
        category: VideoCategory,
        topics: [String],
        ocrLines: [String],
        isTalkingHead: Bool,
        faceCountAvg: Double,
        hasSpeech: Bool
    ) -> [String] {
        var chips: [String] = []
        var seen = Set<String>()
        func push(_ s: String) {
            let key = s.lowercased()
            guard !s.isEmpty, !seen.contains(key) else { return }
            seen.insert(key)
            chips.append(s)
        }

        if category != .general { push(category.rawValue) }
        for t in topics.prefix(4) {
            push(t.capitalized)
        }
        if isTalkingHead {
            push(faceCountAvg >= 1.6 ? "Group clip" : "Talking clip")
        }
        if hasSpeech { push("Speech") }
        if !ocrLines.isEmpty { push("On-screen text") }
        if chips.isEmpty { push("General clip") }
        return Array(chips.prefix(6))
    }
}
