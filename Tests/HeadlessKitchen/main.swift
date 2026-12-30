import Foundation
import simd

// Kitchen + Economy scripted scenarios. The staff have no input: the tests place them by setting c.pos directly.
//   bash tools/headless.sh Tests/HeadlessKitchen

var failures = 0
var checks = 0
func check(_ name: String, _ ok: Bool, _ extra: String = "") {
    checks += 1
    if ok { print("PASS \(name)") } else { failures += 1; print("FAIL \(name) \(extra)") }
}

let dt: Float = 1 / Tune.tickRate
var seen: [EventKind: Int] = [:]

func humans() -> [PlayerInfo] {
    Role.allCases.map { r in
        var p = PlayerInfo.bot(r)
        p.isBot = false
        p.deviceID = UInt32(r.rawValue) + 1
        return p
    }
}

func mk(day: Int = 1, human: Bool = true) -> Simulation {
    let s = Simulation(players: human ? humans() : Role.allCases.map { PlayerInfo.bot($0) }, seed: 99)
    s.start(day: day)
    seen = [:]
    return s
}

func run(_ s: Simulation, _ secs: Float) {
    let n = Int((secs / dt).rounded())
    for _ in 0..<n {
        s.world.spawnTimer = 1e9; s.world.carTimer = 1e9     // scripted scenarios: no random customers / cars
        s.tick(dt: dt, inputs: [:])
        for e in s.takeEvents() { seen[e.kind, default: 0] += 1 }
    }
}

func put(_ s: Simulation, _ c: Character, _ g: GridPos) { c.pos = V3(xz: s.level.center(g)); c.lastPos = c.pos }
func away(_ s: Simulation, _ c: Character) { c.pos = V3(20.5, 0, 15.5); c.lastPos = c.pos }
func stand(_ s: Simulation, _ station: Int) -> GridPos { s.level.stations[station].stands[0] }
func staff(_ s: Simulation, _ slot: Int) -> Character { s.world.staff(slot: slot)! }

// Park everyone far from every station so nothing interferes.
func parkAll(_ s: Simulation) { for c in s.world.staffMembers { away(s, c) } }

// ---------------------------------------------------------------- 1. prep makes dough up to capacity
do {
    let s = mk()
    parkAll(s)
    let cook = staff(s, 0)
    put(s, cook, stand(s, s.level.prep))
    let cap = s.world.carryCapacity(cook)
    run(s, 2.0)
    check("prep: dough appears while prepping", cook.carryKind == .dough && cook.carryCount >= 1 && cook.carryCount < cap, "count \(cook.carryCount)")
    check("prep: anim .work + work ring", cook.anim == .work)
    run(s, 8.0)
    let want = min(cap, Kitchen.freeOvenSlots(s.world))     // dough is only made for free oven slots
    check("prep: dough capped at free oven slots (\(want))", cook.carryKind == .dough && cook.carryCount == want, "count \(cook.carryCount)")
    check("prep: prepDone events", (seen[.prepDone] ?? 0) >= want)
    check("prep: anim cleared when full", cook.anim != .work, "\(cook.anim)")
    away(s, cook)
    run(s, 0.2)
    check("prep: leaving clears work", cook.work == 0)
}

