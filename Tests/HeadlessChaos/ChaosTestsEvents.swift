import Foundation
import simd

// GOBLIN TIME, the health inspector, fire, and the day schedule.

func testGoblinTime() {
    let r = Rig(day: 3)
    let w = r.w
    let sec = r.staff(.security)
    let shelf = w.stations[r.level.shelf]
    shelf.count = 20; shelf.stackKind = .pizza
    Chaos.startGoblinTime(r.sim)
    check("goblin: time starts", near(w.goblinTime, Tune.goblinTimeLength, 0.01) && r.count(.goblinTimeStart) == 0)
    r.run(6)
    let want = Tune.goblinCount(day: 3)
    check("goblin: spawns the whole crew over ~5 s", r.count(.goblinSpawn) == want && r.count(.goblinTimeStart) == 1, "spawned \(r.count(.goblinSpawn)) of \(want)")
    check("goblin: banner", r.banners.contains { Lines.goblinStart.contains($0) })
    let alive = w.goblins
    check("goblin: goblins are on the loose", !alive.isEmpty && alive.allSatisfy { $0.ai == .goblinRoam || $0.ai == .goblinSteal || $0.ai == .goblinFlee })

    // whack one
    if let g = alive.first {
        let id = g.id
        let cashBefore = w.items.filter { $0.kind == .cash }.count
        g.mode = .knocked; g.modeTime = 1; g.launchedBy = sec.id
        r.step()
        check("goblin: whacked goblin poofs", w.char(id) == nil && r.count(.goblinBonk) == 1 && r.popups.contains { Lines.goblinBonk.contains($0) })
        check("goblin: drops $3 and counts the bonk", w.items.filter { $0.kind == .cash && $0.count == 3 }.count == cashBefore + 1 && w.stats[3].goblinsBonked == 1)
    } else {
        check("goblin: have one to whack", false)
    }

    // the rest do goblin things
    r.run(Tune.goblinTimeLength - 5)
    check("goblin: slime / poop appear", w.messes.contains { $0.kind == .slime || $0.kind == .poop })
    check("goblin: cackles", r.count(.goblinCackle) > 0)
    check("goblin: they steal pizzas", shelf.count < 20 || r.popups.contains("PIZZA STOLEN"), "shelf \(shelf.count)")
    let ended = r.run(until: { r.count(.goblinTimeEnd) == 1 }, max: 10)
    check("goblin: time ends with a banner", ended && w.goblinTime == 0 && r.banners.contains { Lines.goblinEnd.contains($0) })
    let cleared = r.run(until: { w.goblins.isEmpty }, max: 25)
    check("goblin: survivors flee into the vents", cleared, "left \(w.goblins.count)")

    // a stolen pizza is dropped when the thief is whacked
    let r2 = Rig(day: 3)
    let sh2 = r2.w.stations[r2.level.shelf]
    sh2.count = 10; sh2.stackKind = .pizza
    Chaos.startGoblinTime(r2.sim)
    r2.w.dayValues["chaos.gobLeft"] = 0
    Chaos.spawnGoblin(r2.sim)
    r2.run(until: { r2.w.goblins.first?.carryCount == 1 }, max: 45)
    if let g = r2.w.goblins.first, g.carryCount == 1 {
        g.mode = .knocked; g.launchedBy = r2.staff(.security).id
        r2.step()
        check("goblin: whacked thief drops the pizza", r2.w.items.contains { $0.kind == .pizza })
    } else {
        check("goblin: lone goblin steals within 45 s", false)
    }

    // bites a customer
    let r3 = Rig(day: 3)
    Chaos.startGoblinTime(r3.sim)
    r3.w.dayValues["chaos.gobLeft"] = 0
    Chaos.spawnGoblin(r3.sim)
    r3.step()
    if let g = r3.w.goblins.first {
        let c = r3.customer(.normal, .queue, at: g.pos2 + V2(0.4, 0))
        c.patience = 1
        r3.run(0.3)
        check("goblin: bites customers (knock + patience)", c.mode == .knocked && c.patience <= 0.71 && g.action == .bite)
    } else {
        check("goblin: spawned for the bite test", false)
    }

    // goblins knock over the bin
    let r4 = Rig(day: 3)
    Chaos.startGoblinTime(r4.sim)
    r4.w.dayValues["chaos.gobLeft"] = 0
    let bin = r4.w.stations[r4.level.bin]
    bin.count = 5
    Chaos.spawnGoblin(r4.sim)
    if let g = r4.w.goblins.first {
        g.pos = V3(xz: bin.def.center + V2(0, -1.0))
        g.aiTarget = g.pos2
        r4.run(until: { bin.count == 0 }, max: 12)
        check("goblin: knocks the bin over -> trash mess", bin.count == 0 && r4.w.messes.contains { $0.kind == .trash })
    }
}

