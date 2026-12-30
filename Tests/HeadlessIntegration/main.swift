import Foundation
import simd

// Whole-game scenarios: humans playing through inputs, stuck-NPC hunt, state invariants, random input, drive-thru, reachability.
//   bash tools/headless.sh Tests/HeadlessIntegration [humans|idle|stuck|edge|fuzz|cars|drive|reach]

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : "  [\(detail)]")")
    if !ok { failures += 1 }
}
let dt: Float = 1 / Tune.tickRate
let only = CommandLine.arguments.count >= 2 ? CommandLine.arguments[1] : ""
func want(_ n: String) -> Bool { only.isEmpty || only == n }

/// Drives a character with the bot brain but through PlayerFrame input, like a remote or local human would.
/// `clientWalk`: also computes the position locally (client-authoritative walking) and sends it.
func humanFrame(_ sim: Simulation, _ c: Character, clientWalk: Bool) -> PlayerFrame {
    let was = c.isBot
    c.presses.removeAll()
    c.isBot = true
    Bots.drive(sim, c, dt: dt)
    c.isBot = was
    var f = PlayerFrame()
    f.move = c.wish
    f.presses = c.presses
    c.presses.removeAll()
    if clientWalk && c.mode == .normal {
        let sp = sim.world.moveSpeed(c) * (c.holding != 0 ? 0.85 : 1)
        let r = Movement.walk(from: c.pos, yaw: c.yaw, wish: c.wish, speed: sp, radius: c.radius, dt: dt, level: sim.level)
        f.clientPos = r.pos
        f.clientYaw = r.yaw
    }
    return f
}

var aiSince: [EntityID: (AIState, Float)] = [:]
func stateAge(_ c: Character, _ t: Float) -> Float {
    if let (a, t0) = aiSince[c.id], a == c.ai { return t - t0 }
    aiSince[c.id] = (c.ai, t)
    return 0
}
var extNone = 0
var violations: [String: Int] = [:]
var firstViolation: [String: String] = [:]
func viol(_ k: String, _ d: String) { violations[k, default: 0] += 1; if firstViolation[k] == nil { firstViolation[k] = d } }

