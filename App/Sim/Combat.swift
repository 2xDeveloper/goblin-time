import Foundation
import simd

// Button presses (slap, grab/throw, role abilities, emotes, eating, mash) and knockdowns.
// Other systems call knock/launch/release. Role abilities and emotes live in PhysicsAbilities.swift.

enum Combat {
    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world

        // Timers + flags.
        for c in w.characters where !c.dead {
            tickTimers(sim, c, dt: dt)
        }

        // Divers knock whoever they touch.
        for c in w.characters where !c.dead && c.mode == .diving {
            PhysicsAbilities.diveHit(sim, c)
        }

        // Button presses (staff only).
        for c in w.characters where !c.dead && c.kind == .staff && !c.presses.isEmpty {
            for p in c.presses {
                if c.dead { break }
                if c.mode == .held {
                    if p.button == .mash { mash(sim, c) }
                    continue
                }
                guard c.canAct else { continue }
                switch p.button {
                case .slap: slap(sim, c)
                case .grab: grab(sim, c)
                case .ability: PhysicsAbilities.ability(sim, c)
                case .emote: PhysicsAbilities.emote(sim, c, p.emote)
                case .eat: eat(sim, c)
                case .mash: break
                case .drop: drop(sim, c)
                }
            }
        }

        // Flags reflect timers that presses may just have started.
        for c in w.characters where !c.dead { syncFlags(c) }
    }

    private static func syncFlags(_ c: Character) {
        if c.turboTime > 0 { c.flags.insert(.turbo) } else { c.flags.remove(.turbo) }
        if c.splatTime > 0 { c.flags.insert(.splat) } else { c.flags.remove(.splat) }
        if c.eatTime > 0 { c.flags.insert(.eating) } else { c.flags.remove(.eating) }
    }

    // MARK: - Public knock / launch / release

    /// Knock a character to the floor. `dir` = push direction (XZ), `force` = push speed, `time` = seconds down.
    /// `by` = who did it (0 = the world). Drops what they carry, releases anyone they hold.
    static func knock(_ sim: Simulation, _ c: Character, dir: V2, force: Float, time: Float, by: EntityID) {
        knockImpl(sim, c, dir: dir, force: force, time: time, by: by, countStat: true, scatterCarry: true)
    }

    static func knockImpl(_ sim: Simulation, _ c: Character, dir: V2, force: Float, time: Float, by: EntityID, countStat: Bool, scatterCarry: Bool) {
        if c.mode == .held || c.dead { return }
        let w = sim.world
        let wasKnocked = c.mode == .knocked
        c.mode = .knocked
        c.modeTime = wasKnocked ? max(c.modeTime, time) : time
        let d = normOrZero(dir)
        c.vel = V3(d.x * force, 0, d.y * force)
        c.pos.y = 0
        c.flags.insert(.dizzy)
        if c.holding != 0 { release(sim, c) }
        if scatterCarry { spillCarry(sim, c) }
        c.launchedBy = by
        c.needsRepath = true
        if c.emoteTime > 0 { c.emoteTime = 0; c.emote = .none; if c.anim == .dance { c.anim = .none } }
        if countStat && c.kind == .staff { w.stat(c.slot) { $0.timesKnocked += 1 } }
        w.emit(.knock, at: c.pos, a: c.id, b: by)
    }

    /// Throw/launch a character into the air (thrown, hit by a car, explosion of comedy).
    static func launch(_ sim: Simulation, _ c: Character, vel: V3, by: EntityID) {
        if c.dead { return }
        let w = sim.world
        if c.holding != 0 { release(sim, c) }
        if let h = w.char(c.heldBy), h.holding == c.id { h.holding = 0 }
        c.heldBy = 0
        c.mode = .flying
        c.modeTime = 0
        c.vel = vel
        if c.pos.y < 0.05 { c.pos.y = 0.05 }
        c.flags.remove(.sitting)
        spillCarry(sim, c)
        c.launchedBy = by
        c.needsRepath = true
        c.vars["phys.flyT"] = 0
        if c.emoteTime > 0 { c.emoteTime = 0; c.emote = .none; if c.anim == .dance { c.anim = .none } }
    }

    /// Let go of whoever `c` is holding (they drop to the floor).
    static func release(_ sim: Simulation, _ c: Character) {
        if let h = sim.world.char(c.holding), h.heldBy == c.id {
            h.heldBy = 0
            if h.mode == .held {
                h.mode = .knocked; h.modeTime = 0.6; h.vel = .zero; h.pos.y = 0
                h.needsRepath = true
                h.heldTime = 0; h.mash = 0
            }
        }
        c.holding = 0
    }

    private static func spillCarry(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        if c.isCarrying {
            w.scatter(c.carryKind, count: c.carryCount, at: c.pos)
            c.setCarry(.none, 0)
        }
        if c.lootCount > 0 && c.lootKind != .none {
            w.scatter(c.lootKind, count: c.lootCount, at: c.pos)
            c.lootKind = .none; c.lootCount = 0
        }
    }

    // MARK: - Timers

    private static func tickTimers(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        c.slapCD = max(0, c.slapCD - dt)
        c.abilityCD = max(0, c.abilityCD - dt)
        if c.turboTime > 0 { c.turboTime = max(0, c.turboTime - dt) }
        if c.stunTime > 0 { c.stunTime = max(0, c.stunTime - dt) }
        if c.splatTime > 0 { c.splatTime = max(0, c.splatTime - dt) }
        if c.eatTime > 0 { c.eatTime = max(0, c.eatTime - dt) }
        if let s = c.vars["phys.sprayCD"], s > 0 { c.vars["phys.sprayCD"] = max(0, s - dt) }

        syncFlags(c)

        // Emote: moving cancels the dance.
        if c.emoteTime > 0 {
            c.emoteTime = max(0, c.emoteTime - dt)
            let moving = simd_length(c.wish) > 0.15 && c.mode == .normal
            if moving || c.mode != .normal { c.emoteTime = 0 }
            if c.emoteTime > 0 { c.anim = .dance }
            else {
                c.emote = .none
                if c.anim == .dance { c.anim = .none }
            }
        }
        // Eating animation.
        if c.eatTime > 0 { c.anim = .eat }
        else if c.anim == .eat { c.anim = .none }
        if let b = c.vars["phys.burpT"], b > 0 {
            let nb = b - dt
            c.vars["phys.burpT"] = nb
            if nb <= 0 { c.vars["phys.burpT"] = nil; w.emit(.burp, at: c.pos, a: c.id) }
        }

        // Held bookkeeping: NPCs wriggle free on their own.
        if c.mode == .held {
            c.heldTime += dt
            if (c.kind != .staff || c.isBot) && c.heldTime > Tune.npcHeldEscape { escape(sim, c) }
        } else if c.heldTime != 0 {
            c.heldTime = 0
        }
    }

    // MARK: - Targeting

    /// Closest character in front of `c` within `range` (dot with facing > 0.25) that passes `filter`.
    static func closestInFront(_ sim: Simulation, _ c: Character, range: Float, minDot: Float = 0.25, _ filter: (Character) -> Bool) -> Character? {
        let f = c.facing
        var best: Character? = nil
        var bestD = Float.greatestFiniteMagnitude
        for o in sim.world.characters where !o.dead && o.id != c.id {
            if o.id == c.holding || o.flags.contains(.hidden) || o.carID != 0 { continue }
            let d = o.pos2 - c.pos2
            let dist = simd_length(d)
            if dist > range { continue }
            if dist > 0.35 && simd_dot(d / dist, f) <= minDot { continue }
            if !filter(o) { continue }
            if dist < bestD { bestD = dist; best = o }
        }
        return best
    }

    // MARK: - Slap

    static func slap(_ sim: Simulation, _ c: Character) {
        guard c.slapCD <= 0 else { return }
        let w = sim.world
        c.slapCD = Tune.slapCooldown
        c.doAction(.slap)
        w.stat(c.slot) { $0.slaps += 1 }
        guard let t = closestInFront(sim, c, range: Tune.slapRange, { $0.mode != .flying }) else {
            w.emit(.slap, at: c.pos + V3(c.facing.x, 0.8, c.facing.y), a: c.id, b: 0)
            return
        }
        let dir = normOrZero(t.pos2 - c.pos2).physNonZero(or: c.facing)
        switch t.kind {
        case .goblin:
            knock(sim, t, dir: dir, force: Tune.slapPush, time: Tune.slapKnock, by: c.id)
            w.popup(Lines.pick(Lines.slap, &w.rng), at: t.pos, style: .normal)
        case .inspector:
            knock(sim, t, dir: dir, force: Tune.slapPush, time: Tune.slapKnock, by: c.id)
            w.changeRep(-25)
            w.popup(Lines.pick(Lines.inspectorSlapped, &w.rng), at: t.pos, style: .bad)
        case .staff:
            knock(sim, t, dir: dir, force: Tune.slapPush, time: Tune.slapKnock, by: c.id)
            w.stat(c.slot) { $0.teamSlaps += 1 }
            w.popup(Lines.pick(Lines.teamSlap, &w.rng), at: t.pos, style: .aura)
        case .manager:
            knock(sim, t, dir: dir, force: Tune.slapPush, time: Tune.slapKnock, by: c.id)
            w.stat(c.slot) { $0.teamSlaps += 1 }
            w.popup(Lines.pick(Lines.managerSlapped, &w.rng), at: t.pos, style: .aura)
        case .customer:
            if t.trouble {
                knock(sim, t, dir: dir, force: Tune.slapPush, time: 2, by: c.id)
                t.hits += 1
                w.popup(Lines.pick(Lines.slap, &w.rng), at: t.pos, style: .good)
            } else {
                knock(sim, t, dir: dir, force: Tune.slapPush, time: Tune.slapKnock, by: c.id)
                t.patience = max(0, t.patience - 0.35)
                w.changeRep(-2)
                w.stat(c.slot) { $0.customersSlapped += 1 }
                w.popup(Lines.pick(Lines.customerSlapped, &w.rng), at: t.pos, style: .bad)
            }
        }
        w.emit(.slap, at: t.pos, a: c.id, b: t.id)
    }

    // MARK: - Grab / throw

    static func grab(_ sim: Simulation, _ c: Character) {
        let w = sim.world

        // 1. Holding someone: throw them.
        if c.holding != 0 {
            if let h = w.char(c.holding), h.heldBy == c.id, h.mode == .held {
                let f = c.facing
                c.holding = 0
                h.heldBy = 0
                h.mode = .normal   // launch() takes it from here
                launch(sim, h, vel: V3(f.x * Tune.throwSpeed, Tune.throwUp, f.y * Tune.throwSpeed), by: c.id)
                h.pos.y = max(h.pos.y, 1.2)
                h.heldTime = 0; h.mash = 0
                w.emit(.yeet, at: h.pos, a: c.id, b: h.id)
                w.popup(Lines.pick(Lines.yeet, &w.rng), at: c.pos, style: .huge)
                w.stat(c.slot) { $0.yeets += 1 }
                if c.kind == .staff && h.kind == .staff { w.stat(c.slot) { $0.teamSlaps += 1 } }
                c.doAction(.throwChar)
                return
            }
            c.holding = 0
        }

        // 2. Carrying: throw the top item (an extinguisher is just dropped).
        if c.isCarrying {
            let f = c.facing
            let from = V3(c.pos.x + f.x * 0.6, 1.4, c.pos.z + f.y * 0.6)
            if c.carryKind == .extinguisher {
                let it = w.spawnItem(.extinguisher, count: 1, at: from, vel: V3(f.x * 2, 1.5, f.y * 2))
                c.vars["phys.noPick"] = Float(it.id)
                c.setCarry(.none, 0)
                c.doAction(.throwItem)
                w.emit(.drop, at: c.pos, a: c.id)
                return
            }
            let kind = c.carryKind
            let it = w.spawnItem(kind, count: 1, at: from, vel: V3(f.x * Tune.itemThrowSpeed, 2.5, f.y * Tune.itemThrowSpeed))
            it.thrownBy = c.id
            c.setCarry(kind, c.carryCount - 1)
            c.doAction(.throwItem)
            return
        }

        // 3. Grab the closest person in front.
        let target = closestInFront(sim, c, range: Tune.grabRange) { o in
            o.mode != .held && o.mode != .flying && o.holding == 0
        }
        if let t = target {
            t.mode = .held
            t.heldBy = c.id
            c.holding = t.id
            t.heldTime = 0; t.mash = 0; t.modeTime = 0
            t.vel = .zero
            t.flags.remove(.sitting)
            t.needsRepath = true
            if t.isCarrying { w.scatter(t.carryKind, count: t.carryCount, at: t.pos); t.setCarry(.none, 0) }
            if t.lootCount > 0 && t.lootKind != .none { w.scatter(t.lootKind, count: t.lootCount, at: t.pos); t.lootKind = .none; t.lootCount = 0 }
            if t.emoteTime > 0 { t.emoteTime = 0; t.emote = .none; if t.anim == .dance { t.anim = .none } }
            if t.kind == .customer && !t.trouble { t.patience = max(0, t.patience - 0.3) }
            c.doAction(.grab)
            w.emit(.grab, at: t.pos, a: c.id, b: t.id)
            return
        }

        // 4. Pick up a loose item in reach.
        var bestItem: LooseItem? = nil
        var bestD = Float.greatestFiniteMagnitude
        for it in w.items where !it.dead && it.thrownBy == 0 {
            let d = simd_distance(it.pos.xz, c.pos2)
            if d < 1.2 && d < bestD && it.pos.y < 1.0 { bestD = d; bestItem = it }
        }
        if let it = bestItem, PhysicsItems.pickup(sim, c, it) {
            c.vars["phys.noPick"] = nil
            c.doAction(.grab)
            return
        }
        c.doAction(.grab)
    }

    // MARK: - Eat / mash / drop

    static func eat(_ sim: Simulation, _ c: Character) {
        guard c.eatTime <= 0, c.carryCount > 0, c.carryKind == .pizza || c.carryKind == .burnt else { return }
        let w = sim.world
        let kind = c.carryKind
        c.setCarry(kind, c.carryCount - 1)
        c.eatTime = Tune.playerEatTime
        c.doAction(.eat)
        w.stat(c.slot) { $0.pizzasEaten += 1 }
        w.popup(Lines.pick(Lines.eat, &w.rng), at: c.pos, style: .normal)
        w.emit(.eat, at: c.pos, a: c.id)
        c.vars["phys.burpT"] = 1.0
        if kind == .burnt {
            let f = c.facing
            w.addMess(.vomit, at: c.pos2 + f * 0.6, radius: 0.6)
            knockImpl(sim, c, dir: -f, force: 0, time: 1.0, by: 0, countStat: false, scatterCarry: false)
        }
    }

    static func mash(_ sim: Simulation, _ c: Character) {
        guard c.mode == .held else { return }
        c.mash += 1
        if c.mash >= Tune.mashToEscape { escape(sim, c) }
    }

    /// A held character breaks free.
    static func escape(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        let holderID = c.heldBy
        if let h = w.char(holderID), h.holding == c.id { h.holding = 0 }
        c.heldBy = 0
        c.mash = 0; c.heldTime = 0
        c.mode = .knocked
        c.modeTime = 0.5
        c.vel = .zero
        c.pos.y = 0
        c.needsRepath = true
        c.doAction(.escape)
        w.emit(.escape, at: c.pos, a: c.id, b: holderID)
        w.popup(Lines.pick(Lines.escape, &w.rng), at: c.pos, style: .good)
    }

    static func drop(_ sim: Simulation, _ c: Character) {
        guard c.isCarrying else { return }
        let w = sim.world
        let f = c.facing
        let it = w.spawnItem(c.carryKind, count: c.carryCount, at: V3(c.pos.x + f.x * 0.45, 0.3, c.pos.z + f.y * 0.45))
        it.spin = 0
        c.vars["phys.noPick"] = Float(it.id)
        c.setCarry(.none, 0)
        w.emit(.drop, at: c.pos, a: c.id)
    }
}

extension SIMD2 where Scalar == Float {
    /// self, or `fallback` when self is zero.
    func physNonZero(or fallback: SIMD2<Float>) -> SIMD2<Float> { (x == 0 && y == 0) ? fallback : self }
}
