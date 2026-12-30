import Foundation
import simd

// The hired manager (kind .manager). Walks between busy staff (World.workSpeed gives everyone near him +30%),
// yells "CHOP CHOP" now and then, nags human players who dance or stand around, calms customers within 4 m, and is
// the one person a raging complainer actually wants to talk to: they stop, talk for a moment and leave satisfied (+2 rep).
// He can be slapped, grabbed and yeeted like anyone; a knocked/held/flying manager does nothing.
//
// Scratch state (manager): mgr.yellT, mgr.pickT, mgr.meet, mgr.spoke, refs mgr.complainer / mgr.focus / mgr.slacker
// Scratch state (human staff): mgr.idle (seconds standing around), mgr.cool (seconds until he may nag again)
// The complainer is frozen through their own var chaos.mgrHold (counted down in Chaos.rageUpdate) + refs chaos.mgr.
extension Bots {
    static let managerCalmRadius: Float = 4
    static let managerSlackRadius: Float = 7
    static let managerMeetRadius: Float = 1.6
    static let managerMeetTime: Float = 2.0

    static func driveManager(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world, L = sim.level
        c.wish = .zero
        guard !c.dead else { return }
        // Not working: lobby / results / game over.
        switch w.phase {
        case .prep, .shift, .lastCall: break
        default: return
        }
        // Knocked, held, flying or stunned: does nothing (and drops any meeting).
        guard c.mode == .normal, c.stunTime <= 0 else { c.vars["mgr.meet"] = 0; c.vars["mgr.spoke"] = 0; return }

        trackSlackers(sim, dt)
        let working = w.phase != .prep

        // ---- Customers near him calm down.
        if working {
            for ch in w.characters where ch.kind == .customer && !ch.dead && ch.mode == .normal && !ch.trouble {
                switch ch.ai {
                case .queue, .ordering, .waitFood, .seekSeat, .toSeat, .enter:
                    if simd_distance(ch.pos2, c.pos2) <= managerCalmRadius { ch.patience = min(1, ch.patience + Tune.managerCalm * dt) }
                default: break
                }
            }
        }

        // ---- Yell now and then.
        if working {
            var t = (c.vars["mgr.yellT"] ?? -1)
            if t < 0 { t = w.rng.range(5, 9) }          // first yell a little after the doors open
            t -= dt
            if t <= 0 {
                w.emit(.managerYell, at: c.pos, a: c.id)
                w.bubble(c, Lines.pick(Lines.manager, &w.rng), force: true)
                t = w.rng.range(8, 12)
            }
            c.vars["mgr.yellT"] = t
        }

        // ---- COMPLAINER. A raging complainer/driver wants the manager. Go to them.
        if working, let k = findRager(sim, c) {
            c.refs["mgr.complainer"] = k.id
            let d = simd_distance(c.pos2, k.pos2)
            if d > managerMeetRadius {
                c.vars["mgr.meet"] = 0; c.vars["mgr.spoke"] = 0
                sim.paths.goTo(c, k.pos2, rule: .anywhere, arrive: managerMeetRadius - 0.3)
                return
            }
            meetComplainer(sim, c, k, dt: dt)
            return
        }
        c.vars["mgr.meet"] = 0; c.vars["mgr.spoke"] = 0
        c.refs["mgr.complainer"] = 0

        // ---- Slackers: a human who dances or stands around gets a talking-to.
        if working, let s = findSlacker(sim, c) {
            c.refs["mgr.slacker"] = s.id
            if simd_distance(c.pos2, s.pos2) > 1.8 {
                sim.paths.goTo(c, s.pos2, rule: .anywhere, arrive: 1.5)
            } else {
                face(c, s.pos2, dt: dt)
                w.bubble(c, Lines.pick(Lines.managerToSlacker, &w.rng), force: true)
                w.emit(.managerYell, at: c.pos, a: c.id)
                s.vars["mgr.cool"] = 18
                s.vars["mgr.idle"] = 0
                c.refs["mgr.slacker"] = 0
            }
            return
        }
        c.refs["mgr.slacker"] = 0

        // ---- Otherwise wander between busy staff (everyone within Tune.managerRadius works faster).
        var pickT = (c.vars["mgr.pickT"] ?? 0) - dt
        if pickT <= 0 || w.char(c.refs["mgr.focus"] ?? 0) == nil {
            pickT = w.rng.range(3.5, 6)
            c.refs["mgr.focus"] = pickFocus(sim, c)?.id ?? 0
        }
        c.vars["mgr.pickT"] = pickT
        if let f = w.char(c.refs["mgr.focus"] ?? 0) {
            sim.paths.goTo(c, f.pos2, rule: .anywhere, arrive: 2.0, speedMul: 0.8)
        } else {
            sim.paths.goTo(c, L.managerHome, rule: .anywhere, arrive: 0.6, speedMul: 0.8)
        }
    }

    // MARK: Complainer

