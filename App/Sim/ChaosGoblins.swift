import Foundation
import simd

// GOBLIN TIME: goblins crawl out of the vents, steal pizzas, bite customers, drop slime and poop.
// Whack one (any staff hit) and it poofs into $3. When the timer ends the survivors run back into the vents.

extension Chaos {
    /// Start GOBLIN TIME now (also used by the -goblin debug launch flag).
    static func startGoblinTime(_ sim: Simulation) {
        let w = sim.world
        ensureDay(w)
        guard w.goblinTime <= 0 else { return }
        let n = Tune.goblinCount(day: w.day)
        w.goblinTime = Tune.goblinTimeLength
        w.dayValues["chaos.gobLeft"] = Float(n)
        w.dayValues["chaos.gobGap"] = 5 / Float(max(n, 1))
        w.dayValues["chaos.gobT"] = 0
        w.emit(.goblinTimeStart)
        w.banner(pick(w, Lines.goblinStart), seconds: 3)
    }

    /// Counts the goblin clock down, spawns the pending goblins, ends the event.
    static func updateGoblinSpawns(_ sim: Simulation, _ dt: Float) {
        let w = sim.world
        guard w.goblinTime > 0 else { return }
        w.goblinTime -= dt
        if w.goblinTime <= 0 {
            w.goblinTime = 0
            w.dayValues["chaos.gobLeft"] = 0
            w.emit(.goblinTimeEnd)
            w.banner(pick(w, Lines.goblinEnd), seconds: 2.5)
            for g in w.characters where !g.dead && g.kind == .goblin && g.ai == .goblinRoam { g.ai = .goblinFlee }
            return
        }
        var left = Int(w.dayValues["chaos.gobLeft"] ?? 0)
        guard left > 0 else { return }
        var t = (w.dayValues["chaos.gobT"] ?? 0) - dt
        if t <= 0 {
            spawnGoblin(sim)
            left -= 1
            t = w.dayValues["chaos.gobGap"] ?? 0.6
            w.dayValues["chaos.gobLeft"] = Float(left)
        }
        w.dayValues["chaos.gobT"] = t
    }

    static func spawnGoblin(_ sim: Simulation) {
        let w = sim.world
        let vents = sim.level.vents.filter { w.stations[$0].unlocked }
        guard !vents.isEmpty else { return }
        let vent = vents[w.rng.int(vents.count)]
        let base = sim.level.standPos(vent)
        let p = base + V2(w.rng.range(-0.3, 0.3), w.rng.range(-0.3, 0.3))
        let g = w.spawn(.goblin, at: p)
        g.name = "Goblin"
        g.ai = .goblinRoam
        w.emit(.goblinSpawn, at: g.pos, a: g.id)
        w.voice(g, mood: 3)
        w.bubble(g, pick(w, Lines.goblin), force: true)
    }

    static func enterGoblin(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        c.baseSpeed = Tune.goblinSpeed
        c.anim = .none
        switch c.ai {
        case .goblinRoam:
            c.aiTarget = pickWander(sim, c)
            if c.vars["chaos.cackle"] == nil {
                c.vars["chaos.cackle"] = w.rng.range(2, 5)
                c.vars["chaos.dropT"] = w.rng.range(3, 6)
            }
        case .goblinFlee:
            c.aiTarget = nearestVent(sim, from: c.pos2)
        default:
            break   // goblinSteal sets its own target when it picks the pizza
        }
    }

    /// Next place to wander: sometimes a customer, otherwise a random spot in the kitchen or dining room.
    static func pickWander(_ sim: Simulation, _ c: Character) -> V2 {
        let w = sim.world
        if w.rng.chance(0.4) {
            var cust: [Character] = []
            for o in w.characters where !o.dead && o.kind == .customer && o.mode == .normal { cust.append(o) }
            if !cust.isEmpty {
                let o = cust[w.rng.int(cust.count)]
                return o.pos2
            }
        }
        return randomPoint(sim, kitchen: true, front: true)
    }

    static func goblinUpdate(_ sim: Simulation, _ c: Character, _ dt: Float) {
        let w = sim.world
        // Any goblin on the floor got whacked by someone: poof.
        if c.mode == .knocked { goblinBonked(sim, c); return }
        if frozen(c) { return }
        // The event is over (or it never was): everyone not carrying a pizza heads home.
        if w.goblinTime <= 0 && c.ai == .goblinRoam { c.ai = .goblinFlee; return }

        // Mischief: cackle, slime and poop
        let cackle = (c.vars["chaos.cackle"] ?? 4) - dt
        if cackle <= 0 {
            w.emit(.goblinCackle, at: c.pos, a: c.id)
            w.voice(c, mood: 3)
            w.bubble(c, pick(w, Lines.goblin))
            c.vars["chaos.cackle"] = w.rng.range(6, 10)
        } else {
            c.vars["chaos.cackle"] = cackle
        }
        let drop = (c.vars["chaos.dropT"] ?? 4) - dt
        if drop <= 0 {
            if w.messes.count < 30 { w.addMess(w.rng.chance(0.6) ? .slime : .poop, at: c.pos2, radius: 0.5) }
            c.vars["chaos.dropT"] = w.rng.range(5, 8)
        } else {
            c.vars["chaos.dropT"] = drop
        }

        switch c.ai {
        case .goblinRoam: roam(sim, c, dt)
        case .goblinSteal: stealRun(sim, c)
        default: fleeToVent(sim, c)
        }
    }

