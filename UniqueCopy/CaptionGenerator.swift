import Foundation

enum CaptionGenerator {

    private static let hooks: [String] = [
        "wait for this",
        "you needed to see this",
        "no because look",
        "okay but hear me out",
        "this one hits different",
        "not me watching this on repeat",
        "if you know, you know",
        "tell me why this is so good",
        "I wasn't ready",
        "saving this for later",
        "the way this just…",
        "here's your sign",
        "don't scroll past this",
        "I can't be the only one",
        "real ones know",
        "this lives rent free",
        "plot twist",
        "stay till the end",
        "just a little reminder",
        "and that's on period",
        "found this and had to share",
        "new favorite thing",
        "this is your cue",
        "casually dropping this here",
        "okay I'm obsessed",
        "still thinking about this",
        "the internet needs to see this",
        "no thoughts just this",
        "it's the little things",
        "today's mood",
        "caught this and I'm not over it",
        "proof that timing is everything",
        "this is what I meant",
        "lowkey a masterpiece",
        "had to come back to this",
    ]

    private static let middles: [String] = [
        "{kw} energy only",
        "all about {kw}",
        "{kw} hitting different tonight",
        "a little {kw} for your timeline",
        "when {kw} just feels right",
        "soft {kw} vibes",
        "caught in a {kw} moment",
        "this {kw} moment",
        "made this for the {kw} lovers",
        "currently in my {kw} era",
        "can't stop thinking about this {kw}",
        "{kw}, but make it a whole mood",
        "just out here doing {kw}",
        "a quiet little {kw} moment",
        "today's forecast: {kw}",
        "bringing you some {kw}",
        "this is my {kw} happy place",
        "one more {kw} for the collection",
    ]

    private static let genericMiddles: [String] = [
        "had to share this one",
        "this has been on my mind all day",
        "saving this in my camera roll twice",
        "no notes, just this",
        "playing on loop, not sorry",
        "a small moment that feels big",
        "didn't plan it, loved it anyway",
        "this is the part I keep rewatching",
        "simple and exactly what I needed",
        "not perfect, just honest",
        "caught it at the right time",
        "leaving this here for you",
        "the kind of thing you feel more than you explain",
        "short, sweet, and I'm keeping it",
        "this one stayed with me",
    ]

    private static let ctas: [String] = [
        "save this for later",
        "send this to someone who needs it",
        "drop a comment if you felt that",
        "follow for more like this",
        "which part was your favorite",
        "tag someone who would love this",
        "share if you agree",
        "more where this came from",
        "replay it once, you'll see",
        "let me know in the comments",
        "tell me I'm not the only one",
        "bookmark this, you'll want it again",
        "duet this if it hits",
        "sound on, trust me",
        "stay for the last second",
        "pass it on if it made you smile",
        "what would you add",
        "be honest, would you save this",
    ]

    private static let emojiSets: [[String]] = [
        ["✨", "💫"],
        ["🖤", "🤍"],
        ["😍", "💕"],
        ["🔥", "✨"],
        ["🥺", "💕"],
        ["🌙", "✨"],
        ["☀️", "💛"],
        ["🤌", "✨"],
        ["💖", "🌸"],
        ["😎", "🔥"],
        ["🫶", "✨"],
        ["😭", "🥲"],
        ["🤍", "✨", "💫"],
        ["🎉", "✨"],
        ["😌", "☁️"],
        ["💥", "🔥"],
        ["🎬", "✨"],
        ["🫶", "💌"],
    ]

    private static let tagPool: [String] = [
        "fyp", "foryou", "foryoupage", "viral", "trending", "explore",
        "fypシ", "xyzbca", "video", "dailyvibe", "mood", "vibes",
        "mustwatch", "newpost", "viralvideo", "trendingnow", "relatable",
        "dailypost", "originalaudio", "blowthisup", "under10k",
        "foryoupageofficial", "instadaily", "reels", "tonight",
        "weekendmood", "sharethis", "fypage", "recommended", "makemyday",
    ]