// ---------------------------------------------------------------- 2. oven: bake -> done -> burnt -> fire
do {
    let s = mk()
    parkAll(s)
    let cook = staff(s, 0)
    let ov = s.level.ovens[0]
    cook.setCarry(.dough, 3)
    put(s, cook, stand(s, ov))
    run(s, 1.0)
    let st = s.world.stations[ov]
    check("oven: dough loaded into slots", cook.carryCount == 0 && st.slots.filter { $0.state == 1 }.count == 3, "carry \(cook.carryCount) slots \(st.slots.map { $0.state })")
    check("oven: ovenIn events", (seen[.ovenIn] ?? 0) == 3)
    away(s, cook)
    run(s, Tune.bakeTime + 0.3)
    check("oven: baked -> done", st.slots.filter { $0.state == 2 }.count == 3, "\(st.slots.map { $0.state })")
    check("oven: ovenDone events", (seen[.ovenDone] ?? 0) == 3)
    run(s, Tune.burnAfter + 0.3)
    check("oven: done -> burnt", st.slots.filter { $0.state == 3 }.count == 3, "\(st.slots.map { $0.state })")
    check("oven: burnt stat on the cook", s.world.stats[0].burnt == 3, "\(s.world.stats[0].burnt)")
    check("oven: ovenBurnt events", (seen[.ovenBurnt] ?? 0) == 3)
    check("oven: not on fire yet", !st.onFire && s.world.fires.isEmpty)
    run(s, Tune.fireAfter + 0.3)
    check("oven: burnt -> onFire + fire cell", st.onFire && s.world.fires.count == 1)
    let g = s.level.stations[ov].stands[0]
    check("oven: fire cell at the stand cell", s.world.fires.first.map { $0.x == g.x && $0.z == g.z } ?? false)
    check("oven: fireStart event", (seen[.fireStart] ?? 0) == 1)
    run(s, 10)
    // By now the flames may have spread to the next floor cell (Chaos does that). The oven itself must not start a second fire.
    check("oven: no re-ignite while on fire", st.onFire && (seen[.fireStart] ?? 0) == 1, "fireStart \(seen[.fireStart] ?? 0) cells \(s.world.fires.count)")
    // Chaos clears it: oven resets
    st.onFire = false
    st.slots = Array(repeating: OvenSlot(), count: Tune.ovenSlots)
    s.world.fires.removeAll()
    run(s, 1)
    check("oven: usable after fire is out", !st.onFire && s.world.fires.isEmpty)
}

// ---------------------------------------------------------------- 2b. oven pickup of done + burnt
do {
    let s = mk()
    parkAll(s)
    let cook = staff(s, 0)
    let ov = s.level.ovens[0]
    let st = s.world.stations[ov]
    st.slots[0] = OvenSlot(state: 2, t: 0)
    st.slots[1] = OvenSlot(state: 2, t: 0)
    st.slots[2] = OvenSlot(state: 3, t: 0)
    put(s, cook, stand(s, ov))
    run(s, 1.0)
    check("oven: pizzas into hands + pizzasMade", cook.carryKind == .pizza && cook.carryCount == 2 && s.world.stats[0].pizzasMade == 2, "\(cook.carryKind) \(cook.carryCount)")
    check("oven: burnt not mixed with pizzas", st.slots[2].state == 3)
    check("oven: pickup events", (seen[.pickup] ?? 0) == 2)
    cook.setCarry(.none, 0)
    run(s, 0.5)
    check("oven: burnt taken when hands empty", cook.carryKind == .burnt && cook.carryCount == 1)
}

// ---------------------------------------------------------------- 3. shelf drop + lock
do {
    let s = mk()
    parkAll(s)
    let cook = staff(s, 0)
    let sh = s.level.shelf
    cook.setCarry(.pizza, 3)
    put(s, cook, s.level.stations[sh].stands[0])
    run(s, 1.0)
    let st = s.world.stations[sh]
    check("shelf: pizzas dropped", st.count == 3 && cook.carryCount == 0 && st.stackKind == .pizza, "count \(st.count) carry \(cook.carryCount)")
    run(s, 2.0)
    check("shelf: lock prevents instant pickup", st.count == 3 && cook.carryCount == 0)
    put(s, cook, GridPos(9, 10))    // > 1.3 m from all shelf stands
    run(s, 0.3)
    check("shelf: lock released when away", cook.vars["kitchen.lock"] == nil)
    put(s, cook, s.level.stations[sh].stands[0])
    run(s, 1.0)
    check("shelf: pickup after stepping away", st.count == 0 && cook.carryKind == .pizza && cook.carryCount == 3, "count \(st.count) carry \(cook.carryCount)")
    // another player is not locked
    cook.setCarry(.none, 0); st.count = 4; away(s, cook)
    let cashier = staff(s, 1)
    put(s, cashier, s.level.stations[sh].stands[2])
    run(s, 1.0)
    check("shelf: other staff can take", cashier.carryKind == .pizza && cashier.carryCount == 4 && st.count == 0, "\(cashier.carryCount)")
    // cap
    st.count = Tune.shelfCap
    cashier.setCarry(.pizza, 2)
    run(s, 0.5)
    check("shelf: capped", st.count <= Tune.shelfCap)
}

