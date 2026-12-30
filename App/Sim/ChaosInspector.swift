import Foundation
import simd

// The health inspector: walks around the shop writing things up, then gives a verdict on the way out.

extension Chaos {
    /// Send the health inspector in now (debug flag -inspector).
    static func spawnInspector(_ sim: Simulation) {
        let w = sim.world
        ensureDay(w)
        if w.inspectorID != 0, w.char(w.inspectorID) != nil { return }
        let c = w.spawn(.inspector, at: sim.level.inspectorSpawn)
        c.name = "Inspector"
        c.ai = .inspect
        w.inspectorID = c.id
        w.emit(.inspectorArrive, at: c.pos, a: c.id)
        w.banner(pick(w, Lines.inspectorArrive), seconds: 3)
    }

    static func enterInspector(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        switch c.ai {
        case .inspect:
            c.baseSpeed = Tune.inspectorSpeed
            c.anim = .inspect
            c.aiTarget = randomPoint(sim, kitchen: false, front: true)
            c.vars["chaos.pause"] = 0
            if w.inspectorID == 0 { w.inspectorID = c.id }
        default:
            c.anim = .none
            c.baseSpeed = (c.vars["chaos.storm"] ?? 0) == 1 ? 3.4 : Tune.inspectorSpeed
            c.aiTarget = exitTarget(sim, from: c.pos2, allowSide: false)
        }
    }

    static func inspectorUpdate(_ sim: Simulation, _ c: Character, _ dt: Float, hit: Bool) {
        let w = sim.world
        if c.ai == .inspect {
            if hit && hitByStaff(sim, c) {
                // Slapped the inspector: an extra issue and an angry exit.
                c.vars["chaos.issues", default: 0] += 1
                w.changeRep(-25)
                w.popup("-25 REP", at: c.pos, style: .bad)
                w.bubble(c, pick(w, Lines.inspectorSlapped), force: true)
                c.vars["chaos.storm"] = 1
                giveVerdict(sim, c)
                c.ai = .inspectLeave
                return
            }
            if frozen(c) { return }
            c.anim = .inspect
            scanWriteUps(sim, c, dt)
            if c.aiTimer >= Tune.inspectorStay {
                giveVerdict(sim, c)
                c.ai = .inspectLeave
                return
            }
            let pause = c.vars["chaos.pause"] ?? 0
            if pause > 0 {
                c.vars["chaos.pause"] = pause - dt
                c.wish = .zero
            } else if sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.6) {
                c.vars["chaos.pause"] = w.rng.range(1.2, 2.8)
                c.aiTarget = randomPoint(sim, kitchen: true, front: true)
                if w.rng.chance(0.4) { w.bubble(c, pick(w, Lines.inspector)) }
            }
        } else {
            if frozen(c) { return }
            sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.5)
            if !sim.level.isInside(c.pos2) || c.aiTimer > 45 {
                if w.inspectorID == c.id { w.inspectorID = 0 }
                w.remove(c)
            }
        }
    }

    static func writeUp(_ sim: Simulation, _ c: Character, rep: Float, text: String, at p: V3) {
        let w = sim.world
        c.vars["chaos.issues", default: 0] += 1
        // One visit can cost at most 24 rep: a bad inspection hurts, it doesn't end the run by itself.
        let spent = c.vars["chaos.penalty"] ?? 0
        let take = max(0, min(rep, 24 - spent))
        c.vars["chaos.penalty"] = spent + take
        if take > 0 { w.changeRep(-take) }
        w.popup(take > 0 ? text : "*writes it down*", at: p, style: .bad)
    }

    static func scanWriteUps(_ sim: Simulation, _ c: Character, _ dt: Float) {
        let w = sim.world

        // Messes
        for m in w.messes where !m.dead && !m.reported && m.kind != .wet && m.kind != .foam {
            if simd_distance(m.pos, c.pos2) <= 4.5 {
                m.reported = true
                writeUp(sim, c, rep: 4, text: "-4 REP", at: V3(xz: m.pos))
            }
        }
        // Fire
        if !w.fires.isEmpty && (c.vars["chaos.fire"] ?? 0) == 0 && sim.level.isInside(c.pos2) {
            c.vars["chaos.fire"] = 1
            writeUp(sim, c, rep: 10, text: "-10 REP", at: c.pos)
        }
        // Goblins
        // Goblins: one write-up per visit, however many there are.
        if (c.vars["chaos.gobSeen"] ?? 0) == 0,
           let g = w.characters.first(where: { !$0.dead && $0.kind == .goblin && simd_distance($0.pos2, c.pos2) <= 8 }) {
            c.vars["chaos.gobSeen"] = 1
            writeUp(sim, c, rep: 8, text: "GOBLIN INFESTATION -8", at: g.pos)
        }
        // Unprofessional behavior (staff on the floor, fights)
        let cd = (c.vars["chaos.unprofCD"] ?? 0) - dt
        if cd <= 0 {
            c.vars["chaos.unprofCD"] = 0
            for s in w.characters where !s.dead && s.id != c.id && simd_distance(s.pos2, c.pos2) <= 5 {
                let down = s.kind == .staff && (s.mode == .knocked || s.mode == .flying)
                if down || s.ai == .fight || s.anim == .fight {
                    c.vars["chaos.unprofCD"] = 5
                    writeUp(sim, c, rep: 3, text: "UNPROFESSIONAL", at: s.pos)
                    break
                }
            }
        } else {
            c.vars["chaos.unprofCD"] = cd
        }
    }

    static func giveVerdict(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        let issues = Int(c.vars["chaos.issues"] ?? 0)
        if issues == 0 {
            w.changeRep(15)
            w.addMoney(100, at: c.pos)
            w.emit(.inspectorPass, at: c.pos, a: c.id)
            w.popup(pick(w, Lines.inspectorPass), at: c.pos, style: .huge)
        } else {
            w.emit(.inspectorFail, at: c.pos, a: c.id)
            w.popup(pick(w, Lines.inspectorFail), at: c.pos, style: .huge)
        }
        w.emit(.inspectorVerdict, at: c.pos, a: c.id, value: Int32(issues == 0 ? 1 : 0))
    }
}