    private static let synonyms: [String: [String]] = [
        "wait": ["hold on", "hang on", "okay wait"],
        "see": ["watch", "look at", "check out"],
        "needed": ["had", "wanted"],
        "good": ["great", "so good", "fire"],
        "share": ["post", "drop", "pass on"],
        "little": ["small", "tiny"],
        "save": ["keep", "bookmark"],
        "watch": ["rewatch", "see"],
        "this": ["that", "this one"],
        "love": ["adore", "cannot get enough of"],
        "moment": ["bit", "scene"],
        "today": ["tonight", "this week"],
        "follow": ["come along", "stick around"],
        "comment": ["say something", "tell me"],
        "someone": ["a friend", "the person"],
        "favorite": ["fave", "best part"],
        "hits": ["lands", "goes"],
        "different": ["new", "fresh"],
        "obsessed": ["hooked", "not over it"],
        "reminder": ["nudge", "note"],
    ]

    private static let hookKey = "uc.recentHooks"
    private static let tagKey = "uc.recentTagSigs"
    private static let capKey = "uc.recentCaptions"
    private static let structKey = "uc.recentStructs"

    /// Builds a fresh caption. Retries until the hook, structure, and hashtag order
    /// differ from the last few stored in UserDefaults, then remembers this one.
    static func generate(keywords: String) -> String {
        let kws = parseKeywords(keywords)
        var last = ""
        for _ in 0..<14 {
            let cap = buildOnce(keywords: kws)
            if cap != last, isFresh(cap) {
                remember(cap)
                return cap
            }
            last = cap
        }
        remember(last.isEmpty ? buildOnce(keywords: kws) : last)
        return last.isEmpty ? buildOnce(keywords: kws) : last
    }

    // MARK: - One candidate

    private static func buildOnce(keywords kws: [String]) -> String {
        let recentHooks = list(hookKey)
        let hook = hooks.filter { !recentHooks.contains($0) }.randomElement() ?? hooks.randomElement()!

        let middle: String
        if let kw = kws.randomElement(), Int.random(in: 0...4) > 0 {
            let phrase = kws.joined(separator: " & ")
            let tmpl = middles.randomElement()!
            let fill = (tmpl.contains("lovers") || tmpl.contains("era") || tmpl.contains("collection")) ? phrase : kw
            middle = tmpl.replacingOccurrences(of: "{kw}", with: fill)
        } else {
            middle = genericMiddles.randomElement()!
        }

        let cta = ctas.randomElement()!
        let emojis = emojiSets.randomElement()!
        let tags = makeHashtags(keywords: kws)
        let tagLine = tags.joined(separator: " ")

        // Structures 0...9 — order, line breaks, emoji, what's included.
        let recentStructs = Set(list(structKey))
        var choices = Array(0...9).shuffled()
        if let firstFresh = choices.first(where: { !recentStructs.contains(String($0)) }) {
            choices = [firstFresh] + choices.filter { $0 != firstFresh }
        }
        let s = choices[0]

        let e1 = emojis[0]
        let e2 = emojis.count > 1 ? emojis[1] : emojis[0]
        var body: String
        switch s {
        case 0: body = "\(hook)\n\n\(middle)\n\(cta)\n\n\(tagLine)"
        case 1: body = "\(hook) \(e1)\n\(middle)\n\n\(tagLine)"
        case 2: body = "\(middle)\n\(hook)\n\(cta)\n\(tagLine)"
        case 3: body = "\(hook). \(middle) \(cta)\n\(tagLine)"
        case 4: body = "\(hook)\n\(tagLine)"
        case 5: body = "\(e1) \(hook)\n\n\(middle) \(e2)\n\(cta)\n\n\(tagLine)"
        case 6: body = "\(middle) — \(hook)\n\(cta) \(e1)\n\(tagLine)"
        case 7: body = "\(cta).\n\(hook) / \(middle)\n\n\(tagLine)"
        case 8: body = "\(hook)\n\(middle) \(e1)\n\(tagLine)"
        default: body = "\(hook)\n\n\(middle)\n\n\(tagLine)"
        }

        body = applySynonyms(body)

        // Case / typography. Avoid lowercasing the hashtag line.
        let parts = body.components(separatedBy: "\n")
        let tagIdx = parts.lastIndex(where: { $0.contains("#") }) ?? (parts.count - 1)
        let head = parts.prefix(tagIdx).joined(separator: "\n")
        let tail = parts.suffix(from: tagIdx).joined(separator: "\n")
        let styledHead: String
        switch Int.random(in: 0...3) {
        case 0: styledHead = head.lowercased()
        case 1: styledHead = sentenceCase(head)
        case 2: styledHead = head                                    // as written
        default: styledHead = head.replacingOccurrences(of: ". ", with: ".\n")
        }
        let cap = (styledHead + (tail.isEmpty ? "" : "\n" + tail))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // stash structure + hook on the candidate so remember() can record a winner
        currentHook = hook
        currentStruct = String(s)
        currentTagSig = tagLine
        return cap
    }

