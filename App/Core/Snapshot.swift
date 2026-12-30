import Foundation
import simd

// What every phone renders. The host builds a WorldSnapshot from its simulation every frame (for its own screen)
// and 15 times a second for the clients. The view and UI ONLY read snapshots, never the host World.

struct CharFlags: OptionSet {
    let rawValue: UInt16
    static let sitting   = CharFlags(rawValue: 1 << 0)
    static let onFire    = CharFlags(rawValue: 1 << 1)
    static let angry     = CharFlags(rawValue: 1 << 2)   // red face, steam
    static let splat     = CharFlags(rawValue: 1 << 3)   // pizza on the face (can't see well)
    static let dizzy     = CharFlags(rawValue: 1 << 4)   // stars around the head
    static let filming   = CharFlags(rawValue: 1 << 5)
    static let turbo     = CharFlags(rawValue: 1 << 6)   // cook ability (flames on hat / speed lines)
    static let wet       = CharFlags(rawValue: 1 << 7)
    static let crying    = CharFlags(rawValue: 1 << 8)
    static let trouble   = CharFlags(rawValue: 1 << 9)   // troublemaker: show a red "!" marker
    static let ejected   = CharFlags(rawValue: 1 << 10)  // got yeeted out; running away
    static let eating    = CharFlags(rawValue: 1 << 11)
    static let bot       = CharFlags(rawValue: 1 << 12)  // staff controlled by AI
    static let sneaking  = CharFlags(rawValue: 1 << 13)
    static let waiting   = CharFlags(rawValue: 1 << 14)  // has ordered, waiting for pizza (show order bubble)
    static let hidden    = CharFlags(rawValue: 1 << 15)  // don't draw (e.g. inside a car)
}

struct CharSnap {
    var id: EntityID = 0
    var kind: CharKind = .customer
    var sub: UInt8 = 0            // staff: Role raw; customer: CustomerType raw
    var slot: Int8 = -1           // staff: player slot (== role raw); else -1
    var pos: V3 = .zero
    var yaw: Float = 0
    var speed: Float = 0          // horizontal speed m/s (walk cycle)
    var mode: PhysMode = .normal
    var anim: Anim = .none
    var action: ActionKind = .none
    var actionSeq: UInt8 = 0
    var emote: Emote = .none
    var carryKind: ItemKind = .none
    var carryCount: UInt8 = 0
    var holding: EntityID = 0
    var heldBy: EntityID = 0
    var mood: UInt8 = 255         // customers: patience 0 (furious) ... 255 (happy)
    var flags: CharFlags = []
    var work: UInt8 = 0           // 0...255 progress ring for the current job (0 = none)
    var seed: UInt32 = 0          // NPC look/voice seed
    var order: UInt8 = 0          // pizzas ordered (customers), shown in the bubble
    var got: UInt8 = 0            // pizzas received so far
    var extraKind: ItemKind = .none   // add-on ordered too (.boba), shown in the bubble next to the pizzas
    var extraOrder: UInt8 = 0
    var extraGot: UInt8 = 0
}

struct ItemSnap {
    var id: EntityID = 0
    var kind: ItemKind = .none
    var pos: V3 = .zero
    var yaw: Float = 0
    var count: UInt16 = 1         // stack size (cash: dollars)
}

struct StationSnap {
    var unlocked = true
    var stackKind: ItemKind = .none
    var count: UInt16 = 0         // items stacked on it / bin fill
    var cash: Int32 = 0           // cash piles: dollars waiting
    var progress: UInt8 = 0       // prep/boxer: current item progress 0...255
    var slotState: [UInt8] = []   // ovens: 0 empty, 1 baking, 2 done, 3 burnt
    var slotProgress: [UInt8] = []// ovens: progress within the state 0...255
    var onFire = false
    var manned = false            // a staff member is standing at it
}

struct TableSnap {
    var unlocked = true
    var dirty = false
    var tip: UInt16 = 0
}

struct MessSnap {
    var id: EntityID = 0
    var kind: MessKind = .spill
    var pos: V2 = .zero
    var radius: Float = 0.6
    var clean: UInt8 = 0          // cleaning progress 0...255
    var fade: UInt8 = 255         // wet/foam drying (255 fresh -> 0 gone)
}

struct CarSnap {
    var id: EntityID = 0
    var pos: V3 = .zero
    var yaw: Float = 0
    var color: UInt8 = 0
    var state: UInt8 = 0          // 0 driving in, 1 queued, 2 at window, 3 leaving happy, 4 leaving angry
    var mood: UInt8 = 255
    var order: UInt8 = 0
    var got: UInt8 = 0
    var honk = false
}

