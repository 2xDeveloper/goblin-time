import Foundation
import simd

// Troublemakers: complainers / drivers (rage), thieves (steal, flee), dashers (dash), queue fights (fight),
// thrown-out / given-up customers (ejected), customers running from fire or goblin bites (panic).

extension Chaos {
    static let panicLines = ["AAAAAAA", "NOPE NOPE NOPE", "I'M OUT", "WHY IS IT LIKE THIS", "RUN!!"]

    // MARK: - Entering a state (runs once, the first tick the AI state is seen)

    static func enterState(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        c.speedMul = 1
        c.flags.subtract([.sneaking, .sitting, .eating, .waiting, .filming])
        switch c.ai {
        case .rage:
            releaseSpots(w, c)
            c.trouble = true
            c.vars["chaos.bad"] = 1
            c.flags.insert(.angry)
            c.anim = .rage
            c.baseSpeed = Tune.ragerSpeed
            c.vars["chaos.bub"] = 4
            c.vars["chaos.slapT"] = 0.6
            c.vars["chaos.trashT"] = 0
            w.emit(.complainerRage, at: c.pos, a: c.id)
            w.bubble(c, pick(w, Lines.complainer), force: true)
            w.voice(c, mood: 2)
        case .steal:
            releaseSpots(w, c)
            c.trouble = true
            c.vars["chaos.bad"] = 1
            c.flags.insert(.sneaking)
            c.anim = .sneak
            c.baseSpeed = Tune.customerSpeed
            c.speedMul = 0.65
            c.targetStation = -1
            c.vars["chaos.idleT"] = 0
        case .flee:
            c.trouble = true
            c.vars["chaos.bad"] = 1
            c.anim = .none
            c.baseSpeed = Tune.thiefSpeed
            c.aiTarget = exitTarget(sim, from: c.pos2, allowSide: true)
        case .dash:
            releaseSpots(w, c)
            c.trouble = true
            c.vars["chaos.bad"] = 1
            c.anim = .none
            c.baseSpeed = Tune.staffSpeed
            c.aiTarget = exitTarget(sim, from: c.pos2, allowSide: true)
            w.emit(.dash, at: c.pos, a: c.id)
            w.popup(pick(w, Lines.dash), at: c.pos, style: .bad)
            w.bubble(c, pick(w, Lines.dash), force: true)
            w.voice(c, mood: 1)
        case .fight:
            releaseSpots(w, c)
            c.trouble = true
            c.vars["chaos.bad"] = 1
            c.flags.insert(.angry)
            c.anim = .fight
            c.vars["chaos.slapT"] = w.rng.range(0.2, 1.0)
        case .ejected:
            releaseSpots(w, c)
            c.trouble = false
            c.flags.insert(.ejected)
            c.anim = c.flags.contains(.crying) ? .cry : .none
            c.baseSpeed = max(c.baseSpeed, Tune.ragerSpeed)
            c.aiTarget = nearestSpawn(sim, from: c.pos2)
        case .panic:
            releaseSpots(w, c)
            c.anim = .panic
            c.baseSpeed = Tune.customerSpeed * 1.7
            c.aiTarget = exitTarget(sim, from: c.pos2, allowSide: false)
            w.emit(.scream, at: c.pos, a: c.id)
            w.voice(c, mood: 2)
            w.bubble(c, pick(w, panicLines), force: true)
        case .goblinRoam, .goblinSteal, .goblinFlee:
            enterGoblin(sim, c)
        case .inspect, .inspectLeave:
            enterInspector(sim, c)
        default:
            break
        }
    }

    // MARK: - Rage (complainer / driver)