func invariants(_ sim: Simulation, _ t: Float) {
    let w = sim.world
    let L = sim.level
    for st in w.stations {
        if st.count < 0 || st.cash < 0 { viol("negative station", "\(st.def.kind) \(st.count) \(st.cash)") }
    }
    if w.stations[L.shelf].count > Tune.shelfCap { viol("shelf over cap", "\(w.stations[L.shelf].count)") }
    if w.stations[L.tray].count > Tune.trayCap { viol("tray over cap", "\(w.stations[L.tray].count)") }
    if w.money < 0 { viol("negative money", "\(w.money)") }
    if !(w.rep >= 0 && w.rep <= 100) { viol("rep range", "\(w.rep)") }
    for c in w.characters where !c.dead {
        if c.holding != 0 { if let h = w.char(c.holding) { if h.heldBy != c.id { viol("holding mismatch", "\(c.kind)->\(h.kind) heldBy \(h.heldBy)") } } else { viol("holding dead", "\(c.kind)") } }
        if c.heldBy != 0 { if let h = w.char(c.heldBy) { if h.holding != c.id { viol("heldBy mismatch", "\(c.kind)") } } else { viol("heldBy dead", "\(c.kind) mode \(c.mode)") } }
        if c.mode == .held && c.heldBy == 0 { viol("held without holder", "\(c.kind)") }
        if c.carryCount < 0 || (c.carryCount > 0 && c.carryKind == .none) || (c.carryCount == 0 && c.carryKind != .none) { viol("carry inconsistent", "\(c.carryKind) \(c.carryCount)") }
        if c.kind == .customer && c.carryCount > 0 && c.ai != .waitFood && c.ai != .leave && c.ai != .toSeat && c.ai != .seekSeat && c.ai != .leaveAngry && c.ai != .eating { viol("customer odd carry", "\(c.ai) \(c.carryKind)") }
        if c.kind == .staff && c.carryCount > w.carryCapacity(c) + 1 { viol("over carry cap", "\(c.role) \(c.carryCount) cap \(w.carryCapacity(c))") }
        if (c.queueSpot >= 0) && !(c.ai == .queue || c.ai == .ordering || c.ai == .waitFood) { viol("queueSpot outside line", "\(c.ai) spot \(c.queueSpot)") }
        if L.isSolid(L.cell(at: c.pos2)) && c.mode == .normal { viol("char in solid", "\(c.kind) \(c.ai) \(c.pos2)") }
    }
    for (ti, tb) in w.tables.enumerated() {
        for (si, id) in tb.seats.enumerated() where id != 0 {
            guard let c = w.char(id) else { viol("seat of dead", "t\(ti) s\(si)"); continue }
            if c.table != ti || c.seat != si { viol("seat mismatch", "t\(ti) s\(si) vs \(c.table) \(c.seat)") }
        }
    }
    // extinguisher conservation (outside results)
    if w.phase == .shift || w.phase == .lastCall || w.phase == .prep {
        var n = w.stations[L.extinguisherMount].count
        for c in w.characters where !c.dead && c.carryKind == .extinguisher { n += c.carryCount }
        n += w.items.filter { !$0.dead && $0.kind == .extinguisher }.count
        if n > 1 { viol("extinguisher dup", "\(n)") }
        if n == 0 { extNone += 1; if extNone > 30 * 9 { viol("extinguisher missing > 9 s", "t=\(Int(t))") } } else { extNone = 0 }
    }
    for it in w.items where !it.dead {
        if it.count <= 0 { viol("item count", "\(it.kind) \(it.count)") }
        if !L.inBounds(L.cell(at: it.pos.xz)) { viol("item out of bounds", "\(it.pos)") }
    }
}

struct SoakResult {
    var days = 0
    var lose = LoseReason.none
    var maxNPCAge: [String: Float] = [:]
    var leftovers = 0
    var served = 0
    var lost = 0
    var money = 0
    var rep: Float = 0
}

func soak(seed: UInt32, startDay: Int, days: Int, humans: Set<Int>, clientWalk: Bool, idleHumans: Bool = false, label: String) -> SoakResult {
    let players = Role.allCases.map { r -> PlayerInfo in
        var p = PlayerInfo.bot(r)
        if humans.contains(Int(r.rawValue)) { p.isBot = false; p.deviceID = 1 }
        return p
    }
    let sim = Simulation(players: players, seed: seed)
    sim.start(day: startDay)
    let w = sim.world
    var born: [EntityID: Float] = [:]
    var aiSeen: [EntityID: AIState] = [:]
    var res = SoakResult()
    var t: Float = 0
    var dayCount = 0
    var stuckReported = Set<EntityID>()
    while dayCount < days && t < 4000 {
        var inputs: [Int: PlayerFrame] = [:]
        for c in w.staffMembers where !c.isBot && !idleHumans {
            inputs[c.slot] = humanFrame(sim, c, clientWalk: clientWalk)
        }
        sim.tick(dt: dt, inputs: inputs)
        t += dt
        _ = sim.takeEvents()
        invariants(sim, t)
        for c in w.characters where c.kind != .staff && !c.dead {
            if born[c.id] == nil { born[c.id] = t }
            aiSeen[c.id] = c.ai
            let age = t - (born[c.id] ?? t)
            let key = "\(c.kind)/\(c.ai)"
            if age > (res.maxNPCAge[key] ?? 0) { res.maxNPCAge[key] = age }
            if age > 150 && !stuckReported.contains(c.id) && w.phase != .prep {
                stuckReported.insert(c.id)
                print("  STUCK? \(label) t=\(Int(t)) id=\(c.id) \(key) mode=\(c.mode) pos=\(c.pos2) tbl=\(c.table) q=\(c.queueSpot) reg=\(c.register) trouble=\(c.trouble)")
            }
        }
        if let r = sim.takeResults() {
            dayCount += 1
            res.days = r.day
            res.served += r.served; res.lost += r.lost
            res.leftovers += w.characters.filter { $0.kind != .staff && !$0.dead }.count
            if w.items.count > 0 || w.messes.count > 0 || !w.fires.isEmpty { res.leftovers += 1000 }
            if r.lose != .none { res.lose = r.lose; break }
            sim.nextDay()
        }
        if w.phase == .gameOver { res.lose = w.lose; break }
    }
    res.money = w.money
    res.rep = w.rep
    return res
}

