import Foundation

/// Every gameplay number in one place. Change balance here, not inside systems.
enum Tune {
    // MARK: Loop
    static let tickRate: Float = 30            // host simulation steps per second
    static let snapshotRate: Float = 15        // host -> clients per second
    static let shiftLength: Float = 180        // seconds of customers per day
    static let prepCountdown: Float = 8        // "doors open in..." at the start of a day
    static let lastCallMax: Float = 25         // max seconds after closing for leftover customers
    static let startMoney = 40
    static let startRep: Float = 70            // 0...100; 0 = shut down
    static let maxPlayers = 4

    /// Rent due at the end of each day. Fail to pay -> evicted (game over).
    static func rent(day: Int) -> Int {
        let r = 100.0 * pow(1.38, Double(max(day, 1) - 1))
        return Int((r / 10).rounded()) * 10
    }

    // MARK: Movement
    static let staffSpeed: Float = 4.6
    static let sneakFactor: Float = 0.45       // stick pushed less than half way = careful walk (no slipping)
    static let customerSpeed: Float = 2.5
    static let goblinSpeed: Float = 4.3
    static let thiefSpeed: Float = 4.9
    static let ragerSpeed: Float = 4.0
    static let inspectorSpeed: Float = 1.8
    static let charRadius: Float = 0.36
    static let goblinRadius: Float = 0.26
    static let turnRate: Float = 14            // yaw catch-up per second
    static let gravity: Float = 24
    static let carryBase = 5
    static let carryPerLevel = 2               // per carryCap upgrade level
    /// Speed bonus per shoe tier (moveSpeed upgrade level): sneakers, fresh kicks, wheel shoes, roller skates, pro skates, rocket skates.
    static let shoeBonuses: [Float] = [0, 0.10, 0.22, 0.36, 0.48, 0.62]
    static func shoeBonus(_ level: Int) -> Float { shoeBonuses[max(0, min(level, shoeBonuses.count - 1))] }
    static let botSpeedPerLevel: Float = 0.08

    // MARK: Combat & goof
    static let slapRange: Float = 1.35
    static let slapCooldown: Float = 0.45
    static let slapKnock: Float = 1.2          // seconds on the floor
    static let slapPush: Float = 5.5           // knockback speed
    static let grabRange: Float = 1.45
    static let throwSpeed: Float = 9.5         // horizontal
    static let throwUp: Float = 7.0            // vertical
    static let itemThrowSpeed: Float = 11
    static let heldHeight: Float = 2.05        // held character's feet above the floor
    static let mashToEscape = 6
    static let npcHeldEscape: Float = 4.5      // NPCs wriggle free after this long
    static let tackleSpeed: Float = 10.5
    static let tackleTime: Float = 0.42
    static let tackleCooldown: Float = 2.0
    static let tackleKnock: Float = 3.0
    static let mopRange: Float = 1.9
    static let mopCooldown: Float = 0.9
    static let mopKnock: Float = 1.4
    static let yellRadius: Float = 6.5
    static let yellCooldown: Float = 9
    static let yellPatience: Float = 0.35      // patience restored to customers in range
    static let yellStun: Float = 2.2           // ragers freeze
    static let turboTime: Float = 6
    static let turboCooldown: Float = 18
    static let turboWorkMul: Float = 3
    static let turboMoveMul: Float = 1.25
    static let sprayRange: Float = 3.0
    static let knockLanding: Float = 1.5       // knocked time after a throw lands
    static let flyingHitKnock: Float = 1.3     // others hit by a flying body
    static let slipTime: Float = 1.1
    static let slipSpeed: Float = 2.8          // moving faster than this on a slippery mess = slip
    static let playerEatTime: Float = 1.2      // staff eating a pizza off their stack
    static let emoteTime: Float = 2.6

    // MARK: Kitchen
    static let doughTime: Float = 0.85         // per dough at the prep table
    static let bakeTime: Float = 6.5
    static let ovenSpeedPerLevel: Float = 0.15 // bake time shrinks 15% per level
    static let burnAfter: Float = 7            // done -> burnt
    static let fireAfter: Float = 7            // burnt -> oven fire
    static let ovenSlots = 4
    static let transferInterval: Float = 0.11  // one item moves between hands and a station
    static let shelfCap = 24
    static let trayCap = 16
    static let boxTime: Float = 0.45
    static let boxCap = 12
    static let pizzaPrice = 8
    static let profitPerLevel = 2

