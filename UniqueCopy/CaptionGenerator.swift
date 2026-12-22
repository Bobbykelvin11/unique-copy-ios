import Foundation

enum CaptionStyle: String, CaseIterable {
    case punchyHook
    case question
    case relatable
    case boldOpinion
    case quickTip
    case pov
    case minimal
}

/// Video-aware, high-variety caption and hashtag generator with strong anti-repeat memory.
/// Builds natural, complete-sentence captions across 7 distinct styles using VideoAnalysis
/// (visual topics, on-screen OCR text, speech snippet, detected category) plus user keywords.
enum CaptionGenerator {

    // MARK: - Topic-Aware Pools (7 Distinct Styles)

    private static let punchyTopicHooks: [String] = [
        "Nobody talks about {topic} enough.",
        "This {topic} moment deserves a replay.",
        "Wait until you see how this {topic} clip turns out.",
        "Okay, this changed how I look at {topic}.",
        "If you care about {topic}, don't scroll past this.",
        "Here's the side of {topic} people rarely show.",
        "I wasn't expecting this {topic} result at all.",
        "Ten seconds into this {topic} clip and I was hooked.",
        "This is the {topic} energy I needed today.",
        "Pause everything and watch this {topic} breakdown.",
        "Once you notice this about {topic}, you can't unsee it.",
        "This is what real {topic} looks like up close.",
        "You're going to want to save this {topic} clip.",
        "Everything about this {topic} setup just clicks.",
        "Honestly, this might be my best {topic} take yet.",
        "Stay until the end for the best {topic} part.",
        "This {topic} detail makes all the difference.",
        "Proof that {topic} doesn't need to be complicated.",
        "Watch how fast this {topic} moment levels up.",
        "I had to post this {topic} clip before I overthought it."
    ]

    private static let questionTopicHooks: [String] = [
        "Am I the only one obsessed with {topic} right now?",
        "How would you rate this {topic} from 1 to 10?",
        "Be honest — would you try this {topic} approach?",
        "What's the one thing about {topic} nobody told you sooner?",
        "Why does {topic} always hit different when you keep it simple?",
        "Have you ever seen {topic} done like this before?",
        "What would you change about this {topic} setup?",
        "Who else has been diving deep into {topic} lately?",
        "Is {topic} overrated or still completely underrated?",
        "Which part of this {topic} clip caught your eye first?",
        "Wait — did you already know this about {topic}?",
        "Would you save this for your next {topic} session?",
        "How long did it take you to figure out {topic}?",
        "Tell me honestly: does this {topic} move actually work for you?",
        "What's your go-to rule when it comes to {topic}?",
        "Can we talk about how clean this {topic} result is?",
        "Where are all the {topic} people hiding today?",
        "Do you prefer keeping {topic} simple or going all out?"
    ]

    private static let relatableTopicHooks: [String] = [
        "Tell me I'm not the only one who gets way too into {topic}.",
        "Me pretending I'm normal while thinking about {topic} all day.",
        "Once {topic} becomes your routine, there's no going back.",
        "Nothing fixes a long week faster than a good {topic} session.",
        "I swore I'd keep {topic} casual, and now here we are.",
        "Every time I think I'm done with {topic}, it pulls me right back in.",
        "You know you're locked in when {topic} is the best part of your day.",
        "Started {topic} for fun and accidentally made it my whole personality.",
        "Some people scroll for hours, I just obsess over {topic}.",
        "There's a very specific peace that only comes from {topic}.",
        "Real ones know how good it feels to finally nail {topic}.",
        "I didn't plan on loving {topic} this much, yet here I am.",
        "When {topic} finally clicks after weeks of trying.",
        "Low-key the best part of my week is always {topic}.",
        "If you get {topic}, you already know why this hits.",
        "Nobody warned me how addictive {topic} gets once you start."
    ]

    private static let boldTopicHooks: [String] = [
        "Unpopular opinion: most people completely overcomplicate {topic}.",
        "Hot take — doing {topic} the boring way gets way better results.",
        "Stop listening to complicated {topic} advice and just do this.",
        "The biggest mistake people make with {topic} happens right here.",
        "Everyone chases shortcuts with {topic}, and that's why they stall.",
        "Controversial take: consistency in {topic} beats talent every single time.",
        "You don't need expensive gear to get good at {topic}.",
        "Most {topic} trends fade fast, but this actually holds up.",
        "Hard truth about {topic}: the basics still win.",
        "People overlook this one {topic} habit and wonder why nothing changes.",
        "Forget the hype — this is what actually matters in {topic}.",
        "If your {topic} feels stuck, you're probably skipping this step.",
        "Hot take: simple {topic} done well beats flashy every time.",
        "Nobody wants to hear it, but {topic} rewards patience over speed.",
        "The best {topic} upgrade costs nothing — it's just paying attention.",
        "Let's stop pretending {topic} has to be perfect to be worth posting."
    ]