    static func roam(_ sim: Simulation, _ c: Character, _ dt: Float) {
        let w = sim.world

        // Look for something to steal
        let scan = (c.vars["chaos.scan"] ?? 0) - dt
        if scan <= 0 {
            c.vars["chaos.scan"] = w.rng.range(1.2, 2.2)
            for si in [sim.level.shelf, sim.level.tray] {
                let st = w.stations[si]
                if st.unlocked && st.count > 0 && simd_distance(c.pos2, st.def.center) < 6 && w.rng.chance(0.65) {
                    c.targetStation = si
                    c.ai = .goblinSteal
                    return
                }
            }
        } else {
            c.vars["chaos.scan"] = scan
        }

        // Bite a customer standing right here
        let biteCD = max(0, (c.vars["chaos.biteCD"] ?? 0) - dt)
        c.vars["chaos.biteCD"] = biteCD
        if biteCD <= 0 {
            for o in w.characters where !o.dead && o.kind == .customer && o.mode == .normal {
                if simd_distance(o.pos2, c.pos2) < 0.95 {
                    c.vars["chaos.biteCD"] = 3
                    c.doAction(.bite)
                    face(c, toward: o.pos2, dt: 1)
                    Combat.knock(sim, o, dir: normOrZero(o.pos2 - c.pos2), force: 3, time: 0.8, by: c.id)
                    o.patience = max(0, o.patience - 0.3)
                    w.bubble(c, pick(w, Lines.goblin))
                    if w.rng.chance(0.3) { makePanic(o) }
                    break
                }
            }
        }

        // Knock over the trash bin
        let binCD = max(0, (c.vars["chaos.binCD"] ?? 0) - dt)
        c.vars["chaos.binCD"] = binCD
        let bin = w.stations[sim.level.bin]
        if binCD <= 0 && bin.count > 0 && simd_distance(c.pos2, bin.def.center) < 1.7 && w.rng.chance(0.5) {
            c.vars["chaos.binCD"] = 10
            bin.count = 0
            bin.stackKind = .none
            for _ in 0..<2 {
                let a = w.rng.range(0, 2 * Float.pi)
                let p = sim.level.nearestWalkable(bin.def.center + V2(sin(a), cos(a)) * w.rng.range(0.7, 1.4))
                w.addMess(.trash, at: p, radius: 0.6)
            }
            w.emit(.goblinCackle, at: c.pos, a: c.id)
            w.popup("TRASH EVERYWHERE", at: c.pos, style: .bad)
        }

        // Wander
        let pause = (c.vars["chaos.pause"] ?? 0)
        if pause > 0 {
            c.vars["chaos.pause"] = pause - dt
            c.wish = .zero
        } else if sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.5) {
            c.vars["chaos.pause"] = w.rng.range(0.2, 0.9)
            c.aiTarget = pickWander(sim, c)
        }
    }

    /// goblinSteal: walk to the pizza stack, grab one, run for the vent and vanish with it.
    static func stealRun(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        if c.carryCount == 0 {
            guard c.targetStation >= 0, c.targetStation < w.stations.count else { c.ai = .goblinRoam; return }
            let st = w.stations[c.targetStation]
            guard st.count > 0 else { c.targetStation = -1; c.ai = .goblinRoam; return }
            let stand = nearestStand(sim, st, from: c.pos2)
            guard sim.paths.goTo(c, stand, rule: .anywhere, arrive: 0.5) else { return }
            st.count -= 1
            if st.count == 0 { st.stackKind = .none }
            c.setCarry(.pizza, 1)
            c.lootKind = .pizza
            c.lootCount = 1
            c.aiTarget = nearestVent(sim, from: c.pos2)
            w.emit(.goblinCackle, at: c.pos, a: c.id)
            w.bubble(c, "MINE", force: true)
        } else {
            if sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.7) {
                w.popup("PIZZA STOLEN", at: c.pos, style: .bad)
                w.remove(c)
            }
        }
    }

    static func fleeToVent(_ sim: Simulation, _ c: Character) {
        if sim.paths.goTo(c, c.aiTarget, rule: .anywhere, arrive: 0.7) {
            sim.world.remove(c)
        }
    }

    static func goblinBonked(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        w.emit(.goblinBonk, at: c.pos, a: c.id, b: c.launchedBy)
        w.popup(pick(w, Lines.goblinBonk), at: c.pos, style: .good)
        w.spawnItem(.cash, count: 3, at: V3(c.pos.x, 0.9, c.pos.z), vel: V3(0, 3.5, 0))
        if c.carryCount > 0 {
            w.scatter(c.carryKind, count: c.carryCount, at: c.pos)
            c.setCarry(.none, 0)
        }
        w.stat(slotOf(sim, c.launchedBy)) { $0.goblinsBonked += 1 }
        w.remove(c)
    }
}