    // MARK: Customers
    static func spawnInterval(day: Int) -> Float { max(2.1, 6.2 - Float(day - 1) * 0.55) }
    static func patience(day: Int) -> Float { max(24, 48 - Float(day - 1) * 3.2) }  // seconds in line
    static let patiencePerLevel: Float = 0.12  // +12% per patience upgrade level
    static func maxCustomers(day: Int) -> Int { min(26, 9 + day * 2) }
    static let orderTime: Float = 0.9          // cashier at register
    static let dineInChance: Float = 0.6
    static let eatTime: Float = 9
    static let tipRange = 1...4
    static let seatWaitPatience: Float = 18    // waiting for a clean seat
    static let happyRep: Float = 1.2
    static let angryLeaveRep: Float = -6

    /// Chance that a new customer is a troublemaker type, by day.
    static func troubleChances(day: Int) -> [CustomerType: Float] {
        [
            .complainer: day >= 2 ? min(0.05 + Float(day) * 0.012, 0.14) : 0.02,
            .thief: day >= 1 ? min(0.03 + Float(day) * 0.012, 0.12) : 0,
            .dasher: day >= 3 ? min(0.03 + Float(day) * 0.01, 0.10) : 0,
            .gymBro: 0.06,
            .streamer: day >= 2 ? 0.05 : 0,
        ]
    }

    // MARK: Drive-thru
    static let carSpeed: Float = 6
    static let carPatience: Float = 55
    static func carInterval(day: Int) -> Float { max(9, 18 - Float(day) * 1.2) }
    static let carOrderRange = 1...3

    // MARK: Chaos
    static let messRepPerSecond: Float = 0.06   // per visible mess, per second (after the first 2)
    static let wetTime: Float = 4.5
    static let foamTime: Float = 6
    static let mopCleanTime: Float = 0.8        // janitor standing on a mess
    static let staffCleanTime: Float = 2.2      // non-janitor standing on a mess (slower)
    static let tableCleanTime: Float = 0.7
    static let binCap = 8
    static let spillChancePerCustomerSecond: Float = 0.0035
    static let goblinTimeLength: Float = 35
    static func goblinCount(day: Int) -> Int { min(14, 4 + day) }
    static let inspectorStay: Float = 32
    static let fireSpreadTime: Float = 7
    static let fireRepPerSecond: Float = 0.6
    static let fireMaxCells = 7
    static let complainerSlapInterval: Float = 1.6
    static let complainerTrashInterval: Float = 3.0
    static let ejectRep: Float = 3

    // MARK: Expansions + add-ons
    static let partyRoomCost = 600
    static let bobaBarCost = 900
    static let bobaTime: Float = 1.2            // per cup at a boba machine
    static let bobaPrice = 6
    static let bobaCounterCap = 14
    static let bobaChance: Float = 0.5          // share of customers who add boba once the Boba Bar is open
    static let bobaOrderRange = 1...2
    static let partyRoomCustomers = 8           // extra customers allowed in the shop once the Party Room is open

    // MARK: Hired staff
    static let hireSpeedMul: Float = 0.9
    static let managerSpeed: Float = 2.8
    static let managerRadius: Float = 5.5       // staff within this get the boost
    static let managerBoost: Float = 0.3        // +30% work speed near the manager
    static let managerCalm: Float = 0.08        // patience per second for customers near him
    /// Daily wage per hired worker of this kind (paid at the end of the day with rent).
    static func wage(_ id: UpgradeID) -> Int {
        switch id {
        case .hireManager: return 70
        case .hireBarista: return 45
        case .hireCook, .hireCashier, .hireJanitor, .hireSecurity: return 40
        default: return 0
        }
    }

    // MARK: Upgrades & unlocks
    static let maxUpgradeLevel = 5
    static func maxLevel(_ id: UpgradeID) -> Int {
        switch id {
        case .hireManager: return 1
        case .hireCook, .hireCashier, .hireJanitor, .hireSecurity, .hireBarista: return 2
        default: return maxUpgradeLevel
        }
    }
    /// Cost to go from `level` to `level+1`. The first level of moveSpeed and botSpeed is free (like the HR/Upgrade rooms in the genre).
    static func upgradeCost(_ id: UpgradeID, level: Int) -> Int {
        if level == 0 && (id == .moveSpeed || id == .botSpeed) { return 0 }
        if id == .moveSpeed { return [0, 150, 350, 650, 1100][min(level, 4)] }   // the skates are a big buy
        let base: Double
        switch id {
        case .moveSpeed: base = 60
        case .hireCook, .hireCashier, .hireJanitor: base = 220
        case .hireSecurity: base = 260
        case .hireBarista: base = 300
        case .hireManager: base = 500
        case .carryCap: base = 80
        case .ovenSpeed: base = 100
        case .profit: base = 120
        case .patience: base = 90
        case .botSpeed: base = 70
        case .botCarry: base = 70
        case .botHustle: base = 90
        }
        return Int(base * pow(1.9, Double(level)) / 10) * 10
    }
}
