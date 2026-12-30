import Foundation
import simd

// Shared enums and small structs used by every module (simulation, network, view, UI, audio).
// Raw values are sent over the network: only ever ADD cases at the end; never reorder.

typealias EntityID = UInt32   // 0 = none

enum Role: UInt8, CaseIterable, Codable {
    case cook = 0, cashier, janitor, security

    var title: String {
        switch self {
        case .cook: return "Cook"
        case .cashier: return "Cashier"
        case .janitor: return "Janitor"
        case .security: return "Security"
        }
    }
    /// Label on the role ability button.
    var abilityName: String {
        switch self {
        case .cook: return "LET HIM COOK"   // 6 s turbo: cooking 3x faster, moves faster
        case .cashier: return "MA'AM."      // yell: calms customers nearby, stuns ragers
        case .janitor: return "MOP SWING"   // smack + instant clean in an arc
        case .security: return "TACKLE"     // dive forward, knocks down whoever it hits
        }
    }
    var jobBlurb: String {
        switch self {
        case .cook: return "Make dough, bake pizzas, don't burn the place down."
        case .cashier: return "Take orders, hand out pizzas, run the drive-thru, collect cash."
        case .janitor: return "Clean tables, mop spills, take out the trash."
        case .security: return "Stop thieves, complainers, goblins and fights. Yeet them out."
        }
    }
}

enum CharKind: UInt8 { case staff = 0, customer, goblin, inspector, manager }   // manager: hired from the HR room

enum CustomerType: UInt8, CaseIterable {
    case normal = 0
    case complainer      // rages when patience runs out: storms the counter, slaps staff, trashes stuff
    case thief      // sneaks to shelf/tray/cash pile, grabs loot, runs for the exit
    case dasher     // eats, then sprints out without paying
    case gymBro     // orders a LOT of pizza, flexes
    case streamer   // films everything, loves chaos
    case driver     // a drive-thru driver who got out of the car to rage (behaves like a complainer)
}

/// Physical state of a character. The host decides it; clients only ever drive their own player while `.normal`.
enum PhysMode: UInt8 {
    case normal = 0
    case knocked    // on the floor (ragdoll pose) until modeTime runs out
    case held       // lifted overhead by `heldBy`
    case flying     // thrown / launched: ballistic, lands -> knocked
    case slipping   // feet out from under them, slides along vel, then knocked briefly
    case diving     // security tackle dive (or any lunge)
}

/// Ongoing body activity for animation (the view also uses speed, carry and flags).
enum Anim: UInt8 {
    case none = 0
    case work       // prepping dough / boxing / cleaning a table
    case sit
    case eat
    case rage       // stomping angry
    case sneak      // thief tiptoe
    case panic      // running with arms up (fire, goblins)
    case film       // phone up
    case fight      // fist-fight dust cloud
    case cheer
    case cry
    case dance      // emote in progress (see `emote`)
    case inspect    // clipboard writing
    case mop
    case wait       // standing in line, tapping foot
    case order      // talking at the register
}

/// One-shot actions. A character's `actionSeq` increments each time; views replay `action` when it changes.
enum ActionKind: UInt8 {
    case none = 0, slap, grab, throwChar, throwItem, tackle, mopSwing, yell, turbo, spray, eat, escape, bite, flex
}

enum Emote: UInt8, CaseIterable {
    case none = 0
    case griddy     // arm pumps + heel taps
    case flop       // fall over on purpose
    case laugh      // point and laugh
    case auraFarm   // slow cool sway
    case flex       // double biceps
    case sixSeven   // palms up, alternating up/down

    var label: String {
        switch self {
        case .none: return ""
        case .griddy: return "Griddy"
        case .flop: return "Flop"
        case .laugh: return "Point & Laugh"
        case .auraFarm: return "Aura Farm"
        case .flex: return "Flex"
        case .sixSeven: return "6 7"
        }
    }
}