if want("humans") {
    for seed in [3, 5, 9] as [UInt32] {
        for cw in [false, true] {
            let r = soak(seed: seed, startDay: 1, days: 7, humans: [0, 1, 2, 3], clientWalk: cw, label: "h\(seed)\(cw)")
            print("humans seed \(seed) client=\(cw): days \(r.days) lose \(r.lose) served \(r.served) lost \(r.lost) money \(r.money) rep \(Int(r.rep)) leftovers \(r.leftovers)")
            check("humans seed \(seed) client \(cw) reaches day 6", r.days >= 6, "days \(r.days) \(r.lose)")
            check("humans seed \(seed) client \(cw) no leftovers", r.leftovers == 0, "\(r.leftovers)")
        }
    }
}

if want("idle") {
    let r = soak(seed: 4, startDay: 1, days: 3, humans: [0, 1, 2, 3], clientWalk: false, idleHumans: true, label: "idle")
    print("idle humans: days \(r.days) lose \(r.lose) rep \(Int(r.rep)) leftovers \(r.leftovers) maxAge \(r.maxNPCAge.sorted { $0.value > $1.value }.prefix(6))")
    check("idle humans end cleanly", r.leftovers == 0)
}

if want("stuck") {
    for seed in [1, 2, 7, 21] as [UInt32] {
        let r = soak(seed: seed, startDay: 1, days: 9, humans: [], clientWalk: false, label: "bots\(seed)")
        print("bots seed \(seed): days \(r.days) lose \(r.lose) served \(r.served) lost \(r.lost) rep \(Int(r.rep)) leftovers \(r.leftovers)")
        print("   ages: \(r.maxNPCAge.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key)=\(Int($0.value))" })")
        check("bots seed \(seed) no leftovers", r.leftovers == 0)
    }
}

// ------------------------------------------------------------------ scripted edge cases (humans, idle inputs)
func humanSim(day: Int = 1) -> Simulation {
    let players = Role.allCases.map { r -> PlayerInfo in var p = PlayerInfo.bot(r); p.isBot = false; p.deviceID = 1; return p }
    let sim = Simulation(players: players, seed: 31)
    sim.start(day: day)
    sim.world.phase = .shift
    return sim
}
func runSim(_ sim: Simulation, _ secs: Float) {
    for _ in 0..<Int(secs / dt) {
        sim.world.spawnTimer = 1e9; sim.world.carTimer = 1e9
        sim.world.rep = max(sim.world.rep, 50)
        sim.tick(dt: dt, inputs: [:])
        _ = sim.takeEvents()
    }
}
func place(_ sim: Simulation, _ c: Character, _ g: GridPos) { c.pos = V3(xz: sim.level.center(g)); c.lastPos = c.pos }
func park(_ sim: Simulation) { for c in sim.world.staffMembers { c.pos = V3(20.5, 0, 15.5); c.lastPos = c.pos } }