    static func rageUpdate(_ sim: Simulation, _ c: Character, _ dt: Float, hit: Bool) {
        let w = sim.world
        if hit && hitByStaff(sim, c) { c.vars["chaos.knocks", default: 0] += 1 }
        c.hits = max(c.hits, Int(c.vars["chaos.knocks"] ?? 0))
        if c.hits >= 3 { giveUp(sim, c); return }
        w.changeRep(-0.4 * dt)
        if c.mode != .normal { c.wish = .zero; return }
        c.anim = .rage

        let bub = (c.vars["chaos.bub"] ?? 4) - dt
        if bub <= 0 {
            w.bubble(c, pick(w, Lines.complainer), force: true)
            w.voice(c, mood: 2)
            c.vars["chaos.bub"] = w.rng.range(3.6, 4.6)
        } else {
            c.vars["chaos.bub"] = bub
        }

        if c.stunTime > 0 {
            c.wish = .zero
            c.flags.insert(.dizzy)
            return
        }
        c.flags.remove(.dizzy)

        // The manager is talking to them (Bots.driveManager keeps chaos.mgrHold topped up): they stand still and listen.
        if let hold = c.vars["chaos.mgrHold"], hold > 0 {
            c.vars["chaos.mgrHold"] = hold - dt
            c.wish = .zero
            if let m = w.char(c.refs["chaos.mgr"] ?? 0) { face(c, toward: m.pos2, dt: dt) }
            return
        }

        // Trash the pickup tray / shelf when standing next to them
        var trashing = false
        for si in [sim.level.tray, sim.level.shelf] {
            let st = w.stations[si]
            if st.count > 0 && simd_distance(c.pos2, st.def.center) < 2.6 {
                trashing = true
                let t = (c.vars["chaos.trashT"] ?? 0) + dt
                if t >= Tune.complainerTrashInterval {
                    c.vars["chaos.trashT"] = 0
                    let n = min(2, st.count)
                    st.count -= n
                    if st.count == 0 { st.stackKind = .none }
                    w.scatter(.pizza, count: n, at: V3(xz: st.def.center))
                    let jitter = V2(w.rng.range(-0.6, 0.6), w.rng.range(-0.6, 0.6))
                    w.addMess(.splat, at: sim.level.nearestWalkable(st.def.center + jitter), radius: 0.5)
                    w.emit(.splat, at: V3(xz: st.def.center), a: c.id)
                    c.doAction(.throwItem)
                } else {
                    c.vars["chaos.trashT"] = t
                }
                break
            }
        }
        if !trashing { c.vars["chaos.trashT"] = 0 }

        // Chase the cashier (or whoever is closest) and slap them
        guard let target = ragerTarget(sim, c) else { c.wish = .zero; return }
        if simd_distance(c.pos2, target.pos2) > 1.2 {
            sim.paths.goTo(c, target.pos2, rule: .anywhere, arrive: 1.0)
        } else {
            c.wish = .zero
            face(c, toward: target.pos2, dt: dt)
            let t = (c.vars["chaos.slapT"] ?? 0.6) - dt
            if t <= 0 && target.mode == .normal {
                c.vars["chaos.slapT"] = Tune.complainerSlapInterval
                c.doAction(.slap)
                Combat.knock(sim, target, dir: normOrZero(target.pos2 - c.pos2), force: Tune.slapPush, time: 1.0, by: c.id)
                w.emit(.slap, at: target.pos, a: c.id, b: target.id)
                w.popup("MA'AM??", at: target.pos, style: .bad)
            } else {
                c.vars["chaos.slapT"] = max(t, 0)
            }
        }
    }

    static func ragerTarget(_ sim: Simulation, _ c: Character) -> Character? {
        let w = sim.world
        if let cashier = w.staff(slot: Int(Role.cashier.rawValue)) { return cashier }
        var best: Character? = nil
        var bd = Float.greatestFiniteMagnitude
        for s in w.characters where !s.dead && s.kind == .staff {
            let d = simd_distance(s.pos2, c.pos2)
            if d < bd { bd = d; best = s }
        }
        return best
    }

    static func giveUp(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        c.flags.remove(.angry)
        c.flags.remove(.dizzy)
        c.flags.insert(.crying)
        w.bubble(c, pick(w, Lines.complainerLeave), force: true)
        credit(sim, c)
        w.changeRep(2)
        c.wish = .zero
        c.ai = .ejected
    }

    // MARK: - Thief

    static func lootAvailable(_ w: World, _ si: Int) -> Bool {
        guard si >= 0 && si < w.stations.count else { return false }
        let st = w.stations[si]
        guard st.unlocked else { return false }
        switch st.def.kind {
        case .shelf, .tray: return st.count > 0
        case .cashPile: return st.cash > 20
        default: return false
        }
    }

    static func pickLootTarget(_ sim: Simulation, _ c: Character) -> Int? {
        let w = sim.world
        var best = -1
        var bestScore = -Float.greatestFiniteMagnitude
        for si in [sim.level.shelf, sim.level.tray] where lootAvailable(w, si) {
            let st = w.stations[si]
            let score = Float(min(st.count, 4) * w.pizzaPrice) - simd_distance(c.pos2, st.def.center) * 0.8
            if score > bestScore { bestScore = score; best = si }
        }
        for si in sim.level.cashPiles where lootAvailable(w, si) {
            let st = w.stations[si]
            let score = Float(st.cash) - simd_distance(c.pos2, st.def.center) * 0.8
            if score > bestScore { bestScore = score; best = si }
        }
        return best >= 0 ? best : nil
    }