    private static let quickTipTopicHooks: [String] = [
        "Quick {topic} tip that saved me a ton of trial and error.",
        "Here's the {topic} tweak I wish I knew months ago.",
        "Try this small change next time you're working on {topic}.",
        "A 10-second {topic} reminder worth bookmarking for later.",
        "If you're getting into {topic}, start right here.",
        "One simple {topic} adjustment that immediately feels smoother.",
        "Mini breakdown: why this {topic} detail makes such a big difference.",
        "Save this {topic} trick before you forget it tomorrow.",
        "The easiest way to level up your {topic} without starting over.",
        "Little {topic} lesson I learned the hard way so you don't have to.",
        "Watch closely — this one {topic} step carries the whole thing.",
        "Bookmark this for the next time {topic} feels harder than it should.",
        "Three things I focus on every single time with {topic}.",
        "Next time you do {topic}, pay attention to this exact moment.",
        "Simple {topic} habit that pays off way faster than you'd expect.",
        "Here's the exact {topic} workflow I keep coming back to."
    ]

    private static let povTopicHooks: [String] = [
        "POV: you finally locked in your {topic} routine.",
        "POV: you stopped overthinking {topic} and just hit record.",
        "POV: {topic} went way better than you planned today.",
        "POV: you found the {topic} rhythm that actually sticks.",
        "POV: it's just you, good energy, and {topic}.",
        "POV: you tried this {topic} idea once and never looked back.",
        "POV: you're watching {topic} come together in real time.",
        "POV: this is your sign to stop putting off {topic}.",
        "POV: you kept {topic} simple and it actually worked.",
        "POV: you're in your {topic} era and loving every minute of it.",
        "POV: you didn't expect {topic} to turn out this clean.",
        "POV: five minutes into {topic} and the whole mood shifts.",
        "POV: you finally stopped copying everyone else's {topic} style.",
        "POV: a quiet little {topic} win that made the whole day."
    ]

    private static let minimalTopicHooks: [String] = [
        "Just {topic} done right.",
        "In my {topic} era.",
        "Daily dose of {topic}.",
        "Pure {topic} energy today.",
        "Simple {topic}, real results.",
        "All about {topic} lately.",
        "Keeping {topic} clean and simple.",
        "Nothing beats good {topic}.",
        "Current obsession: {topic}.",
        "Built around {topic}.",
        "Today's {topic} check-in.",
        "Small {topic} wins add up.",
        "Locked in on {topic}.",
        "Quietly leveling up my {topic}.",
        "Just here for the {topic}.",
        "Less noise, more {topic}."
    ]

    // OCR / Speech-aware lead-ins (used when video has clear on-screen text or spoken words)
    private static let ocrLeadIns: [String] = [
        "\"{ocr}\" — and honestly it speaks for itself.",
        "Read that again: {ocr}.",
        "Still thinking about \"{ocr}\" after filming this.",
        "{ocr} — worth watching all the way through.",
        "Put \"{ocr}\" on screen because it needed to be said.",
        "Everything in this clip comes down to {ocr}.",
        "If \"{ocr}\" caught your eye, stay for the whole thing.",
        "Short reminder on {ocr}."
    ]

    private static let speechLeadIns: [String] = [
        "Had to say this out loud: {speech}.",
        "Talking through {topic} because too many people miss this.",
        "Quick storytime on {topic} — listen to the end.",
        "Sharing my honest thoughts on {topic} right here.",
        "Recorded this in one take because {topic} needed to be talked about.",
        "Just me breaking down {topic} in plain English."
    ]

    // MARK: - Generic Fallbacks (when no video topics & no keywords exist)

    private static let genericByStyle: [CaptionStyle: [String]] = [
        .punchyHook: [
            "Wait until the last few seconds of this one.",
            "I almost didn't post this, and now I'm glad I did.",
            "Give this ten seconds before you keep scrolling.",
            "This turned out way better than I expected.",
            "Some clips just deserve a second watch.",
            "You're going to want to see how this finishes.",
            "Honestly, this moment caught me completely off guard.",
            "Don't blink or you'll miss the best part."
        ],
        .question: [
            "Be honest — did you expect that ending?",
            "Would you have handled this the same way?",
            "What's the first thing you noticed in this clip?",
            "Am I the only one who replays moments like this?",
            "Rate how this turned out from 1 to 10.",
            "Which second of this clip is your favorite?",
            "Would you try this yourself or pass?",
            "Tell me I'm not the only one who felt this."
        ],
        .relatable: [
            "You know it's a good day when you catch a moment like this.",
            "No big script, just hitting record and keeping it real.",
            "Sometimes the unplanned clips end up being the best ones.",
            "I swear the best moments happen right when you stop trying too hard.",
            "Posting this before I talk myself out of it.",
            "Real life looks better without overthinking every second.",
            "Little moments like this make the whole week worth it.",
            "Keeping this one on my feed because the energy was unmatched."
        ],
        .boldOpinion: [
            "Hot take: keeping it real always beats over-edited perfection.",
            "Unpopular opinion: the simple clips always age better.",
            "Most people overthink posting when the real moment is already enough.",
            "You don't need a huge production to make something worth watching.",
            "Consistency beats waiting for the perfect shot every single time.",
            "Done and posted always wins over stuck in drafts.",
            "The best content happens when you stop trying to impress everyone.",
            "Real energy is impossible to fake, and people can tell immediately."
        ],
        .quickTip: [
            "Save this one so you can come back to it later.",
            "A quick reminder to slow down and notice the details.",
            "Small daily habits stack up faster than you think.",
            "Start before you feel ready — that's the whole secret.",
            "Keep the process simple enough that you actually enjoy it.",
            "Pay attention to the little details; they carry everything.",
            "One good shift in routine can change the whole week.",
            "Bookmark this for the next time you need a quick reset."
        ],
        .pov: [
            "POV: you finally stopped overthinking and hit post.",
            "POV: an ordinary day just turned into a core memory.",
            "POV: you caught the exact right moment on camera.",
            "POV: good energy, zero rush, just enjoying the process.",
            "POV: you kept it simple and it worked out better than planned.",
            "POV: this is the exact pause your feed needed today.",
            "POV: you trusted the process and it finally paid off.",
            "POV: no filter, no script, just the real version."
        ],
        .minimal: [
            "No notes, just this.",
            "Keeping it simple today.",
            "Good energy only.",
            "Right place, right second.",
            "Just glad I caught this.",
            "Short, clean, worth the replay.",
            "Today's highlight in one clip.",
            "Less noise, more real moments."
        ]
    ]