struct FireSnap {
    var x: UInt8 = 0
    var z: UInt8 = 0
    var intensity: UInt8 = 255
}

struct PadSnap {
    var unlock: UnlockID = .oven2
    var visible = false
    var paid: Int32 = 0
    var cost: Int32 = 0
}

struct TaskSnap: Equatable {
    var kind: TaskKind = .none
    var progress: UInt8 = 0
    var target: UInt8 = 0
    var timeLeft: Float = 0       // seconds left (0 = no timer)
    var reward: Int16 = 0         // $ paid when done
    var point: V2 = .zero         // patrol checkpoint (world XZ), else unused
    var done: Bool = false        // just completed (shown for a moment before the next task)
}

struct GlobalSnap {
    var phase: GamePhase = .lobby
    var day: UInt16 = 1
    var clock: Float = 0          // seconds into the shift
    var shiftLength: Float = Tune.shiftLength
    var phaseTimer: Float = 0     // prep: seconds until doors open; lastCall: seconds left
    var money: Int32 = 0
    var rent: Int32 = 0
    var earnedToday: Int32 = 0
    var rep: Float = Tune.startRep
    var goblinTime: Float = 0     // > 0 while GOBLIN TIME is on (seconds left)
    var inspector: EntityID = 0   // health inspector in the building
    var upgrades: [UInt8] = Array(repeating: 0, count: UpgradeID.allCases.count)
    var unlocked: UInt16 = 0      // bit per UnlockID
    var lose: LoseReason = .none
    var customersServed: UInt16 = 0
    var customersLost: UInt16 = 0
    var wages: Int32 = 0          // hired staff wages due tonight (with the rent)
    var tasks: [TaskSnap] = Array(repeating: TaskSnap(), count: 4)   // index = player slot

    func isUnlocked(_ u: UnlockID) -> Bool { unlocked & (1 << UInt16(u.rawValue)) != 0 }
    func level(_ u: UpgradeID) -> Int { Int(upgrades[Int(u.rawValue)]) }
}

struct WorldSnapshot {
    var tick: UInt32 = 0
    var time: Double = 0          // host simulation time (seconds)
    var global = GlobalSnap()
    var chars: [CharSnap] = []
    var items: [ItemSnap] = []
    var stations: [StationSnap] = []   // same order as Level.stations
    var tables: [TableSnap] = []       // same order as Level.tables
    var messes: [MessSnap] = []
    var cars: [CarSnap] = []
    var fires: [FireSnap] = []
    var pads: [PadSnap] = []           // same order as Level.pads

    func char(_ id: EntityID) -> CharSnap? { chars.first { $0.id == id } }
    func player(slot: Int) -> CharSnap? { chars.first { $0.kind == .staff && Int($0.slot) == slot } }
}

// MARK: - Binary encoding