    static func stealUpdate(_ sim: Simulation, _ c: Character, _ dt: Float) {
        let w = sim.world
        if frozen(c) { return }
        c.anim = .sneak
        if !lootAvailable(w, c.targetStation) {
            c.targetStation = pickLootTarget(sim, c) ?? -1
        }
        guard c.targetStation >= 0 else {
            // nothing worth stealing: stand around, give up after a while
            c.wish = .zero
            let idle = (c.vars["chaos.idleT"] ?? 0) + dt
            c.vars["chaos.idleT"] = idle
            if idle > 30 {
                c.trouble = false
                c.vars["chaos.bad"] = 0
                c.flags.remove(.sneaking)
                c.anim = .none
                c.speedMul = 1
                c.ai = .leave
            }
            return
        }
        c.vars["chaos.idleT"] = 0
        let st = w.stations[c.targetStation]
        let stand = nearestStand(sim, st, from: c.pos2)
        guard sim.paths.goTo(c, stand, rule: .anywhere, arrive: 0.45) else { return }
        if st.def.kind == .cashPile {
            c.lootKind = .cash
            c.lootCount = st.cash
            st.cash = 0
        } else {
            let n = min(4, st.count)
            st.count -= n
            if st.count == 0 { st.stackKind = .none }
            c.setCarry(.pizza, n)
            c.lootKind = .pizza
            c.lootCount = n
        }
        w.emit(.thiefSteal, at: c.pos, a: c.id)
        w.bubble(c, pick(w, Lines.thief), force: true)
        c.targetStation = -1
        c.ai = .flee
    }