    // MARK: - Follow-up Lines & CTAs

    private static let topicFollowUps: [String] = [
        "Everything about {topic} just feels right when you keep it consistent.",
        "If {topic} is on your radar lately, this one's for you.",
        "Pairing {topic} with {topic2} is honestly undefeated.",
        "You can tell the difference immediately when {topic} is dialed in.",
        "No fluff here — just real {topic} from start to finish.",
        "I keep coming back to this {topic} approach because it actually delivers.",
        "Simple, practical, and easy to apply to your own {topic}.",
        "That's the whole vibe for {topic} this week.",
        "It's the small {topic} details that make people watch twice.",
        "Nothing fancy, just putting the work into {topic}.",
        "Honestly, {topic} never gets old when you enjoy the process.",
        "Drop your own {topic} tips below so everyone can learn."
    ]

    private static let ctas: [String] = [
        "Save this for later.",
        "Drop your take in the comments.",
        "Send this to someone who gets it.",
        "Follow for more like this.",
        "Tell me if you agree or disagree.",
        "Bookmark this before it disappears from your feed.",
        "Which part stood out most to you?",
        "Tag a friend who needs to see this.",
        "Let me know what you'd add.",
        "Watch it twice if you missed the detail.",
        "Turn sound on for the full context.",
        "Would you try this? Be honest.",
        "More breakdowns like this coming soon.",
        "Comment your favorite part below.",
        "Share this if it made you stop scrolling.",
        "What should I cover next?",
        "Save it now, thank yourself later.",
        "Leave a comment if you've been there too.",
        "Hit follow so you don't miss part two.",
        "Curious how everyone else does this."
    ]

    // MARK: - Emojis (Category-matched + General)

    private static let categoryEmojis: [VideoCategory: [[String]]] = [
        .fitness:    [["💪", "🔥"], ["🏋️", "⚡"], ["🔥", "💯"], ["⚡", "🎯"]],
        .food:       [["🍳", "🔥"], ["🤤", "✨"], ["🍽️", "👌"], ["😋", "🔥"]],
        .fashion:    [["👟", "✨"], ["🖤", "🔥"], ["🧥", "💫"], ["✨", "🤌"]],
        .beauty:     [["✨", "💄"], ["🌸", "💖"], ["💫", "🤍"], ["🪞", "✨"]],
        .tech:       [["💻", "⚡"], ["📱", "🔥"], ["⚙️", "✨"], ["🚀", "💡"]],
        .cars:       [["🏎️", "🔥"], ["🚗", "💨"], ["⚡", "🏁"], ["🔥", "👀"]],
        .travel:     [["✈️", "🌍"], ["🌅", "✨"], ["🗺️", "💫"], ["🌴", "☀️"]],
        .music:      [["🎵", "🔥"], ["🎧", "✨"], ["🎸", "⚡"], ["🎶", "💫"]],
        .business:   [["📈", "💡"], ["💼", "⚡"], ["🚀", "🎯"], ["🧠", "🔥"]],
        .motivation: [["🎯", "🔥"], ["⚡", "💯"], ["🧠", "✨"], ["🚀", "💪"]],
        .pets:       [["🐾", "🥹"], ["🐶", "❤️"], ["🐱", "✨"], ["💛", "🐾"]],
        .gaming:     [["🎮", "🔥"], ["🕹️", "⚡"], ["🏆", "💥"], ["👀", "🎮"]],
        .sports:     [["🏆", "🔥"], ["⚡", "💪"], ["🎯", "🔥"], ["🏟️", "⚡"]],
        .comedy:     [["😂", "💀"], ["😭", "👀"], ["🤣", "✨"], ["😅", "🔥"]],
        .art:        [["🎨", "✨"], ["🖌️", "💫"], ["📸", "🖤"], ["✨", "🎬"]],
        .nature:     [["🌿", "☀️"], ["🌲", "✨"], ["🌅", "🤍"], ["🍃", "💫"]],
        .education:  [["💡", "🧠"], ["📚", "✨"], ["🔎", "⚡"], ["✅", "💡"]],
        .lifestyle:  [["☕", "✨"], ["🤍", "☁️"], ["🌿", "💫"], ["☀️", "🫶"]],
        .general:    [["✨", "🔥"], ["👀", "✨"], ["💫", "🖤"], ["⚡", "🎯"], ["🫶", "✨"], ["🎬", "🔥"]]
    ]

