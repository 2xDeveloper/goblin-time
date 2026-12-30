import Foundation
import simd

// The hired manager (calms customers, handles complainers, nags slackers) and chaos on the bigger map
// (nothing in a locked area, exits through the right door).

@discardableResult
func addManager(_ r: Rig, at p: V2) -> Character {
    let m = r.w.spawn(.manager, at: p)
    m.name = "Manager"
    return m
}

func testManager() {
    // ---- A complainer meets the manager: they stop, talk, and leave satisfied, +2 rep.
    let r = Rig(day: 2)
    let w = r.w
    let cashier = r.staff(.cashier)
    let m = addManager(r, at: V2(31.5, 12.5))
    let k = r.customer(.complainer, .rage, at: V2(25.5, 13.5))
    let rep0 = w.rep
    var slapsAtMeeting = -1
    var heldStill = true
    let done = r.run(until: { k.ai == .ejected }, max: 25, each: {
        if cashier.mode == .knocked { cashier.mode = .normal }
        if (k.vars["chaos.mgrHold"] ?? 0) > 0 {
            if slapsAtMeeting < 0 { slapsAtMeeting = r.count(.slap) }
            if k.speed > 0.3 { heldStill = false }
        }
    })
    check("manager: a raging complainer is calmed and leaves", done)
    check("manager: both talk (manager line + complainer line)", r.bubbles.contains { Lines.managerToComplainer.contains($0) } && r.bubbles.contains { Lines.complainerMeetsManager.contains($0) })
    check("manager: the slapping stops while they talk", slapsAtMeeting >= 0 && r.count(.slap) == slapsAtMeeting && heldStill, "slaps \(r.count(.slap)) at meeting \(slapsAtMeeting)")
    check("manager: satisfied complainer is no longer a troublemaker", !k.trouble && !k.flags.contains(.angry) && !k.flags.contains(.crying) && k.anim != .rage)
    check("manager: rep +2 for it (minus the rage drain)", w.rep - rep0 > -3, "delta \(w.rep - rep0)")
    check("manager: stood close while they talked", simd_distance(m.pos2, k.pos2) < 2.5 || r.gone(k), "d \(simd_distance(m.pos2, k.pos2))")
    let left = r.run(until: { r.gone(k) }, max: 25)
    check("manager: the satisfied complainer leaves the shop", left)

    // ---- A raging driver counts too.
    let r2 = Rig(day: 2)
    _ = addManager(r2, at: V2(30.5, 12.5))
    let d2 = r2.customer(.driver, .rage, at: V2(27.5, 14.5))
    let ok2 = r2.run(until: { d2.ai == .ejected }, max: 25, each: { if r2.staff(.cashier).mode == .knocked { r2.staff(.cashier).mode = .normal } })
    check("manager: a raging drive-thru driver too", ok2)

    // ---- Yells now and then.
    let r3 = Rig(day: 1)
    _ = addManager(r3, at: V2(27.5, 13.5))
    r3.run(40)
    let yells = r3.count(.managerYell)
    check("manager: yells every ~8-12 s", yells >= 2 && yells <= 12, "yells \(yells)")
    check("manager: bubble is one of the manager lines", r3.bubbles.contains { Lines.manager.contains($0) })

    // ---- Calms customers near him.
    func patienceAfter(withManager: Bool) -> Float {
        let rr = Rig(day: 1)
        let m = withManager ? addManager(rr, at: V2(25.5, 13.5)) : nil
        rr.w.spawnTimer = 1e9
        let c = rr.customer(.normal, .waitFood, at: V2(26.5, 13.5))
        c.order = 2; c.patience = 0.5
        rr.run(5, each: { m?.pos = V3(xz: c.pos2 + V2(1.5, 0)) })      // keep the manager 1.5 m away
        return c.patience
    }
    let calm = patienceAfter(withManager: true), tense = patienceAfter(withManager: false)
    check("manager: customers within 4 m gain patience", calm > tense + 0.25, "with \(calm) without \(tense)")

    // ---- Nags a human who dances.
    let r4 = Rig(day: 1)
    r4.w.spawnTimer = 1e9
    let cook = r4.staff(.cook)
    _ = addManager(r4, at: V2(24.5, 5.5))
    r4.run(until: { r4.bubbles.contains { Lines.managerToSlacker.contains($0) } }, max: 20, each: {
        cook.anim = .dance; cook.emote = .griddy; cook.emoteTime = 2.6
    })
    check("manager: walks over to a dancing player and says so", r4.bubbles.contains { Lines.managerToSlacker.contains($0) })

    // ---- Nags a human who stands around.
    let r5 = Rig(day: 1)
    r5.w.spawnTimer = 1e9
    let sec = r5.staff(.security)
    _ = addManager(r5, at: V2(27.5, 12.5))
    let nagged = r5.run(until: { r5.bubbles.contains { Lines.managerToSlacker.contains($0) } }, max: 30)
    check("manager: nags a player standing around for 6+ s", nagged, "sec idle \(sec.vars["mgr.idle"] ?? -1)")

    // ---- Knocked: does nothing.
    let r6 = Rig(day: 1)
    r6.w.spawnTimer = 1e9
    let m6 = addManager(r6, at: V2(27.5, 12.5))
    m6.mode = .knocked; m6.modeTime = 99
    let p6 = m6.pos2
    r6.run(15, each: { m6.mode = .knocked; m6.modeTime = 99 })
    check("manager: knocked = no walking, no yelling", simd_distance(m6.pos2, p6) < 0.2 && r6.count(.managerYell) == 0, "moved \(simd_distance(m6.pos2, p6)) yells \(r6.count(.managerYell))")

    // ---- Wanders between staff.
    let r7 = Rig(day: 1)
    r7.w.spawnTimer = 1e9
    let m7 = addManager(r7, at: V2(29.5, 11.5))
    var covered = Set<Int>()
    r7.run(60, each: {
        for s in r7.w.staffMembers where simd_distance(s.pos2, m7.pos2) < 3 { covered.insert(Int(s.slot)) }
    })
    check("manager: wanders between staff (visits 2+ of them)", covered.count >= 2, "visited slots \(covered.sorted())")
    check("manager: stays out of locked areas", !r7.level.isLockedArea(m7.pos2))
}

