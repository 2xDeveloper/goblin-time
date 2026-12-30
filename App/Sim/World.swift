import Foundation
import simd

// Host-only game state. Only the host (or solo) runs the simulation; clients get WorldSnapshots.
// Plain Swift + simd only (no UIKit/SceneKit) so it also builds as a Mac command-line test.

/// NPC brain states. Ownership: Customers.swift drives `idle...leaveAngry` for customers;
/// Chaos.swift drives `rage...panic` (troublemakers, goblins, inspector, panicking customers).
enum AIState: UInt8 {
    // Customers.swift
    case idle = 0, enter, queue, ordering, waitFood, seekSeat, toSeat, eating, leave, leaveAngry
    // Chaos.swift
    case rage, steal, flee, dash, fight, ejected, goblinRoam, goblinSteal, goblinFlee, inspect, inspectLeave, panic
    // staff (players and bots) never use AI states
    case staff
}

final class Character {
    let id: EntityID
    var kind: CharKind
    var role: Role = .cook
    var slot: Int = -1               // staff: player slot (== role raw); NPCs: -1
    var isBot = false
    var custType: CustomerType = .normal
    var seed: UInt32
    var name = ""
    var dead = false                 // removed at the end of the tick

    // Physics
    var pos: V3
    var vel: V3 = .zero              // used while knocked/flying/slipping/diving
    var yaw: Float = 0
    var wish: V2 = .zero             // desired walk direction * strength (length 0...1); AI and input write this
    var speedMul: Float = 1          // extra multiplier set by AI (e.g. sneaking 0.5, panic 1.3)
    var speed: Float = 0             // measured horizontal speed this tick (for animation)
    var baseSpeed: Float
    var radius: Float
    var mode: PhysMode = .normal
    var modeTime: Float = 0          // seconds left in knocked/slipping/diving
    var heldBy: EntityID = 0
    var holding: EntityID = 0
    var mash = 0                     // wriggle presses while held
    var heldTime: Float = 0
    var launchedBy: EntityID = 0     // who threw/knocked us last (stats, friendly fire)
    var clientDriven = false         // a remote player is moving this character right now
    var needsRepath = false          // set when knocked/thrown so AI recomputes its path
    var lastPos: V3

    // Activity
    var anim: Anim = .none
    var action: ActionKind = .none
    var actionSeq: UInt8 = 0
    var emote: Emote = .none
    var emoteTime: Float = 0
    var work: Float = 0              // 0...1 progress of the current job (ring over the head)
    var flags: CharFlags = []
    var slapCD: Float = 0
    var abilityCD: Float = 0
    var turboTime: Float = 0
    var stunTime: Float = 0          // frozen by the cashier's yell
    var fireTime: Float = 0          // running around on fire
    var splatTime: Float = 0         // pizza on the face
    var eatTime: Float = 0
    var transferTimer: Float = 0     // paces one-item-at-a-time stack transfers
    var presses: [ButtonPress] = []  // button presses to handle this tick (Combat consumes them)

    // Carrying (one kind at a time)
    var carryKind: ItemKind = .none
    var carryCount = 0

    // NPC brain
    var ai: AIState = .idle
    var aiTimer: Float = 0
    var aiTarget: V2 = .zero
    var targetID: EntityID = 0
    var targetStation = -1
    var path: [V2] = []
    var pathIndex = 0
    var pathGoal: V2 = V2(-999, -999)
    var patience: Float = 1          // 0...1
    var patienceMax: Float = 45      // seconds from full to zero
    var order = 0                    // pizzas wanted
    var got = 0                      // pizzas received
    var extraKind: ItemKind = .none  // add-on wanted too (.boba)
    var extraOrder = 0
    var extraGot = 0
    var hired: UpgradeID? = nil      // staff hired from the HR room (not a player slot; slot = -1)
    var register = -1                // which register line (0/1)
    var queueSpot = -1
    var table = -1
    var seat = -1
    var dineIn = true
    var paid = false
    var lootKind: ItemKind = .none
    var lootCount = 0
    var hits = 0                     // times knocked by staff (complainers give up after 3)
    var carID: EntityID = 0
    var bubbleCD: Float = 0
    var trouble = false              // shows a red "!" and is a target for security
    /// Free per-system scratch state (use your own key prefix, e.g. "chaos.fightT"). Avoids editing this file.
    var vars: [String: Float] = [:]
    var refs: [String: EntityID] = [:]