func testSchedule() {
    // day 2: nothing
    let r2 = Rig(day: 2)
    r2.w.clock = 125
    r2.run(1)
    check("schedule: day 2 has no goblins or inspector", r2.w.goblinTime == 0 && r2.w.inspectorID == 0)
    // day 3: goblins only
    let r3 = Rig(day: 3)
    r3.w.clock = 125
    r3.run(0.2)
    check("schedule: day 3 goblin time starts by clock 120, no inspector", r3.w.goblinTime > 0 && r3.w.inspectorID == 0 && r3.count(.goblinTimeStart) == 1)
    // day 4: the inspector comes (alone: goblin time and the inspector never overlap, the later one waits)
    let r4 = Rig(day: 4)
    Chaos.ensureDay(r4.w)
    r4.w.dayValues["chaos.gobAt1"] = -1
    r4.w.dayValues["chaos.inspAt"] = 100
    r4.w.clock = 125
    r4.run(0.2)
    check("schedule: day 4 adds the inspector", r4.w.inspectorID != 0 && r4.count(.inspectorArrive) == 1)
    // goblin time due while the inspector is in: waits for him to leave
    let r4b = Rig(day: 4)
    Chaos.ensureDay(r4b.w)
    r4b.w.dayValues["chaos.gobAt1"] = 100
    r4b.w.dayValues["chaos.inspAt"] = 100
    r4b.w.clock = 125
    r4b.run(0.2)
    check("schedule: goblin time and the inspector never start together", (r4b.w.goblinTime > 0) != (r4b.w.inspectorID != 0))
    // day 6: two goblin times
    let r6 = Rig(day: 6)
    Chaos.ensureDay(r6.w)
    r6.w.dayValues["chaos.inspAt"] = -1          // (the inspector would make the second goblin time wait)
    r6.w.dayValues["chaos.gobAt1"] = 50
    r6.w.dayValues["chaos.gobAt2"] = 105
    r6.w.spawnTimer = 1e9
    r6.w.rep = 100
    r6.run(Tune.shiftLength - 1, each: { r6.w.rep = 100 })     // (ten goblins can wreck the rep: keep the day alive)
    check("schedule: day 6 has two goblin times", r6.count(.goblinTimeStart) == 2 && r6.count(.goblinTimeEnd) == 2, "starts \(r6.count(.goblinTimeStart)) ends \(r6.count(.goblinTimeEnd))")
    // not before the window
    let r3b = Rig(day: 3)
    r3b.w.clock = 10
    r3b.run(1)
    check("schedule: not before clock 40", r3b.w.goblinTime == 0)
    // new day, new schedule
    let r3c = Rig(day: 3)
    r3c.w.clock = 125
    r3c.run(0.2)
    r3c.w.goblinTime = 0
    r3c.w.day = 4
    r3c.w.clock = 0
    r3c.run(0.2)
    r3c.w.clock = 125
    r3c.run(0.2)
    check("schedule: next day schedules again", r3c.count(.goblinTimeStart) == 2 && (r3c.w.dayValues["chaos.inspAt"] ?? -1) >= 0)
    // leaving the shift cleans up
    r3c.w.phase = .results
    r3c.run(0.2)
    check("schedule: results screen clears goblins and the inspector", r3c.w.goblins.isEmpty && r3c.w.inspectorID == 0 && r3c.w.goblinTime == 0)
}

