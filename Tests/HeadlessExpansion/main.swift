import Foundation
import simd

// Boba bar, expansions (Party Room / Boba Bar), hiring + wages + manager, shoes. Scripted scenarios.
//   bash tools/headless.sh Tests/HeadlessExpansion
// Staff are humans with no input (they stand where the script puts them); customers walk for real.

var failures = 0
var checks = 0
func check(_ name: String, _ ok: Bool, _ extra: String = "") {
    checks += 1
    if ok { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)  [\(extra)]") }
}

let dt: Float = 1 / Tune.tickRate
var log: [GameEvent] = []
func count(_ k: EventKind) -> Int { log.filter { $0.kind == k }.count }

func humans() -> [PlayerInfo] {
    Role.allCases.map { r in var p = PlayerInfo.bot(r); p.isBot = false; p.deviceID = UInt32(r.rawValue) + 1; return p }
}

func mk(day: Int, seed: UInt32 = 99) -> Simulation {
    let s = Simulation(players: humans(), seed: seed)
    s.start(day: day)
    log = []
    return s
}

struct Rig {
    var tray = false          // keep the pizza tray stocked
    var manned = false        // registers count as manned
    var freeze = true         // no random customers / cars
}

func run(_ s: Simulation, _ secs: Float, rig: Rig = Rig(), until: (() -> Bool)? = nil) {
    let w = s.world
    let n = Int((secs / dt).rounded())
    for _ in 0..<n {
        if rig.freeze { w.spawnTimer = 1e9; w.carTimer = 1e9 }
        if rig.tray {
            w.stations[s.level.tray].stackKind = .pizza
            w.stations[s.level.tray].count = Tune.trayCap
        }
        if rig.manned { for r in s.level.registers { w.stations[r].manned = true } }
        s.tick(dt: dt, inputs: [:])
        log.append(contentsOf: s.takeEvents())
        if let u = until, u() { break }
    }
}

func drain(_ s: Simulation) { log.append(contentsOf: s.takeEvents()) }
func put(_ s: Simulation, _ c: Character, _ g: GridPos) { c.pos = V3(xz: s.level.center(g)); c.lastPos = c.pos }
func park(_ s: Simulation) { for c in s.world.staffMembers { c.pos = V3(20.5, 0, 15.5); c.lastPos = c.pos } }
func stand(_ s: Simulation, _ station: Int, _ i: Int = 0) -> GridPos { s.level.stations[station].stands[i] }
func staff(_ s: Simulation, _ slot: Int) -> Character { s.world.staff(slot: slot)! }

// ================================================================ 1. KITCHEN: boba machines + counter
do {
    let s = mk(day: 6)
    park(s)
    let w = s.world, L = s.level
    check("boba: day 6 start opens the Party Room and the Boba Bar", w.isUnlocked(.partyRoom) && w.isUnlocked(.bobaBar) && L.isOpen(.bobaBar) && L.isOpen(.partyRoom))
    check("boba: machine stations unlocked", L.bobaMachines.allSatisfy { w.stations[$0].unlocked } && w.stations[L.bobaCounter].unlocked)
    let barista = staff(s, 1)
    let m0 = L.bobaMachines[0]
    put(s, barista, stand(s, m0))
    run(s, Tune.bobaTime * 2 + 0.3)
    check("boba: machine makes cups into the hands", barista.carryKind == .boba && barista.carryCount == 2, "\(barista.carryKind) \(barista.carryCount)")
    check("boba: bobaDone events", count(.bobaDone) == 2, "\(count(.bobaDone))")
    check("boba: bobaDone at the machine", log.filter { $0.kind == .bobaDone }.allSatisfy { simd_distance($0.pos.xz, w.stations[m0].def.center) < 0.1 })
    check("boba: anim .work while brewing", barista.anim == .work)
    run(s, 12)
    let cap = w.carryCapacity(barista)
    check("boba: capped at carry capacity (\(cap))", barista.carryCount == cap, "\(barista.carryCount)")
    check("boba: stops working when full", barista.anim != .work, "\(barista.anim)")
    let before = count(.bobaDone)
    run(s, 3)
    check("boba: no more cups when hands are full", count(.bobaDone) == before)

    // Counter: drop one per transferInterval, stackKind boba.
    log = []
    put(s, barista, stand(s, L.bobaCounter))
    run(s, 0.1 + Tune.transferInterval * 2)
    check("boba counter: cups dropped one at a time", barista.carryCount < cap && barista.carryCount > 0 && w.stations[L.bobaCounter].count == cap - barista.carryCount, "carry \(barista.carryCount) counter \(w.stations[L.bobaCounter].count)")
    run(s, 1.5)
    let ctr = w.stations[L.bobaCounter]
    check("boba counter: all cups dropped, kind boba", barista.carryCount == 0 && ctr.count == cap && ctr.stackKind == .boba, "carry \(barista.carryCount) counter \(ctr.count)")
    check("boba counter: drop events", count(.drop) == cap, "\(count(.drop))")
    check("boba counter: staff never take from it", barista.carryKind == .none && ctr.count == cap)

    // Cap on the counter.
    ctr.count = Tune.bobaCounterCap - 2
    barista.setCarry(.boba, 5)
    barista.vars[Kitchen.lockKey] = nil
    put(s, barista, GridPos(10, 8))      // step away (counter row), then back
    run(s, 0.1)
    put(s, barista, stand(s, L.bobaCounter))
    run(s, 2)
    check("boba counter: capped at \(Tune.bobaCounterCap)", ctr.count == Tune.bobaCounterCap && barista.carryCount == 3, "counter \(ctr.count) carry \(barista.carryCount)")
    check("boba counter: empty-handed staff leave it alone", { barista.setCarry(.none, 0); run(s, 1); return ctr.count == Tune.bobaCounterCap && barista.carryKind == .none }())
}