    // MARK: - Rich Category-to-Niche Hashtag Map

    static let categoryHashtags: [VideoCategory: [String]] = [
        .fitness: [
            "gymtok", "fitnesstips", "workoutroutine", "gymmotivation", "strengthtraining",
            "fitnessjourney", "trainhard", "lifting", "gains", "gymrat", "fitcheck",
            "healthylifestyle", "homeworkout", "workoutmotivation", "exercise", "fitness",
            "bodybuilding", "gymworkout", "fitfam", "training"
        ],
        .food: [
            "foodtok", "easyrecipes", "foodie", "homecooking", "recipetok", "cookingathome",
            "foodlover", "tasty", "mealprep", "whatieatinaday", "homemade", "delicious",
            "kitchenhacks", "dinnerideas", "foodstagram", "chefmode", "cookingtips", "yum"
        ],
        .fashion: [
            "fashiontok", "ootd", "streetwear", "styleinspo", "outfitideas", "fitcheck",
            "fashionstyle", "mensfashion", "womensfashion", "wardrobe", "styletips",
            "thriftflip", "minimaliststyle", "fashioninspo", "dailyfit", "lookbook", "outfitoftheday"
        ],
        .beauty: [
            "beautytok", "skincareroutine", "makeuptutorial", "grwm", "glowup", "beautyhacks",
            "skincaretips", "haircare", "makeuplook", "everydaymakeup", "selfcare",
            "beautytips", "cleanbeauty", "glam", "skincare", "hairtok"
        ],
        .tech: [
            "techtok", "techreview", "gadgets", "setupwars", "desksetup", "productivity",
            "iphonetips", "technews", "coding", "developer", "aitools", "software",
            "techgadgets", "appleecosystem", "techlife", "smarttech", "apps"
        ],
        .cars: [
            "cartok", "carsofinstagram", "automotive", "carculture", "supercars", "carlovers",
            "carspotting", "jdm", "driving", "motorsport", "carenthusiast", "enginesound",
            "carlifestyle", "detailing", "modifiedcars", "carcommunity", "horsepower"
        ],
        .travel: [
            "traveltok", "wanderlust", "travelgram", "exploremore", "bucketlist", "traveltips",
            "vacationmode", "roadtrip", "hiddengems", "solotravel", "traveldiaries",
            "adventuretime", "worldtravel", "citybreaks", "travelguide", "getaway"
        ],
        .music: [
            "musictok", "newmusic", "musician", "musicproducer", "studiolife", "beatmaker",
            "liveperformance", "indiemusic", "vocals", "songwriting", "guitarist",
            "musiclovers", "recordingstudio", "sounddesign", "acoustic", "originalsong"
        ],
        .business: [
            "businesstips", "entrepreneur", "smallbusiness", "marketingtips", "sidehustle",
            "startuplife", "branding", "financialfreedom", "wealthbuilding", "founder",
            "businessmindset", "growthstrategy", "digitalmarketing", "ecommerce", "solopreneur", "ceo"
        ],
        .motivation: [
            "mindset", "discipline", "selfimprovement", "dailyhabits", "growthmindset",
            "consistency", "morningroutine", "focusmode", "levelup", "successmindset",
            "personalgrowth", "stayfocused", "keepgoing", "motivationdaily", "bettereveryday", "goals"
        ],
        .pets: [
            "pettok", "dogsoftiktok", "catsoftiktok", "petlovers", "cutepets", "doglife",
            "catlife", "puppylove", "furbaby", "petparents", "adorableanimals", "dogmom",
            "catlover", "animalvideo", "petsdaily", "goodboy"
        ],
        .gaming: [
            "gamingtok", "gamer", "gameplay", "pcgaming", "esports", "gamingcommunity",
            "gamingsetup", "consolegaming", "streamer", "clutch", "gamersoftiktok",
            "videogames", "gamingclips", "fpsgaming", "indiegames", "cozygaming"
        ],
        .sports: [
            "sportstok", "athlete", "highlights", "gameday", "trainingday", "sportsnews",
            "clutchmoments", "sportslife", "competition", "athletics", "teamwork",
            "sportshighlights", "grindtime", "prosports", "fitnessathlete", "playhard"
        ],
        .comedy: [
            "comedytok", "relatablehumor", "funnyvideos", "skit", "laughoutloud", "povcomedy",
            "humor", "dailycomedy", "relatablecontent", "funnymoments", "jokes",
            "comedyreels", "realhumor", "sarcasm", "memetok", "goodlaughs"
        ],
        .art: [
            "arttok", "artistsoninstagram", "creativeprocess", "artstudio", "painting",
            "illustration", "diyproject", "sketchbook", "filmmaking", "photography",
            "visualart", "artcommunity", "handcrafted", "creativelife", "behindthescenes", "maker"
        ],
        .nature: [
            "naturetok", "outdoors", "hikingadventures", "naturelovers", "wilderness",
            "scenicviews", "earthfocus", "campinglife", "trailviews", "sunrise",
            "plantlife", "peacefulnature", "outdoorlife", "mountainviews", "exploreoutdoors"
        ],
        .education: [
            "learntok", "didyouknow", "funfacts", "quicktips", "howto", "studywithme",
            "knowledge", "lifehacks", "explained", "curiosity", "dailyfacts",
            "learningeveryday", "smarttips", "educational", "tipsandtricks", "mindblown"
        ],
        .lifestyle: [
            "lifestyletok", "dayinmylife", "dailyvlog", "morningvibes", "cozylife",
            "routine", "aestheticvibes", "homeinspo", "wellness", "selfcaretips",
            "everydaylife", "simpleliving", "weekendvibes", "vloglife", "slowliving", "dailylife"
        ],
        .general: [
            "creator", "storytime", "realmoments", "dailyclip", "behindthescenes",
            "originalcontent", "pov", "relatable", "mustwatch", "watchthis",
            "dailypost", "newpost", "goodvibes", "moment", "shortform", "reallife"
        ]
    ]