// ---------------------------------------------------------------- 4. tray drop counts delivered
do {
    let s = mk()
    parkAll(s)
    let c = staff(s, 1)
    c.setCarry(.pizza, 4)
    put(s, c, stand(s, s.level.tray))
    run(s, 1.0)
    let st = s.world.stations[s.level.tray]
    check("tray: pizzas dropped", st.count == 4 && c.carryCount == 0, "count \(st.count)")
    check("tray: pizzasDelivered stat", s.world.stats[1].pizzasDelivered == 4, "\(s.world.stats[1].pizzasDelivered)")
    run(s, 2.0)
    st.count = 3
    check("tray: staff never take", c.carryCount == 0)
    away(s, c)
    put(s, c, stand(s, s.level.tray))
    run(s, 1.0)
    check("tray: staff don't pick up from tray", c.carryCount == 0 && st.count == 3)
    st.count = Tune.trayCap
    c.setCarry(.pizza, 2)
    run(s, 1.0)
    check("tray: capped", st.count == Tune.trayCap && c.carryCount == 2)
}

// ---------------------------------------------------------------- 5. cash piles
do {
    let s = mk(day: 3)
    parkAll(s)
    let c = staff(s, 1)
    let pile = s.world.stations[s.level.cashPiles[0]]
    pile.cash = 60
    let before = s.world.money
    put(s, c, stand(s, s.level.cashPiles[0]))
    run(s, 0.4)
    check("cash: collected in chunks (not instantly)", pile.cash > 0 && pile.cash < 60, "cash \(pile.cash)")
    run(s, 3.0)
    check("cash: all collected", pile.cash == 0 && s.world.money == before + 60, "money \(s.world.money) before \(before)")
    check("cash: stats + earned", s.world.stats[1].cashCollected == 60 && s.world.earnedToday == 60)
    check("cash: cashCollect events", (seen[.cashCollect] ?? 0) >= 3)
    let wc = s.world.stations[s.level.windowCash]
    wc.cash = 20
    put(s, c, stand(s, s.level.windowCash))
    run(s, 2.0)
    check("cash: drive-thru cash collected", wc.cash == 0 && s.world.money == before + 80, "money \(s.world.money)")
}

// ---------------------------------------------------------------- 6. extinguisher
do {
    let s = mk()
    parkAll(s)
    let c = staff(s, 0)
    let mount = s.world.stations[s.level.extinguisherMount]
    check("ext: starts on the wall", mount.count == 1)
    put(s, c, stand(s, s.level.extinguisherMount))
    c.setCarry(.pizza, 1)
    run(s, 0.5)
    check("ext: needs empty hands", mount.count == 1 && c.carryKind == .pizza)
    c.setCarry(.none, 0)
    run(s, 0.5)
    check("ext: picked up", c.carryKind == .extinguisher && c.carryCount == 1 && mount.count == 0)
    away(s, c)
    run(s, 3)
    check("ext: still gone while carried", mount.count == 0)
    c.setCarry(.none, 0)   // lost somewhere
    run(s, 5.5)
    check("ext: not returned before 6 s", mount.count == 0)
    run(s, 1.0)
    check("ext: back on the wall after 6 s", mount.count == 1)
    // loose item blocks the return
    mount.count = 0
    _ = s.world.spawnItem(.extinguisher, at: V3(5, 0, 12))
    run(s, 8)
    check("ext: loose item keeps it out", mount.count == 0)
}

// ---------------------------------------------------------------- 7. boxer
do {
    let s = mk(day: 3)
    parkAll(s)
    let c = staff(s, 1)
    c.setCarry(.pizza, 3)
    put(s, c, stand(s, s.level.boxer))
    run(s, 0.5)
    let st = s.world.stations[s.level.boxer]
    check("boxer: pizzas dropped into input", (s.world.dayValues["boxer.in"] ?? 0) >= 1 && c.carryKind != .pizza || c.carryCount < 3)
    run(s, 4)
    check("boxer: boxes come out into hands", c.carryKind == .box && c.carryCount == 3, "\(c.carryKind) \(c.carryCount)")
    check("boxer: delivered stat", s.world.stats[1].pizzasDelivered == 3)
    check("boxer: input drained", (s.world.dayValues["boxer.in"] ?? 0) == 0)
    check("boxer: stack kind box", st.stackKind == .box)
}