// Only the manned machine works: two people at one machine = one machine's output.
do {
    let s = mk(day: 6)
    park(s)
    let L = s.level
    let a = staff(s, 0), b = staff(s, 1)
    put(s, a, stand(s, L.bobaMachines[1]))
    b.pos = a.pos + V3(0.35, 0, 0); b.lastPos = b.pos
    run(s, Tune.bobaTime * 2 + 0.3)
    check("boba: two staff at one machine make one machine's cups", a.carryCount + b.carryCount == 2, "a \(a.carryCount) b \(b.carryCount)")
    // Two machines, two staff: double output.
    let c = staff(s, 2)
    put(s, c, stand(s, L.bobaMachines[0]))
    run(s, Tune.bobaTime * 2 + 0.3)
    check("boba: the other machine runs at the same time", c.carryCount == 2, "\(c.carryCount)")
}

// Locked Boba Bar: nothing happens.
do {
    let s = mk(day: 1)
    park(s)
    let a = staff(s, 1)
    put(s, a, stand(s, s.level.bobaMachines[0]))
    run(s, 4)
    check("boba: locked machine makes nothing", a.carryCount == 0 && count(.bobaDone) == 0)
}

// ================================================================ 2. CUSTOMERS
do {
    // Roll
    let s = mk(day: 6)
    let w = s.world
    var made: [Character] = []
    for _ in 0..<36 { if let c = Customers.spawn(s, type: .normal) { made.append(c) } }
    let boba = made.filter { $0.extraKind == .boba }
    check("customers: about half order boba once the Boba Bar is open", boba.count >= 8 && boba.count <= 28, "\(boba.count)/\(made.count)")
    check("customers: boba order size 1...2", boba.allSatisfy { Tune.bobaOrderRange.contains($0.extraOrder) && $0.extraGot == 0 })
    let gym = (0..<6).compactMap { _ in Customers.spawn(s, type: .gymBro) }
    check("customers: gym bros always order 2 boba", !gym.isEmpty && gym.allSatisfy { $0.extraKind == .boba && $0.extraOrder == 2 })
    for c in w.customers { w.remove(c) }
    w.compact()
    // locked
    let s1 = mk(day: 1)
    let none = (0..<20).compactMap { _ in Customers.spawn(s1, type: .normal) }
    check("customers: nobody orders boba before the Boba Bar", none.allSatisfy { $0.extraKind == .none && $0.extraOrder == 0 })
    // Cap + rate
    let sa = mk(day: 6)
    check("customers: Party Room raises the customer cap", Customers.maxCustomers(sa.world) == Tune.maxCustomers(day: 6) + Tune.partyRoomCustomers)
    sa.world.unlocked.remove(.partyRoom); sa.world.unlocked.remove(.bobaBar)
    check("customers: cap without the Party Room", Customers.maxCustomers(sa.world) == Tune.maxCustomers(day: 6))
    func spawnsPer(_ open: Bool) -> Int {
        let sp = mk(day: 6, seed: 5)
        if !open { sp.world.unlocked.remove(.partyRoom); sp.world.unlocked.remove(.bobaBar) }
        sp.world.phase = .shift
        var n = 0
        for _ in 0..<Int(3000 / dt) {
            sp.world.phase = .shift
            let before = sp.world.customers.count
            Customers.spawnTick(sp, dt: dt)
            if sp.world.customers.count > before { n += 1 }
            for c in sp.world.customers { sp.world.remove(c) }
            sp.world.compact()
        }
        return n
    }
    let closed = spawnsPer(false), open = spawnsPer(true)
    let ratio = Float(open) / Float(max(closed, 1))
    check("customers: spawn ~15% faster with the Party Room", ratio > 1.07 && ratio < 1.24, "closed \(closed) open \(open) ratio \(ratio)")
}