    private static func findRager(_ sim: Simulation, _ c: Character) -> Character? {
        let w = sim.world
        var best: Character? = nil
        var bd = Float.greatestFiniteMagnitude
        for k in w.characters where k.kind == .customer && !k.dead && k.ai == .rage && k.mode == .normal
            && (k.custType == .complainer || k.custType == .driver) && !sim.level.isLockedArea(k.pos2) {
            var d = simd_distance(k.pos2, c.pos2)
            if k.id == (c.refs["mgr.complainer"] ?? 0) { d -= 2 }
            if d < bd { bd = d; best = k }
        }
        return best
    }

    private static func meetComplainer(_ sim: Simulation, _ c: Character, _ k: Character, dt: Float) {
        let w = sim.world
        face(c, k.pos2, dt: dt)
        c.vars["mgr.meet"] = (c.vars["mgr.meet"] ?? 0) + dt
        let t = c.vars["mgr.meet"] ?? 0
        k.vars["chaos.mgrHold"] = 0.2                 // Chaos.rageUpdate: they stop slapping and just stand there
        k.refs["chaos.mgr"] = c.id
        if (c.vars["mgr.spoke"] ?? 0) == 0 {
            c.vars["mgr.spoke"] = 1
            w.bubble(c, Lines.pick(Lines.managerToComplainer, &w.rng), force: true)
        }
        if t >= 0.9 && (c.vars["mgr.spoke"] ?? 0) == 1 {
            c.vars["mgr.spoke"] = 2
            w.bubble(k, Lines.pick(Lines.complainerMeetsManager, &w.rng), force: true)
        }
        guard t >= managerMeetTime else { return }
        // They leave satisfied.
        c.vars["mgr.meet"] = 0; c.vars["mgr.spoke"] = 0
        c.refs["mgr.complainer"] = 0
        k.vars["chaos.mgrHold"] = 0
        k.vars["chaos.bad"] = 0
        k.trouble = false
        k.flags.remove(.angry)
        k.flags.remove(.dizzy)
        k.anim = .none
        k.ai = .ejected
        w.changeRep(2)
        w.popup("+2 REP", at: k.pos, style: .good)
    }

    // MARK: Slackers

    /// Human staff: counts how long each has been standing around; dancing counts at once.
    private static func trackSlackers(_ sim: Simulation, _ dt: Float) {
        for s in sim.world.characters where s.kind == .staff && !s.isBot && !s.dead {
            if let cd = s.vars["mgr.cool"], cd > 0 { s.vars["mgr.cool"] = max(0, cd - dt) }
            let idle = s.mode == .normal && s.speed < 0.3 && s.work <= 0 && s.anim != .mop && s.anim != .work
            if s.anim == .dance || s.emote != .none { s.vars["mgr.idle"] = max(s.vars["mgr.idle"] ?? 0, 6.01) }
            else if idle { s.vars["mgr.idle"] = (s.vars["mgr.idle"] ?? 0) + dt }
            else { s.vars["mgr.idle"] = 0 }
        }
    }

    private static func findSlacker(_ sim: Simulation, _ c: Character) -> Character? {
        var best: Character? = nil
        var bd = Float.greatestFiniteMagnitude
        for s in sim.world.characters where s.kind == .staff && !s.isBot && !s.dead && s.mode == .normal {
            guard (s.vars["mgr.idle"] ?? 0) > 6, (s.vars["mgr.cool"] ?? 0) <= 0 else { continue }
            let d = simd_distance(s.pos2, c.pos2)
            if d <= managerSlackRadius, d < bd { bd = d; best = s }
        }
        return best
    }

    // MARK: Wandering

    /// The staff member whose surroundings hold the most other staff (so the +30% reaches the most people), with a little stickiness.
    private static func pickFocus(_ sim: Simulation, _ c: Character) -> Character? {
        let w = sim.world
        let staff = w.characters.filter { $0.kind == .staff && !$0.dead && $0.mode == .normal && !sim.level.isLockedArea($0.pos2) }
        var best: Character? = nil
        var bs = -Float.greatestFiniteMagnitude
        let sticky = c.refs["mgr.focus"] ?? 0
        for s in staff {
            var n: Float = 0
            for o in staff where o !== s && simd_distance(o.pos2, s.pos2) <= Tune.managerRadius { n += 1 }
            var sc = n * 2 + Float(hash32(s.seed &+ w.tick / 90) & 0xFF) / 255 * 2.5
            if s.anim == .work || s.isCarrying || s.speed > 0.5 { sc += 1 }
            if s.id == sticky { sc -= 3 }                      // move on to somebody else
            sc -= simd_distance(s.pos2, c.pos2) * 0.04
            if sc > bs { bs = sc; best = s }
        }
        return best
    }

    private static func face(_ c: Character, _ p: V2, dt: Float) {
        let d = p - c.pos2
        if simd_length(d) > 0.05 { c.yaw = angleLerp(c.yaw, yawOf(d), min(1, Tune.turnRate * dt)) }
    }
}