// ---------------------------------------------------------------- 8. kitchen bin
do {
    let s = mk()
    parkAll(s)
    let c = staff(s, 0)
    c.setCarry(.burnt, 3)
    put(s, c, stand(s, s.level.kitchenBin))
    run(s, 1.0)
    check("bin: burnt dumped", c.carryCount == 0 && (seen[.trashDump] ?? 0) == 3, "carry \(c.carryCount) ev \(seen[.trashDump] ?? 0)")
    c.setCarry(.pizza, 2)
    run(s, 1.0)
    check("bin: pizzas stay", c.carryCount == 2)
}

// ---------------------------------------------------------------- 9. manned flags
do {
    let s = mk()
    parkAll(s)
    let c = staff(s, 1)
    put(s, c, stand(s, s.level.registers[0]))
    run(s, 0.2)
    check("manned: register manned by cashier", s.world.stations[s.level.registers[0]].manned && s.world.stations[s.level.registers[0]].mannedBy == c.id)
    check("manned: other register not", !s.world.stations[s.level.registers[1]].manned)
    c.mode = .knocked; c.modeTime = 2
    run(s, 0.1)
    check("manned: knocked staff don't man", !s.world.stations[s.level.registers[0]].manned)
}

// ---------------------------------------------------------------- 10. pads
do {
    let s = mk(human: true)
    let w = s.world
    parkAll(s)
    w.money = 200
    let cook = staff(s, 0)
    let pad = s.level.pads.first { $0.unlock == .oven2 }!
    put(s, cook, pad.cell)
    run(s, 0.3)
    check("pad: walking over it costs nothing", w.money == 200, "money \(w.money)")
    run(s, 0.7)
    check("pad: paying drains money", w.money < 200 && w.money > 100, "money \(w.money)")
    check("pad: coins events", (seen[.coins] ?? 0) >= 1)
    run(s, 3.0)
    check("pad: unlocked after paid", w.isUnlocked(.oven2) && w.stations[s.level.ovens[1]].unlocked)
    check("pad: money dropped by cost", w.money == 200 - pad.cost, "money \(w.money)")
    check("pad: unlock event + popup", (seen[.unlock] ?? 0) == 1)
    // table pad
    let tp = s.level.pads.first { $0.unlock == .table3 }!
    put(s, cook, tp.cell)
    run(s, 2.0)
    check("pad: table unlock flips the table", w.tables[2].unlocked && w.isUnlocked(.table3), "money \(w.money)")
    // broke: never below 0
    w.money = 10
    let t4 = s.level.pads.first { $0.unlock == .table4 }!
    put(s, cook, t4.cell)
    run(s, 2.0)
    check("pad: never below 0 money", w.money == 0 && !w.isUnlocked(.table4), "money \(w.money)")
    // pad from a later day is dormant on day 1
    let dt1 = s.level.pads.first { $0.unlock == .driveThru }!
    w.money = 500
    put(s, cook, dt1.cell)
    run(s, 2.0)
    check("pad: not active before its day", !w.isUnlocked(.driveThru) && w.money == 500)
}
do {
    let s = mk(human: false)
    let w = s.world
    parkAll(s)
    w.money = 200
    let pad = s.level.pads.first { $0.unlock == .oven2 }!
    put(s, staff(s, 0), pad.cell)
    run(s, 3.0)
    check("pad: bots never pay", !w.isUnlocked(.oven2) && w.money == 200)
}

// ---------------------------------------------------------------- 11. buy
do {
    let s = mk()
    let w = s.world
    check("buy: first moveSpeed level is free", s.buy(slot: 0, .moveSpeed) && w.level(.moveSpeed) == 1 && w.money == Tune.startMoney)
    w.money = 1000
    let cost = Tune.upgradeCost(.carryCap, level: 0)
    check("buy: pays and levels", s.buy(slot: 1, .carryCap) && w.level(.carryCap) == 1 && w.money == 1000 - cost)
    for _ in 0..<10 { _ = s.buy(slot: 1, .carryCap); w.money = 100000 }
    check("buy: capped at max level", w.level(.carryCap) == Tune.maxUpgradeLevel)
    w.money = 5
    check("buy: refuses when poor", !s.buy(slot: 1, .profit) && w.money == 5)
    _ = s.takeEvents()
}