/// Can customers actually walk between the dining room and the west wing? (The pathfinder has to follow Level.openVersion.)
func wingReachable(_ s: Simulation) -> Bool {
    let p = s.paths.path(from: V2(20.5, 10.5), to: V2(5.5, 10.5), rule: .customer)
    guard let last = p.last else { return false }
    return simd_distance(last, V2(5.5, 10.5)) < 0.6
}

do {
    let s = mk(day: 6)
    check("pathfinder: customers can path into the open Party Room", wingReachable(s))
}

// Boba customer full flow.
do {
    let s = mk(day: 6)
    park(s)
    let w = s.world, L = s.level
    w.phase = .shift
    let c = Customers.spawn(s, type: .normal)!
    c.dineIn = false; c.order = 1; c.extraKind = .boba; c.extraOrder = 2; c.extraGot = 0
    c.patienceMax = 90
    let ctr = w.stations[L.bobaCounter]
    ctr.stackKind = .boba; ctr.count = 1
    var minD = Float.greatestFiniteMagnitude
    var maxGot = 0
    var sawBobaWait = false
    var topUp = false
    let rig = Rig(tray: true, manned: true)
    run(s, 200, rig: rig, until: {
        if !c.dead {
            maxGot = max(maxGot, c.extraGot)
            for g in L.bobaPickup { minD = min(minD, simd_distance(c.pos2, L.center(g))) }
            if c.ai == .waitFood && c.got >= c.order && c.extraGot < c.extraOrder { sawBobaWait = true }
            if sawBobaWait && !topUp && c.extraGot == 1 && ctr.count == 0 { topUp = true; ctr.count = 1 }
        }
        return c.dead
    })
    let sales = log.filter { $0.kind == .sale }.map { Int($0.value) }
    check("boba flow: customer waited for boba after the pizza", sawBobaWait)
    check("boba flow: reached a pickup spot", minD < 0.4, "min dist \(minD)")
    check("boba flow: took both cups from the counter", maxGot == 2 && ctr.count == 0, "got \(maxGot) counter \(ctr.count)")
    check("boba flow: paid pizza then boba (\(w.pizzaPrice) + 2x\(Tune.bobaPrice))", sales == [w.pizzaPrice, 2 * Tune.bobaPrice], "\(sales)")
    let pile = L.cashPiles.reduce(0) { $0 + w.stations[$1].cash }
    check("boba flow: all the money is in the cash pile", pile == w.pizzaPrice + 2 * Tune.bobaPrice, "pile \(pile)")
    check("boba flow: customer left happy", c.dead && w.lostToday == 0, "lost \(w.lostToday) dead \(c.dead)")
    check("boba flow: counted as one served customer", w.servedToday == 1, "\(w.servedToday)")
}