    private static let talkingHeadHooks: [String] = [
        "Storytime: this genuinely happened to me last week.",
        "I need to talk about this because nobody else will.",
        "Okay, real talk for a second.",
        "Let me tell you what I wish someone told me sooner.",
        "This is your sign to hear me out until the end.",
        "I said what I said, and I stand by it.",
        "Hot take, and I'm not taking it back.",
        "Be honest, have you ever felt this way too?",
        "I was today years old when I realized this.",
        "Nobody prepared me for how true this would be.",
        "Stay with me, the ending makes it worth it.",
        "This is going to sound wild, but hear me out.",
        "Tell me I'm not the only one who thinks this.",
        "I've been holding this in for way too long.",
        "If this doesn't make sense yet, it will by the end.",
        "Let's be real, we all needed to hear this today."
    ]

    static let creatorHashtags: [String] = [
        "storytime", "realtalk", "tiktokcreator", "watchtilltheend", "relatable", "pov", "creatorsoftiktok",
        "honestthoughts", "storytimetiktok", "unpopularopinion", "talkingtiktok", "thoughtsoftheday",
        "letstalk", "hottake", "dailythoughts", "speakingfacts", "creatorlife", "lifelessons"
    ]

    /// Words that can never become a hashtag or topic, even when typed by the user.
    static func hardBanned(_ raw: String) -> Bool {
        let s = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["adult", "adults", "nude", "naked", "nsfw", "sexy", "explicit"].contains(s)
    }

    private static let discoveryTags: [String] = [
        "fyp", "foryou", "foryoupage", "explore", "trending", "viral", "discover",
        "trendingnow", "fypage", "explorepage", "recommended", "viralvideos", "tiktok", "blowthisup"
    ]

    // MARK: - Persistent Anti-Repeat Memory Keys

    private static let capKey = "uc.v22.recentCaptions"
    private static let hookKey = "uc.v22.recentHooks"
    private static let styleKey = "uc.v22.recentStyles"
    private static let tagKey = "uc.v22.recentTagSets"
    private static let lastCapKey = "uc.v22.lastCaption"
    private static let lastTagTokensKey = "uc.v22.lastTagTokens"

    /// The hook line used by the most recent caption (used to prefill the Hook Text overlay).
    private(set) static var lastHook = ""
    /// The style used by the most recent caption.
    private(set) static var lastStyle: CaptionStyle = .punchyHook

    struct Built {
        var caption: String
        var hook: String
        var style: CaptionStyle
        var hookID: String
        var tags: [String]
        var tagSignature: String
    }

    static func resetHistory() {
        let ud = UserDefaults.standard
        for k in [capKey, hookKey, styleKey, tagKey, lastCapKey, lastTagTokensKey] {
            ud.removeObject(forKey: k)
        }
        lastHook = ""
    }

    static func generate(keywords: String, analysis: VideoAnalysis? = nil) -> String {
        let userKws = parseKeywords(keywords)
        let prevCap = UserDefaults.standard.string(forKey: lastCapKey) ?? ""
        let prevTags = Set(UserDefaults.standard.stringArray(forKey: lastTagTokensKey) ?? [])

        var best = build(userKeywords: userKws, analysis: analysis, previousTags: prevTags)
        for _ in 0..<35 {
            if isFresh(best, previousCaption: prevCap, previousTags: prevTags) { break }
            best = build(userKeywords: userKws, analysis: analysis, previousTags: prevTags)
        }

        // Hard guarantee: never return the exact same caption twice in a row.
        if best.caption == prevCap {
            let otherStyles = CaptionStyle.allCases.filter { $0 != best.style }.shuffled()
            for altStyle in otherStyles {
                let candidate = build(userKeywords: userKws, analysis: analysis, forcedStyle: altStyle, previousTags: prevTags)
                if candidate.caption != prevCap {
                    best = candidate
                    break
                }
            }
        }

        remember(best)
        lastHook = best.hook
        lastStyle = best.style
        return best.caption
    }

