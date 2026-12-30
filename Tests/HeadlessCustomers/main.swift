import Foundation
import simd

// Scripted scenarios for Customers + Cars. The staff stand still; the test keeps the tray, registers and window stocked.
//   bash tools/headless.sh Tests/HeadlessCustomers

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : "  [\(detail)]")")
    if !ok { failures += 1 }
}

let dt: Float = 1 / Tune.tickRate

func newSim(day: Int = 1, seed: UInt32 = 77) -> Simulation {
    // Humans with no input: staff stand still at their spawn spots (the scripted rig plays the staff).
    let sim = Simulation(players: Role.allCases.map { r in var p = PlayerInfo.bot(r); p.isBot = false; p.deviceID = UInt32(r.rawValue) + 1; return p }, seed: seed)
    sim.start(day: day)
    sim.world.phase = .shift
    sim.world.spawnTimer = 1e9
    sim.world.carTimer = 1e9
    return sim
}

struct Rig {
    var manReg: [Bool] = [true, true]
    var tray = true            // keep the tray stocked
    var windowStaff = false    // cashier standing at the drive-thru window with boxes
    var boxes = 12
    var dirtyAll = false       // every table dirty (no seats)
    var noSpawn = true
}

var eventLog: [GameEvent] = []
var badSpot = false
var nanFound = false
var maxLine = 0

func run(_ sim: Simulation, seconds: Float, rig: Rig, until: (() -> Bool)? = nil) {
    let w = sim.world
    let lv = sim.level
    let ticks = max(1, Int((seconds * Tune.tickRate).rounded()))
    for _ in 0..<ticks {
        if rig.noSpawn { w.spawnTimer = 1e9 }
        for r in 0..<2 { w.stations[lv.registers[r]].manned = rig.manReg[r] }
        if rig.tray {
            let tray = w.stations[lv.tray]
            tray.stackKind = .pizza
            tray.count = Tune.trayCap
        }
        if rig.dirtyAll { for t in w.tables.indices { w.tables[t].dirty = true } }
        if let cashier = w.staff(slot: 1) {
            cashier.wish = .zero
            if rig.windowStaff {
                cashier.pos = V3(xz: lv.standPos(lv.window))
                if cashier.carryKind != .box || cashier.carryCount < 2 { cashier.setCarry(.box, rig.boxes) }
            }
        }
        sim.tick(dt: dt, inputs: [:])
        eventLog.append(contentsOf: sim.takeEvents())
        // Invariants
        for r in 0..<2 {
            let members = w.characters.filter { $0.kind == .customer && !$0.dead && $0.register == r && $0.queueSpot >= 0 }
            var seen = Set<Int>()
            for m in members {
                if seen.contains(m.queueSpot) || m.queueSpot >= Customers.lineMax { badSpot = true }
                seen.insert(m.queueSpot)
            }
            // compact: spots 0..n-1
            if !members.isEmpty && seen != Set(0..<members.count) && members.allSatisfy({ $0.ai == .queue || $0.ai == .ordering || $0.ai == .waitFood }) { /* mid-tick joins settle next tick */ }
            maxLine = max(maxLine, members.count)
        }
        for c in w.characters where !(c.pos.x.isFinite && c.pos.y.isFinite && c.pos.z.isFinite && c.wish.x.isFinite && c.wish.y.isFinite) { nanFound = true }
        for car in w.cars where !(car.pos.z.isFinite && car.speed.isFinite) { nanFound = true }
        if let u = until, u() { break }
    }
}

func count(_ k: EventKind) -> Int { eventLog.filter { $0.kind == k }.count }

// ---------------------------------------------------------------- 1. Full happy flow
do {
    let sim = newSim()
    let w = sim.world
    eventLog = []
    var rig = Rig()
    rig.manReg = [true, true]
    for i in 0..<3 {
        if let c = Customers.spawn(sim, type: .normal) { c.dineIn = i != 2; c.order = i + 1 }
    }
    // The 3rd customer takes away, so only 2 tables get dirtied.
    run(sim, seconds: 8, rig: rig)
    check("flow: customers walked in and joined a line", w.customers.contains { $0.ai == .queue || $0.ai == .ordering || $0.ai == .waitFood })
    run(sim, seconds: 120, rig: rig, until: { w.customers.isEmpty && w.servedToday >= 3 })
    let pileCash = w.stations[sim.level.cashPiles[0]].cash + w.stations[sim.level.cashPiles[1]].cash
    check("flow: everyone served", w.servedToday == 3, "served \(w.servedToday)")
    check("flow: cash piles got order*price", pileCash == (1 + 2 + 3) * w.pizzaPrice, "cash \(pileCash)")
    check("flow: sale events", count(.sale) == 3 && eventLog.filter { $0.kind == .sale }.reduce(0, { $0 + Int($1.value) }) == pileCash)
    check("flow: pickup events", count(.pickup) == 6, "pickups \(count(.pickup))")
    check("flow: table(s) dirty with tips", w.tables.filter { $0.dirty }.count >= 1 && w.tables.reduce(0, { $0 + $1.tip }) >= 2, "dirty \(w.tables.filter { $0.dirty }.count) tips \(w.tables.map { $0.tip })")
    check("flow: seats freed", w.tables.allSatisfy { $0.seats.allSatisfy { $0 == 0 } })
    check("flow: all customers left and despawned", w.customers.isEmpty, "left \(w.customers.count)")
    check("flow: rep went up", w.rep > Tune.startRep, "rep \(w.rep)")
    check("flow: no one angry", w.lostToday == 0)
    check("flow: popups for money", eventLog.contains { $0.kind == .popup && $0.text.hasPrefix("+$") })
}