// Several boba customers at once: spots never shared; dine-in boba customers then sit down.
do {
    let s = mk(day: 6)
    park(s)
    let w = s.world, L = s.level
    w.phase = .shift
    var cs: [Character] = []
    for i in 0..<4 {
        let c = Customers.spawn(s, type: .normal)!
        c.dineIn = i % 2 == 0; c.order = 1; c.extraKind = .boba; c.extraOrder = 1; c.patienceMax = 120
        cs.append(c)
    }
    let ctr = w.stations[L.bobaCounter]
    ctr.stackKind = .boba; ctr.count = 6
    var clash = false
    var maxWaiting = 0
    var sat = 0
    var seen = Set<EntityID>()
    run(s, 200, rig: Rig(tray: true, manned: true), until: {
        var used: [Int] = []
        for c in cs where !c.dead && c.ai == .waitFood && (c.vars[Customers.bobaKey] ?? 0) > 0 {
            let sp = Int(c.vars[Customers.bobaSpotKey] ?? -1)
            if sp >= 0 { used.append(sp) }
        }
        if Set(used).count != used.count { clash = true }
        maxWaiting = max(maxWaiting, used.count)
        for c in cs where c.ai == .eating && !seen.contains(c.id) { seen.insert(c.id); sat += 1 }
        return cs.allSatisfy { $0.dead }
    })
    check("boba crowd: pickup spots never shared", !clash)
    check("boba crowd: several at the counter together", maxWaiting >= 2, "\(maxWaiting)")
    check("boba crowd: all four served and gone", cs.allSatisfy { $0.dead } && w.lostToday == 0, "lost \(w.lostToday)")
    check("boba crowd: dine-in ones sat down after boba", sat == 2, "sat \(sat)")
    check("boba crowd: counter empty-ish and money collected", ctr.count == 2 && count(.sale) == 8, "counter \(ctr.count) sales \(count(.sale))")
}

// No boba made: patience runs out, leaves angry, never pays for boba.
do {
    let s = mk(day: 6)
    park(s)
    let w = s.world
    w.phase = .shift
    let c = Customers.spawn(s, type: .normal)!
    c.dineIn = false; c.order = 1; c.extraKind = .boba; c.extraOrder = 1; c.patienceMax = 30
    run(s, 150, rig: Rig(tray: true, manned: true), until: { c.dead })
    check("boba timeout: leaves angry when nobody makes boba", c.dead && w.lostToday == 1, "lost \(w.lostToday) dead \(c.dead)")
    check("boba timeout: only the pizza was paid", log.filter { $0.kind == .sale }.map { Int($0.value) } == [w.pizzaPrice])
}

// Party Room tables get used when the dining room is full of dirty tables.
do {
    let s = mk(day: 6)
    park(s)
    let w = s.world
    w.phase = .shift
    let cs = (0..<3).compactMap { _ in Customers.spawn(s, type: .normal) }
    for c in cs { c.extraKind = .none; c.extraOrder = 0; c.dineIn = true; c.order = 1; c.patienceMax = 120 }
    var partyTables = Set<Int>()
    run(s, 120, rig: Rig(tray: true, manned: true), until: {
        for t in 0..<6 { w.tables[t].dirty = true }          // the dining room tables stay dirty
        for c in cs where !c.dead && c.table >= 6 { partyTables.insert(c.table) }
        return cs.allSatisfy { $0.dead }
    })
    check("party room: customers sit at Party Room tables", partyTables.count >= 1, "tables \(partyTables)")
    check("party room: they were served and left", cs.allSatisfy { $0.dead } && w.servedToday == 3, "served \(w.servedToday)")
    check("party room: party tables leave dirty plates", w.tables[6...].contains { $0.dirty })
}

// Closest seat wins: with everything clean, a customer in the dining room sits in the dining room.
do {
    let s = mk(day: 6)
    park(s)
    let w = s.world
    let c = Customers.spawn(s, type: .normal)!
    c.pos = V3(20.5, 0, 12.5)
    let r = Customers.findSeat(s, c)
    check("party room: closest seat preferred (dining room)", r != nil && r!.0 < 6, "\(String(describing: r))")
    c.pos = V3(5.5, 0, 13.5)
    let r2 = Customers.findSeat(s, c)
    check("party room: closest seat preferred (party room)", r2 != nil && r2!.0 >= 6, "\(String(describing: r2))")
    w.remove(c)
}