    // MARK: - Build Candidate

    static func build(
        userKeywords: [String],
        analysis: VideoAnalysis?,
        forcedStyle: CaptionStyle? = nil,
        previousTags: Set<String> = []
    ) -> Built {
        let recentStyles = list(styleKey)
        let recentHooks = Set(list(hookKey))
        let category = analysis?.category ?? .general

        // Pick a fresh style (never repeating the immediately previous style unless forced).
        let style: CaptionStyle
        if let forced = forcedStyle {
            style = forced
        } else {
            let lastStyleRaw = recentStyles.first
            let freshStyles = CaptionStyle.allCases.filter { !recentStyles.contains($0.rawValue) }
            if let picked = freshStyles.randomElement() {
                style = picked
            } else {
                let notLast = CaptionStyle.allCases.filter { $0.rawValue != lastStyleRaw }
                style = notLast.randomElement() ?? CaptionStyle.allCases.randomElement() ?? .punchyHook
            }
        }

        // Merge user keywords (highest priority) + video-detected topics/keywords.
        var allTopics: [String] = []
        var seen = Set<String>()
        func addTopic(_ s: String) {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard clean.count >= 2, !seen.contains(clean) else { return }
            seen.insert(clean)
            allTopics.append(clean)
        }
        for k in userKeywords where !hardBanned(k) { addTopic(k) }
        if let a = analysis {
            for k in a.suggestedKeywords where !VideoAnalyzer.isBlocked(k) { addTopic(k) }
            for t in a.topics where !VideoAnalyzer.isBlocked(t) { addTopic(t) }
        }

        let primaryTopic: String? = allTopics.isEmpty ? nil : allTopics.prefix(min(5, allTopics.count)).randomElement()
        let secondaryTopic: String? = allTopics.filter { $0 != primaryTopic }.prefix(5).randomElement()
        let shortOCR: String? = analysis?.ocrLines
            .filter { $0.count >= 3 && $0.count <= 44 }
            .randomElement()
        let shortSpeech: String? = {
            guard let s = analysis?.spokenSnippet, s.count >= 12 else { return nil }
            let trimmed = String(s.prefix(64))
            if let sp = trimmed.lastIndex(of: " "), s.count > 64 {
                return String(trimmed[..<sp]).trimmingCharacters(in: CharacterSet(charactersIn: " .,:;!?"))
            }
            return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;!?"))
        }()

        // Build hook sentence according to chosen style & available video context.
        let (hookSentence, hookID) = pickHook(
            style: style,
            topic: primaryTopic,
            ocr: shortOCR,
            speech: shortSpeech,
            isTalkingHead: analysis?.isTalkingHead ?? false,
            recentHooks: recentHooks
        )

        // Optional follow-up line (skipped on .minimal and sometimes skipped for variety).
        var followUp: String? = nil
        if style != .minimal, let topic = primaryTopic, Int.random(in: 0...2) != 0 {
            let pool = topicFollowUps.filter { secondaryTopic != nil || !$0.contains("{topic2}") }
            if let tmpl = pool.randomElement() {
                var line = tmpl.replacingOccurrences(of: "{topic}", with: topic)
                if let t2 = secondaryTopic { line = line.replacingOccurrences(of: "{topic2}", with: t2) }
                followUp = capitalizeFirst(line)
            }
        }

        // Optional CTA (never on .minimal, sometimes omitted on .question / .pov so it doesn't feel formulaic).
        let includeCTA: Bool
        switch style {
        case .minimal: includeCTA = false
        case .question: includeCTA = Int.random(in: 0...2) == 0
        case .pov: includeCTA = Int.random(in: 0...1) == 0
        default: includeCTA = Int.random(in: 0...3) != 0
        }
        let cta = includeCTA ? ctas.randomElement() : nil

        // Emojis matched to detected category.
        let emojiPool = (categoryEmojis[category] ?? []) + (categoryEmojis[.general] ?? [["✨", "🔥"]])
        let emojis = emojiPool.randomElement() ?? ["✨", "🔥"]
        let e1 = emojis[0]
        let e2 = emojis.count > 1 ? emojis[1] : emojis[0]

        // Relevant, non-repeating hashtags (5-8 tags).
        let tags = makeHashtags(
            userKeywords: userKeywords,
            analysis: analysis,
            previousTags: previousTags
        )
        let tagLine = tags.joined(separator: " ")
        let tagSig = tags.sorted().joined(separator: " ")

        // Assemble with varied clean layouts.
        let useEmoji = Int.random(in: 0...4) != 0
        let decoratedHook = useEmoji && Int.random(in: 0...1) == 0 ? "\(hookSentence) \(e1)" : hookSentence
        var paragraphs: [String] = [decoratedHook]

        if let mid = followUp {
            if let c = cta {
                switch Int.random(in: 0...2) {
                case 0: paragraphs.append("\(mid)\n\(c)")
                case 1: paragraphs.append("\(mid) \(c)")
                default:
                    paragraphs.append(mid)
                    paragraphs.append(useEmoji ? "\(c) \(e2)" : c)
                }
            } else {
                paragraphs.append(useEmoji && Int.random(in: 0...1) == 0 ? "\(mid) \(e2)" : mid)
            }
        } else if let c = cta {
            paragraphs.append(useEmoji && Int.random(in: 0...1) == 0 ? "\(c) \(e2)" : c)
        }

        let textPart = paragraphs.joined(separator: Int.random(in: 0...2) == 0 ? "\n" : "\n\n")
        var body = "\(textPart)\n\n\(tagLine)"

        // Occasional casual all-lowercase look for sentence lines (never hashtags or quoted OCR).
        if shortOCR == nil, Int.random(in: 0...4) == 0 {
            body = body.components(separatedBy: "\n")
                .map { $0.hasPrefix("#") ? $0 : $0.lowercased() }
                .joined(separator: "\n")
        }

        let finalCaption = collapseSpaces(body).trimmingCharacters(in: .whitespacesAndNewlines)
        return Built(
            caption: finalCaption,
            hook: hookSentence,
            style: style,
            hookID: hookID,
            tags: tags,
            tagSignature: tagSig
        )
    }

