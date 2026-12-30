import Foundation
import simd

// Thieves, complainers, dashers, fights, thrown-out troublemakers.

func testThief() {
    // 1. steals 4 pizzas from the shelf and gets away
    let r = Rig(day: 1)
    let w = r.w
    let shelf = w.stations[r.level.shelf]
    shelf.count = 6; shelf.stackKind = .pizza
    let t = r.customer(.thief, .steal, at: V2(18.5, 9.5))
    let rep0 = w.rep
    let stole = r.run(until: { r.count(.thiefSteal) > 0 }, max: 14)
    check("thief: steals from the shelf", stole && shelf.count == 2 && t.lootCount == 4 && t.carryKind == .pizza && t.carryCount == 4 && t.ai == .flee)
    let away = r.run(until: { r.gone(t) }, max: 12)
    check("thief: escapes, rep -4", away && near(rep0 - w.rep, 4, 0.05) && r.popups.contains("THIEF GOT AWAY"), "rep drop \(rep0 - w.rep)")

    // 2. caught while carrying pizzas
    let r2 = Rig(day: 1)
    let sh2 = r2.w.stations[r2.level.shelf]
    sh2.count = 5; sh2.stackKind = .pizza
    let t2 = r2.customer(.thief, .steal, at: V2(18.5, 9.5))
    r2.run(0.3)
    check("thief: sneaking flags + slow", t2.ai == .steal && t2.flags.contains(.sneaking) && t2.anim == .sneak && t2.trouble && near(r2.w.moveSpeed(t2), Tune.customerSpeed * 0.65, 0.01))
    r2.run(until: { t2.ai == .flee }, max: 14)
    let sec = r2.staff(.security)
    t2.mode = .knocked; t2.modeTime = 1; t2.launchedBy = sec.id
    r2.step()
    check("thief: caught -> loot spills", t2.lootCount == 0 && t2.carryCount == 0 && r2.w.items.contains { $0.kind == .pizza } && r2.count(.thiefCaught) == 1, "ai \(t2.ai) loot \(t2.lootCount) carry \(t2.carryCount) pos \(t2.pos2) caught \(r2.count(.thiefCaught)) items \(r2.w.items.count)")
    check("thief: caught -> stat + ejected + popup", r2.w.stats[3].troubleStopped == 1 && t2.ai == .ejected && r2.popups.contains { Lines.thiefCaught.contains($0) })
    check("thief: pauses while on the floor", t2.wish == .zero)
    t2.mode = .normal
    let left = r2.run(until: { r2.gone(t2) }, max: 15)
    check("thief: ejected thief leaves", left)

    // 3. cash pile thief
    let r3 = Rig(day: 1)
    let pile = r3.w.stations[r3.level.cashPiles[0]]
    r3.staff(.cashier).pos = V3(30.5, 0, 12.5)      // the cashier would collect the pile first
    pile.cash = 50
    let t3 = r3.customer(.thief, .steal, at: V2(18.5, 9.5))
    r3.run(until: { t3.ai == .flee }, max: 14)
    check("thief: grabs all the cash", t3.lootKind == .cash && t3.lootCount == 50 && pile.cash == 0, "ai \(t3.ai) pos \(t3.pos2) loot \(t3.lootKind) \(t3.lootCount) pile \(pile.cash) target \(t3.targetStation)")
    t3.mode = .knocked; t3.modeTime = 1; t3.launchedBy = r3.staff(.security).id
    r3.step()
    check("thief: cash drops as one loose item", r3.w.items.contains { $0.kind == .cash && $0.count == 50 })

    // 4. a small pile isn't worth it, picks the juicier target
    let r4 = Rig(day: 1)
    r4.w.stations[r4.level.cashPiles[0]].cash = 15
    let sh4 = r4.w.stations[r4.level.tray]
    sh4.count = 3; sh4.stackKind = .pizza
    let t4 = r4.customer(.thief, .steal, at: V2(25.5, 9.5))
    r4.step()
    check("thief: ignores cash <= 20, goes for the tray", t4.targetStation == r4.level.tray)
}

