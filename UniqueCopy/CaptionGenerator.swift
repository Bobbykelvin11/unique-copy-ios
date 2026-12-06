import Foundation

/// Builds captions from large pools of COMPLETE sentences, so every combination reads naturally
/// (no fragments), then adds a reshuffled hashtag set. Remembers recent hooks / hashtag orders.
enum CaptionGenerator {

    static let hooks: [String] = [
        "Wait for the end.",
        "Nobody talks about this.",
        "You need to see this.",
        "Okay, this one is special.",
        "I can't stop watching this.",
        "This is your sign to try it.",
        "Tell me this isn't incredible.",
        "I didn't expect it to turn out like this.",
        "Here's something you'll want to save.",
        "This part gets me every time.",
        "Don't scroll past this one.",
        "Stay until the last second.",
        "Honestly, this made my whole day.",
        "I had to share this with you.",
        "This is exactly why I love it.",
        "Give this ten seconds, you won't regret it.",
        "Who else needs to see this today?",
        "Trust me, watch until the end.",
        "Some things just hit different.",
        "This might be my favorite one yet.",
        "Can we talk about how good this is?",
        "One of those moments you just have to replay.",
        "Here's your reminder to enjoy the little things.",
        "I keep coming back to this one.",
        "Quick one, but it's worth it.",
        "Let's just appreciate this for a second.",
        "This is what a good day looks like.",
        "I think I've watched this fifty times.",
        "Pause whatever you're doing and watch this.",
        "Why is nobody talking about this?",
        "Sometimes the simple things are the best.",
        "This one took me by surprise.",
        "You'll want to watch this twice.",
        "Everything about this just works.",
        "It doesn't get better than this.",
        "Watch this and tell me I'm wrong.",
        "A little something to brighten your feed.",
        "This is the vibe today.",
        "I wasn't ready for how good this turned out.",
        "Here's the part nobody warned you about.",
        "This is the moment I've been waiting for.",
        "If you only watch one thing today, make it this.",
        "Believe it or not, this is real.",
        "I could watch this all day.",
        "No filter needed for this one.",
        "This is how the week should start.",
        "Okay, now I get the hype.",
        "Proof that good things happen when you least expect them.",
        "I'm so glad I caught this.",
        "You're going to want to see what happens next."
    ]

    static let middlesWithKeyword: [String] = [
        "Everything about {kw} just feels right.",
        "I could talk about {kw} all day.",
        "{kw} is having a moment, and I'm here for it.",
        "If you love {kw}, this one is for you.",
        "Here's your daily dose of {kw}.",
        "Calling all {kw} fans.",
        "Some days are just {kw} days.",
        "This is what {kw} is all about.",
        "Is it just me, or is {kw} everywhere right now?",
        "Proof that {kw} never gets old.",
        "My current obsession is {kw}.",
        "{kw} done the right way.",
        "Nothing beats a good {kw} moment.",
        "I'm in my {kw} era and I'm not apologizing.",
        "This is for everyone who loves {kw}."
    ]

    static let middlesGeneric: [String] = [
        "No filters, no tricks, just a good moment.",
        "This is the kind of thing I'd send to a friend.",
        "I'd watch this on repeat all day.",
        "Simple, honest, and exactly what I needed.",
        "Some moments are worth sharing.",
        "I hope this makes your day a little better.",
        "It's the small things that stay with you.",
        "I didn't plan it, but I'm glad I caught it.",
        "Short, sweet, and worth the replay.",
        "That's all I've got, and it's plenty.",
        "Sometimes you just have to hit post.",
        "This one's for anyone who needed a good moment today.",
        "Nothing fancy, just something I love.",
        "Here's to more days like this one.",
        "No notes, just enjoy it."
    ]

    static let ctas: [String] = [
        "Save this for later.",
        "Send this to someone who needs it.",
        "Follow for more like this.",
        "Tell me your favorite part in the comments.",
        "Tag a friend who would love this.",
        "Share it if you agree.",
        "Let me know what you think.",
        "Come back and watch it again tomorrow.",
        "Drop a comment if you felt that.",
        "Turn the sound on for this one.",
        "Which part was your favorite?",
        "Would you save this? Be honest.",
        "Pass it along if it made you smile.",
        "What would you add?",
        "Bookmark this so you can find it later.",
        "More like this is coming soon."
    ]

    static let emojiSets: [[String]] = [
        ["✨", "💫"], ["🖤", "🤍"], ["😍", "💕"], ["🔥", "✨"], ["🥺", "💕"], ["🌙", "✨"],
        ["☀️", "💛"], ["🤌", "✨"], ["💖", "🌸"], ["😎", "🔥"], ["🫶", "✨"], ["😭", "🥲"],
        ["🤍", "✨"], ["🎉", "✨"], ["😌", "☁️"], ["💥", "🔥"], ["🎬", "✨"], ["👀", "✨"]
    ]