extension WorldSnapshot {
    func encode(into w: inout ByteWriter) {
        w.u32(tick); w.f64(time)
        let g = global
        w.u8(g.phase.rawValue); w.u16(g.day); w.f32(g.clock); w.f32(g.shiftLength); w.f32(g.phaseTimer)
        w.i32(g.money); w.i32(g.rent); w.i32(g.earnedToday); w.f32(g.rep); w.f32(g.goblinTime); w.u32(g.inspector)
        w.u8(UInt8(g.upgrades.count)); for u in g.upgrades { w.u8(u) }
        w.u16(g.unlocked); w.u8(g.lose.rawValue); w.u16(g.customersServed); w.u16(g.customersLost); w.i32(g.wages)
        w.u8(UInt8(g.tasks.count))
        for t in g.tasks { w.u8(t.kind.rawValue); w.u8(t.progress); w.u8(t.target); w.f32(t.timeLeft); w.u16(UInt16(bitPattern: t.reward)); w.v2(t.point); w.bool(t.done) }

        w.u16(UInt16(chars.count))
        for c in chars {
            w.u32(c.id); w.u8(c.kind.rawValue); w.u8(c.sub); w.i8(c.slot); w.v3(c.pos); w.angle(c.yaw); w.f32(c.speed)
            w.u8(c.mode.rawValue); w.u8(c.anim.rawValue); w.u8(c.action.rawValue); w.u8(c.actionSeq); w.u8(c.emote.rawValue)
            w.u8(c.carryKind.rawValue); w.u8(c.carryCount); w.u32(c.holding); w.u32(c.heldBy); w.u8(c.mood)
            w.u16(c.flags.rawValue); w.u8(c.work); w.u32(c.seed); w.u8(c.order); w.u8(c.got)
            w.u8(c.extraKind.rawValue); w.u8(c.extraOrder); w.u8(c.extraGot)
        }
        w.u16(UInt16(items.count))
        for it in items { w.u32(it.id); w.u8(it.kind.rawValue); w.v3(it.pos); w.angle(it.yaw); w.u16(it.count) }
        w.u16(UInt16(stations.count))
        for s in stations {
            w.bool(s.unlocked); w.u8(s.stackKind.rawValue); w.u16(s.count); w.i32(s.cash); w.u8(s.progress)
            w.u8(UInt8(s.slotState.count)); for v in s.slotState { w.u8(v) }; for v in s.slotProgress.prefix(s.slotState.count) { w.u8(v) }
            for _ in s.slotProgress.count..<max(s.slotProgress.count, s.slotState.count) { w.u8(0) }
            w.bool(s.onFire); w.bool(s.manned)
        }
        w.u16(UInt16(tables.count))
        for t in tables { w.bool(t.unlocked); w.bool(t.dirty); w.u16(t.tip) }
        w.u16(UInt16(messes.count))
        for m in messes { w.u32(m.id); w.u8(m.kind.rawValue); w.v2(m.pos); w.f32(m.radius); w.u8(m.clean); w.u8(m.fade) }
        w.u16(UInt16(cars.count))
        for c in cars { w.u32(c.id); w.v3(c.pos); w.angle(c.yaw); w.u8(c.color); w.u8(c.state); w.u8(c.mood); w.u8(c.order); w.u8(c.got); w.bool(c.honk) }
        w.u16(UInt16(fires.count))
        for f in fires { w.u8(f.x); w.u8(f.z); w.u8(f.intensity) }
        w.u16(UInt16(pads.count))
        for p in pads { w.u8(p.unlock.rawValue); w.bool(p.visible); w.i32(p.paid); w.i32(p.cost) }
    }

