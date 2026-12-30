import Foundation

/// All the funny text in one place (popups, bubbles, banners). Keep it dry and quick: short lines, no explaining the joke.
/// Edit freely; systems pick randomly from these lists.
enum Lines {
    static func pick(_ list: [String], _ rng: inout Rng) -> String { list.isEmpty ? "" : list[rng.int(list.count)] }

    // MARK: Goofing around
    static let slap = ["SLAP", "BONK", "WHAP", "💀", "bro got cooked"]
    static let teamSlap = ["-500 AURA", "FRIENDLY FIRE", "betrayal 😭", "HR will hear about this", "unprovoked", "it was personal"]
    static let customerSlapped = ["SIR??", "I'M A CUSTOMER", "lawsuit incoming", "-1 star", "assault & pepperoni"]
    static let yeet = ["YEET", "SENT", "frequent flyer", "BYE 👋", "airborne", "gone. reduced to atoms."]
    static let yeetOut = ["EJECTED", "TAKING OUT THE TRASH", "and STAY out", "banned for life", "BYE FELICIA"]
    static let slip = ["-1000 AURA", "WET FLOOR, BRO", "ankles: deleted", "MAN DOWN", "🧼💨", "the floor won"]
    static let tackle = ["TACKLED", "CAUGHT IN 4K", "NOT TODAY", "SIT DOWN", "mall cop energy"]
    static let flop = ["*flops*", "dramatic.", "oscar worthy"]
    static let laugh = ["HAHAHA", "💀💀💀", "LMAOOO", "crying rn"]
    static let auraFarm = ["+1000 AURA", "aura farming", "unbothered.", "main character"]
    static let flex = ["💪", "do you even lift", "certified gym rat", "LIGHTWEIGHT BABY"]
    static let sixSeven = ["6 7", "SIX SEVENNN", "🖐️ 6 7 🖐️"]
    static let griddy = ["hitting the griddy", "🕺", "on the clock btw"]
    static let escape = ["BREAKS FREE", "nah", "unhand me", "wriggle wriggle"]
    static let eat = ["ate the profits", "employee discount", "*BURP*", "quality control", "for science"]

    // MARK: Kitchen
    static let turbo = ["LET HIM COOK 🔥", "HE'S COOKING", "chef mode: ON", "gordon who?"]
    static let burnt = ["WHO LET BRO COOK", "charcoal edition", "extra crispy", "well done. too well."]
    static let fire = ["THE OVEN IS ON FIRE", "this is fine 🔥", "everything is fine", "🔥🔥🔥"]
    static let fireOut = ["fire's out", "crisis averted", "firefighter era"]

    // MARK: Front of house
    static let yell = ["MA'AM.", "SIR THIS IS A PIZZA SHOP", "NEXT!", "CALM. DOWN.", "please hold"]
    static let happy = ["fire 🔥", "W pizza", "10/10", "chef's kiss", "bussin", "ate.", "this slaps", "no notes"]
    static let impatient = ["bro what is taking so long", "I'm starving 😭", "ain't no way", "😤", "tick tock", "L service"]
    static let angryLeave = ["I'M LEAVING", "one star.", "never coming back", "L restaurant", "worst. pizza. ever."]
    static let noSeat = ["where am I supposed to sit", "it's sticky 🤢", "this table is CRUSTY"]
    static let gymBro = ["6 large. leg day.", "bro I'm bulking", "protein pizza?", "carbs are a lifestyle"]
    static let streamer = ["chat is this real", "CHAT LOOK", "we're live 📱", "this is going viral", "content."]
    static let viral = ["WENT VIRAL", "+ clout", "CHAT GOING CRAZY"]

    // MARK: Troublemakers
    static let complainer = ["I WANT TO SPEAK TO THE MANAGER", "I'll be leaving a REVIEW", "do you know who I am",
                             "this is UNACCEPTABLE", "I've been waiting 45 SECONDS", "I'm calling corporate"]
    static let complainerLeave = ["I'm calling corporate 😤", "one star. ONE.", "you'll hear from my lawyer"]
    static let thief = ["yoink", "free pizza 🏃", "five finger discount", "don't mind me"]
    static let thiefCaught = ["CAUGHT IN 4K", "drop it", "not on my watch", "nice try"]
    static let dash = ["DINE AND DASH!", "he's running!!", "STOP HIM", "no tip either??"]
    static let fight = ["FIGHT FIGHT FIGHT", "he cut the line!!", "square up", "hold my pizza"]

    // MARK: Goblins
    static let goblinStart = ["IT'S GOBLIN TIME", "⚠️ GOBLIN TIME ⚠️", "THEY'RE IN THE VENTS"]
    static let goblin = ["hehehe", "MINE", "pizza pizza pizza", "skrrt", "*goblin noises*", "snack time"]
    static let goblinBonk = ["BONK", "goblin down", "back to the vents", "+1 goblin", "go home"]
    static let goblinEnd = ["goblins retreated", "the vents are quiet... for now"]

    // MARK: Inspector
    static let inspectorArrive = ["HEALTH INSPECTOR. ACT NORMAL.", "INSPECTOR INCOMING", "everybody act natural"]
    static let inspector = ["hmm.", "*writes something*", "is that... slime?", "interesting.", "*clicks pen*"]
    static let inspectorPass = ["A+ RATING ✨", "spotless. suspicious, but spotless."]
    static let inspectorFail = ["C MINUS", "see you soon. very soon.", "*writes for a long time*"]
    static let inspectorSlapped = ["YOU SLAPPED THE INSPECTOR 💀", "that's going in the report"]

    // MARK: Manager, hires, add-ons
    static let manager = ["CHOP CHOP", "let's go people", "is that a smile? work faster", "time is money",
                          "I'm watching you", "who's on break?? nobody's on break"]
    static let managerToSlacker = ["GET BACK TO WORK", "are we dancing on the clock??", "that's coming out of your check"]
    static let managerSlapped = ["YOU SLAPPED THE MANAGER", "that's a write-up", "HR will hear about this. I AM HR."]
    static let managerToComplainer = ["I'm the manager.", "ma'am, I'm the manager.", "how can I help?"]
    static let complainerMeetsManager = ["...oh.", "finally.", "I'd like a refund AND an apology"]
    static let hire = ["NEW HIRE", "fresh meat", "welcome to the team", "they look nervous"]
    static let boba = ["boba time", "extra pearls", "brain freeze"]
    static let skates = ["NEW SHOES", "ZOOM", "speed demon unlocked", "can't stop won't stop"]
    static let expansion = ["WE'RE EXPANDING", "BIGGER SHOP", "the business is BOOMING"]

    // MARK: Day flow
    static func dayIntro(_ day: Int) -> String {
        switch day {
        case 1: return "DAY 1 · don't burn it down"
        case 2: return "DAY 2 · drive-thru for sale · complainers spotted"
        case 3: return "DAY 3 · goblin activity reported"
        case 4: return "DAY 4 · health inspector visits today"
        case 5: return "DAY 5 · dine-and-dashers in the area"
        default: return "DAY \(day) · it only gets worse"
        }
    }
    static let doorsOpen = ["DOORS OPEN", "WE'RE OPEN", "here they come"]
    static let lastCall = ["LAST CALL", "CLOSING TIME", "no more customers"]
    static let rentPaid = ["RENT PAID 💸", "landlord satisfied"]
    static let loseRep = "THE SHOP GOT SHUT DOWN 💀"
    static let loseRent = "EVICTED. COULDN'T PAY RENT 😭"
}