    static let tagPool: [String] = [
        "fyp", "foryou", "foryoupage", "viral", "trending", "explore", "fypシ", "xyzbca",
        "video", "dailyvibe", "mood", "vibes", "mustwatch", "newpost", "viralvideo", "trendingnow",
        "relatable", "dailypost", "originalaudio", "blowthisup", "foryoupageofficial", "reels",
        "tonight", "weekendmood", "sharethis", "fypage", "recommended", "makemyday", "creator", "momentum"
    ]

    private static let hookKey = "uc.recentHooks"
    private static let tagKey = "uc.recentTagSigs"
    private static let capKey = "uc.recentCaptions"
    private static let structKey = "uc.recentStructs"

    /// The hook sentence used by the most recent caption (used to prefill the hook-text overlay).
    private(set) static var lastHook = ""

    struct Built { var caption: String; var hook: String; var tagLine: String; var structure: Int }

    static func generate(keywords: String) -> String {
        let kws = parseKeywords(keywords)
        var best = build(kws)
        for _ in 0..<20 {
            if isFresh(best) { break }
            best = build(kws)
        }
        remember(best)
        lastHook = best.hook
        return best.caption
    }

    // MARK: - Build

    static func build(_ kws: [String]) -> Built {
        let recentHooks = list(hookKey)
        let hook = hooks.filter { !recentHooks.contains($0) }.randomElement() ?? hooks.randomElement()!

        var middle: String
        if !kws.isEmpty, Int.random(in: 0...4) > 0 {
            let tmpl = middlesWithKeyword.randomElement()!
            let kw = kws.randomElement()!
            middle = tmpl.replacingOccurrences(of: "{kw}", with: kw)
        } else {
            middle = middlesGeneric.randomElement()!
        }
        middle = capitalizeFirst(middle)

        let cta = ctas.randomElement()!
        let emojis = emojiSets.randomElement()!
        let e1 = emojis[0], e2 = emojis.count > 1 ? emojis[1] : emojis[0]
        let tags = makeHashtags(keywords: kws)
        let tagLine = tags.joined(separator: " ")

        let recent = Set(list(structKey))
        var order = Array(0...9).shuffled()
        if let fresh = order.first(where: { !recent.contains(String($0)) }) {
            order = [fresh] + order.filter { $0 != fresh }
        }
        let s = order[0]

        let body: String
        switch s {
        case 0: body = "\(hook)\n\n\(middle)\n\(cta)\n\n\(tagLine)"
        case 1: body = "\(hook) \(e1)\n\(middle)\n\n\(tagLine)"
        case 2: body = "\(middle)\n\(hook)\n\(cta)\n\n\(tagLine)"
        case 3: body = "\(hook) \(middle) \(cta)\n\n\(tagLine)"
        case 4: body = "\(hook) \(e1)\n\n\(tagLine)"
        case 5: body = "\(e1) \(hook)\n\n\(middle) \(e2)\n\(cta)\n\n\(tagLine)"
        case 6: body = "\(hook) \(cta) \(e1)\n\n\(tagLine)"
        case 7: body = "\(hook)\n\(middle)\n\(cta) \(e2)\n\n\(tagLine)"
        case 8: body = "\(hook)\n\n\(middle) \(e1)\n\n\(tagLine)"
        default: body = "\(hook)\n\n\(cta)\n\n\(tagLine)"
        }

        // Optional all-lowercase look for the sentences (never the hashtags).
        var caption = body
        if Int.random(in: 0...3) == 0 {
            let lines = body.components(separatedBy: "\n")
            caption = lines.map { $0.hasPrefix("#") ? $0 : $0.lowercased() }.joined(separator: "\n")
        }
        return Built(caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                     hook: hook, tagLine: tagLine, structure: s)
    }

    // MARK: - Hashtags

    static func makeHashtags(keywords: [String]) -> [String] {
        let want = Int.random(in: 4...8)
        var tags: [String] = []
        for kw in keywords {
            let compact = sanitize(kw)
            if !compact.isEmpty, !tags.contains("#" + compact) { tags.append("#" + compact) }
        }
        tags = Array(tags.shuffled().prefix(want))
        for t in tagPool.shuffled() where tags.count < want {
            let tag = "#" + t
            if !tags.contains(tag) { tags.append(tag) }
        }
        tags.shuffle()
        let recent = list(tagKey)
        var tries = 0
        while recent.contains(tags.joined(separator: " ")) && tries < 10 { tags.shuffle(); tries += 1 }
        return tags
    }

    private static func sanitize(_ raw: String) -> String {
        let kept = raw.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String(String.UnicodeScalarView(kept)).prefix(24))
    }

    private static func capitalizeFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return String(f).uppercased() + s.dropFirst()
    }

    // MARK: - Memory

    private static func isFresh(_ b: Built) -> Bool {
        if list(capKey).contains(b.caption) { return false }
        if list(hookKey).contains(b.hook) { return false }
        if list(tagKey).contains(b.tagLine) { return false }
        return true
    }

    private static func remember(_ b: Built) {
        rememberValue(b.hook, key: hookKey, limit: 10)
        rememberValue(b.tagLine, key: tagKey, limit: 8)
        rememberValue(String(b.structure), key: structKey, limit: 5)
        rememberValue(b.caption, key: capKey, limit: 5)
    }

    private static func list(_ key: String) -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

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