// ================================================================ 3. ECONOMY: expansions
do {
    let s = mk(day: 3)
    park(s)
    let w = s.world, L = s.level
    let cook = staff(s, 0)
    w.money = 5000
    check("expand: walls closed at the start", !L.isOpen(.partyRoom) && L.isSolid(GridPos(15, 11)) && L.isLockedArea(V2(5.5, 12.5)))
    // Boba pad takes no money before the Party Room.
    put(s, cook, L.pads.first { $0.unlock == .bobaBar }!.cell)
    run(s, 3)
    check("expand: Boba Bar pad takes no money before the Party Room", w.money == 5000 && !w.isUnlocked(.bobaBar), "money \(w.money)")
    // Party Room.
    let rep0 = w.rep
    put(s, cook, L.pads.first { $0.unlock == .partyRoom }!.cell)
    run(s, 4)
    check("expand: Party Room paid ($\(Tune.partyRoomCost))", w.isUnlocked(.partyRoom) && w.money == 5000 - Tune.partyRoomCost, "money \(w.money)")
    check("expand: .expansion event (value = partyRoom)", log.contains { $0.kind == .expansion && $0.value == Int32(UnlockID.partyRoom.rawValue) })
    check("expand: banner from Lines.expansion", log.contains { $0.kind == .banner && Lines.expansion.contains($0.text) })
    check("expand: rep +5", abs((w.rep - rep0) - 5) < 0.5, "delta \(w.rep - rep0)")
    check("expand: walls opened by themselves", L.isOpen(.partyRoom) && !L.isLockedArea(V2(5.5, 12.5)))
    check("expand: doorways walkable", [GridPos(15, 11), GridPos(15, 12), GridPos(15, 16), GridPos(15, 17)].allSatisfy { L.walkable($0, rule: .customer) })
    check("expand: street door open", L.walkable(GridPos(8, 20), rule: .customer) && L.type(GridPos(8, 20)) == .door)
    check("expand: Party Room tables unlocked", s.level.tables.indices.filter { s.level.tables[$0].unlock == .partyRoom }.allSatisfy { w.tables[$0].unlocked })
    check("expand: Boba Bar still closed", !L.isOpen(.bobaBar) && L.isSolid(GridPos(15, 5)))
    // Boba Bar.
    let m1 = w.money
    put(s, cook, L.pads.first { $0.unlock == .bobaBar }!.cell)
    run(s, 4)
    check("expand: Boba Bar paid ($\(Tune.bobaBarCost))", w.isUnlocked(.bobaBar) && w.money == m1 - Tune.bobaBarCost, "money \(w.money)")
    check("expand: .expansion event (value = bobaBar)", log.contains { $0.kind == .expansion && $0.value == Int32(UnlockID.bobaBar.rawValue) })
    check("expand: Boba Bar doorway walkable + machines unlocked", L.walkable(GridPos(15, 5), rule: .anywhere) && L.bobaMachines.allSatisfy { w.stations[$0].unlocked })
    check("expand: two .expansion events in total", count(.expansion) == 2, "\(count(.expansion))")
    // New game: closed again.
    s.restart()
    check("expand: restart closes the wing", !s.level.isOpen(.partyRoom) && !s.level.isOpen(.bobaBar) && !s.world.isUnlocked(.partyRoom))
}

do {
    let s5 = mk(day: 5)
    check("expand: day 5 start = Party Room only", s5.world.isUnlocked(.partyRoom) && !s5.world.isUnlocked(.bobaBar) && s5.level.isOpen(.partyRoom) && !s5.level.isOpen(.bobaBar))
    let s4 = mk(day: 4)
    check("expand: day 4 start = no wing", !s4.world.isUnlocked(.partyRoom) && !s4.level.isOpen(.partyRoom))
}