func testInspector() {
    // spotless shop: pass
    let r = Rig(day: 4)
    let w = r.w
    w.spawnTimer = 1e9                         // no customers: nothing can spoil the pass
    Chaos.spawnInspector(r.sim)
    r.step()
    check("inspector: arrives", w.inspectorID != 0 && r.count(.inspectorArrive) == 1 && r.banners.contains { Lines.inspectorArrive.contains($0) })
    guard let insp = w.char(w.inspectorID) else { check("inspector: exists", false); return }
    check("inspector: kind and clipboard", insp.kind == .inspector && insp.anim == .inspect)
    let money = w.money, rep = w.rep
    let done = r.run(until: { w.inspectorID == 0 }, max: 75)
    check("inspector: leaves after his stay", done && r.gone(insp))
    check("inspector: clean shop = pass, +15 rep, +$100", r.count(.inspectorPass) == 1 && r.count(.inspectorFail) == 0 && r.count(.inspectorVerdict) == 1 && near(w.rep - rep, 15, 0.1) && w.money == money + 100, "rep \(w.rep - rep) money \(w.money - money)")

    // messes = write-ups
    let r2 = Rig(day: 4)
    r2.w.addMess(.trash, at: V2(25.5, 19.5), radius: 0.5)
    r2.w.addMess(.poop, at: V2(26.5, 19.0), radius: 0.5)
    r2.w.addMess(.spill, at: V2(24.5, 19.5), radius: 0.5)
    r2.w.addMess(.wet, at: V2(25, 18.5), radius: 0.7)    // wet floors are not written up
    Chaos.spawnInspector(r2.sim)
    r2.run(1)
    check("inspector: writes up each mess once (-4 REP)", r2.popups.filter { $0 == "-4 REP" }.count == 3 && r2.w.messes.filter { $0.reported }.count == 3)
    r2.run(until: { r2.w.inspectorID == 0 }, max: 75)
    check("inspector: dirty shop = fail", r2.count(.inspectorFail) == 1 && r2.count(.inspectorPass) == 0 && r2.count(.inspectorVerdict) == 1 && r2.popups.contains { Lines.inspectorFail.contains($0) })

    // slap the inspector
    let r3 = Rig(day: 4)
    Chaos.spawnInspector(r3.sim)
    r3.run(2)
    guard let i3 = r3.w.char(r3.w.inspectorID) else { check("inspector: exists (slap)", false); return }
    let rep3 = r3.w.rep
    i3.mode = .knocked; i3.modeTime = 1; i3.launchedBy = r3.staff(.security).id
    r3.step()
    check("inspector: slapped = -25 rep, storms out, fail", near(rep3 - r3.w.rep, 25, 0.1) && i3.ai == .inspectLeave && r3.count(.inspectorFail) == 1 && r3.popups.contains("-25 REP"))
    i3.mode = .normal
    let out = r3.run(until: { r3.w.inspectorID == 0 }, max: 40)
    check("inspector: storms out and is removed", out && r3.gone(i3))

    // hit by something that is not staff (a slip) is not a slap
    let r3b = Rig(day: 4)
    Chaos.spawnInspector(r3b.sim)
    r3b.run(1)
    if let ib = r3b.w.char(r3b.w.inspectorID) {
        let repb = r3b.w.rep
        ib.mode = .knocked; ib.modeTime = 1; ib.launchedBy = 0
        r3b.step()
        check("inspector: only staff hits count as a slap", ib.ai == .inspect && near(repb, r3b.w.rep, 0.1))
    }

    // fire + goblins + unprofessional staff
    let r4 = Rig(day: 4)
    r4.w.fires = [FireCell(x: 21, z: 3)]
    r4.w.stations[r4.level.ovens[0]].onFire = true
    let cook = r4.staff(.cook)
    cook.pos = V3(25.9, 0, 19.0); cook.mode = .knocked; cook.modeTime = 99
    Chaos.spawnInspector(r4.sim)
    Chaos.startGoblinTime(r4.sim)
    r4.w.dayValues["chaos.gobLeft"] = 0
    Chaos.spawnGoblin(r4.sim)
    if let g4 = r4.w.goblins.first, let i4 = r4.w.char(r4.w.inspectorID) { g4.pos = V3(xz: i4.pos2 + V2(2, 0)) }   // within 8 m of him
    r4.run(14, each: { cook.mode = .knocked; cook.modeTime = 99 })
    check("inspector: sees the fire (-10)", r4.popups.contains("-10 REP"))
    check("inspector: sees a goblin (-8)", r4.popups.contains("GOBLIN INFESTATION -8"))
    check("inspector: UNPROFESSIONAL for staff on the floor", r4.popups.contains("UNPROFESSIONAL"))
}

