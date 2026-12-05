import Foundation

/// A searchable, categorised set of emoji for the Stamp tool. Emoji are drawn by the system font, so nothing is bundled but this table.
public enum EmojiCatalog {
    public enum Category: String, CaseIterable, Sendable, Identifiable {
        case marks, smileys, gestures, people, animals, food, activities, travel, objects, symbols
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .marks: "Marks"
            case .smileys: "Smileys"
            case .gestures: "Hands"
            case .people: "People"
            case .animals: "Nature"
            case .food: "Food"
            case .activities: "Activities"
            case .travel: "Travel"
            case .objects: "Objects"
            case .symbols: "Symbols"
            }
        }
        /// One emoji that stands for the category in a tab strip.
        public var icon: String {
            switch self {
            case .marks: "✅"
            case .smileys: "😀"
            case .gestures: "👍"
            case .people: "🧑"
            case .animals: "🐶"
            case .food: "🍕"
            case .activities: "⚽️"
            case .travel: "🚗"
            case .objects: "💡"
            case .symbols: "❤️"
            }
        }
    }

    public struct Entry: Sendable, Identifiable, Hashable {
        public let emoji: String
        public let name: String
        public let keywords: String
        public let category: Category
        /// True when a skin tone can be applied.
        public let takesTone: Bool
        public var id: String { emoji }
    }

    public enum SkinTone: String, CaseIterable, Sendable {
        case none, light, mediumLight, medium, mediumDark, dark
        public var title: String {
            switch self {
            case .none: "Default"
            case .light: "Light"
            case .mediumLight: "Medium light"
            case .medium: "Medium"
            case .mediumDark: "Medium dark"
            case .dark: "Dark"
            }
        }
        fileprivate var modifier: String? {
            switch self {
            case .none: nil
            case .light: "\u{1F3FB}"
            case .mediumLight: "\u{1F3FC}"
            case .medium: "\u{1F3FD}"
            case .mediumDark: "\u{1F3FE}"
            case .dark: "\u{1F3FF}"
            }
        }
    }

    /// The emoji with `tone` applied (only for entries that take one).
    public static func applying(_ tone: SkinTone, to entry: Entry) -> String {
        guard entry.takesTone, let modifier = tone.modifier else { return entry.emoji }
        let base = entry.emoji.replacingOccurrences(of: "\u{FE0F}", with: "")
        guard let first = base.unicodeScalars.first else { return entry.emoji }
        return String(first) + modifier + String(String.UnicodeScalarView(base.unicodeScalars.dropFirst()))
    }

    /// Everything, in category order. Built once on first use.
    public static let all: [Entry] = {
        var result: [Entry] = []
        for (category, block) in blocks {
            for line in block.split(separator: "\n") {
                let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 2, let emoji = parts.first?.trimmingCharacters(in: .whitespaces), !emoji.isEmpty else { continue }
                var name = parts[1].trimmingCharacters(in: .whitespaces)
                var tone = false
                if name.hasSuffix("+") { tone = true; name.removeLast() }
                result.append(Entry(emoji: emoji, name: name, keywords: parts.count > 2 ? parts[2] : "", category: category, takesTone: tone))
            }
        }
        return result
    }()

    public static func entries(in category: Category) -> [Entry] { all.filter { $0.category == category } }

    /// The first `count` entries of the quick row (the handiest marks and reactions).
    public static func quick(count: Int) -> [Entry] {
        let byEmoji = Dictionary(all.map { ($0.emoji, $0) }, uniquingKeysWith: { first, _ in first })
        return quickOrder.prefix(max(count, 0)).compactMap { byEmoji[$0] }
    }

    public static func entry(for emoji: String) -> Entry? { all.first { $0.emoji == emoji } }

    private struct Indexed { let entry: Entry; let name: String; let words: [String]; let keywords: String }
    private static let index: [Indexed] = all.map {
        let name = fold($0.name)
        return Indexed(entry: $0, name: name, words: name.split(separator: " ").map(String.init), keywords: fold($0.keywords))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Entries matching `query`, best first: name starts with it, then a word of the name does, then the name or a keyword contains it.
    /// Several words must all match. An empty query returns nothing.
    public static func search(_ query: String, limit: Int = 200) -> [Entry] {
        let terms = fold(query).split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        guard !terms.isEmpty else { return [] }
        var scored: [(score: Int, order: Int, entry: Entry)] = []
        for (order, item) in index.enumerated() {
            var total = 0
            for term in terms {
                if item.name.hasPrefix(term) { total += 4 }
                else if item.words.contains(where: { $0.hasPrefix(term) }) { total += 3 }
                else if item.name.contains(term) { total += 2 }
                else if item.keywords.contains(term) { total += 1 }
                else { total = 0; break }
            }
            if total > 0 { scored.append((total, order, item.entry)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return scored.prefix(limit).map(\.entry)
    }

    private static let quickOrder = ["✅", "❌", "⚠️", "❓", "❗", "👍", "👎", "⭐", "❤️", "🔥", "🎉", "💡", "👀", "🐛", "🔒", "🚀", "📌", "👉", "👆", "😀", "🤔", "😱", "💯", "🙏"]

    // One entry per line: emoji | name (a trailing + takes a skin tone) | extra search words.
    private static let blocks: [(Category, String)] = [
        (.marks, """
        ✅|check mark|done yes ok correct tick
        ❌|cross mark|no wrong error delete
        ⚠️|warning|caution alert careful
        ❓|question mark|help what
        ❗|exclamation mark|important alert
        ‼️|double exclamation|important
        ⁉️|exclamation question|what
        🚫|prohibited|forbidden stop no
        ⛔|no entry|stop block
        🛑|stop sign|halt
        ✔️|heavy check mark|tick ok
        ✖️|multiply|cross close
        ➕|plus|add
        ➖|minus|remove subtract
        🔴|red circle|dot record
        🟢|green circle|dot ok
        🟡|yellow circle|dot
        🔵|blue circle|dot
        🟣|purple circle|dot
        🟠|orange circle|dot
        ⭕|hollow red circle|ring
        🔺|red triangle up|pointer
        🔻|red triangle down|pointer
        📍|round pushpin|location place here
        📌|pushpin|pin note
        🔖|bookmark|tag save
        🏁|chequered flag|finish done
        🚩|triangular flag|flag mark
        🎯|direct hit|target goal bullseye
        🔍|magnifying glass left|search zoom find
        🔎|magnifying glass right|search zoom find
        💬|speech balloon|comment chat say
        💭|thought balloon|think idea
        🗨️|left speech bubble|comment
        ➡️|right arrow|next direction
        ⬅️|left arrow|back direction
        ⬆️|up arrow|up direction
        ⬇️|down arrow|down direction
        ↗️|up right arrow|direction
        ↘️|down right arrow|direction
        ↩️|return arrow|undo back
        🔄|counterclockwise arrows|refresh reload sync
        🔁|repeat|loop
        """),
        (.smileys, """
        😀|grinning face|happy smile
        😃|grinning face big eyes|happy smile
        😄|grinning face smiling eyes|happy smile
        😁|beaming face|grin happy
        😆|grinning squinting face|laugh happy
        😅|grinning face with sweat|relief phew
        🤣|rolling on the floor laughing|lol funny
        😂|face with tears of joy|lol funny laugh
        🙂|slightly smiling face|smile
        🙃|upside down face|silly irony
        😉|winking face|wink
        😊|smiling face with smiling eyes|blush happy
        😇|smiling face with halo|angel innocent
        🥰|smiling face with hearts|love adore
        😍|smiling face with heart eyes|love
        🤩|star struck|wow amazing
        😘|face blowing a kiss|kiss love
        😋|face savoring food|yum tasty
        😛|face with tongue|silly playful
        😜|winking face with tongue|silly joke
        🤪|zany face|crazy silly
        🤗|hugging face|hug
        🤔|thinking face|hmm consider question
        🤨|face with raised eyebrow|doubt suspicious
        😐|neutral face|meh
        😑|expressionless face|blank
        😶|face without mouth|silent
        🙄|face with rolling eyes|annoyed whatever
        😏|smirking face|smug
        😣|persevering face|struggle
        😥|sad but relieved face|disappointed
        😮|face with open mouth|surprised wow
        🤐|zipper mouth face|secret quiet
        😯|hushed face|surprised
        😪|sleepy face|tired
        😴|sleeping face|zzz tired
        😌|relieved face|calm
        😎|smiling face with sunglasses|cool
        🤓|nerd face|geek
        🧐|face with monocle|inspect look
        😕|confused face|puzzled
        😟|worried face|concern
        🙁|slightly frowning face|sad
        😮‍💨|face exhaling|sigh relief
        😲|astonished face|shock
        😳|flushed face|embarrassed
        🥺|pleading face|please puppy
        😢|crying face|sad tear
        😭|loudly crying face|sob sad
        😱|face screaming in fear|shock scared omg
        😖|confounded face|frustrated
        😞|disappointed face|sad
        😓|downcast face with sweat|stress
        😩|weary face|tired
        😤|face with steam from nose|angry frustrated
        😡|enraged face|angry mad
        😠|angry face|mad
        🤬|face with symbols on mouth|swear curse
        🤯|exploding head|mind blown
        🥳|partying face|celebrate party
        🥵|hot face|heat
        🥶|cold face|freezing
        🤢|nauseated face|sick
        🤮|face vomiting|sick
        🤧|sneezing face|cold sick
        😷|face with medical mask|sick
        🤒|face with thermometer|ill sick
        🤡|clown face|joke
        👻|ghost|spooky boo
        💀|skull|dead danger
        🤖|robot|bot ai machine
        👽|alien|ufo
        💩|pile of poo|poop
        😈|smiling face with horns|devil
        🙈|see no evil monkey|hide shy
        🙉|hear no evil monkey|ignore
        🙊|speak no evil monkey|secret
        """),
        (.gestures, """
        👍|thumbs up+|like approve yes good
        👎|thumbs down+|dislike no bad
        👌|ok hand+|perfect fine
        ✌️|victory hand+|peace
        🤞|crossed fingers+|luck hope
        🤟|love you gesture+|rock
        🤘|sign of the horns+|rock metal
        🤙|call me hand+|phone
        👈|backhand index pointing left+|point left
        👉|backhand index pointing right+|point right next
        👆|backhand index pointing up+|point up
        👇|backhand index pointing down+|point down
        ☝️|index pointing up+|one point
        ✋|raised hand+|stop high five
        🤚|raised back of hand+|stop
        🖐️|hand with fingers splayed+|stop
        🖖|vulcan salute+|spock
        👋|waving hand+|hello bye wave
        👏|clapping hands+|applause bravo
        🙌|raising hands+|celebrate hooray
        👐|open hands+|hug
        🤲|palms up together+|pray
        🙏|folded hands+|please thanks pray
        🤝|handshake|deal agree
        ✍️|writing hand+|write sign
        💪|flexed biceps+|strong muscle
        🦾|mechanical arm|robot strong
        👊|oncoming fist+|punch
        ✊|raised fist+|power
        🤛|left facing fist+|fist bump
        🤜|right facing fist+|fist bump
        👀|eyes|look watch see
        👁️|eye|see look
        👂|ear+|listen hear
        👃|nose+|smell
        👄|mouth|lips speak
        🧠|brain|think smart
        🫶|heart hands+|love
        """),
        (.people, """
        🧑|person+|human
        👤|bust in silhouette|user profile
        👥|busts in silhouette|users group team
        👨‍💻|man technologist+|developer coder
        👩‍💻|woman technologist+|developer coder
        🧑‍💻|technologist+|developer coder
        🧑‍🎨|artist+|design
        🧑‍🔧|mechanic+|fix
        🧑‍🏫|teacher+|school
        🧑‍⚕️|health worker+|doctor
        🦸|superhero+|hero
        🧙|mage+|wizard
        🕵️|detective+|spy
        💁|person tipping hand+|info
        🙋|person raising hand+|question hand
        🤷|person shrugging+|dunno
        🤦|person facepalming+|facepalm
        🙇|person bowing+|sorry
        🏃|person running+|run
        🚶|person walking+|walk
        """),
        (.animals, """
        🐶|dog face|pet puppy
        🐱|cat face|pet kitten
        🐭|mouse face|animal
        🐹|hamster|pet
        🐰|rabbit face|bunny
        🦊|fox|animal
        🐻|bear|animal
        🐼|panda|animal
        🐨|koala|animal
        🐯|tiger face|animal
        🦁|lion|animal
        🐮|cow face|animal
        🐷|pig face|animal
        🐸|frog|animal
        🐵|monkey face|animal
        🐔|chicken|animal
        🐧|penguin|animal
        🐦|bird|animal
        🦅|eagle|bird
        🦉|owl|bird wise
        🐝|honeybee|bee insect
        🐛|bug|insect caterpillar defect
        🦋|butterfly|insect
        🐌|snail|slow
        🐞|lady beetle|ladybug bug
        🐜|ant|insect
        🕷️|spider|insect
        🐢|turtle|slow
        🐍|snake|reptile
        🐙|octopus|sea
        🐬|dolphin|sea
        🐳|spouting whale|sea
        🦈|shark|sea
        🐘|elephant|animal
        🦄|unicorn|magic
        🐉|dragon|myth
        🌵|cactus|plant
        🌲|evergreen tree|plant
        🌳|deciduous tree|plant
        🌴|palm tree|plant
        🌱|seedling|plant grow
        🍀|four leaf clover|luck
        🌸|cherry blossom|flower
        🌹|rose|flower
        🌻|sunflower|flower
        🌈|rainbow|weather
        ☀️|sun|weather
        🌙|crescent moon|night
        ⭐|star|favorite rating
        🌟|glowing star|sparkle
        ✨|sparkles|new magic shine
        ⚡|high voltage|bolt fast power
        🔥|fire|hot trending lit
        💧|droplet|water
        🌊|water wave|sea
        ❄️|snowflake|cold winter
        ☁️|cloud|weather
        🌧️|cloud with rain|weather
        """),
        (.food, """
        🍎|red apple|fruit
        🍊|tangerine|fruit orange
        🍋|lemon|fruit
        🍌|banana|fruit
        🍉|watermelon|fruit
        🍇|grapes|fruit
        🍓|strawberry|fruit
        🍒|cherries|fruit
        🍑|peach|fruit
        🥭|mango|fruit
        🍍|pineapple|fruit
        🥥|coconut|fruit
        🥑|avocado|fruit
        🍅|tomato|vegetable
        🥕|carrot|vegetable
        🌽|ear of corn|vegetable
        🌶️|hot pepper|spicy chili
        🥦|broccoli|vegetable
        🍞|bread|food
        🥐|croissant|food
        🧀|cheese wedge|food
        🍳|cooking|egg fry
        🥓|bacon|food
        🍔|hamburger|burger food
        🍟|french fries|food
        🍕|pizza|food
        🌭|hot dog|food
        🌮|taco|food
        🌯|burrito|food
        🍜|steaming bowl|noodles ramen
        🍝|spaghetti|pasta
        🍣|sushi|food
        🍤|fried shrimp|food
        🍦|soft ice cream|dessert
        🍩|doughnut|dessert donut
        🍪|cookie|dessert
        🎂|birthday cake|dessert party
        🍰|shortcake|dessert
        🍫|chocolate bar|dessert
        🍬|candy|sweet
        🍿|popcorn|movie snack
        ☕|hot beverage|coffee tea
        🍵|teacup|tea
        🍺|beer mug|drink
        🍷|wine glass|drink
        🥂|clinking glasses|cheers celebrate
        🍾|bottle with popping cork|celebrate
        🥤|cup with straw|drink
        """),
        (.activities, """
        ⚽|soccer ball|football sport
        🏀|basketball|sport
        🏈|american football|sport
        ⚾|baseball|sport
        🎾|tennis|sport
        🏐|volleyball|sport
        🏓|ping pong|sport
        🥊|boxing glove|sport
        🎱|pool 8 ball|billiards
        🎳|bowling|sport
        ⛳|flag in hole|golf
        🏆|trophy|win award prize
        🥇|first place medal|gold win
        🥈|second place medal|silver
        🥉|third place medal|bronze
        🏅|sports medal|award
        🎖️|military medal|award
        🎫|ticket|event
        🎮|video game|controller play
        🕹️|joystick|game
        🎲|game die|dice random
        🧩|puzzle piece|jigsaw
        ♟️|chess pawn|strategy
        🎨|artist palette|paint design
        🎭|performing arts|theatre
        🎬|clapper board|movie film
        🎤|microphone|sing
        🎧|headphone|music
        🎸|guitar|music
        🎹|musical keyboard|music piano
        🥁|drum|music
        🎺|trumpet|music
        🎉|party popper|celebrate congratulations tada
        🎊|confetti ball|celebrate
        🎈|balloon|party
        🎁|wrapped gift|present
        🎀|ribbon|bow
        🪄|magic wand|magic
        """),
        (.travel, """
        🚗|automobile|car drive
        🚕|taxi|car
        🚌|bus|transport
        🚎|trolleybus|transport
        🏎️|racing car|fast
        🚓|police car|police
        🚑|ambulance|emergency
        🚒|fire engine|emergency
        🚚|delivery truck|ship
        🚜|tractor|farm
        🚲|bicycle|bike
        🛵|motor scooter|scooter
        🏍️|motorcycle|bike
        🚂|locomotive|train
        🚆|train|rail
        🚇|metro|subway
        ✈️|airplane|flight plane
        🛫|airplane departure|takeoff
        🛬|airplane arrival|landing
        🚁|helicopter|fly
        🚀|rocket|launch ship fast startup
        🛸|flying saucer|ufo
        ⛵|sailboat|boat
        🚢|ship|boat
        ⚓|anchor|ship
        🚦|vertical traffic light|signal
        🚧|construction|work in progress
        ⛽|fuel pump|gas
        🗺️|world map|travel
        🧭|compass|direction
        🏠|house|home
        🏢|office building|work
        🏥|hospital|health
        🏦|bank|money
        🏫|school|education
        🏭|factory|industry
        🗽|statue of liberty|new york
        🗼|tokyo tower|landmark
        ⛰️|mountain|nature
        🌋|volcano|nature
        🏖️|beach with umbrella|holiday
        🌍|globe showing europe africa|world earth
        🌎|globe showing americas|world earth
        🌏|globe showing asia australia|world earth
        """),
        (.objects, """
        💡|light bulb|idea tip
        🔦|flashlight|light
        🕯️|candle|light
        🔌|electric plug|power
        🔋|battery|power
        💻|laptop|computer
        🖥️|desktop computer|computer screen
        ⌨️|keyboard|type
        🖱️|computer mouse|click
        🖨️|printer|print
        📱|mobile phone|phone
        ☎️|telephone|phone
        📞|telephone receiver|call
        📷|camera|photo
        📸|camera with flash|photo
        📹|video camera|record
        🎥|movie camera|film
        📺|television|tv
        📻|radio|audio
        ⏰|alarm clock|time
        ⏱️|stopwatch|time
        ⏳|hourglass not done|wait loading
        ⌛|hourglass done|time
        📅|calendar|date
        📆|tear off calendar|date
        📈|chart increasing|growth up trend
        📉|chart decreasing|down trend
        📊|bar chart|stats
        📋|clipboard|list
        📁|file folder|directory
        📂|open file folder|directory
        🗂️|card index dividers|files
        📄|page facing up|document
        📃|page with curl|document
        📝|memo|note write edit
        ✏️|pencil|write edit
        🖊️|pen|write
        🖋️|fountain pen|write
        🖌️|paintbrush|paint
        🖍️|crayon|draw
        📎|paperclip|attach
        🖇️|linked paperclips|attach
        ✂️|scissors|cut
        📏|straight ruler|measure
        📐|triangular ruler|measure
        🔗|link|chain url
        📧|email|mail message
        ✉️|envelope|mail letter
        📦|package|box delivery
        📬|open mailbox|mail
        📢|loudspeaker|announce
        📣|megaphone|announce
        🔔|bell|notification alert
        🔕|bell with slash|mute silent
        🔒|locked|secure private lock
        🔓|unlocked|open
        🔑|key|password access
        🗝️|old key|access
        🔨|hammer|build fix
        🛠️|hammer and wrench|tools fix settings
        🔧|wrench|tool fix
        🔩|nut and bolt|hardware
        ⚙️|gear|settings cog
        🧰|toolbox|tools
        🧪|test tube|experiment test
        🧬|dna|science
        🔬|microscope|science
        🔭|telescope|science
        💊|pill|medicine
        💉|syringe|medicine
        🩹|adhesive bandage|fix patch
        💰|money bag|cash
        💵|dollar banknote|cash
        💳|credit card|payment
        💎|gem stone|diamond
        🏷️|label|tag price
        🛒|shopping cart|buy
        🧹|broom|clean
        🗑️|wastebasket|trash delete
        🧯|fire extinguisher|safety
        🛡️|shield|protect security
        🧲|magnet|attract
        📚|books|read library
        📖|open book|read
        📰|newspaper|news
        🪲|beetle|bug
        """),
        (.symbols, """
        ❤️|red heart|love like
        🧡|orange heart|love
        💛|yellow heart|love
        💚|green heart|love
        💙|blue heart|love
        💜|purple heart|love
        🖤|black heart|love
        🤍|white heart|love
        💔|broken heart|sad
        💕|two hearts|love
        💖|sparkling heart|love
        💯|hundred points|perfect score
        💢|anger symbol|mad
        💥|collision|boom bang
        💫|dizzy|star
        💦|sweat droplets|water
        💨|dashing away|fast wind
        💤|zzz|sleep
        🆗|ok button|fine
        🆕|new button|new
        🆓|free button|free
        🆒|cool button|cool
        🔝|top arrow|top
        🔜|soon arrow|soon
        ♻️|recycling symbol|recycle
        ✳️|eight spoked asterisk|star
        ❇️|sparkle|new
        ©️|copyright|legal
        ®️|registered|legal
        ™️|trade mark|legal
        #️⃣|keycap number sign|hash
        1️⃣|keycap 1|one number
        2️⃣|keycap 2|two number
        3️⃣|keycap 3|three number
        4️⃣|keycap 4|four number
        5️⃣|keycap 5|five number
        🔟|keycap 10|ten number
        🔠|input latin uppercase|letters
        🔢|input numbers|numbers
        ☑️|check box with check|done todo
        🔘|radio button|option
        🔲|black square button|box
        🔳|white square button|box
        ▶️|play button|start
        ⏸️|pause button|wait
        ⏹️|stop button|end
        ⏺️|record button|rec
        ⏩|fast forward|skip
        ⏪|rewind|back
        🔀|shuffle|random
        ➰|curly loop|loop
        〰️|wavy dash|wave
        ♾️|infinity|forever
        ☢️|radioactive|danger
        ☣️|biohazard|danger
        ⚛️|atom symbol|science
        ☮️|peace symbol|peace
        ♥️|heart suit|card
        ♠️|spade suit|card
        ♦️|diamond suit|card
        ♣️|club suit|card
        """),
    ]
}