// ================================================================ 4. ECONOMY: shoes
do {
    let s = mk(day: 6)
    let w = s.world
    w.money = 5000
    let cook = staff(s, 0)
    let base = cook.baseSpeed * cook.speedMul
    check("shoes: start with sneakers (no bonus)", abs(w.moveSpeed(cook) - base) < 0.001)
    check("shoes: buy tier 1 (free)", s.buy(slot: 0, .moveSpeed) && w.money == 5000)
    drain(s)
    check("shoes: .skate event on the buyer", log.contains { $0.kind == .skate && $0.a == cook.id && $0.text == "Fresh Kicks" })
    check("shoes: huge popup with the shoe name", log.contains { $0.kind == .popup && $0.value == Int32(PopupStyle.huge.rawValue) && $0.text.contains("FRESH KICKS") })
    check("shoes: .upgrade event still sent", log.contains { $0.kind == .upgrade && $0.value == 1 })
    log = []
    _ = s.buy(slot: 0, .moveSpeed); drain(s)
    check("shoes: tier 2 = Wheel Shoes", log.contains { $0.kind == .skate && $0.text == "Wheel Shoes" } && w.money == 5000 - 150, "money \(w.money)")
    _ = s.buy(slot: 0, .moveSpeed)
    check("shoes: tier 3 speed bonus", abs(w.moveSpeed(cook) - base * (1 + Tune.shoeBonus(3))) < 0.001, "\(w.moveSpeed(cook)) vs \(base * (1 + Tune.shoeBonus(3)))")
    _ = s.buy(slot: 0, .moveSpeed); _ = s.buy(slot: 0, .moveSpeed); drain(s)
    check("shoes: tier 5 = Rocket Skates", w.level(.moveSpeed) == 5 && log.contains { $0.kind == .skate && $0.text == "Rocket Skates" })
    check("shoes: no 6th tier", !s.buy(slot: 0, .moveSpeed) && w.level(.moveSpeed) == 5)
}

// ================================================================ 5. ECONOMY: hiring, wages, manager
do {
    let s = mk(day: 3)
    let w = s.world
    park(s)
    w.money = 9000
    check("hire: barista needs the Boba Bar", !s.buy(slot: 0, .hireBarista) && w.level(.hireBarista) == 0 && w.money == 9000)
    log = []
    check("hire: buy a cook", s.buy(slot: 0, .hireCook) && w.level(.hireCook) == 1)
    drain(s)
    let cooks = w.hiredStaff
    check("hire: a worker spawned", cooks.count == 1)
    if let c = cooks.first {
        check("hire: kind staff, slot -1, role cook, bot", c.kind == .staff && c.slot == -1 && c.role == .cook && c.isBot && c.hired == .hireCook && c.flags.contains(.bot))
        check("hire: has a first name", !c.name.isEmpty && c.name != "MANAGER", c.name)
        check("hire: spawns at the hire spot", simd_distance(c.pos2, s.level.hireSpawn) < 0.5)
        check("hire: .hire event for the worker", log.contains { $0.kind == .hire && $0.a == c.id })
    }
    check("hire: popup from Lines.hire", log.contains { $0.kind == .popup && Lines.hire.contains($0.text) })
    check("hire: cost charged", w.money == 9000 - Tune.upgradeCost(.hireCook, level: 0), "\(w.money)")
    check("hire: second cook ok, third refused (max \(Tune.maxLevel(.hireCook)))", s.buy(slot: 0, .hireCook) && !s.buy(slot: 0, .hireCook) && w.level(.hireCook) == 2)
    let names = w.hiredStaff.map { $0.name }
    check("hire: different names", Set(names).count == names.count, "\(names)")
    check("hire: security, janitor, cashier", s.buy(slot: 0, .hireSecurity) && s.buy(slot: 0, .hireJanitor) && s.buy(slot: 0, .hireCashier))
    let roles = w.hiredStaff.compactMap { $0.hired }
    check("hire: roles match the hire", w.hiredStaff.allSatisfy { $0.hired?.hireRole == $0.role }, "\(roles)")
    check("hire: manager", s.buy(slot: 0, .hireManager) && w.managers.count == 1 && w.managers[0].name == "MANAGER" && w.managers[0].kind == .manager)
    check("hire: manager only once", !s.buy(slot: 0, .hireManager) && w.managers.count == 1)
    // open the Boba Bar by hand and hire the barista
    w.unlocked.insert(.bobaBar)
    check("hire: barista once the Boba Bar is open", s.buy(slot: 0, .hireBarista) && w.hiredStaff.contains { $0.hired == .hireBarista && $0.role == .cashier })
    let due = w.wagesDue
    check("hire: wagesDue adds up", due == 2 * Tune.wage(.hireCook) + Tune.wage(.hireSecurity) + Tune.wage(.hireJanitor) + Tune.wage(.hireCashier) + Tune.wage(.hireManager) + Tune.wage(.hireBarista), "\(due)")
    // Manager boosts work speed nearby.
    let mg = w.managers[0]
    let near = staff(s, 0)
    near.pos = mg.pos + V3(2, 0, 0)
    check("hire: manager boosts work speed nearby", w.workSpeed(near) > 1.29)
    near.pos = mg.pos + V3(20, 0, 0)
    check("hire: no boost far away", abs(w.workSpeed(near) - 1) < 0.001)
    // Hired staff survive the whole day.
    let hiredCount = w.hiredStaff.count
    let moneyBefore = w.money
    w.phase = .lastCall; w.phaseTimer = 0
    run(s, 0.2)
    let res = s.takeResults()
    check("wages: day ended (results)", w.phase == .results && res != nil, "\(w.phase)")
    let rent = Tune.rent(day: 3)
    check("wages: paid after rent", res?.wages == due && w.money == moneyBefore - rent - due, "wages \(res?.wages ?? -1) money \(w.money) expected \(moneyBefore - rent - due)")
    check("wages: moneyAfter in results", res?.moneyAfter == w.money)
    check("wages: hired workers + manager kept", w.hiredStaff.count == hiredCount && w.managers.count == 1, "hired \(w.hiredStaff.count) mgr \(w.managers.count)")
    check("wages: hire levels kept", w.level(.hireCook) == 2 && w.level(.hireManager) == 1)
    // Put someone out of place with full hands, then next day.
    let h = w.hiredStaff[0]
    h.pos = V3(1, 0, 1); h.setCarry(.pizza, 3)
    s.nextDay()
    check("wages: next day keeps everyone, hands cleared, back at work", w.hiredStaff.count == hiredCount && w.managers.count == 1 && !h.isCarrying && h.mode == .normal && s.level.isInside(h.pos2), "carry \(h.carryCount) pos \(h.pos2)")
    check("wages: manager back home", simd_distance(w.managers[0].pos2, s.level.managerHome) < 0.5)
    // Restart wipes them.
    s.restart()
    check("hire: new game wipes hires", s.world.hiredStaff.isEmpty && s.world.managers.isEmpty && s.world.wagesDue == 0)
}