enum ItemKind: UInt8 {
    case none = 0
    case dough      // raw pizza
    case pizza
    case burnt
    case box        // boxed pizza for the drive-thru
    case trash      // plates/boxes from a dirty table
    case trashBag   // full bag from a bin (carry 1)
    case cash       // dropped cash (loose items only); value = count dollars
    case extinguisher // carry 1; ability button sprays foam
    case boba         // boba tea cup (Boba Bar add-on)

    var maxStack: Int {
        switch self {
        case .trashBag, .extinguisher: return 1
        default: return 99
        }
    }
}

enum StationKind: UInt8 {
    case prep = 0       // make dough
    case oven           // bake (slots)
    case shelf          // finished pizzas wait here (kitchen pass)
    case tray           // pickup counter: customers take pizzas from here
    case register       // cashier takes orders here
    case cashPile       // money from sales piles up here; walk over to collect
    case boxer          // drop pizzas in, boxes come out
    case window         // drive-thru window: hand boxes to the car
    case windowCash     // money from the drive-thru
    case bin            // dining trash can
    case kitchenBin     // burnt pizza bin
    case dumpster       // full trash bags go here (outside)
    case extinguisherMount
    case hrPad          // HR room: staff (bot) upgrades panel
    case upgradePad     // Upgrade room: player/equipment upgrades panel
    case vent           // goblins crawl out
    case securityPost   // decor + security bot idle spot
    case mopBucket      // decor + janitor bot idle spot
    case bobaMachine    // Boba Bar: stand here and boba cups appear in your hands
    case bobaCounter    // Boba Bar pickup: staff drop boba here, customers grab it from the Party Room side
}

enum MessKind: UInt8 {
    case spill = 0  // drink (slippery)
    case slime      // goblin slime (slippery)
    case vomit      // after burnt pizza (slippery)
    case splat      // thrown pizza on the floor
    case foam       // extinguisher foam (slippery, dries fast)
    case trash      // knocked-over trash (not slippery)
    case wet        // freshly mopped floor (slippery, dries by itself)
    case poop       // goblin droppings (not slippery, gross: big rep hit if seen)

    var slippery: Bool {
        switch self {
        case .spill, .slime, .vomit, .foam, .wet: return true
        default: return false
        }
    }
}

enum GamePhase: UInt8 {
    case lobby = 0
    case prep       // doors open in N seconds; buy upgrades
    case shift      // customers arrive
    case lastCall   // no new customers; current ones finish
    case results    // day summary
    case gameOver
}

enum LoseReason: UInt8 { case none = 0, rep, rent }

enum UpgradeID: UInt8, CaseIterable {
    // Upgrade room: players + equipment
    case moveSpeed = 0, carryCap, ovenSpeed, profit, patience
    // HR room: bot staff
    case botSpeed, botCarry, botHustle
    // HR room: hire extra workers (level = how many you've hired). They cost a daily wage (Tune.wage).
    case hireCook, hireCashier, hireJanitor, hireSecurity, hireBarista, hireManager