if want("edge") {
    // 1. Janitor with leftover trash at a full bin bags it all.
    do {
        let sim = humanSim(); park(sim)
        let w = sim.world, L = sim.level
        let j = w.staff(slot: 2)!
        w.stations[L.bin].count = Tune.binCap
        j.setCarry(.trash, 3)
        place(sim, j, L.stations[L.bin].stands[0])
        runSim(sim, 0.5)
        check("bin: full bin + trash in hands -> bag", j.carryKind == .trashBag && w.stations[L.bin].count == 0, "\(j.carryKind) \(j.carryCount) bin \(w.stations[L.bin].count)")
        place(sim, j, L.stations[L.dumpster].stands[0])
        runSim(sim, 0.3)
        check("bin: bag goes in the dumpster", j.carryKind == .none)
    }
    // 2. Cook: dough is only made for free oven slots; leftover dough never blocks a finished pizza.
    do {
        let sim = humanSim(); park(sim)
        let w = sim.world, L = sim.level
        let cook = w.staff(slot: 0)!
        place(sim, cook, L.stations[L.prep].stands[0])
        runSim(sim, 8)
        check("prep: dough limited to free oven slots", cook.carryKind == .dough && cook.carryCount == 4, "\(cook.carryKind) \(cook.carryCount)")
        // ovens full of finished pizzas, cook holds dough: dough is set down, pizza taken
        let ov = w.stations[L.ovens[0]]
        for i in ov.slots.indices { ov.slots[i] = OvenSlot(state: 2, t: 0) }
        cook.setCarry(.dough, 3)
        place(sim, cook, L.stations[L.ovens[0]].stands[0])
        runSim(sim, 1.0)
        check("oven: dough in hand does not block finished pizzas", cook.carryKind == .pizza && cook.carryCount >= 3, "\(cook.carryKind) \(cook.carryCount)")
    }
    // 3. Extinguisher: left lying around comes back to the wall; a fire lets you take it with full hands.
    do {
        let sim = humanSim(); park(sim)
        let w = sim.world, L = sim.level
        let mount = w.stations[L.extinguisherMount]
        mount.count = 0
        _ = w.spawnItem(.extinguisher, at: V3(23.5, 0.1, 25))
        runSim(sim, 40)
        check("extinguisher: stranded one returns to the wall", mount.count == 1 && !w.items.contains { $0.kind == .extinguisher }, "mount \(mount.count)")
        let cook = w.staff(slot: 0)!
        cook.setCarry(.pizza, 4)
        w.fires.append(FireCell(x: 8, z: 4))
        place(sim, cook, L.stations[L.extinguisherMount].stands[0])
        runSim(sim, 1.0)
        check("extinguisher: grabbed in a fire with full hands", cook.carryKind == .extinguisher, "\(cook.carryKind) \(cook.carryCount)")
    }
    // 4. Janitor mops at a careful walk and from a bit away.
    do {
        let sim = humanSim(); park(sim)
        let w = sim.world
        let j = w.staff(slot: 2)!
        let m = w.addMess(.spill, at: V2(7.5, 12.5), radius: 0.55)
        j.pos = V3(7.5 + 0.8, 0, 12.5); j.lastPos = j.pos
        runSim(sim, 1.2)
        check("mop: cleans from 0.8 m away", m.dead || w.messes.filter { $0.kind == .spill }.isEmpty)
    }
    // 5. Day end empties the bin.
    do {
        let sim = humanSim(); park(sim)
        let w = sim.world
        w.stations[sim.level.bin].count = 5; w.money = 500
        w.phase = .shift; w.clock = Tune.shiftLength - 0.1
        runSim(sim, 2)
        check("day end: bin emptied", w.stations[sim.level.bin].count == 0 && w.phase == .results, "\(w.stations[sim.level.bin].count) \(w.phase)")
    }
}