    // Scratch for the last buildOnce (used by remember)
    private static var currentHook = ""
    private static var currentStruct = ""
    private static var currentTagSig = ""

    // MARK: - Hashtags

    private static func makeHashtags(keywords: [String]) -> [String] {
        var tags: [String] = []
        for kw in keywords {
            let compact = sanitize(kw)
            if !compact.isEmpty { tags.append("#" + compact) }
            // multi-word keywords also become split tags when they're short
            let words = kw.split(whereSeparator: { $0.isWhitespace }).map { sanitize(String($0)) }
            if words.count > 1 {
                for w in words where w.count >= 2 && w.count <= 16 { tags.append("#" + w) }
            }
        }
        let pool = tagPool.shuffled()
        let want = Int.random(in: 4...8)
        for t in pool {
            if tags.count >= want { break }
            let tag = "#" + t
            if !tags.contains(tag) { tags.append(tag) }
        }
        tags = Array(Set(tags)).shuffled()
        if tags.count > want { tags = Array(tags.prefix(want)) }

        // reshuffle if this exact order was used recently
        let recent = list(tagKey)
        for _ in 0..<8 where recent.contains(tags.joined(separator: " ")) {
            tags.shuffle()
        }
        return tags
    }

    private static func sanitize(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let kept = lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String(String.UnicodeScalarView(kept)).prefix(24))
    }

    // MARK: - Synonyms and case

    private static func applySynonyms(_ text: String) -> String {
        // Swap about a third of matching whole words so it stays readable.
        var result = text
        for (word, alts) in synonyms {
            guard Bool.random() else { continue }
            guard let alt = alts.randomElement() else { continue }
            if let regex = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b",
                                                    options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                if let match = regex.firstMatch(in: result, options: [], range: range),
                   let r = Range(match.range, in: result) {
                    result.replaceSubrange(r, with: alt)
                }
            }
        }
        return result
    }

    private static func sentenceCase(_ s: String) -> String {
        s.lowercased().components(separatedBy: "\n").map { line in
            let l = line.drop { $0 == " " }
            guard let f = l.first else { return line }
            return String(f).uppercased() + l.dropFirst()
        }.joined(separator: "\n")
    }

    // MARK: - Memory

    private static func isFresh(_ cap: String) -> Bool {
        if list(capKey).contains(cap) { return false }
        if list(hookKey).contains(currentHook) { return false }
        if list(tagKey).contains(currentTagSig) { return false }
        return true
    }

    private static func remember(_ cap: String) {
        rememberValue(currentHook, key: hookKey, limit: 10)
        rememberValue(currentTagSig, key: tagKey, limit: 8)
        rememberValue(currentStruct, key: structKey, limit: 5)
        rememberValue(cap, key: capKey, limit: 5)
    }

    private static func list(_ key: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    private static func rememberValue(_ value: String, key: String, limit: Int) {
        guard !value.isEmpty else { return }
        var a = list(key).filter { $0 != value }
        a.insert(value, at: 0)
        UserDefaults.standard.set(Array(a.prefix(limit)), forKey: key)
    }

    static func parseKeywords(_ raw: String) -> [String] {
        raw.split { $0 == "," || $0.isWhitespace }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