func testFire() {
    let r = Rig(day: 2)
    let w = r.w
    let oven = w.stations[r.level.ovens[0]]
    oven.onFire = true
    oven.slots[0].state = 3
    w.fires = [FireCell(x: 18, z: 5)]       // a kitchen floor cell the cook can stand in (the oven itself is solid)
    let cook = r.staff(.cook)
    cook.pos = V3(18.5, 0, 5.5)
    let cust = r.customer(.normal, .queue, at: V2(17.5, 9.2))   // dining side of the pass: within 4 m of the flames
    let rep0 = w.rep
    r.run(1)
    check("fire: touching flames sets you on fire once", cook.flags.contains(.onFire) && cook.fireTime > 2.5 && r.count(.fireTouch) == 1)
    check("fire: customers within 4 m panic and scream", cust.ai == .panic && r.count(.scream) == 1)
    let left = r.run(until: { cust.ai == .leaveAngry }, max: 12)
    check("fire: panicked customer runs out, then leaves angry", left)
    r.run(30)
    check("fire: spreads (max cells)", w.fires.count >= 2 && w.fires.count <= Tune.fireMaxCells, "cells \(w.fires.count)")
    check("fire: all cells are kitchen floor", w.fires.dropFirst().allSatisfy { r.level.zone(GridPos($0.x, $0.z)) == .kitchen && r.level.walkable(GridPos($0.x, $0.z), rule: .anywhere) })
    check("fire: burns rep ~0.6/s", rep0 - w.rep > 12, "drop \(rep0 - w.rep)")

    // putting it out: two sprays per cell
    var sprays = 0
    var total = 0
    while let f = w.fires.first, sprays < 40 {
        total += Chaos.extinguish(r.sim, at: V2(Float(f.x) + 0.5, Float(f.z) + 0.5), radius: 0.4)
        sprays += 1
    }
    check("fire: extinguish clears every cell", w.fires.isEmpty && total >= 2 && sprays >= 2, "sprays \(sprays) out \(total)")
    r.step()
    check("fire: fireOut + popup, oven reset", r.count(.fireOut) == 1 && r.popups.contains { Lines.fireOut.contains($0) } && !oven.onFire && oven.slots[0].state == 0)
    let repOut = w.rep
    r.run(3.2)
    check("fire: no more rep loss and people stop burning", near(repOut, w.rep, 0.001) && !cook.flags.contains(.onFire) && cook.fireTime == 0)

    // a burning NPC runs around randomly
    let r2 = Rig(day: 2)
    r2.w.fires = [FireCell(x: 27, z: 12)]       // front zone, not kitchen: doesn't spread anywhere
    let c2 = r2.customer(.normal, .waitFood, at: V2(27.5, 12.5))
    r2.step()
    check("fire: burning customer panics (anim) and runs", c2.fireTime > 0 && c2.anim == .panic && simd_length(c2.wish) > 0.9)
}