// Bounced paycheck: everyone quits.
do {
    let s = mk(day: 3)
    let w = s.world
    park(s)
    w.money = 5000
    _ = s.buy(slot: 0, .hireCook); _ = s.buy(slot: 0, .hireSecurity); _ = s.buy(slot: 0, .hireManager)
    check("quit: setup hired 3", w.hiredStaff.count == 2 && w.managers.count == 1)
    log = []
    let rent = Tune.rent(day: 3)
    w.money = rent + 10
    w.phase = .lastCall; w.phaseTimer = 0
    run(s, 0.2)
    let res = s.takeResults()
    check("quit: rent still paid, not game over", w.phase == .results && res?.paidRent == true && res?.lose == LoseReason.none, "\(w.phase)")
    check("quit: no wages paid", res?.wages == 0 && w.money == 10, "wages \(res?.wages ?? -1) money \(w.money)")
    check("quit: everyone left", w.hiredStaff.isEmpty && w.managers.isEmpty && w.wagesDue == 0)
    check("quit: hire levels back to 0", UpgradeID.allCases.filter { $0.isHire }.allSatisfy { w.level($0) == 0 })
    check("quit: PAYDAY BOUNCED banner", log.contains { $0.kind == .banner && $0.text.contains("PAYDAY BOUNCED") && $0.text.contains("EVERYONE QUIT") })
    check("quit: the 4 players are still there", w.staffMembers.count == 4 && w.staffMembers.allSatisfy { $0.slot >= 0 })
}

// Eviction (can't pay rent) pays no wages and keeps working as before.
do {
    let s = mk(day: 4)
    let w = s.world
    park(s)
    w.money = 5000
    _ = s.buy(slot: 0, .hireCook)
    w.money = 10
    w.phase = .lastCall; w.phaseTimer = 0
    run(s, 0.2)
    let res = s.takeResults()
    check("rent: evicted when rent can't be paid (wages untouched)", w.phase == .gameOver && res?.lose == LoseReason.rent && res?.wages == 0 && w.money == 10)
}

