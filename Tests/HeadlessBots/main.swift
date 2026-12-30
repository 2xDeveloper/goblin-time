import Foundation
import simd

// Scripted bot scenarios. Only the bot brains and Movement run (stations, customers and combat do nothing), so each test
// builds World state by hand and checks where the bot walks / which buttons it presses.
//   bash tools/headless.sh Tests/HeadlessBots

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : "  [\(detail)]")")
    if !ok { failures += 1 }
}
func f2(_ v: Float) -> String { String(format: "%.2f", v) }
func f2(_ p: V2) -> String { "(\(f2(p.x)), \(f2(p.y)))" }

/// New game where only `role` is a bot (the other three stand still). Phase = shift.
func makeSim(role: Role, unlock: [UnlockID] = [], at: V2? = nil) -> (Simulation, Character) {
    let sim = Simulation(players: Role.allCases.map { PlayerInfo.bot($0) }, seed: 99)
    sim.start()
    let w = sim.world
    for u in unlock { w.unlocked.insert(u) }
    w.resetStations()
    w.phase = .shift
    for s in w.staffMembers { s.isBot = (s.role == role) }
    let me = w.staff(slot: Int(role.rawValue)) ?? w.characters[0]
    if let p = at { me.pos = V3(xz: p) }
    return (sim, me)
}

/// One tick of just the bots + movement. (The real Simulation.tick lets Combat consume presses before the test could look at
/// them, and these tests only check what a bot decides.)
func step(_ sim: Simulation) {
    let dt = 1 / Tune.tickRate
    let w = sim.world
    w.time += Double(dt); w.tick &+= 1
    for c in w.characters where c.kind == .staff && !c.dead {
        c.presses.removeAll(keepingCapacity: true)
        if c.isBot { Bots.drive(sim, c, dt: dt) } else { c.wish = .zero }
    }
    Movement.update(sim, dt: dt)
}

func run(_ sim: Simulation, _ secs: Float, _ each: (() -> Void)? = nil) {
    let n = Int(secs * Tune.tickRate)
    for _ in 0..<n { step(sim); each?() }
}

func addCustomer(_ sim: Simulation, at p: V2, ai: AIState, type: CustomerType = .normal) -> Character {
    let ch = sim.world.spawn(.customer, at: p)
    ch.ai = ai; ch.custType = type
    return ch
}

func stand(_ sim: Simulation, _ station: Int, _ i: Int = 0) -> V2 { sim.level.standPos(station, i) }
func near(_ a: V2, _ b: V2, _ r: Float = 0.5) -> Bool { simd_distance(a, b) <= r }
func nearAny(_ a: V2, _ list: [V2], _ r: Float = 0.5) -> Bool { list.contains { near(a, $0, r) } }