func testDasher() {
    let r = Rig(day: 5)
    let w = r.w
    let d = r.customer(.dasher, .dash, at: V2(25.5, 14.5))
    d.order = 2
    let rep0 = w.rep
    r.step()
    check("dash: announces itself", r.count(.dash) == 1 && r.popups.contains { Lines.dash.contains($0) } && d.trouble)
    let gone = r.run(until: { r.gone(d) }, max: 8)
    check("dash: escapes, rep -3", gone && near(rep0 - w.rep, 3, 0.05), "drop \(rep0 - w.rep)")

    let r2 = Rig(day: 5)
    let d2 = r2.customer(.dasher, .dash, at: V2(25.5, 14.5))
    d2.order = 2
    r2.run(0.2)
    d2.mode = .knocked; d2.modeTime = 1; d2.launchedBy = r2.staff(.security).id
    r2.step()
    check("dash: knocked drops the unpaid bill", r2.w.items.contains { $0.kind == .cash && $0.count == 2 * Tune.pizzaPrice })
    check("dash: knocked -> stat + ejected", r2.w.stats[3].troubleStopped == 1 && d2.ai == .ejected)
}

func testComplainer() {
    let r = Rig(day: 2)
    let w = r.w
    let tray = w.stations[r.level.tray]
    tray.count = 5; tray.stackKind = .pizza
    let cashier = r.staff(.cashier)
    let sec = r.staff(.security)
    let k = r.customer(.complainer, .rage, at: V2(25.5, 13.5))
    let rep0 = w.rep
    r.run(11, each: { if cashier.mode == .knocked { cashier.mode = .normal } })
    check("complainer: rage flags", k.trouble && k.flags.contains(.angry) && k.anim == .rage && r.count(.complainerRage) == 1)
    check("complainer: bubbles a line", r.bubbles.contains { Lines.complainer.contains($0) })
    check("complainer: slaps the cashier on a timer", r.count(.slap) >= 3 && r.popups.contains("MA'AM??"), "slaps \(r.count(.slap)) complainer \(k.pos2) ai \(k.ai) cashier \(cashier.pos2) mode \(cashier.mode)")
    check("complainer: knocks pizzas off the tray", tray.count <= 3 && w.items.contains { $0.kind == .pizza } && w.messes.contains { $0.kind == .splat }, "tray \(tray.count)")
    check("complainer: rep drains while raging", rep0 - w.rep > 2.5, "drop \(rep0 - w.rep)")

    // stun (yell) freezes her
    cashier.mode = .normal
    k.stunTime = 1.0
    r.run(0.5)
    let frozenPos = k.pos
    r.run(0.4)
    check("complainer: stunned = stands still", simd_distance(k.pos, frozenPos) < 0.01 && k.stunTime > 0)
    r.run(0.4)
    check("complainer: stun ends", k.stunTime == 0)

    // gives up after 3 staff knocks
    let repBefore = w.rep
    for i in 1...3 {
        k.mode = .knocked; k.modeTime = 1; k.launchedBy = sec.id
        r.step()
        check("complainer: knock \(i) pauses her", k.wish == .zero)
        if i < 3 { check("complainer: still raging after \(i) knocks", k.ai == .rage) }
        k.mode = .normal
        r.step()
    }
    check("complainer: gives up on the 3rd knock", k.ai == .ejected && k.flags.contains(.crying) && w.stats[3].troubleStopped == 1 && Lines.complainerLeave.contains(r.bubbles.last ?? ""))
    check("complainer: giving up is +2 rep", w.rep - repBefore > 1.5, "delta \(w.rep - repBefore)")
    let leaves = r.run(until: { r.gone(k) }, max: 15)
    check("complainer: leaves the shop", leaves)
}