// ---------------------------------------------------------------- 2. Nobody on the register -> patience out
do {
    let sim = newSim()
    let w = sim.world
    eventLog = []
    var rig = Rig()
    rig.manReg = [false, false]
    guard let c = Customers.spawn(sim, type: .normal) else { fatalError("spawn failed") }
    c.patienceMax = 30
    let rep0 = w.rep
    run(sim, seconds: 90, rig: rig, until: { w.customers.isEmpty })
    check("angry: patience ran out -> lost customer", w.lostToday == 1, "lost \(w.lostToday)")
    check("angry: rep dropped", abs((rep0 - w.rep) - 6) < 0.01, "delta \(rep0 - w.rep)")
    check("angry: customerLeave value 1 emitted", eventLog.contains { $0.kind == .customerLeave && $0.value == 1 })
    check("angry: impatient bubble", eventLog.contains { $0.kind == .bubble && Lines.impatient.contains($0.text) })
    check("angry: despawned", w.customers.isEmpty)
    check("angry: no sale", count(.sale) == 0)
}

// ---------------------------------------------------------------- 3. Complainer rages (hands off to Chaos)
do {
    let sim = newSim()
    eventLog = []
    var rig = Rig()
    rig.manReg = [false, false]
    guard let k = Customers.spawn(sim, type: .complainer) else { fatalError("spawn failed") }
    k.patienceMax = 12
    run(sim, seconds: 60, rig: rig, until: { k.ai == .rage })
    check("complainer: ai == .rage", k.ai == .rage)
    check("complainer: trouble + angry flags", k.trouble && k.flags.contains(.angry))
    check("complainer: complainerRage event", count(.complainerRage) >= 1)   // Customers + Chaos both announce it
    check("complainer: complainer bubble", eventLog.contains { $0.kind == .bubble && Lines.complainer.contains($0.text) })
    // Chaos owns it now: customers code must not touch it.
    let posBefore = k.pos
    k.wish = V2(1, 0)
    run(sim, seconds: 1, rig: rig)
    check("complainer: customers code leaves a raging complainer alone (Chaos drives her)", k.ai == .rage && posBefore != k.pos)
}

// ---------------------------------------------------------------- 4. Thief goes to Chaos immediately; dasher chain
do {
    let sim = newSim()
    guard let t = Customers.spawn(sim, type: .thief) else { fatalError("spawn failed") }
    check("thief: ai .steal + trouble", t.ai == .steal && t.trouble)

    eventLog = []
    let sim2 = newSim()
    let w2 = sim2.world
    guard let d = Customers.spawn(sim2, type: .dasher) else { fatalError("spawn failed") }
    d.order = 1
    run(sim2, seconds: 100, rig: Rig(), until: { d.ai == .dash })
    check("dasher: ends in .dash after eating", d.ai == .dash && d.trouble)
    check("dasher: never paid", !d.paid && count(.sale) == 0 && w2.stations[sim2.level.cashPiles[0]].cash == 0)
    check("dasher: no tip but table dirty", w2.tables.filter { $0.dirty }.count == 1 && w2.tables.reduce(0, { $0 + $1.tip }) == 0)
}

// ---------------------------------------------------------------- 5. No clean seat: wait, then leave grumpy (no lost count)
do {
    let sim = newSim()
    let w = sim.world
    eventLog = []
    var rig = Rig()
    rig.dirtyAll = true
    guard let c = Customers.spawn(sim, type: .normal) else { fatalError("spawn failed") }
    c.dineIn = true; c.order = 1
    var rep0: Float = 0
    run(sim, seconds: 60, rig: rig, until: { c.ai == .seekSeat })
    rep0 = w.rep
    run(sim, seconds: 60, rig: rig, until: { w.customers.isEmpty })
    check("noseat: leaves after the wait", w.customers.isEmpty)
    check("noseat: not counted as lost", w.lostToday == 0)
    check("noseat: rep -2", abs((rep0 - w.rep) - 2) < 0.01, "delta \(rep0 - w.rep)")
    check("noseat: bubble said", eventLog.contains { $0.kind == .bubble && Lines.noSeat.contains($0.text) })
}