// ---------------------------------------------------------------- 12. day flow + rent
do {
    let s = mk()
    let w = s.world
    w.money = 500
    check("flow: starts in prep", w.phase == .prep && w.day == 1 && w.phaseTimer == Tune.prepCountdown)
    run(s, Tune.prepCountdown + 0.2)
    check("flow: prep -> shift", w.phase == .shift && (seen[.doorsOpen] ?? 0) == 1, "\(w.phase)")
    run(s, Tune.shiftLength)
    check("flow: shift -> results (no customers: last call ends at once)", w.phase == .results, "\(w.phase)")
    check("flow: lastCall event", (seen[.lastCall] ?? 0) == 1)
    let r = s.takeResults()
    check("flow: results exist, rent paid", r != nil && r!.paidRent && r!.rent == 100 && r!.lose == .none && r!.day == 1)
    check("flow: money after rent", w.money == 400 && r?.moneyAfter == 400, "\(w.money)")
    check("flow: rentPaid + dayEnd events", (seen[.rentPaid] ?? 0) == 1 && (seen[.dayEnd] ?? 0) == 1)
    s.nextDay()
    check("flow: nextDay -> prep day 2, counters reset", w.phase == .prep && w.day == 2 && w.earnedToday == 0 && w.phaseTimer == Tune.prepCountdown)
    s.nextDay()
    check("flow: nextDay only from results", w.day == 2)
}

// last call waits for customers inside, then times out
do {
    let s = mk()
    let w = s.world
    w.money = 500
    let cust = w.spawn(.customer, at: V2(12.5, 14.5))
    w.rep = 100
    cust.ai = .rage          // a raging customer stays in the shop until someone deals with it
    run(s, Tune.prepCountdown + Tune.shiftLength + 1)
    check("flow: last call waits for customers inside", w.phase == .lastCall, "\(w.phase)")
    run(s, Tune.lastCallMax)
    check("flow: last call times out", w.phase == .results, "\(w.phase)")
    check("flow: shop cleaned of customers", w.customers.isEmpty)
}
do {
    let s = mk()
    let w = s.world
    w.money = 500
    let cust = w.spawn(.customer, at: V2(12.5, 14.5))
    run(s, Tune.prepCountdown + Tune.shiftLength + 1)
    cust.pos = V3(12.5, 0, 24.5)   // outside
    run(s, 0.2)
    check("flow: last call ends when everyone left the building", w.phase == .results, "\(w.phase)")
}

// cleaning at day end
do {
    let s = mk()
    let w = s.world
    w.money = 500
    let c = staff(s, 0)
    c.setCarry(.pizza, 3)
    c.pos = V3(15.5, 0, 15.5)
    _ = w.spawnItem(.pizza, at: V3(5, 0, 12))
    w.addMess(.spill, at: V2(6, 6))
    w.stations[s.level.shelf].count = 5
    w.stations[s.level.ovens[0]].slots[0] = OvenSlot(state: 3, t: 1)
    w.tables[0].dirty = true; w.tables[0].tip = 3
    w.stations[s.level.cashPiles[0]].cash = 25
    w.phase = .shift; w.clock = Tune.shiftLength - 0.1
    run(s, 1.0)
    check("clean: lastCall then results", w.phase == .results)
    check("clean: items/messes gone", w.items.isEmpty && w.messes.isEmpty && w.fires.isEmpty)
    check("clean: staff drop stuff and go home", c.carryCount == 0 && simd_distance(c.pos2, s.level.roleSpawns[0]) < 0.01)
    check("clean: ovens emptied, shelf emptied", w.stations[s.level.ovens[0]].slots[0].state == 0 && w.stations[s.level.shelf].count == 0)
    check("clean: tables clean", !w.tables[0].dirty && w.tables[0].tip == 0)
    check("clean: till counted before closing", w.stations[s.level.cashPiles[0]].cash == 0 && w.earnedToday == 25, "earned \(w.earnedToday)")
    check("clean: extinguisher on the wall", w.stations[s.level.extinguisherMount].count == 1)
}