    init(id: EntityID, kind: CharKind, pos: V3, seed: UInt32) {
        self.id = id; self.kind = kind; self.pos = pos; self.lastPos = pos; self.seed = seed
        switch kind {
        case .staff: baseSpeed = Tune.staffSpeed; radius = Tune.charRadius; ai = .staff
        case .customer: baseSpeed = Tune.customerSpeed; radius = Tune.charRadius
        case .goblin: baseSpeed = Tune.goblinSpeed; radius = Tune.goblinRadius
        case .inspector: baseSpeed = Tune.inspectorSpeed; radius = Tune.charRadius
        case .manager: baseSpeed = Tune.managerSpeed; radius = Tune.charRadius; ai = .staff
        }
    }

    var pos2: V2 { V2(pos.x, pos.z) }
    var facing: V2 { dirOf(yaw: yaw) }
    var canAct: Bool { mode == .normal && stunTime <= 0 && !dead }
    var isCarrying: Bool { carryCount > 0 && carryKind != .none }

    func setCarry(_ kind: ItemKind, _ count: Int) {
        carryCount = max(0, count)
        carryKind = carryCount == 0 ? .none : kind
    }
    /// Starts a one-shot action animation on every screen.
    func doAction(_ a: ActionKind) { action = a; actionSeq &+= 1 }
}

final class LooseItem {
    let id: EntityID
    var kind: ItemKind
    var count: Int
    var pos: V3
    var vel: V3 = .zero
    var yaw: Float = 0
    var spin: Float = 0
    var resting = false
    var age: Float = 0
    var thrownBy: EntityID = 0       // a flying thrown item hits characters (splat)
    var dead = false
    init(id: EntityID, kind: ItemKind, count: Int, pos: V3) { self.id = id; self.kind = kind; self.count = count; self.pos = pos }
}

struct OvenSlot {
    var state: UInt8 = 0             // 0 empty, 1 baking, 2 done, 3 burnt
    var t: Float = 0                 // seconds in the current state
}

final class StationState {
    let index: Int
    let def: StationDef
    var unlocked: Bool
    var stackKind: ItemKind = .none
    var count = 0                    // stacked items (shelf, tray, boxer output) / bin fill
    var cash = 0                     // cash piles
    var progress: Float = 0          // prep/boxer progress 0...1
    var slots: [OvenSlot] = []
    var onFire = false
    var manned = false               // any staff standing at a stand spot this tick
    var mannedBy: EntityID = 0
    var timer: Float = 0
    init(index: Int, def: StationDef, unlocked: Bool) {
        self.index = index; self.def = def; self.unlocked = unlocked
        if def.kind == .oven { slots = Array(repeating: OvenSlot(), count: Tune.ovenSlots) }
    }
}

struct TableState {
    var unlocked: Bool
    var dirty = false
    var tip = 0
    var seats: [EntityID] = [0, 0]
    var cleanProgress: Float = 0
}

final class Mess {
    let id: EntityID
    var kind: MessKind
    var pos: V2
    var radius: Float
    var clean: Float = 0             // 0...1
    var life: Float                  // seconds left for wet/foam (-1 = stays until cleaned)
    var lifeMax: Float
    var age: Float = 0
    var reported = false             // inspector already wrote it up
    var dead = false
    init(id: EntityID, kind: MessKind, pos: V2, radius: Float, life: Float) {
        self.id = id; self.kind = kind; self.pos = pos; self.radius = radius; self.life = life; self.lifeMax = life
    }
}

final class Car {
    let id: EntityID
    var pos: V3
    var yaw: Float = .pi             // driving north (-z)
    var color: UInt8
    var state: UInt8 = 0             // 0 driving in, 1 queued, 2 at window, 3 leaving happy, 4 leaving angry
    var order = 1
    var got = 0
    var patience: Float = 1
    var honkTimer: Float = 0
    var honk = false
    var speed: Float = 0
    var dead = false
    init(id: EntityID, pos: V3, color: UInt8) { self.id = id; self.pos = pos; self.color = color }
}

struct FireCell {
    var x: Int
    var z: Int
    var intensity: Float = 1
    var age: Float = 0
}

struct PadState {
    let def: PadDef
    var paid = 0
    var unlocked = false
}

final class World {
    let level: Level
    var rng: Rng
    var time: Double = 0
    var tick: UInt32 = 0
    private var nextID: EntityID = 1

    // Game flow
    var phase: GamePhase = .lobby
    var day = 1
    var clock: Float = 0
    var phaseTimer: Float = 0
    var money = Tune.startMoney
    var earnedToday = 0
    var rep: Float = Tune.startRep
    var goblinTime: Float = 0
    var inspectorID: EntityID = 0
    var upgrades: [Int] = Array(repeating: 0, count: UpgradeID.allCases.count)
    var unlocked: Set<UnlockID> = []
    var lose: LoseReason = .none
    var servedToday = 0
    var lostToday = 0
    var spawnTimer: Float = 0
    var carTimer: Float = 0
    /// Free-form per-day script flags the systems can use (e.g. "goblinDone").
    var dayFlags: Set<String> = []
    var dayValues: [String: Float] = [:]
    var stats: [PlayerStats] = Array(repeating: PlayerStats(), count: 4)
    /// One task per player slot (Tasks.swift fills these; SnapshotBuilder copies them out).
    var tasks: [TaskSnap] = Array(repeating: TaskSnap(), count: 4)
    /// Stat value when each slot's task started (Tasks.swift uses it to measure progress).
    var taskBase: [Int32] = Array(repeating: 0, count: 4)
    var players: [PlayerInfo]
    var pendingResults: DayResults?