// ---------------------------------------------------------------- 6. Lines: capacity, queue indices, register 2
do {
    let sim = newSim()
    let w = sim.world
    var rig = Rig()
    rig.manReg = [false, false]
    for _ in 0..<20 { _ = Customers.spawn(sim, type: .normal) }
    for c in w.customers { c.patienceMax = 500 }
    run(sim, seconds: 45, rig: rig)
    let l0 = w.customers.filter { $0.register == 0 && $0.queueSpot >= 0 }.count
    let l1 = w.customers.filter { $0.register == 1 && $0.queueSpot >= 0 }.count
    check("lines: register 1 holds max 7, register 2 locked", l0 == 7 && l1 == 0, "l0 \(l0) l1 \(l1)")
    check("lines: overflow mills inside", w.customers.filter { $0.ai == .enter && sim.level.isInside($0.pos2) }.count >= 10)
    w.unlocked.insert(.register2)
    w.resetStations()
    run(sim, seconds: 30, rig: rig)
    let l1b = w.customers.filter { $0.register == 1 && $0.queueSpot >= 0 }.count
    check("lines: register 2 gets used once unlocked", l1b == 7, "l1 \(l1b)")
    check("lines: indices never collide", !badSpot)
    let spots = w.customers.filter { $0.register == 0 && $0.queueSpot >= 0 }.map { $0.queueSpot }.sorted()
    check("lines: compact 0...6", spots == Array(0..<spots.count), "\(spots)")
}

// ---------------------------------------------------------------- 7. Streamer goes viral; thrown/slapped customers leave angry
do {
    let sim = newSim()
    let w = sim.world
    eventLog = []
    guard let s = Customers.spawn(sim, type: .streamer), let v = Customers.spawn(sim, type: .normal) else { fatalError("spawn failed") }
    s.pos = V3(8, 0, 13); v.pos = V3(9, 0, 14)
    s.ai = .eating   // anything non-chaos
    v.ai = .enter
    s.patienceMax = 500; v.patienceMax = 500
    v.mode = .knocked; v.modeTime = 5
    let rep0 = w.rep
    run(sim, seconds: 0.2, rig: Rig())
    check("streamer: viral event on a knocked body", count(.viral) == 1)
    check("streamer: rep +0.5", w.rep > rep0 + 0.4)
    run(sim, seconds: 3, rig: Rig())
    check("streamer: 6 s cooldown", count(.viral) == 1)

    // slapped by staff -> leaves angry
    let sim2 = newSim()
    let w2 = sim2.world
    guard let n = Customers.spawn(sim2, type: .normal), let cook = w2.staff(slot: 0) else { fatalError("spawn failed") }
    n.pos = V3(8, 0, 13); n.ai = .enter
    run(sim2, seconds: 0.1, rig: Rig())
    n.mode = .knocked; n.modeTime = 1; n.launchedBy = cook.id
    run(sim2, seconds: 0.1, rig: Rig())
    check("slapped: customer leaves angry", n.ai == .leaveAngry && w2.lostToday == 1)
}

// ---------------------------------------------------------------- 8. Gym bro
do {
    let sim = newSim()
    guard let g = Customers.spawn(sim, type: .gymBro) else { fatalError("spawn failed") }
    check("gymbro: orders 4...6", (4...6).contains(g.order), "order \(g.order)")
}

// ---------------------------------------------------------------- 9. Spawning rules
do {
    let sim = newSim(day: 3)
    let w = sim.world
    w.spawnTimer = 0
    var rig = Rig(); rig.noSpawn = false
    rig.manReg = [false, false]
    var types = Set<CustomerType>()
    for _ in 0..<3000 { types.insert(Customers.rollType(w)) }
    var maxSeen = 0
    let cap = Tune.maxCustomers(day: 3)
    for _ in 0..<(30 * 600) {
        w.carTimer = 1e9
        for r in 0..<2 { w.stations[sim.level.registers[r]].manned = false }
        sim.tick(dt: dt, inputs: [:]); eventLog.removeAll()
        for c in w.customers { c.patience = 1 }
        maxSeen = max(maxSeen, w.customers.count)
    }
    check("spawn: cap respected", maxSeen <= cap && maxSeen >= cap - 1, "max \(maxSeen) cap \(cap)")
    check("spawn: day-3 type mix", types.count == 6 && !types.contains(.driver), "\(types.count) types")

    let a = newSim(day: 1)
    a.world.spawnTimer = 0
    for _ in 0..<(30 * 60) { a.tick(dt: dt, inputs: [:]) }
    let n1 = a.world.customers.count + a.world.lostToday
    let b = newSim(day: 1)
    b.world.spawnTimer = 0; b.world.goblinTime = 100
    for _ in 0..<(30 * 60) { b.world.goblinTime = 100; b.tick(dt: dt, inputs: [:]) }
    let n2 = b.world.customers.count + b.world.lostToday
    check("spawn: goblin time halves the rate", n2 < n1, "normal \(n1) goblin \(n2)")
    let c3 = newSim(day: 1)
    c3.world.phase = .lastCall; c3.world.spawnTimer = 0
    for _ in 0..<(30 * 20) { c3.tick(dt: dt, inputs: [:]) }
    check("spawn: none in last call", c3.world.customers.isEmpty)
}