    static func decode(from r: inout ByteReader) -> WorldSnapshot? {
        var s = WorldSnapshot()
        s.tick = r.u32(); s.time = r.f64()
        var g = GlobalSnap()
        g.phase = GamePhase(rawValue: r.u8()) ?? .lobby; g.day = r.u16(); g.clock = r.f32(); g.shiftLength = r.f32(); g.phaseTimer = r.f32()
        g.money = r.i32(); g.rent = r.i32(); g.earnedToday = r.i32(); g.rep = r.f32(); g.goblinTime = r.f32(); g.inspector = r.u32()
        let nu = Int(r.u8()); var ups: [UInt8] = []; for _ in 0..<nu { ups.append(r.u8()) }
        while ups.count < UpgradeID.allCases.count { ups.append(0) }
        g.upgrades = ups
        g.unlocked = r.u16(); g.lose = LoseReason(rawValue: r.u8()) ?? .none; g.customersServed = r.u16(); g.customersLost = r.u16()
        g.wages = r.i32()
        let ntk = min(Int(r.u8()), 8); var tks: [TaskSnap] = []
        for _ in 0..<ntk {
            tks.append(TaskSnap(kind: TaskKind(rawValue: r.u8()) ?? .none, progress: r.u8(), target: r.u8(), timeLeft: r.f32(),
                                reward: Int16(bitPattern: r.u16()), point: r.v2(), done: r.bool()))
        }
        while tks.count < 4 { tks.append(TaskSnap()) }
        g.tasks = tks
        s.global = g

        let nc = r.count(max: 512)
        s.chars.reserveCapacity(nc)
        for _ in 0..<nc {
            var c = CharSnap()
            c.id = r.u32(); c.kind = CharKind(rawValue: r.u8()) ?? .customer; c.sub = r.u8(); c.slot = r.i8(); c.pos = r.v3(); c.yaw = r.angle(); c.speed = r.f32()
            c.mode = PhysMode(rawValue: r.u8()) ?? .normal; c.anim = Anim(rawValue: r.u8()) ?? .none; c.action = ActionKind(rawValue: r.u8()) ?? .none
            c.actionSeq = r.u8(); c.emote = Emote(rawValue: r.u8()) ?? .none
            c.carryKind = ItemKind(rawValue: r.u8()) ?? .none; c.carryCount = r.u8(); c.holding = r.u32(); c.heldBy = r.u32(); c.mood = r.u8()
            c.flags = CharFlags(rawValue: r.u16()); c.work = r.u8(); c.seed = r.u32(); c.order = r.u8(); c.got = r.u8()
            c.extraKind = ItemKind(rawValue: r.u8()) ?? .none; c.extraOrder = r.u8(); c.extraGot = r.u8()
            s.chars.append(c)
        }
        let ni = r.count(max: 1024)
        for _ in 0..<ni {
            var it = ItemSnap()
            it.id = r.u32(); it.kind = ItemKind(rawValue: r.u8()) ?? .none; it.pos = r.v3(); it.yaw = r.angle(); it.count = r.u16()
            s.items.append(it)
        }
        let ns = r.count(max: 128)
        for _ in 0..<ns {
            var st = StationSnap()
            st.unlocked = r.bool(); st.stackKind = ItemKind(rawValue: r.u8()) ?? .none; st.count = r.u16(); st.cash = r.i32(); st.progress = r.u8()
            let n = Int(r.u8())
            for _ in 0..<n { st.slotState.append(r.u8()) }
            for _ in 0..<n { st.slotProgress.append(r.u8()) }
            st.onFire = r.bool(); st.manned = r.bool()
            s.stations.append(st)
        }
        let nt = r.count(max: 64)
        for _ in 0..<nt { s.tables.append(TableSnap(unlocked: r.bool(), dirty: r.bool(), tip: r.u16())) }
        let nm = r.count(max: 512)
        for _ in 0..<nm {
            var m = MessSnap()
            m.id = r.u32(); m.kind = MessKind(rawValue: r.u8()) ?? .spill; m.pos = r.v2(); m.radius = r.f32(); m.clean = r.u8(); m.fade = r.u8()
            s.messes.append(m)
        }
        let ncar = r.count(max: 64)
        for _ in 0..<ncar {
            var c = CarSnap()
            c.id = r.u32(); c.pos = r.v3(); c.yaw = r.angle(); c.color = r.u8(); c.state = r.u8(); c.mood = r.u8(); c.order = r.u8(); c.got = r.u8(); c.honk = r.bool()
            s.cars.append(c)
        }
        let nf = r.count(max: 256)
        for _ in 0..<nf { s.fires.append(FireSnap(x: r.u8(), z: r.u8(), intensity: r.u8())) }
        let np = r.count(max: 64)
        for _ in 0..<np {
            var p = PadSnap()
            p.unlock = UnlockID(rawValue: r.u8()) ?? .oven2; p.visible = r.bool(); p.paid = r.i32(); p.cost = r.i32()
            s.pads.append(p)
        }
        return r.ok ? s : nil
    }
}

extension GameEvent {
    func encode(into w: inout ByteWriter) { w.u8(kind.rawValue); w.v3(pos); w.u32(a); w.u32(b); w.i32(value); w.str(text) }
    static func decode(from r: inout ByteReader) -> GameEvent {
        GameEvent(kind: EventKind(rawValue: r.u8()) ?? .popup, pos: r.v3(), a: r.u32(), b: r.u32(), value: r.i32(), text: r.str())
    }
}

// MARK: - HUD

/// Everything the HUD needs, derived from the latest snapshot for the local player. Built ~10x/second on the game loop
/// and published to SwiftUI on the main thread.
struct HUDState: Equatable {
    var phase: GamePhase = .lobby
    var day = 1
    var timeLeft: Float = 0           // seconds left in the shift (or prep countdown / last call)
    var shiftProgress: Float = 0      // 0...1 through the day
    var money = 0
    var rent = 0
    var earnedToday = 0
    var rep: Float = Tune.startRep    // 0...100
    var goblinTime = false
    var inspectorHere = false
    var role: Role = .cook
    var carryKind: ItemKind = .none
    var carryCount = 0
    var carryMax = Tune.carryBase
    var held = false                  // show the MASH button
    var knocked = false
    var abilityReady: Float = 1       // 0...1 cooldown fill for the ability button
    var slapReady: Float = 1
    var canEat = false
    var panel: PanelKind = .none      // HR / Upgrade panel open for the local player
    var upgrades: [Int] = Array(repeating: 0, count: UpgradeID.allCases.count)
    var holdingSomeone = false
    var hasExtinguisher = false
    var wages = 0                     // hired staff wages due tonight
    var task = TaskSnap()             // the local player's current task

    static let empty = HUDState()
}