if want("fuzz") {
    // Random human input (walking, slapping, grabbing, throwing, abilities, emotes, dropping, eating) on 2 slots, bots on the rest.
    for seed in [11, 12, 13, 14, 15, 16] as [UInt32] {
        let players = Role.allCases.map { r -> PlayerInfo in
            var p = PlayerInfo.bot(r)
            if r == .cook || r == .security { p.isBot = false; p.deviceID = 1 }
            return p
        }
        let sim = Simulation(players: players, seed: seed)
        sim.start(day: 1 + Int(seed % 4))
        let w = sim.world
        var rng = Rng(seed: UInt64(seed) * 7919)
        var dir: [Int: V2] = [:]
        var t: Float = 0
        var days = 0
        var born: [EntityID: Float] = [:]
        var stuck = 0
        var stuckSeen = Set<EntityID>()
        aiSince = [:]
        while days < 4 && t < 1500 {
            var inputs: [Int: PlayerFrame] = [:]
            for c in w.staffMembers where !c.isBot {
                var f = PlayerFrame()
                if rng.chance(0.03) || dir[c.slot] == nil { let a = rng.range(0, 2 * Float.pi); dir[c.slot] = V2(sin(a), cos(a)) * (rng.chance(0.3) ? 0.3 : 1) }
                f.move = rng.chance(0.15) ? .zero : (dir[c.slot] ?? .zero)
                if rng.chance(0.06) {
                    let all: [ButtonKind] = [.slap, .grab, .ability, .emote, .eat, .mash, .drop, .grab, .slap]
                    f.presses = [ButtonPress(button: all[rng.int(all.count)])]
                }
                inputs[c.slot] = f
            }
            sim.tick(dt: dt, inputs: inputs)
            t += dt
            _ = sim.takeEvents()
            invariants(sim, t)
            for c in w.characters where c.kind != .staff && !c.dead {
                if born[c.id] == nil { born[c.id] = t }
                if stateAge(c, t) > 70 && ![AIState.queue, .ordering, .waitFood, .rage, .fight].contains(c.ai) && w.phase != .prep { stuck += 1; if stuckSeen.insert(c.id).inserted { print("  STUCK seed \(seed) t=\(Int(t)) phase \(w.phase) \(c.kind) ai=\(c.ai) mode=\(c.mode) pos=\(c.pos2) heldBy=\(c.heldBy) hold=\(c.holding) trouble=\(c.trouble) tbl=\(c.table) q=\(c.queueSpot) stun=\(c.stunTime) modeT=\(c.modeTime) fire=\(c.fireTime) pat=\(c.patience) max=\(c.patienceMax) got=\(c.got)/\(c.order) age=\(t - (born[c.id] ?? t))") } }
            }
            if sim.takeResults() != nil {
                days += 1
                if w.phase == .gameOver { sim.restart() } else { sim.nextDay() }
            }
            if w.phase == .gameOver { sim.restart() }
            if !(w.rep.isFinite) { viol("rep nan", "") }
            for c in w.characters where !(c.pos.x.isFinite && c.pos.z.isFinite) { viol("nan pos", "\(c.kind)") }
        }
        check("fuzz seed \(seed): no NPC stuck over 160 s", stuck == 0, "stuck ticks \(stuck)")
    }
}

if want("cars") {
    for day in [3, 5] {
        let sim = Simulation(players: Role.allCases.map { PlayerInfo.bot($0) }, seed: 99)
        sim.start(day: day)
        let w = sim.world
        var happy = 0, angry = 0, arrive = 0, honk = 0
        var t: Float = 0
        while t < 300 {
            sim.tick(dt: dt, inputs: [:]); t += dt
            for e in sim.takeEvents() {
                if e.kind == .carLeave { if e.value == 0 { happy += 1 } else { angry += 1 } }
                if e.kind == .carArrive { arrive += 1 }
                if e.kind == .carHonk { honk += 1 }
            }
            if w.phase == .results || w.phase == .gameOver { break }
            if Int(t * 30) % 600 == 0 && !w.cars.isEmpty { print("  t=\(Int(t)) cars " + w.cars.map { "z\(Int($0.pos.z))/s\($0.state)/\($0.got)of\($0.order)/p\(Int($0.patience * 100))" }.joined(separator: " ") + " boxer \(w.stations[sim.level.boxer].count) in \(w.dayValues["boxer.in"] ?? 0)") }
        }
        print("cars day \(day): arrive \(arrive) happy \(happy) angry \(angry) honk \(honk)")
        check("cars day \(day): bots serve the drive-thru", happy >= 2 && happy >= angry, "happy \(happy) angry \(angry)")
    }
}

