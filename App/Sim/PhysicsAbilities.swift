import Foundation
import simd

// Role abilities (turbo, yell, mop swing, tackle), the extinguisher, tackle hits and emotes.

enum PhysicsAbilities {
    // MARK: Ability button

    static func ability(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        // Anyone carrying an extinguisher sprays instead of using their role ability.
        if c.carryKind == .extinguisher && c.carryCount > 0 {
            spray(sim, c)
            return
        }
        guard c.abilityCD <= 0 else { return }
        switch c.role {
        case .cook:
            c.turboTime = Tune.turboTime
            c.abilityCD = Tune.turboCooldown
            c.doAction(.turbo)
            w.popup(Lines.pick(Lines.turbo, &w.rng), at: c.pos, style: .huge)
            w.emit(.turbo, at: c.pos, a: c.id)
        case .cashier:
            c.abilityCD = Tune.yellCooldown
            c.doAction(.yell)
            for o in w.characters where !o.dead && o.kind == .customer && o.id != c.id {
                if simd_distance(o.pos2, c.pos2) > Tune.yellRadius { continue }
                if o.trouble { o.stunTime = max(o.stunTime, Tune.yellStun) }
                else { o.patience = min(1, o.patience + Tune.yellPatience) }
            }
            w.popup(Lines.pick(Lines.yell, &w.rng), at: c.pos, style: .huge)
            w.emit(.yell, at: c.pos, a: c.id)
        case .janitor:
            c.abilityCD = Tune.mopCooldown
            c.doAction(.mopSwing)
            let f = c.facing
            for o in w.characters where !o.dead && o.id != c.id {
                if o.id == c.holding || o.mode == .held || o.mode == .flying || o.flags.contains(.hidden) || o.carID != 0 { continue }
                let d = o.pos2 - c.pos2
                let dist = simd_length(d)
                if dist > Tune.mopRange { continue }
                if dist > 0.35 && simd_dot(d / dist, f) < 0.1 { continue }
                let dir = dist > 1e-3 ? d / dist : f
                Combat.knock(sim, o, dir: dir, force: 6, time: Tune.mopKnock, by: c.id)
                if o.kind == .staff { w.stat(c.slot) { $0.teamSlaps += 1 } }
                else if o.kind == .customer {
                    if o.trouble { o.hits += 1 } else { o.patience = max(0, o.patience - 0.2) }
                }
            }
            Chaos.cleanMesses(sim, at: c.pos2 + f * 1.0, radius: 1.4, by: c)
            w.emit(.mopSwing, at: c.pos, a: c.id)
        case .security:
            if c.holding != 0 { return }
            c.abilityCD = Tune.tackleCooldown
            c.mode = .diving
            c.modeTime = Tune.tackleTime
            let f = c.facing
            c.vel = V3(f.x * Tune.tackleSpeed, 0, f.y * Tune.tackleSpeed)
            c.doAction(.tackle)
            w.emit(.tackle, at: c.pos, a: c.id)
        }
    }

    // MARK: Extinguisher

    private static func spray(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        if (c.vars["phys.sprayCD"] ?? 0) > 0 { return }
        c.vars["phys.sprayCD"] = 0.35
        c.doAction(.spray)
        let f = c.facing
        let p = c.pos2 + f * 1.6
        Chaos.extinguish(sim, at: p, radius: 1.8)
        // Foam in front (renew an existing puddle instead of piling up hundreds).
        let spot = c.pos2 + f * 1.4
        var renewed = false
        for m in w.messes where !m.dead && m.kind == .foam && simd_distance(m.pos, spot) < 0.8 {
            m.life = m.lifeMax; renewed = true; break
        }
        if !renewed { w.addMess(.foam, at: spot, radius: 0.7) }
        // Faces in the cloud.
        for o in w.characters where !o.dead && o.id != c.id {
            if o.flags.contains(.hidden) || o.mode == .held { continue }
            let d = o.pos2 - c.pos2
            let dist = simd_length(d)
            if dist > Tune.sprayRange { continue }
            if dist > 0.4 && simd_dot(d / dist, f) < 0.6 { continue }
            o.splatTime = max(o.splatTime, 1.5)
            o.flags.insert(.splat)
        }
        w.emit(.spray, at: c.pos + V3(f.x * 1.0, 1.0, f.y * 1.0), a: c.id)
    }

    // MARK: Tackle

    /// A diving character knocks the first character it touches and stops.
    static func diveHit(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        for o in w.characters where !o.dead && o.id != c.id {
            if o.mode == .held || o.mode == .flying || o.flags.contains(.hidden) || o.carID != 0 { continue }
            if o.mode == .diving { continue }
            let reach = c.radius + o.radius + 0.25
            let d = o.pos2 - c.pos2
            if simd_length_squared(d) > reach * reach { continue }
            let dir = normOrZero(c.vel.xz).physNonZero(or: c.facing)
            Combat.knock(sim, o, dir: dir, force: 7, time: Tune.tackleKnock, by: c.id)
            if o.trouble { w.stat(c.slot) { $0.troubleStopped += 1 } }
            if o.kind == .staff && c.kind == .staff {
                w.stat(c.slot) { $0.teamSlaps += 1 }
                w.popup(Lines.pick(Lines.teamSlap, &w.rng), at: o.pos, style: .aura)
            } else {
                w.popup(Lines.pick(Lines.tackle, &w.rng), at: o.pos, style: .good)
            }
            w.emit(.tackleHit, at: o.pos, a: c.id, b: o.id)
            c.vel = V3(c.vel.x * 0.2, 0, c.vel.z * 0.2)
            c.modeTime = min(c.modeTime, 0.05)
            return
        }
    }

    // MARK: Emotes

    static func emote(_ sim: Simulation, _ c: Character, _ requested: Emote) {
        let w = sim.world
        var e = requested
        if e == .none {
            let pool = Emote.allCases.filter { $0 != .none }
            e = pool[w.rng.int(pool.count)]
        }
        c.emote = e
        c.emoteTime = Tune.emoteTime
        c.anim = .dance
        w.stat(c.slot) { $0.emotes += 1 }
        let list: [String]
        var style: PopupStyle = .normal
        switch e {
        case .griddy: list = Lines.griddy
        case .flop: list = Lines.flop
        case .laugh: list = Lines.laugh
        case .auraFarm: list = Lines.auraFarm; style = .aura
        case .flex: list = Lines.flex
        case .sixSeven: list = Lines.sixSeven
        case .none: list = []
        }
        w.popup(Lines.pick(list, &w.rng), at: c.pos, style: style)
        w.emit(.emote, at: c.pos, a: c.id, value: Int32(e.rawValue))
        if e == .flop {
            Combat.knockImpl(sim, c, dir: .zero, force: 0, time: 1.6, by: 0, countStat: false, scatterCarry: true)
        }
        // Customers nearby enjoy the show.
        for o in w.characters where !o.dead && o.kind == .customer && !o.trouble {
            if simd_distance(o.pos2, c.pos2) <= 4 { o.patience = min(1, o.patience + 0.05) }
        }
    }
}