// ---------------------------------------------------------------- 13. losing
do {
    let s = mk()
    let w = s.world
    w.money = 10
    w.phase = .shift; w.clock = Tune.shiftLength - 0.1
    run(s, 1.0)
    let r = s.takeResults()
    check("lose: can't pay rent -> game over", w.phase == .gameOver && w.lose == .rent && r?.lose == .rent && r?.paidRent == false, "\(w.phase)")
    check("lose: money untouched", w.money == 10)
    check("lose: gameOver event + banner", (seen[.gameOver] ?? 0) == 1)
    s.nextDay()
    check("lose: nextDay ignored on game over", w.phase == .gameOver)
    s.restart()
    check("lose: restart -> day 1 prep fresh", w.phase == .prep && w.day == 1 && w.money == Tune.startMoney && w.rep == Tune.startRep && w.lose == .none && w.staffMembers.count == 4)
}
do {
    let s = mk()
    let w = s.world
    run(s, 10)
    w.rep = 0
    run(s, 0.2)
    let r = s.takeResults()
    check("lose: rep 0 -> game over", w.phase == .gameOver && w.lose == .rep && r?.lose == .rep, "\(w.phase)")
    check("lose: rep game over has no rent paid", r?.paidRent == false)
}
do {
    let s = mk()
    s.world.rep = 0
    run(s, 0.1)
    check("lose: rep 0 during prep counts", s.world.phase == .gameOver && s.world.lose == .rep)
}

// ---------------------------------------------------------------- 14. beginGame(day: 4)
do {
    let s = mk(day: 4, human: false)
    let w = s.world
    let expect: Set<UnlockID> = [.oven2, .table3, .table4, .driveThru, .register2, .oven3, .table5]
    check("day4: unlock set", w.unlocked == expect, "\(w.unlocked)")
    check("day4: money = rent/2", w.money == Tune.rent(day: 4) / 2, "\(w.money)")
    check("day4: stations unlocked", w.stations[s.level.ovens[2]].unlocked && w.stations[s.level.boxer].unlocked && w.stations[s.level.registers[1]].unlocked)
    check("day4: tables 3-5 open, 6 locked", w.tables[2].unlocked && w.tables[3].unlocked && w.tables[4].unlocked && !w.tables[5].unlocked)
    check("day4: pads for unlocked are done", w.pads.filter { $0.unlocked }.count == expect.count)
    check("day4: 4 staff at spawns", w.staffMembers.count == 4 && w.staffMembers.allSatisfy { simd_distance($0.pos2, s.level.roleSpawns[$0.slot]) < 0.01 })
    check("day4: roles + bots", w.staffMembers.allSatisfy { Int($0.role.rawValue) == $0.slot && $0.isBot && $0.flags.contains(.bot) })
    let s2 = mk(day: 2)
    check("day2: unlocks", s2.world.unlocked == [.oven2, .table3, .table4], "\(s2.world.unlocked)")
    let s5 = mk(day: 5)
    check("day5: table6", s5.world.isUnlocked(.table6) && s5.world.day == 5)
    let s1 = mk(day: 1)
    check("day1: nothing unlocked, start money", s1.world.unlocked.isEmpty && s1.world.money == Tune.startMoney)
}