if want("drive") {
    // Human drive-thru chain: pizzas -> box station (stand there) -> boxes in hand -> window.
    let sim = humanSim(day: 3); park(sim)
    let w = sim.world, L = sim.level
    let cook = w.staff(slot: 0)!
    w.carTimer = 1e9
    let car = Car(id: w.newID(), pos: V3(L.laneX, 0, L.carStops[0]), color: 1)
    w.cars.append(car)
    cook.setCarry(.pizza, 3)
    place(sim, cook, L.stations[L.boxer].stands[0])
    runSim(sim, 2.5)
    check("drive: pizzas become boxes in the cook's hands", cook.carryKind == .box && cook.carryCount == 3, "\(cook.carryKind) \(cook.carryCount) in \(w.dayValues[Kitchen.boxerInKey] ?? 0) boxes \(w.stations[L.boxer].count)")
    place(sim, cook, L.stations[L.window].stands[0])
    runSim(sim, 2.5)
    check("drive: car served and leaves happy", car.state >= 3 || car.dead, "state \(car.state) got \(car.got)/\(car.order)")
    check("drive: window cash collected", w.stations[L.windowCash].cash > 0 || w.money > 40, "cash \(w.stations[L.windowCash].cash)")
}

if want("reach") {
    // Every stand spot must be reachable on foot from every role spawn; every queue spot and seat from the street (customers).
    let sim = Simulation(players: Role.allCases.map { PlayerInfo.bot($0) }, seed: 5)
    sim.start()
    let L = sim.level
    func walkTo(_ from: V2, _ to: V2, rule: WalkRule, arrive: Float) -> Bool {
        let c = Character(id: 999, kind: rule == .customer ? .customer : .staff, pos: V3(xz: from), seed: 1)
        for _ in 0..<(30 * 40) {
            if sim.paths.goTo(c, to, rule: rule, arrive: arrive) { return true }
            let r = Movement.walk(from: c.pos, yaw: c.yaw, wish: c.wish, speed: c.baseSpeed, radius: c.radius, dt: dt, level: L)
            c.pos = r.pos; c.yaw = r.yaw
        }
        return false
    }
    var bad: [String] = []
    for (si, st) in L.stations.enumerated() {
        for g in st.stands {
            for (ri, sp) in L.roleSpawns.enumerated() {
                if !walkTo(sp, L.center(g), rule: .anywhere, arrive: 0.2) { bad.append("\(st.kind)#\(si) stand \(g.x),\(g.z) from role \(ri)") }
            }
        }
    }
    check("all stands reachable by staff", bad.isEmpty, bad.prefix(6).joined(separator: "; "))
    var bad2: [String] = []
    let street = V2(12.5, 24.5)
    for r in 0..<2 { for g in L.queueLines[r] { if !walkTo(street, L.center(g), rule: .customer, arrive: 0.15) { bad2.append("queue \(r) \(g.x),\(g.z)") } } }
    for (ti, t) in L.tables.enumerated() { for g in t.seats { if !walkTo(street, L.center(g), rule: .customer, arrive: 0.12) { bad2.append("seat t\(ti) \(g.x),\(g.z)") } } }
    check("queue spots and seats reachable by customers", bad2.isEmpty, bad2.prefix(6).joined(separator: "; "))
}

for (k, v) in violations.sorted(by: { $0.key < $1.key }) { print("VIOLATION \(k) x\(v)  first: \(firstViolation[k] ?? "")") }
print(failures == 0 ? "INTEGRATION DONE (all pass)" : "INTEGRATION DONE (\(failures) FAIL)")
if failures > 0 { exit(1) }