    static func fleeUpdate(_ sim: Simulation, _ c: Character, _ dt: Float, hit: Bool) {
        let w = sim.world
        if hit && c.lootCount > 0 { thiefCaught(sim, c); return }
        if frozen(c) { return }
        sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.3)
        if !sim.level.isInside(c.pos2) {
            w.changeRep(-4)
            w.popup("THIEF GOT AWAY", at: c.pos, style: .bad)
            w.remove(c)
        }
    }

    static func thiefCaught(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        if c.carryCount > 0 {
            w.scatter(c.carryKind, count: c.carryCount, at: c.pos)
            c.setCarry(.none, 0)
        }
        if c.lootKind == .cash && c.lootCount > 0 {
            w.spawnItem(.cash, count: c.lootCount, at: V3(c.pos.x, 0.9, c.pos.z), vel: V3(0, 3.5, 0))
        }
        c.lootKind = .none
        c.lootCount = 0
        credit(sim, c)
        w.emit(.thiefCaught, at: c.pos, a: c.id, b: c.launchedBy)
        w.popup(pick(w, Lines.thiefCaught), at: c.pos, style: .good)
        c.ai = .ejected
    }

    // MARK: - Dine and dash

    static func dashUpdate(_ sim: Simulation, _ c: Character, _ dt: Float, hit: Bool) {
        let w = sim.world
        if hit {
            let value = max(1, c.order) * w.pizzaPrice
            w.spawnItem(.cash, count: value, at: V3(c.pos.x, 0.9, c.pos.z), vel: V3(0, 3.5, 0))
            credit(sim, c)
            w.popup(pick(w, Lines.thiefCaught), at: c.pos, style: .good)
            c.ai = .ejected
            return
        }
        if frozen(c) { return }
        sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.3)
        if !sim.level.isInside(c.pos2) {
            w.changeRep(-3)
            w.popup("NO TIP EITHER", at: c.pos, style: .bad)
            w.remove(c)
        }
    }

    // MARK: - Fights in the queue

    /// Two neighbors in a queue start brawling. Returns false if nobody is lined up.
    @discardableResult
    static func startFight(_ sim: Simulation) -> Bool {
        let w = sim.world
        let q = w.characters.filter { !$0.dead && $0.kind == .customer && $0.ai == .queue && $0.mode == .normal }
        guard q.count >= 2 else { return false }
        var adjacent: [(Character, Character)] = []
        var near: [(Character, Character)] = []
        for i in 0..<q.count {
            for j in (i + 1)..<q.count {
                let a = q[i], b = q[j]
                if a.register >= 0 && a.register == b.register && abs(a.queueSpot - b.queueSpot) == 1 {
                    adjacent.append((a, b))
                } else if simd_distance(a.pos2, b.pos2) < 1.6 {
                    near.append((a, b))
                }
            }
        }
        let pool = adjacent.isEmpty ? near : adjacent
        guard !pool.isEmpty else { return false }
        let (a, b) = pool[w.rng.int(pool.count)]
        a.targetID = b.id
        b.targetID = a.id
        a.ai = .fight
        b.ai = .fight
        w.emit(.fightStart, at: V3(xz: (a.pos2 + b.pos2) * 0.5), a: a.id, b: b.id)
        w.bubble(a, pick(w, Lines.fight), force: true)
        w.bubble(b, pick(w, Lines.fight), force: true)
        w.voice(a, mood: 2)
        w.voice(b, mood: 2)
        return true
    }

    static func fightUpdate(_ sim: Simulation, _ c: Character, _ dt: Float, hit: Bool) {
        let w = sim.world
        guard let p = w.char(c.targetID), p.ai == .fight else {
            // partner is gone: this one storms off alone
            w.emit(.fightEnd, at: c.pos, a: c.id)
            c.ai = .ejected
            return
        }
        // Resolved by a staff member: a hit on either fighter, or a yell (stun)
        if hit {
            endFight(sim, c, p, slot: slotOf(sim, c.launchedBy))
            return
        }
        if p.stunTime > 0 || c.stunTime > 0 {
            endFight(sim, c, p, slot: Int(Role.cashier.rawValue))
            return
        }
        // Nobody stepped in
        if c.aiTimer >= 20 {
            w.changeRep(-6)
            w.changeRep(-6)
            w.emit(.fightEnd, at: V3(xz: (c.pos2 + p.pos2) * 0.5), a: c.id, b: p.id)
            c.ai = .ejected
            p.ai = .ejected
            return
        }
        if c.mode != .normal { c.wish = .zero; return }
        c.wish = .zero
        c.anim = .fight
        face(c, toward: p.pos2, dt: dt)
        let t = (c.vars["chaos.slapT"] ?? 0.5) - dt
        if t <= 0 {
            c.vars["chaos.slapT"] = 1
            c.doAction(.slap)
            w.emit(.slap, at: c.pos, a: c.id, b: p.id)
        } else {
            c.vars["chaos.slapT"] = t
        }
        if c.id < p.id {
            w.changeRep(-0.3 * dt)
            for o in w.characters where !o.dead && o.kind == .customer && o.id != c.id && o.id != p.id && !isChaosState(o.ai) {
                if simd_distance(o.pos2, c.pos2) < 2 || simd_distance(o.pos2, p.pos2) < 2 {
                    o.patience = max(0, o.patience - 0.04 * dt)
                }
            }
        }
    }

    static func endFight(_ sim: Simulation, _ a: Character, _ b: Character, slot: Int) {
        let w = sim.world
        w.stat(slot) { $0.troubleStopped += 1 }
        w.emit(.fightEnd, at: V3(xz: (a.pos2 + b.pos2) * 0.5), a: a.id, b: b.id)
        for x in [a, b] {
            x.vars["chaos.credited"] = 1
            x.ai = .ejected
        }
        w.bubble(a, pick(w, Lines.angryLeave), force: true)
    }

    // MARK: - Ejected (thrown out, gave up, or fight over): leave and vanish

    static func ejectedUpdate(_ sim: Simulation, _ c: Character, _ dt: Float) {
        if frozen(c) { return }
        let arrived = sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.6)
        if arrived || c.aiTimer > 25 || c.pos.z > 25 || c.pos.x < -0.5 {
            sim.world.remove(c)
        }
    }

    // MARK: - Panic (fire, goblin bites): run outside screaming, then storm off for good

    static func panicUpdate(_ sim: Simulation, _ c: Character, _ dt: Float) {
        if frozen(c) { return }
        c.anim = .panic
        sim.paths.goTo(c, c.aiTarget, rule: .customer, arrive: 0.4)
        if !sim.level.isInside(c.pos2) || c.aiTimer > 25 {
            c.baseSpeed = Tune.customerSpeed
            c.anim = .none
            c.ai = .leaveAngry
        }
    }

    /// Sends a calm customer running outside (fire, goblin bite).
    static func makePanic(_ c: Character) {
        guard c.kind == .customer, !c.dead else { return }
        switch c.ai {
        case .leave, .leaveAngry, .panic: return
        default: break
        }
        if isChaosState(c.ai) { return }
        c.ai = .panic
    }
}