    private static func pickHook(
        style: CaptionStyle,
        topic: String?,
        ocr: String?,
        speech: String?,
        isTalkingHead: Bool,
        recentHooks: Set<String>
    ) -> (sentence: String, id: String) {
        // Occasionally anchor directly on OCR text or speech when present (for non-minimal styles).
        if style != .minimal, let ocr = ocr, Int.random(in: 0...4) == 0 {
            let candidates = ocrLeadIns.enumerated().map { ("ocr-\($0.offset)", $0.element) }
            let pick = candidates.filter { !recentHooks.contains($0.0) }.randomElement() ?? candidates.randomElement() ?? ("fallback", "Watch this.")
            let line = capitalizeFirst(pick.1.replacingOccurrences(of: "{ocr}", with: ocr))
            return (line, pick.0)
        }
        if (style == .quickTip || style == .boldOpinion || style == .relatable),
           let speech = speech, let topic = topic, isTalkingHead, Int.random(in: 0...4) == 0 {
            let candidates = speechLeadIns.enumerated().map { ("speech-\($0.offset)", $0.element) }
            let pick = candidates.filter { !recentHooks.contains($0.0) }.randomElement() ?? candidates.randomElement() ?? ("fallback", "Watch this.")
            let line = capitalizeFirst(
                pick.1
                    .replacingOccurrences(of: "{speech}", with: speech)
                    .replacingOccurrences(of: "{topic}", with: topic)
            )
            return (line, pick.0)
        }

        if let topic = topic {
            let pool: [String]
            switch style {
            case .punchyHook: pool = punchyTopicHooks
            case .question:   pool = questionTopicHooks
            case .relatable:  pool = relatableTopicHooks
            case .boldOpinion: pool = boldTopicHooks
            case .quickTip:   pool = quickTipTopicHooks
            case .pov:        pool = povTopicHooks
            case .minimal:    pool = minimalTopicHooks
            }
            let indexed = pool.enumerated().map { ("\(style.rawValue)-t-\($0.offset)", $0.element) }
            let pick = indexed.filter { !recentHooks.contains($0.0) }.randomElement() ?? indexed.randomElement() ?? ("fallback", "Watch this.")
            let line = capitalizeFirst(pick.1.replacingOccurrences(of: "{topic}", with: topic))
            return (line, pick.0)
        } else {
            var pool = genericByStyle[style] ?? genericByStyle[.punchyHook] ?? ["Wait until the end."]
            if isTalkingHead, style != .minimal { pool += talkingHeadHooks }
            let indexed = pool.enumerated().map { ("\(style.rawValue)-g-\($0.offset)", $0.element) }
            let pick = indexed.filter { !recentHooks.contains($0.0) }.randomElement() ?? indexed.randomElement() ?? ("fallback", "Watch this.")
            return (capitalizeFirst(pick.1), pick.0)
        }
    }

    // MARK: - Relevant, Non-Repeating Hashtags (5-8 Tags)