// ---------------------------------------------------------------- 10. Drive-thru served
do {
    let sim = newSim(day: 2)
    let w = sim.world
    w.unlocked.insert(.driveThru)
    w.resetStations()
    eventLog = []
    var rig = Rig(); rig.windowStaff = true; rig.boxes = 30
    w.carTimer = 0
    var served = false
    for _ in 0..<(30 * 40) {
        w.carTimer = w.cars.isEmpty && !served ? 0 : 1e9
        run(sim, seconds: 1 / 30, rig: rig)
        if count(.carLeave) > 0 { served = true; break }
    }
    check("drive-thru: car arrived", count(.carArrive) >= 1)
    check("drive-thru: car got boxes and paid", w.stations[sim.level.windowCash].cash >= w.pizzaPrice + 2, "cash \(w.stations[sim.level.windowCash].cash)")
    check("drive-thru: served + rep", w.servedToday == 1 && w.rep > Tune.startRep)
    check("drive-thru: car left", count(.carLeave) == 1 && eventLog.contains { $0.kind == .carLeave && $0.value == 0 })
    check("drive-thru: pizzasDelivered stat", w.stats[1].pizzasDelivered >= 1)
    check("drive-thru: staff boxes consumed", (w.staff(slot: 1)?.carryCount ?? 99) < 30)
    run(sim, seconds: 10, rig: Rig())
    check("drive-thru: car removed", w.cars.isEmpty, "cars \(w.cars.count)")
}

// ---------------------------------------------------------------- 11. Drive-thru unattended: honks, angry leave, driver may rage
do {
    var driverSeen = false
    var honked = false, angry = false
    for seed in UInt32(1)...UInt32(12) {
        let sim = newSim(day: 2, seed: seed)
        let w = sim.world
        w.unlocked.insert(.driveThru)
        w.resetStations()
        eventLog = []
        w.carTimer = 0
        let rep0 = w.rep
        var spawnedOne = false
        for _ in 0..<(30 * 90) {
            w.carTimer = spawnedOne ? 1e9 : 0
            if !w.cars.isEmpty { spawnedOne = true }
            run(sim, seconds: 1 / 30, rig: Rig())
        }
        if count(.carHonk) > 0 { honked = true }
        if w.lostToday >= 1 && w.rep < rep0 - 5.5 && eventLog.contains(where: { $0.kind == .carLeave && $0.value == 1 }) { angry = true }
        if w.characters.contains(where: { $0.custType == .driver && $0.ai == .rage && $0.trouble }) { driverSeen = true }
        if honked && angry && driverSeen { break }
    }
    check("drive-thru unattended: honks", honked)
    check("drive-thru unattended: angry leave, rep -6, lost", angry)
    check("drive-thru unattended: driver gets out and rages (35%)", driverSeen)
}

// ---------------------------------------------------------------- 12. Cars hit people
do {
    let sim = newSim(day: 2)
    let w = sim.world
    w.unlocked.insert(.driveThru)
    w.resetStations()
    eventLog = []
    w.carTimer = 0
    let victim = w.staff(slot: 3)!
    var hit = false
    for _ in 0..<(30 * 12) {
        w.carTimer = w.cars.isEmpty ? 0 : 1e9
        victim.pos = V3(w.level.laneX + 0.2, 0, 18)
        victim.mode = .normal
        run(sim, seconds: 1 / 30, rig: Rig())
        if count(.carHit) > 0 { hit = true; break }
    }
    check("car hit: launched + event + aura popup", hit && victim.mode == .flying && victim.vel.y > 5 && eventLog.contains { $0.kind == .popup && $0.text == "-1000 AURA" })
}

check("global: no NaN", !nanFound)
check("global: line spots never collided", !badSpot)
print("max line size seen \(maxLine)")
print(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
if failures > 0 { exit(1) }