func testFights() {
    func setup() -> (Rig, Character, Character, Character) {
        let r = Rig(day: 2)
        let a = r.customer(.normal, .queue, at: V2(25.5, 12.5)); a.register = 0; a.queueSpot = 3
        let b = r.customer(.normal, .queue, at: V2(25.5, 13.5)); b.register = 0; b.queueSpot = 4
        let o = r.customer(.normal, .queue, at: V2(26.5, 12.5)); o.patience = 1; o.register = 1; o.queueSpot = 1
        return (r, a, b, o)
    }
    let (r, a, b, o) = setup()
    let ok = Chaos.startFight(r.sim)
    r.step()
    check("fight: two queue neighbors start brawling", ok && a.ai == .fight && b.ai == .fight && r.count(.fightStart) == 1 && o.ai == .queue)
    let rep0 = r.w.rep
    r.run(3)
    check("fight: brawl effects", a.trouble && a.anim == .fight && a.flags.contains(.angry) && r.count(.slap) >= 4 && near(rep0 - r.w.rep, 0.9, 0.15), "rep drop \(rep0 - r.w.rep)")
    check("fight: bystanders lose patience", o.patience < 0.97, "patience \(o.patience)")
    check("fight: fighters stay put", a.speed < 0.01 && a.queueSpot == -1)
    // a hit ends it
    a.mode = .knocked; a.modeTime = 1; a.launchedBy = r.staff(.security).id
    r.step()
    check("fight: staff hit ends it, both leave angry", a.ai == .ejected && b.ai == .ejected && r.count(.fightEnd) == 1 && r.w.stats[3].troubleStopped == 1)

    // nobody steps in
    let (r2, a2, b2, _) = setup()
    _ = Chaos.startFight(r2.sim)
    let rep2 = r2.w.rep
    r2.run(21)
    check("fight: unresolved after 20 s -> both leave, rep -12", a2.ai == .ejected && b2.ai == .ejected && rep2 - r2.w.rep > 12, "drop \(rep2 - r2.w.rep)")

    // a yell ends it too
    let (r3, a3, b3, _) = setup()
    _ = Chaos.startFight(r3.sim)
    r3.run(1)
    b3.stunTime = 1
    r3.step()
    check("fight: yell (stun) ends it", a3.ai == .ejected && b3.ai == .ejected && r3.w.stats[1].troubleStopped == 1)

    // a lone customer can't fight
    let r4 = Rig(day: 2)
    r4.customer(.normal, .queue, at: V2(25.5, 12.5))
    check("fight: needs two customers", !Chaos.startFight(r4.sim))

    // scheduled by the day clock
    let (r5, a5, _, _) = setup()
    r5.w.dayValues["chaos.day"] = Float(r5.w.day)
    r5.w.dayValues["chaos.fightT"] = 0.05
    r5.run(0.3)
    check("fight: scheduled fights fire during the shift", a5.ai == .fight || r5.count(.fightStart) >= 1)
}

func testLanded() {
    let r = Rig(day: 2)
    let w = r.w
    let sec = r.staff(.security)
    let k = r.customer(.complainer, .rage, at: V2(25.5, 21.5))
    k.launchedBy = sec.id
    let rep0 = w.rep
    Chaos.landed(r.sim, k, outside: true)
    r.step()
    check("landed: complainer thrown out -> ejected", k.ai == .ejected && k.flags.contains(.ejected) && r.count(.ejected) == 1)
    check("landed: ejected rep +3, stats, popup", near(w.rep - rep0, 3, 0.2) && w.stats[3].yeets == 1 && w.stats[3].troubleStopped == 1 && r.popups.contains { Lines.yeetOut.contains($0) })
    // thrown inside the shop: nothing special
    let k2 = r.customer(.complainer, .rage, at: V2(25.5, 14.5))
    Chaos.landed(r.sim, k2, outside: false)
    check("landed: troublemaker landing inside is not an ejection", k2.ai == .rage && r.count(.ejected) == 1)
    // innocent customer
    let c = r.customer(.normal, .waitFood, at: V2(25.5, 14.5))
    let rep1 = w.rep
    Chaos.landed(r.sim, c, outside: true)
    r.step()
    check("landed: innocent customer storms off, rep -3", c.ai == .leaveAngry && near(rep1 - w.rep, 3, 0.1) && r.bubbles.contains { Lines.customerSlapped.contains($0) })
    // goblin
    Chaos.startGoblinTime(r.sim)
    Chaos.spawnGoblin(r.sim)
    r.step()
    guard let g = w.goblins.first else { check("landed: goblin exists", false); return }
    g.launchedBy = sec.id
    Chaos.landed(r.sim, g, outside: true)
    r.step()
    check("landed: goblin thrown out poofs", r.gone(g) && w.stats[3].yeets == 2)
    // staff are ignored
    let rep2 = w.rep
    Chaos.landed(r.sim, sec, outside: true)
    check("landed: staff unaffected", near(w.rep, rep2, 0.001) && sec.ai == .staff)
}