// ---------------------------------------------------------------- 15. awards
do {
    let s = mk(human: true)
    let w = s.world
    w.money = 999
    w.stats[0].pizzasMade = 12
    w.stats[0].cashCollected = 5          // would also win employee; but cook has 12 made
    w.stats[1].cashCollected = 80; w.stats[1].pizzasDelivered = 10
    w.stats[2].timesKnocked = 4; w.stats[2].slips = 10
    w.stats[2].messesCleaned = 20
    w.stats[3].troubleStopped = 3
    w.stats[3].teamSlaps = 2
    w.stats[3].yeets = 4
    w.stats[0].distance = 12              // human, barely walked
    w.stats[1].distance = 300; w.stats[2].distance = 300; w.stats[3].distance = 300
    w.phase = .shift; w.clock = Tune.shiftLength - 0.1
    run(s, 1.0)
    let r = s.takeResults()
    let aw = r?.awards ?? []
    for a in aw { print("   award slot \(a.slot): \(a.title) - \(a.detail)") }
    check("awards: produced", aw.count >= 4 && aw.count <= 6, "\(aw.count)")
    check("awards: LET HIM COOK -> cook", aw.contains { $0.title == "LET HIM COOK" && $0.slot == 0 })
    check("awards: EMPLOYEE -> cashier", aw.contains { $0.title == "EMPLOYEE OF THE MONTH" && $0.slot == 1 })
    check("awards: MALL COP -> security", aw.contains { $0.title == "MALL COP ENERGY" && $0.slot == 3 })
    check("awards: SQUEAKY CLEAN -> janitor", aw.contains { $0.title == "SQUEAKY CLEAN" && $0.slot == 2 })
    check("awards: max 2 per player", (0..<4).allSatisfy { slot in aw.filter { $0.slot == slot }.count <= 2 })
    check("awards: only real values", !aw.contains { $0.title == "GOBLIN SLAYER" || $0.title == "ATE THE PROFITS" })
    check("awards: details carry the number", aw.first { $0.title == "LET HIM COOK" }?.detail.contains("12") ?? false)
}
do {
    // AFK + ties
    let s = mk(human: true)
    let w = s.world
    w.money = 999
    w.stats[1].pizzasMade = 5; w.stats[2].pizzasMade = 5     // tie -> first (slot 1)
    w.stats[0].distance = 10; w.stats[1].distance = 500; w.stats[2].distance = 500; w.stats[3].distance = 500
    w.phase = .shift; w.clock = Tune.shiftLength - 0.1
    run(s, 1.0)
    let aw = s.takeResults()?.awards ?? []
    check("awards: tie goes to first slot", aw.contains { $0.title == "LET HIM COOK" && $0.slot == 1 })
    check("awards: BRO WAS AFK for the idle human", aw.contains { $0.title == "BRO WAS AFK" && $0.slot == 0 })
    let sb = mk(human: false)
    sb.world.money = 999
    sb.world.phase = .shift; sb.world.clock = Tune.shiftLength - 0.1
    run(sb, 1.0)
    let ab = sb.takeResults()?.awards ?? []
    check("awards: no AFK for bots, none with zero stats", ab.isEmpty, "\(ab.count)")
    // 6 cap and 2-per-player
    let s3 = mk(human: true)
    for i in 0..<4 { s3.world.stats[i].distance = 999 }
    s3.world.stats[0].pizzasMade = 1; s3.world.stats[0].cashCollected = 1; s3.world.stats[0].troubleStopped = 1
    s3.world.stats[0].messesCleaned = 1; s3.world.stats[0].yeets = 1; s3.world.stats[0].goblinsBonked = 1
    s3.world.money = 999
    s3.world.phase = .shift; s3.world.clock = Tune.shiftLength - 0.1
    run(s3, 1.0)
    let a3 = s3.takeResults()?.awards ?? []
    check("awards: one player gets at most 2 awards", a3.count == 2 && a3.allSatisfy { $0.slot == 0 }, "\(a3.count)")
}

// ---------------------------------------------------------------- 16. full pipeline (cook -> shelf -> cashier -> tray)
do {
    let s = mk()
    parkAll(s)
    let cook = staff(s, 0), cashier = staff(s, 1)
    // dough
    put(s, cook, stand(s, s.level.prep)); run(s, 6.5)
    let made = cook.carryCount
    put(s, cook, stand(s, s.level.ovens[0])); run(s, 2.0)
    cook.setCarry(.none, 0)   // leftover dough: ditch it, hands must be empty to take pizzas
    away(s, cook)
    run(s, Tune.bakeTime + 0.5)
    put(s, cook, stand(s, s.level.ovens[0])); run(s, 2.0)
    check("pipeline: cook bakes \(made) pizzas", cook.carryKind == .pizza && cook.carryCount == min(made, Tune.ovenSlots), "carry \(cook.carryCount) made \(made)")
    let n = cook.carryCount
    put(s, cook, s.level.stations[s.level.shelf].stands[0]); run(s, 2.0)
    check("pipeline: shelf has them", s.world.stations[s.level.shelf].count == n)
    put(s, cashier, s.level.stations[s.level.shelf].stands[2]); run(s, 2.0)
    check("pipeline: cashier takes from shelf", cashier.carryCount == n)
    put(s, cashier, stand(s, s.level.tray)); run(s, 2.0)
    check("pipeline: tray gets them", s.world.stations[s.level.tray].count == n && s.world.stats[1].pizzasDelivered == Int32(n))
}

print("\(checks - failures)/\(checks) checks passed")
if failures > 0 { print("KITCHEN TESTS FAILED: \(failures)"); exit(1) }
print("KITCHEN TESTS OK")