func testBiggerMap() {
    // ---- Random spots (inspector / goblin wandering) are never in a closed wing.
    let r = Rig(day: 3)
    var bad = 0
    for _ in 0..<400 {
        for (k, f) in [(true, true), (true, false), (false, true)] {
            let p = Chaos.randomPoint(r.sim, kitchen: k, front: f)
            if r.level.isLockedArea(p) { bad += 1 }
        }
    }
    check("bigger map: random wander spots never in a locked area", bad == 0, "bad \(bad)")

    // ---- Goblins only come out of open vents.
    let r2 = Rig(day: 3)
    Chaos.startGoblinTime(r2.sim)
    for _ in 0..<80 { Chaos.spawnGoblin(r2.sim) }
    check("bigger map: goblins spawn only at unlocked vents (boba vent closed)", r2.w.goblins.count == 80 && r2.w.goblins.allSatisfy { !r2.level.isLockedArea($0.pos2) })

    // ---- Goblin time on the real tick: nobody wanders into the closed wing.
    let r3 = Rig(day: 3)
    r3.w.spawnTimer = 1e9
    Chaos.startGoblinTime(r3.sim)
    var locked = 0
    r3.run(40, each: { for g in r3.w.goblins where r3.level.isLockedArea(g.pos2) { locked += 1 } })
    check("bigger map: goblins never enter a locked area", locked == 0, "ticks \(locked)")

    // ---- The inspector only walks in open areas.
    let r4 = Rig(day: 4)
    r4.w.spawnTimer = 1e9
    Chaos.spawnInspector(r4.sim)
    var lockedI = 0
    r4.run(50, each: { if let i = r4.w.char(r4.w.inspectorID), r4.level.isLockedArea(i.pos2) { lockedI += 1 } })
    check("bigger map: the inspector never enters a locked area", lockedI == 0, "ticks \(lockedI)")

    // ---- Exits: nearest open door.
    let L = r.level
    let main = L.exitPoint
    check("exits: from the dining room -> main entrance", simd_distance(Chaos.exitTarget(r.sim, from: V2(26, 15), allowSide: true), main) < 0.01)
    let closedWing = Chaos.exitTarget(r.sim, from: V2(8.5, 15), allowSide: true)
    check("exits: party room closed -> main entrance", simd_distance(closedWing, main) < 0.01)
    L.setUnlocked([.partyRoom])
    let openWing = Chaos.exitTarget(r.sim, from: V2(8.5, 15), allowSide: true)
    check("exits: party room open, runner inside it -> its own street door", openWing.x > 7.5 && openWing.x < 10.5 && openWing.y > 21, "\(openWing)")
    let fromDining = Chaos.exitTarget(r.sim, from: V2(26, 15), allowSide: true)
    check("exits: party room open, runner in the dining room -> main entrance", simd_distance(fromDining, main) < 0.01)
    let fromKitchen = Chaos.exitTarget(r.sim, from: V2(20, 5), allowSide: true)
    check("exits: runner in the kitchen -> main entrance", simd_distance(fromKitchen, main) < 0.01)
    L.setUnlocked([])

    // ---- Thieves and dashers run to an open exit on the real tick (main shop).
    let r5 = Rig(day: 5)
    r5.w.spawnTimer = 1e9
    let d = r5.customer(.dasher, .dash, at: V2(20.5, 14.5))
    d.order = 2
    let gone = r5.run(until: { r5.gone(d) }, max: 12)
    check("bigger map: a dasher in the dining room still gets out the main door", gone)
    check("bigger map: fights only start in lines", {
        let rr = Rig(day: 2)
        rr.w.spawnTimer = 1e9
        rr.customer(.normal, .eating, at: V2(20.5, 14.5)); rr.customer(.normal, .eating, at: V2(21.5, 14.5))
        return !Chaos.startFight(rr.sim)
    }())
}
