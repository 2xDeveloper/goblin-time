import Foundation
import simd

// Personal goals per player slot (world.tasks / world.taskBase).
// Only humans get tasks, only during the shift / last call. Progress is read from world.stats (minus taskBase);
// patrol and boba keep their own count in TaskSnap.progress.
enum Tasks {
    private static let timerKeys = (0..<4).map { "task.t\($0)" }
    private static let lastKeys = (0..<4).map { "task.last\($0)" }
    private static let bobaKeys = (0..<4).map { "task.boba\($0)" }

    static let doneCardSeconds: Float = 2.5
    static let gapSeconds: Float = 2.0
    static let firstGapSeconds: Float = 1.5
    static let patrolRadius: Float = 1.3

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        let active = w.phase == .shift || w.phase == .lastCall
        for slot in 0..<4 {
            var human = false
            var who: Character? = nil
            if active, slot < w.players.count, !w.players[slot].isBot, let c = w.staff(slot: slot), !c.isBot, !c.dead {
                human = true; who = c
            }
            guard human, let c = who else {
                if w.tasks[slot] != TaskSnap() { w.tasks[slot] = TaskSnap(); w.dayValues[timerKeys[slot]] = firstGapSeconds }
                continue
            }
            step(w, slot, c, dt)
        }
    }

    // MARK: Per-slot state machine

    private static func step(_ w: World, _ slot: Int, _ c: Character, _ dt: Float) {
        let tk = timerKeys[slot]
        var t = w.tasks[slot]

        if t.kind == .none {
            let left = (w.dayValues[tk] ?? firstGapSeconds) - dt
            if left <= 0 { roll(w, slot, c) } else { w.dayValues[tk] = left }
            return
        }
        if t.done {
            let left = (w.dayValues[tk] ?? doneCardSeconds) - dt
            if left <= 0 { w.tasks[slot] = TaskSnap(); w.dayValues[tk] = gapSeconds } else { w.dayValues[tk] = left }
            return
        }
        // Goblin time takes over everyone's task; when it ends the bonk task goes away.
        if w.goblinTime > 0 && t.kind != .bonkGoblins { roll(w, slot, c); return }
        if w.goblinTime <= 0 && t.kind == .bonkGoblins { roll(w, slot, c); return }

        t.timeLeft -= dt
        if t.timeLeft <= 0 { roll(w, slot, c); return }

        let target = Int(t.target)
        var progress = Int(t.progress)
        switch t.kind {
        case .patrol:
            if dist2D(c.pos.xz, t.point) < patrolRadius {
                progress += 1
                if progress < target { t.point = pickCheckpoint(w, from: t.point, minDist: 6) }
                w.popup("CHECKPOINT", at: c.pos, style: .good)
            }
        case .makeBoba:
            let key = bobaKeys[slot]
            let now: Float = c.carryKind == .boba ? Float(c.carryCount) : 0
            let last = w.dayValues[key] ?? 0
            if now > last { progress += Int(now - last) }
            w.dayValues[key] = now
        default:
            progress = Int(statValue(w, slot, t.kind) - w.taskBase[slot])
        }
        progress = max(0, min(progress, target))
        t.progress = UInt8(progress)

        if progress >= target && target > 0 {
            t.done = true
            t.timeLeft = 0
            w.tasks[slot] = t
            w.dayValues[tk] = doneCardSeconds
            // by: -1 so the reward is not counted as cash the player "collected" (awards, collectCash tasks).
            w.addMoney(Int(t.reward), at: c.pos, by: -1)
            w.popup("TASK DONE +$\(t.reward)", at: c.pos, style: .huge)
            w.emit(.upgrade, at: c.pos, a: c.id)
            return
        }
        w.tasks[slot] = t
    }

    private static func statValue(_ w: World, _ slot: Int, _ kind: TaskKind) -> Int32 {
        let s = w.stats[slot]
        switch kind {
        case .bakePizzas: return s.pizzasMade
        case .deliverPizzas: return s.pizzasDelivered
        case .collectCash: return s.cashCollected
        case .cleanUp: return s.messesCleaned + s.tablesCleaned
        case .stopTrouble: return s.troubleStopped
        case .bonkGoblins: return s.goblinsBonked
        case .yeet: return s.yeets
        default: return 0
        }
    }

    // MARK: Picking a new task

    /// Candidate kinds with weights for this player right now.
    static func candidates(_ w: World, _ slot: Int) -> [(TaskKind, Int)] {
        var out: [(TaskKind, Int)] = []
        switch Role(rawValue: UInt8(slot)) ?? .cook {
        case .cook:
            out = [(.bakePizzas, 4), (.deliverPizzas, 3)]
        case .cashier:
            out = [(.deliverPizzas, 2), (.collectCash, 3)]
            if w.isUnlocked(.bobaBar) { out.append((.makeBoba, 2)) }
        case .janitor:
            out = [(.cleanUp, 5)]
        case .security:
            out = [(.patrol, 3)]
            if w.day >= 1 { out.append((.stopTrouble, 3)) }
        }
        out.append((.yeet, 1))
        return out
    }

    static func roll(_ w: World, _ slot: Int, _ c: Character) {
        let lastKey = lastKeys[slot]
        let last = TaskKind(rawValue: UInt8(max(0, min(255, Int(w.dayValues[lastKey] ?? 0))))) ?? .none
        var kind: TaskKind
        if w.goblinTime > 0 {
            kind = .bonkGoblins
        } else {
            var cands = candidates(w, slot)
            if cands.count > 1 { cands.removeAll { $0.0 == last } }
            var total = 0
            for x in cands { total += x.1 }
            var r = w.rng.int(max(1, total))
            kind = cands.first?.0 ?? .yeet
            for x in cands { if r < x.1 { kind = x.0; break }; r -= x.1 }
        }
        start(w, slot, c, kind)
        w.dayValues[lastKey] = Float(kind.rawValue)
    }

    /// Set up a fresh task of `kind` for the slot (targets/rewards scale with the day).
    static func start(_ w: World, _ slot: Int, _ c: Character, _ kind: TaskKind) {
        let day = max(1, w.day)
        let grow = Int((day - 1) / 2)             // extra items per 2 days
        var target = 1
        var perUnit: Float = 4
        var time = w.rng.range(60, 100)
        var point = V2.zero
        switch kind {
        case .bakePizzas: target = 5 + w.rng.int(4) + min(grow, 3); perUnit = 4
        case .deliverPizzas: target = 6 + w.rng.int(5) + min(grow, 3); perUnit = 3.5
        case .collectCash: target = 40 + 10 * w.rng.int(9) + min(day * 10, 100); target = min(target, 250); perUnit = 0.35
        case .cleanUp: target = 3 + w.rng.int(4) + min(grow, 2); perUnit = 6
        case .stopTrouble: target = 1 + w.rng.int(3) + (day >= 4 ? 1 : 0); perUnit = 12
        case .bonkGoblins: target = 3 + w.rng.int(3) + min(grow, 2); perUnit = 7; time = 60
        case .patrol:
            target = 3; perUnit = 8; time = 75
            point = pickCheckpoint(w, from: c.pos.xz, minDist: 6)
        case .yeet: target = 2; perUnit = 15; time = 80
        case .makeBoba: target = 3 + w.rng.int(4) + min(grow, 2); perUnit = 6
        case .none: break
        }
        let scale = min(3, 1 + 0.2 * Float(day - 1))
        var reward = Int((perUnit * Float(target) * scale / 5).rounded()) * 5
        reward = max(15, min(reward, 400))

        var t = TaskSnap()
        t.kind = kind
        t.target = UInt8(max(1, min(target, 250)))
        t.timeLeft = time
        t.reward = Int16(reward)
        t.point = point
        w.tasks[slot] = t
        // Baselines: stats for most tasks, carried cups for boba.
        w.taskBase[slot] = statValue(w, slot, kind)
        if kind == .makeBoba { w.dayValues[bobaKeys[slot]] = c.carryKind == .boba ? Float(c.carryCount) : 0 }
    }

    // MARK: Patrol checkpoints

    /// A random walkable open spot in the dining room (and the party room once it is open), never in a locked area.
    static func pickCheckpoint(_ w: World, from: V2, minDist: Float) -> V2 {
        let L = w.level
        var best = V2(25.5, 14.5)
        var bestD: Float = -1
        for attempt in 0..<60 {
            let x = 4 + w.rng.int(26)
            let z = 9 + w.rng.int(11)
            let g = GridPos(x, z)
            guard L.walkable(g, rule: .anywhere), L.zone(g) == .front else { continue }
            let p = L.center(g)
            if L.isLockedArea(p) { continue }
            let d = dist2D(p, from)
            if d >= minDist && attempt < 55 { return p }
            if d > bestD { bestD = d; best = p }
        }
        return best
    }
}