    var isHR: Bool { rawValue >= UpgradeID.botSpeed.rawValue }
    var isHire: Bool { rawValue >= UpgradeID.hireCook.rawValue }
    /// The job a hired worker does (manager/barista have their own AI; barista = a cashier bot that only does boba).
    var hireRole: Role? {
        switch self {
        case .hireCook: return .cook
        case .hireCashier, .hireBarista: return .cashier
        case .hireJanitor: return .janitor
        case .hireSecurity: return .security
        default: return nil
        }
    }
    var title: String {
        switch self {
        case .moveSpeed: return "Shoes"
        case .carryCap: return "Bigger Arms"
        case .ovenSpeed: return "Turbo Ovens"
        case .profit: return "Extra Cheese"
        case .patience: return "Better Playlist"
        case .botSpeed: return "Bot Cardio"
        case .botCarry: return "Bot Gym Membership"
        case .botHustle: return "Bot Energy Drinks"
        case .hireCook: return "Hire a Cook"
        case .hireCashier: return "Hire a Cashier"
        case .hireJanitor: return "Hire a Janitor"
        case .hireSecurity: return "Hire a Bouncer"
        case .hireBarista: return "Hire a Boba Barista"
        case .hireManager: return "Hire a Manager"
        }
    }
    var detail: String {
        switch self {
        case .moveSpeed: return "Sneakers -> Wheel Shoes -> Roller Skates -> Rocket Skates"
        case .carryCap: return "Carry more stuff"
        case .ovenSpeed: return "Pizzas bake faster"
        case .profit: return "+$ per pizza"
        case .patience: return "Customers wait longer"
        case .botSpeed: return "Bot workers move faster"
        case .botCarry: return "Bot workers carry more"
        case .botHustle: return "Bot workers think faster"
        case .hireCook: return "Another cook. Needs a daily wage"
        case .hireCashier: return "Works a register + the pickup counter"
        case .hireJanitor: return "Mops, buses tables, takes out trash"
        case .hireSecurity: return "Throws troublemakers out for you"
        case .hireBarista: return "Makes boba all day (needs the Boba Bar)"
        case .hireManager: return "Speeds up everyone nearby. Calms complainers"
        }
    }
}

/// Names of the shoe tiers bought with the moveSpeed upgrade (index = level).
enum Shoes {
    static let names = ["Sneakers", "Fresh Kicks", "Wheel Shoes", "Roller Skates", "Pro Skates", "Rocket Skates"]
    static func name(_ level: Int) -> String { names[max(0, min(level, names.count - 1))] }
    /// Visual: 0 sneakers, 1 nicer sneakers, 2 wheel shoes (wheel in the heel), 3-4 roller skates, 5 rocket skates (flames)
    static func hasWheels(_ level: Int) -> Bool { level >= 2 }
}

/// Things bought by walking onto a $ pad in the restaurant.
enum UnlockID: UInt8, CaseIterable {
    case oven2 = 0, oven3, register2, table3, table4, table5, table6, driveThru
    case partyRoom      // west wing dining room: walls come down, four big tables, its own street door
    case bobaBar        // west wing kitchen: boba machines + boba pickup; customers start ordering boba
}

enum EventKind: UInt8 {
    case popup = 0      // floating text at pos: text, value = PopupStyle raw
    case banner         // big center-screen text: text (value = seconds*10)
    case bubble         // speech bubble over character a: text
    case voice          // gibberish voice line from character a (value = mood 0 calm..2 angry)
    case slap, bonk, knock, grab, yeet, land, slip, tackle, tackleHit, mopSwing, yell, turbo, splat, spray
    case pickup, drop, cashCollect, sale, prepDone, ovenIn, ovenDone, ovenBurnt, fireStart, fireOut, fireTouch
    case customerHappy, customerAngry, customerLeave, complainerRage, thiefSteal, thiefCaught, dash, fightStart, fightEnd
    case goblinTimeStart, goblinTimeEnd, goblinSpawn, goblinBonk, goblinCackle, inspectorArrive, inspectorVerdict
    case carArrive, carHonk, carHit, carLeave
    case trashDump, binFull, messMade, messCleaned, tableCleaned
    case unlock, upgrade, dayStart, doorsOpen, lastCall, dayEnd, gameOver, rentPaid
    case emote, eat, burp, escape, scream, ejected, viral, inspectorFail, inspectorPass, coins
    case hire           // a hired worker walked in (a = the worker)
    case managerYell    // manager "CHOP CHOP" (a = manager)
    case bobaDone       // a boba cup was made (pos = machine)
    case expansion      // an expansion's walls came down (value = UnlockID raw): big celebration
    case skate          // someone bought new shoes (a = player)
}

enum PopupStyle: UInt8 { case normal = 0, money, bad, good, huge, aura }