// ============================================================== COOK
do {
    let (sim, c) = makeSim(role: .cook, at: V2(27.5, 5.5))
    let L = sim.level
    sim.world.stations[L.ovens[0]].slots[0] = OvenSlot(state: 2, t: 1)
    run(sim, 3)
    check("cook: done pizza -> goes to the oven", near(c.pos2, stand(sim, L.ovens[0])), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(27.5, 5.5))
    let L = sim.level
    run(sim, 3)
    check("cook: free slots + empty hands -> goes to the prep table", near(c.pos2, stand(sim, L.prep)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(18.5, 4.5))
    let L = sim.level
    c.setCarry(.dough, 4)
    run(sim, 3)
    check("cook: carrying dough, free slots -> goes to the oven", near(c.pos2, stand(sim, L.ovens[0])), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(18.5, 4.5))
    let L = sim.level
    c.setCarry(.dough, 1)     // only 1 dough but all slots free and nothing urgent: keeps making dough
    run(sim, 1)
    check("cook: 1 dough of 4 wanted -> keeps making dough", near(c.pos2, stand(sim, L.prep)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(21.5, 4.5))
    let L = sim.level
    c.setCarry(.pizza, 3)
    run(sim, 4)
    let shelfStands = L.stations[L.shelf].stands.map { L.center($0) }
    check("cook: carrying pizzas -> goes to the shelf", nearAny(c.pos2, shelfStands), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(21.5, 4.5))
    let L = sim.level
    c.setCarry(.pizza, 3)
    let cust = addCustomer(sim, at: V2(25.5, 10.5), ai: .waitFood)
    cust.order = 2
    run(sim, 4)
    check("cook: tray empty + customers waiting -> straight to the tray", near(c.pos2, stand(sim, L.tray)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(21.5, 4.5))
    let L = sim.level
    c.setCarry(.burnt, 2)
    run(sim, 4)
    check("cook: carrying burnt -> goes to the burnt bin", near(c.pos2, stand(sim, L.kitchenBin)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(27.5, 5.5))
    let L = sim.level
    sim.world.stations[L.ovens[0]].slots[1] = OvenSlot(state: 3, t: 2)
    run(sim, 3)
    check("cook: burnt pizza in the oven -> goes to unload it", near(c.pos2, stand(sim, L.ovens[0])), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(25.5, 5.5))
    let L = sim.level
    sim.world.fires.append(FireCell(x: 21, z: 3))
    run(sim, 3)
    check("cook: oven fire, empty hands -> fetches the extinguisher", near(c.pos2, stand(sim, L.extinguisherMount)), f2(c.pos2))
    // Now with the extinguisher in hand: walks to the fire and sprays.
    c.setCarry(.extinguisher, 1)
    var sprayed = false
    run(sim, 4) { if c.presses.contains(where: { $0.button == .ability }) { sprayed = true } }
    let fp = L.center(GridPos(21, 3))
    check("cook: extinguisher in hand -> walks to the fire and sprays", sprayed && simd_distance(c.pos2, fp) < 3.0, "d=\(f2(simd_distance(c.pos2, fp)))")
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(19.5, 5.5))
    let L = sim.level
    for i in 0..<2 { let x = addCustomer(sim, at: V2(25.5, 10.5 + Float(i)), ai: .queue); x.queueSpot = i }
    sim.world.stations[L.ovens[0]].slots[0] = OvenSlot(state: 1, t: 1)
    var cook = false
    run(sim, 1) { if c.presses.contains(where: { $0.button == .ability }) { cook = true } }
    check("cook: 2+ customers waiting -> LET HIM COOK", cook)
}

// ============================================================== CASHIER
do {
    let (sim, c) = makeSim(role: .cashier, at: V2(19.5, 5.5))
    let L = sim.level
    let cust = addCustomer(sim, at: V2(25.5, 9.5), ai: .ordering)
    cust.queueSpot = 0; cust.register = 0
    run(sim, 4)
    check("cashier: front customer, no staff -> register 0", near(c.pos2, stand(sim, L.registers[0])), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cashier, unlock: [.register2], at: V2(19.5, 5.5))
    let L = sim.level
    let cust = addCustomer(sim, at: V2(28.5, 9.5), ai: .queue)
    cust.queueSpot = 0; cust.register = 1
    run(sim, 5)
    check("cashier: front customer at register 2 -> register 2", near(c.pos2, stand(sim, L.registers[1])), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cashier, at: V2(25.5, 7.5))
    let L = sim.level
    sim.world.stations[L.shelf].stackKind = .pizza; sim.world.stations[L.shelf].count = 5
    let cust = addCustomer(sim, at: V2(25.5, 10.5), ai: .waitFood)
    cust.order = 3; cust.register = 0
    run(sim, 4)
    let shelfStands = L.stations[L.shelf].stands.map { L.center($0) }
    check("cashier: tray short + pizzas on shelf -> goes to the shelf", nearAny(c.pos2, shelfStands), f2(c.pos2))
    c.setCarry(.pizza, 3)
    run(sim, 4)
    check("cashier: carrying pizzas, customers waiting -> goes to the tray", near(c.pos2, stand(sim, L.tray)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cashier, at: V2(20.5, 6.5))
    let L = sim.level
    sim.world.stations[L.cashPiles[0]].cash = 90
    run(sim, 4)
    check("cashier: $90 pile and nothing urgent -> collects it", near(c.pos2, stand(sim, L.cashPiles[0])), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cashier, at: V2(25.5, 7.5))
    for i in 0..<3 { let x = addCustomer(sim, at: V2(24.5 + Float(i), 11.5), ai: .queue); x.patience = 0.2; x.queueSpot = i + 3; x.register = 0 }
    var yelled = false
    run(sim, 1) { if c.presses.contains(where: { $0.button == .ability }) { yelled = true } }
    check("cashier: 3 impatient customers nearby -> MA'AM.", yelled)
}
do {
    let (sim, c) = makeSim(role: .cashier, unlock: [.driveThru], at: V2(25.5, 7.5))
    let L = sim.level
    let car = Car(id: sim.world.newID(), pos: V3(36.5, 0, 5.5), color: 0)
    car.state = 2; car.order = 2
    sim.world.cars.append(car)
    sim.world.stations[L.boxer].count = 2; sim.world.stations[L.boxer].stackKind = .box
    run(sim, 5)
    check("cashier: car at window + boxes ready -> fetches boxes", near(c.pos2, stand(sim, L.boxer)), f2(c.pos2))
    c.setCarry(.box, 2)
    run(sim, 4)
    check("cashier: carrying boxes -> window", near(c.pos2, stand(sim, L.window)), f2(c.pos2))
}

// ============================================================== JANITOR
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    let m = sim.world.addMess(.spill, at: V2(23.5, 15.5))
    run(sim, 4)
    check("janitor: mess inside -> stands on it", near(c.pos2, m.pos, 0.35), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    let L = sim.level
    _ = sim.world.addMess(.wet, at: V2(23.5, 15.5))
    run(sim, 4)
    check("janitor: only a wet floor -> ignores it (mop bucket)", near(c.pos2, stand(sim, L.mopBucket)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 13.5))
    _ = sim.world.addMess(.splat, at: V2(19.5, 14.5))          // closer but not slippery
    let slime = sim.world.addMess(.slime, at: V2(22.5, 13.5))   // farther, slippery: first
    run(sim, 3)
    check("janitor: slime before a closer splat", near(c.pos2, slime.pos, 0.35), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    let L = sim.level
    sim.world.stations[L.bin].count = Tune.binCap
    run(sim, 4)
    check("janitor: full bin, empty hands -> goes to the bin", near(c.pos2, stand(sim, L.bin)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    let L = sim.level
    c.setCarry(.trashBag, 1)
    run(sim, 6)
    check("janitor: trash bag -> dumpster", nearAny(c.pos2, L.stations[L.dumpster].stands.map { L.center($0) }), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    let L = sim.level
    c.setCarry(.trash, 3)
    run(sim, 4)
    check("janitor: carrying trash -> bin", near(c.pos2, stand(sim, L.bin)), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 13.5))
    sim.world.tables[0].dirty = true
    run(sim, 3)
    let seats = sim.level.tables[0].seats.map { sim.level.center($0) }
    check("janitor: dirty table -> stands at a seat", nearAny(c.pos2, seats, 0.4), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    for dx in [-0.25, 0.0, 0.25] { _ = sim.world.addMess(.splat, at: V2(19.5 + Float(dx), 13.8)) }
    var swung = false
    run(sim, 1) { if c.presses.contains(where: { $0.button == .ability }) { swung = true } }
    check("janitor: 3 messes in front -> MOP SWING", swung)
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 12.5))
    for dx in [-0.25, 0.0, 0.25] { _ = sim.world.addMess(.splat, at: V2(19.5 + Float(dx), 13.8)) }
    _ = addCustomer(sim, at: V2(19.5, 13.5), ai: .queue)       // an innocent customer in the arc
    var swung = false
    run(sim, 1) { if c.presses.contains(where: { $0.button == .ability }) { swung = true } }
    check("janitor: does not swing at an innocent customer", !swung)
}

// ============================================================== SECURITY
do {
    let (sim, c) = makeSim(role: .security, at: V2(27.5, 17.5))
    let thief = addCustomer(sim, at: V2(23.5, 14.5), ai: .dash, type: .thief)
    thief.trouble = true
    var tackleDist: Float = -1
    var early = false
    run(sim, 4) {
        if c.presses.contains(where: { $0.button == .ability }) && tackleDist < 0 { tackleDist = simd_distance(c.pos2, thief.pos2) }
        if c.presses.contains(where: { $0.button == .slap }) && tackleDist < 0 { early = true }
    }
    check("security: thief nearby -> tackles within 3.5 m", tackleDist > 0 && tackleDist <= 3.5 && !early, "d=\(f2(tackleDist))")
}
do {
    let (sim, c) = makeSim(role: .security, at: V2(27.5, 17.5))
    let complainer = addCustomer(sim, at: V2(23.5, 14.5), ai: .rage, type: .complainer)
    complainer.trouble = true
    var slapped = false
    run(sim, 5) { if c.presses.contains(where: { $0.button == .slap }) { slapped = true } }
    check("security: raging complainer -> walks up and slaps", slapped && simd_distance(c.pos2, complainer.pos2) < 1.4, "d=\(f2(simd_distance(c.pos2, complainer.pos2)))")
}
do {
    let (sim, c) = makeSim(role: .security, at: V2(27.5, 17.5))
    let g = sim.world.spawn(.goblin, at: V2(22.5, 14.5))
    var slapped = false
    run(sim, 5) { if c.presses.contains(where: { $0.button == .slap }) { slapped = true } }
    check("security: goblin -> slaps it", slapped && simd_distance(c.pos2, g.pos2) < 1.4)
}
do {
    // Knocked complainer: grab, then carry to the door and throw it out.
    let (sim, c) = makeSim(role: .security, at: V2(27.5, 17.5))
    let complainer = addCustomer(sim, at: V2(21.5, 12.5), ai: .rage, type: .complainer)
    complainer.trouble = true; complainer.mode = .knocked; complainer.modeTime = 999
    var grabbed = false
    var throwPos: V2? = nil
    var throwYaw: Float = 9
    run(sim, 14) {
        if c.presses.contains(where: { $0.button == .grab }) {
            if c.holding == 0 && !grabbed {
                grabbed = true                                  // the harness plays Combat: complainer is now held overhead
                c.holding = complainer.id; complainer.heldBy = c.id; complainer.mode = .held
                complainer.pos = c.pos
            } else if grabbed && throwPos == nil {
                throwPos = c.pos2; throwYaw = c.yaw
            }
        }
        if complainer.mode == .held { complainer.pos = c.pos }
    }
    check("security: knocked complainer -> grabs it", grabbed)
    check("security: held complainer -> throws near the door, facing the street",
          throwPos.map { near($0, Bots.throwSpot, 0.8) && abs(angleDelta(throwYaw, 0)) < 0.4 } ?? false,
          throwPos.map { "pos \(f2($0)) yaw \(f2(throwYaw))" } ?? "never threw")
}
do {
    let (sim, c) = makeSim(role: .security, at: V2(27.5, 17.5))
    let cust = addCustomer(sim, at: V2(26.5, 17.5), ai: .queue)     // innocent, right next to the guard
    cust.queueSpot = 3
    var pressed = false
    run(sim, 3) { if !c.presses.isEmpty { pressed = true } }
    check("security: never attacks an innocent customer", !pressed)
}
do {
    let (sim, c) = makeSim(role: .security, at: V2(21.5, 12.5))
    let L = sim.level
    run(sim, 6)
    check("security: nothing to do -> idles at the security post", near(c.pos2, stand(sim, L.securityPost)), f2(c.pos2))
}

// ============================================================== SHARED BEHAVIOR
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(19.5, 13.5))
    _ = sim.world.addMess(.spill, at: V2(23.5, 15.5))
    sim.world.phase = .lobby
    let p0 = c.pos2
    run(sim, 2)
    check("bots: do nothing in the lobby", near(c.pos2, p0, 0.01))
    sim.world.phase = .results
    run(sim, 2)
    check("bots: do nothing on the results screen", near(c.pos2, p0, 0.01))
}
do {
    let (sim, c) = makeSim(role: .janitor, at: V2(31.5, 10.5))
    sim.world.phase = .prep
    run(sim, 6)
    check("bots: in prep go to their role spot", near(c.pos2, sim.level.roleSpawns[2]), f2(c.pos2))
}
do {
    let (sim, c) = makeSim(role: .cook, at: V2(21.5, 4.5))
    c.mode = .held
    var mashed = false
    run(sim, 1) { if c.presses.contains(where: { $0.button == .mash }) { mashed = true } }
    check("bots: held -> mash", mashed)
    c.mode = .knocked; c.modeTime = 5
    let p0 = c.pos2
    run(sim, 1)
    check("bots: knocked -> stand still", near(c.pos2, p0, 0.01) && c.presses.isEmpty)
}

hiredWorkerTests()

print(failures == 0 ? "ALL BOT TESTS PASSED" : "BOT TESTS FAILED: \(failures)")
if failures > 0 { exit(1) }