    // Entities
    private(set) var characters: [Character] = []
    private var byID: [EntityID: Character] = [:]
    var items: [LooseItem] = []
    var stations: [StationState] = []
    var tables: [TableState] = []
    var messes: [Mess] = []
    var cars: [Car] = []
    var fires: [FireCell] = []
    var pads: [PadState] = []

    /// Events produced this tick (drained by the host to play locally and send to clients).
    var events: [GameEvent] = []

    init(level: Level, players: [PlayerInfo], seed: UInt32) {
        self.level = level
        self.players = players
        self.rng = Rng(seed: UInt64(seed) &* 0x2545_F491_4F6C_DD1D | 1)
        resetStations()
    }

    func resetStations() {
        level.setUnlocked(unlocked)
        stations = level.stations.enumerated().map { i, d in StationState(index: i, def: d, unlocked: d.unlock.map { unlocked.contains($0) } ?? true) }
        tables = level.tables.map { d in
            var t = TableState(unlocked: d.unlock.map { unlocked.contains($0) } ?? true)
            t.seats = Array(repeating: 0, count: d.seats.count)
            return t
        }
        pads = level.pads.map { p in var s = PadState(def: p); s.unlocked = unlocked.contains(p.unlock); return s }
    }

    // MARK: Entities

    func newID() -> EntityID { defer { nextID &+= 1 }; return nextID }
    func char(_ id: EntityID) -> Character? { id == 0 ? nil : byID[id].flatMap { $0.dead ? nil : $0 } }
    func staff(slot: Int) -> Character? { characters.first { $0.kind == .staff && $0.slot == slot && !$0.dead } }
    var staffMembers: [Character] { characters.filter { $0.kind == .staff && !$0.dead } }
    var hiredStaff: [Character] { characters.filter { $0.kind == .staff && $0.hired != nil && !$0.dead } }
    var managers: [Character] { characters.filter { $0.kind == .manager && !$0.dead } }
    /// Daily wages for everyone hired so far.
    var wagesDue: Int { UpgradeID.allCases.filter { $0.isHire }.reduce(0) { $0 + level($1) * Tune.wage($1) } }
    var customers: [Character] { characters.filter { $0.kind == .customer && !$0.dead } }
    var goblins: [Character] { characters.filter { $0.kind == .goblin && !$0.dead } }

    @discardableResult
    func spawn(_ kind: CharKind, at p: V2) -> Character {
        let c = Character(id: newID(), kind: kind, pos: V3(xz: p), seed: rng.u32())
        characters.append(c); byID[c.id] = c
        return c
    }

    /// Marks a character for removal and cleans up grabs. Removed at the end of the tick.
    func remove(_ c: Character) {
        c.dead = true
        if let h = char(c.holding) { h.heldBy = 0; if h.mode == .held { h.mode = .knocked; h.modeTime = 0.8 } }
        if let h = char(c.heldBy) { h.holding = 0 }
        c.holding = 0; c.heldBy = 0
    }

    @discardableResult
    func spawnItem(_ kind: ItemKind, count: Int = 1, at p: V3, vel: V3 = .zero) -> LooseItem {
        let it = LooseItem(id: newID(), kind: kind, count: count, pos: p)
        it.vel = vel; it.yaw = rng.range(0, 2 * .pi); it.spin = vel == .zero ? 0 : rng.range(-8, 8)
        items.append(it)
        return it
    }

    /// Spill a carried stack onto the floor around a point (used when someone gets knocked while carrying).
    func scatter(_ kind: ItemKind, count: Int, at p: V3) {
        guard count > 0, kind != .none else { return }
        let pieces = min(count, 6)
        var left = count
        for i in 0..<pieces {
            let n = i == pieces - 1 ? left : max(1, count / pieces)
            left -= n
            let a = rng.range(0, 2 * .pi)
            spawnItem(kind, count: n, at: p + V3(0, 1.2, 0), vel: V3(sin(a) * rng.range(1.5, 3.5), rng.range(3, 6), cos(a) * rng.range(1.5, 3.5)))
        }
    }