/// One-shot happening produced by the host simulation. Drives sounds, particles, popups and banners.
struct GameEvent {
    var kind: EventKind
    var pos: V3 = .zero
    var a: EntityID = 0
    var b: EntityID = 0
    var value: Int32 = 0
    var text: String = ""
}

/// Buttons a player can press. Movement is continuous (stick), these are discrete.
enum ButtonKind: UInt8 {
    case slap = 0
    case grab       // grab / throw (throws top carried item when carrying, throws held character when holding)
    case ability    // role ability
    case emote      // with `emote`
    case eat        // eat a pizza off your stack
    case mash       // wriggle free while held
    case drop       // put down whatever you carry (drops stack on the floor)
}

struct ButtonPress {
    var button: ButtonKind
    var emote: Emote = .none
}

/// Per-player counters for end-of-day awards. Indexed by player slot.
struct PlayerStats {
    var pizzasMade: Int32 = 0
    var pizzasDelivered: Int32 = 0   // dropped on tray / box station / handed to a car
    var cashCollected: Int32 = 0
    var slaps: Int32 = 0
    var teamSlaps: Int32 = 0         // slapped/threw/tackled a teammate
    var timesKnocked: Int32 = 0
    var slips: Int32 = 0
    var yeets: Int32 = 0             // characters thrown
    var troubleStopped: Int32 = 0    // complainers/thieves/dashers/fighters stopped
    var goblinsBonked: Int32 = 0
    var messesCleaned: Int32 = 0
    var tablesCleaned: Int32 = 0
    var pizzasEaten: Int32 = 0
    var emotes: Int32 = 0
    var burnt: Int32 = 0
    var customersSlapped: Int32 = 0  // innocent customers slapped (bad)
    var distance: Float = 0          // meters walked
}

struct Award {
    var slot: Int
    var title: String     // e.g. "MOST AURA LOST"
    var detail: String    // e.g. "Fell over 14 times"
}

/// Player profile saved on the phone.
struct PlayerProfile: Codable, Equatable {
    var name: String
    var look: CharacterLook
    static let `default` = PlayerProfile(name: "Worker", look: .default)
}

/// Small personal goals that keep every job busy (one active per player slot, rerolled when done or expired).
enum TaskKind: UInt8, CaseIterable {
    case none = 0
    case bakePizzas      // cook: take N finished pizzas out of ovens        (stat pizzasMade)
    case deliverPizzas   // cook/cashier: put N pizzas on the pickup counter, box station or a car (stat pizzasDelivered)
    case collectCash     // cashier: collect $N from cash piles             (stat cashCollected)
    case cleanUp         // janitor: clean N messes or tables               (stats messesCleaned + tablesCleaned)
    case stopTrouble     // security: stop N troublemakers                  (stat troubleStopped)
    case bonkGoblins     // anyone during goblin time: bonk N goblins       (stat goblinsBonked)
    case patrol          // security: walk to the glowing checkpoint (N checkpoints in a row; TaskSnap.point)
    case yeet            // anyone: throw N people                          (stat yeets)
    case makeBoba        // anyone once the Boba Bar is open: make N boba cups

    /// Text shown on the task card, e.g. "Bake 6 pizzas".
    func text(_ n: Int) -> String {
        switch self {
        case .none: return ""
        case .bakePizzas: return "Bake \(n) pizzas"
        case .deliverPizzas: return "Deliver \(n) pizzas to the counter"
        case .collectCash: return "Collect $\(n) from the cash piles"
        case .cleanUp: return "Clean \(n) messes or tables"
        case .stopTrouble: return "Stop \(n) troublemakers"
        case .bonkGoblins: return "Bonk \(n) goblins"
        case .patrol: return "Patrol: reach \(n) checkpoints"
        case .yeet: return "Yeet \(n) people"
        case .makeBoba: return "Make \(n) boba"
        }
    }
}

/// Upgrade/unlock panel that is open for the local player.
enum PanelKind: UInt8 { case none = 0, hr, upgrade }