// Boba counter + manager survive the clean-up at the end of a day.
do {
    let s = mk(day: 6)
    let w = s.world
    park(s)
    w.money = 5000
    _ = s.buy(slot: 0, .hireManager)
    w.stations[s.level.bobaCounter].count = 9
    w.phase = .lastCall; w.phaseTimer = 0
    run(s, 0.2)
    check("endDay: boba counter emptied", w.stations[s.level.bobaCounter].count == 0)
    check("endDay: manager survives the clean-up", w.managers.count == 1)
}

// ================================================================ 6. Hired kitchen staff don't confuse the cook bookkeeping
do {
    let s = mk(day: 6)
    let w = s.world
    park(s)
    w.money = 5000
    _ = s.buy(slot: 0, .hireCook)
    let h = w.hiredStaff[0]
    let ov = s.level.ovens[0]
    h.isBot = false                         // no bot AI in this test: it just stands there
    h.setCarry(.dough, 2)
    h.pos = V3(xz: s.level.standPos(ov)); h.lastPos = h.pos
    run(s, 1.0)
    let st = w.stations[ov]
    check("hired cook: loads the oven", st.slots.filter { $0.state == 1 }.count == 2, "\(st.slots.map { $0.state })")
    h.pos = V3(20.5, 0, 15.5); h.lastPos = h.pos
    run(s, Tune.bakeTime + 0.5)
    check("hired cook: pizzas finish", st.slots.filter { $0.state == 2 }.count == 2, "\(st.slots.map { $0.state })")
    run(s, Tune.burnAfter + 0.5)
    check("hired cook: burnt pizzas are not blamed on a player (slot -1)", w.stats.allSatisfy { $0.burnt == 0 } && st.slots.filter { $0.state == 3 }.count == 2)
}

// ================================================================ 7. Soak: bots + hires, two days
do {
    let s = Simulation(players: Role.allCases.map { PlayerInfo.bot($0) }, seed: 4242)
    s.start(day: 5)       // Party Room open, no boba bar yet
    let w = s.world
    w.money = 6000
    for id in [UpgradeID.hireCook, .hireCashier, .hireJanitor, .hireSecurity, .hireManager, .moveSpeed, .moveSpeed] { _ = s.buy(slot: 0, id) }
    var days = 0
    var nan = false
    var t: Float = 0
    var wagesSeen = 0
    var maxChars = 0
    var events: [EventKind: Int] = [:]
    while days < 2 && t < 1500 {
        s.tick(dt: dt, inputs: [:]); t += dt
        for e in s.takeEvents() { events[e.kind, default: 0] += 1 }
        maxChars = max(maxChars, w.characters.count)
        for c in w.characters where !(c.pos.x.isFinite && c.pos.z.isFinite && c.pos.y.isFinite) { nan = true }
        if let r = s.takeResults() {
            days += 1; wagesSeen += r.wages
            print("  soak day \(r.day): earned \(r.earned) rent \(r.rent) wages \(r.wages) money \(r.moneyAfter) served \(r.served) lost \(r.lost) lose \(r.lose) hired \(w.hiredStaff.count) mgr \(w.managers.count)")
            if r.lose != .none { break }
            w.money = max(w.money, 3000)
            s.nextDay()
        }
        if Int(t * Tune.tickRate) % 30 == 0 {
            let snap = s.makeSnapshot()
            guard case .snapshot(let back)? = NetMessage.decode(NetMessage.snapshot(snap).encode()), back.chars.count == snap.chars.count else {
                check("soak: snapshot round trip", false, "t=\(t)"); break
            }
        }
    }
    check("soak: bots + hires ran 2 days without NaN", days == 2 && !nan, "days \(days) nan \(nan)")
    check("soak: wages paid each night", wagesSeen == 2 * (Tune.wage(.hireCook) + Tune.wage(.hireCashier) + Tune.wage(.hireJanitor) + Tune.wage(.hireSecurity) + Tune.wage(.hireManager)), "\(wagesSeen)")
    print("  soak: peak characters \(maxChars), sales \(events[.sale] ?? 0), boba made \(events[.bobaDone] ?? 0)")
}

print("\(checks - failures)/\(checks) checks passed")
print(failures == 0 ? "EXPANSION TESTS OK" : "EXPANSION TESTS FAILED (\(failures))")
if failures > 0 { exit(1) }