    @discardableResult
    func addMess(_ kind: MessKind, at p: V2, radius: Float = 0.6) -> Mess {
        let life: Float = kind == .wet ? Tune.wetTime : (kind == .foam ? Tune.foamTime : -1)
        let m = Mess(id: newID(), kind: kind, pos: p, radius: radius, life: life)
        messes.append(m)
        if kind != .wet && kind != .foam { emit(.messMade, at: V3(xz: p)) }
        return m
    }

    /// Ends of tick: drop dead entities.
    func compact() {
        if characters.contains(where: { $0.dead }) {
            for c in characters where c.dead { byID[c.id] = nil }
            characters.removeAll { $0.dead }
        }
        items.removeAll { $0.dead }
        messes.removeAll { $0.dead }
        cars.removeAll { $0.dead }
    }

    // MARK: Events & feedback

    func emit(_ kind: EventKind, at p: V3 = .zero, a: EntityID = 0, b: EntityID = 0, value: Int32 = 0, text: String = "") {
        events.append(GameEvent(kind: kind, pos: p, a: a, b: b, value: value, text: text))
    }
    func popup(_ text: String, at p: V3, style: PopupStyle = .normal) {
        emit(.popup, at: p + V3(0, 2.2, 0), value: Int32(style.rawValue), text: text)
    }
    func banner(_ text: String, seconds: Float = 2.5) { emit(.banner, value: Int32(seconds * 10), text: text) }
    /// Speech bubble over a character (rate-limited per character).
    func bubble(_ c: Character, _ text: String, force: Bool = false) {
        guard force || c.bubbleCD <= 0 else { return }
        c.bubbleCD = 3.5
        emit(.bubble, at: c.pos, a: c.id, text: text)
    }
    func voice(_ c: Character, mood: Int32) { emit(.voice, at: c.pos, a: c.id, value: mood) }

    // MARK: Economy helpers

    func addMoney(_ amount: Int, at p: V3, by slot: Int = -1) {
        guard amount != 0 else { return }
        money += amount
        if amount > 0 { earnedToday += amount }
        if slot >= 0 && slot < stats.count && amount > 0 { stats[slot].cashCollected += Int32(amount) }
        emit(.cashCollect, at: p, value: Int32(amount))
    }
    func changeRep(_ delta: Float) { rep = clampf(rep + delta, 0, 100) }
    func stat(_ slot: Int, _ f: (inout PlayerStats) -> Void) { if slot >= 0 && slot < stats.count { f(&stats[slot]) } }

    func isUnlocked(_ u: UnlockID) -> Bool { unlocked.contains(u) }
    func level(_ u: UpgradeID) -> Int { upgrades[Int(u.rawValue)] }

    /// How many items this character can carry.
    func carryCapacity(_ c: Character) -> Int {
        guard c.kind == .staff else { return 3 }
        var cap = Tune.carryBase + level(.carryCap) * Tune.carryPerLevel
        if c.isBot { cap = Tune.carryBase + level(.botCarry) * Tune.carryPerLevel }
        if c.role == .cook { cap += 2 }
        return cap
    }
    /// Walking speed for this character right now.
    func moveSpeed(_ c: Character) -> Float {
        var s = c.baseSpeed * c.speedMul
        if c.kind == .staff {
            s *= 1 + Tune.shoeBonus(level(.moveSpeed))
            if c.isBot { s *= 0.92 + Float(level(.botSpeed)) * Tune.botSpeedPerLevel }
            if c.hired != nil { s *= Tune.hireSpeedMul }
            if c.turboTime > 0 { s *= Tune.turboMoveMul }
        }
        if c.splatTime > 0 { s *= 0.8 }
        return s
    }
    /// Multiplier on work speed (prep, boxing, cleaning) for a character.
    func workSpeed(_ c: Character) -> Float {
        var m: Float = 1
        if c.turboTime > 0 { m *= Tune.turboWorkMul }
        if c.isBot { m *= 0.8 + Float(level(.botHustle)) * 0.12 }
        // The manager hovering nearby makes everyone work faster.
        for mg in characters where mg.kind == .manager && !mg.dead && mg.mode == .normal {
            if simd_distance(mg.pos2, c.pos2) <= Tune.managerRadius { m *= 1 + Tune.managerBoost; break }
        }
        return m
    }
    var pizzaPrice: Int { Tune.pizzaPrice + level(.profit) * Tune.profitPerLevel }

    /// Staff standing within `r` of a stand spot of a station.
    func staffAt(_ station: Int, radius r: Float = 0.75) -> [Character] {
        let st = stations[station]
        return staffMembers.filter { c in
            c.mode == .normal && st.def.stands.contains { simd_distance(level.center($0), c.pos2) <= r }
        }
    }
    /// Is this character standing at station `i` (any stand spot)?
    func isAt(_ c: Character, _ station: Int, radius r: Float = 0.75) -> Bool {
        stations[station].def.stands.contains { simd_distance(level.center($0), c.pos2) <= r }
    }
}