    static func makeHashtags(
        userKeywords: [String],
        analysis: VideoAnalysis?,
        previousTags: Set<String> = []
    ) -> [String] {
        let want = Int.random(in: 5...8)
        let recentTagSets = Set(list(tagKey))
        let category = analysis?.category ?? .general

        // Build candidate buckets in priority order.
        var userBucket: [String] = []
        for kw in userKeywords where !hardBanned(kw) {
            let c = sanitizeTag(kw)
            if c.count >= 2 { userBucket.append("#" + c) }
        }

        var videoBucket: [String] = []
        if let a = analysis {
            for kw in (a.suggestedKeywords + a.topics) where !VideoAnalyzer.isBlocked(kw) {
                let c = sanitizeTag(kw)
                if c.count >= 3 { videoBucket.append("#" + c) }
            }
            if a.category != .general {
                let catTag = sanitizeTag(a.category.rawValue)
                if catTag.count >= 3 { videoBucket.append("#" + catTag) }
            }
        }
        videoBucket = uniqueOrdered(videoBucket)

        let talking = (analysis?.isTalkingHead ?? false) && category == .general
        let nicheBucket = ((talking ? creatorHashtags : nil) ?? categoryHashtags[category] ?? categoryHashtags[.general] ?? ["creator", "dailyclip"])
            .map { "#" + sanitizeTag($0) }
            .filter { $0.count >= 3 }
        let discBucket = discoveryTags.map { "#" + $0 }

        func sampleOnce() -> [String] {
            var chosen: [String] = []
            func add(_ tag: String) {
                guard !chosen.contains(tag), chosen.count < want else { return }
                let bare = String(tag.dropFirst())
                if hardBanned(bare) { return }
                if VideoAnalyzer.isBlocked(bare) && !userBucket.contains(tag) { return }
                chosen.append(tag)
            }

            // 1. User keywords (up to 3)
            for t in userBucket.shuffled().prefix(3) { add(t) }

            // 2. Video-detected topic tags (2 to 4, preferring ones not in the immediately previous set)
            let freshVideo = videoBucket.filter { !previousTags.contains($0) }.shuffled()
            let usedVideo = videoBucket.filter { previousTags.contains($0) }.shuffled()
            let videoQuota = min(want - 2, max(2, min(4, videoBucket.count)))
            for t in (freshVideo + usedVideo) where chosen.count < min(want - 1, userBucket.count + videoQuota) {
                add(t)
            }

            // 3. Category niche tags (fill most of the remaining slots, rotating away from previousTags)
            let freshNiche = nicheBucket.filter { !previousTags.contains($0) }.shuffled()
            let usedNiche = nicheBucket.filter { previousTags.contains($0) }.shuffled()
            let discoverySlots = Int.random(in: 1...2)
            let targetBeforeDiscovery = max(chosen.count, want - discoverySlots)
            for t in (freshNiche + usedNiche) where chosen.count < targetBeforeDiscovery {
                add(t)
            }

            // 4. 1-2 rotating discovery tags
            let freshDisc = discBucket.filter { !previousTags.contains($0) }.shuffled()
            let usedDisc = discBucket.filter { previousTags.contains($0) }.shuffled()
            for t in (freshDisc + usedDisc) where chosen.count < want {
                add(t)
            }

            // Fallback fill from general niche if still short
            if chosen.count < want {
                for t in (categoryHashtags[.general] ?? []).shuffled() where chosen.count < want {
                    add("#" + sanitizeTag(t))
                }
            }
            return chosen.shuffled()
        }

        var best = sampleOnce()
        for _ in 0..<15 {
            let sig = best.sorted().joined(separator: " ")
            let overlap = jaccard(Set(best), previousTags)
            if !recentTagSets.contains(sig) && (previousTags.isEmpty || overlap < 0.65) {
                break
            }
            best = sampleOnce()
        }
        return best
    }

    private static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        guard union > 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(union)
    }

    private static func uniqueOrdered(_ items: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for i in items where !seen.contains(i) {
            seen.insert(i)
            out.append(i)
        }
        return out
    }

    private static func sanitizeTag(_ raw: String) -> String {
        let kept = raw.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String(String.UnicodeScalarView(kept)).prefix(24))
    }

    private static func capitalizeFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return String(f).uppercased() + s.dropFirst()
    }

    private static func collapseSpaces(_ s: String) -> String {
        s.components(separatedBy: "\n").map { line in
            line.replacingOccurrences(of: "  ", with: " ")
                .replacingOccurrences(of: "  ", with: " ")
                .trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }

    // MARK: - Anti-Repeat Memory

    private static func isFresh(_ b: Built, previousCaption: String, previousTags: Set<String>) -> Bool {
        if b.caption == previousCaption { return false }
        if list(capKey).contains(b.caption) { return false }
        if list(hookKey).contains(b.hookID) { return false }
        if list(tagKey).contains(b.tagSignature) { return false }
        if !previousTags.isEmpty && jaccard(Set(b.tags), previousTags) >= 0.70 { return false }
        return true
    }

    private static func remember(_ b: Built) {
        rememberValue(b.caption, key: capKey, limit: 40)
        rememberValue(b.hookID, key: hookKey, limit: 35)
        rememberValue(b.style.rawValue, key: styleKey, limit: 4)
        rememberValue(b.tagSignature, key: tagKey, limit: 20)
        UserDefaults.standard.set(b.caption, forKey: lastCapKey)
        UserDefaults.standard.set(b.tags, forKey: lastTagTokensKey)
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
