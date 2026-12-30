import Foundation
import simd

// Tasks scenarios.   bash tools/headless.sh Tests/HeadlessTasks
var failures = 0
func check(_ name: String, _ ok: Bool, _ extra: String = "") {
    if ok { print("PASS \(name)") } else { failures += 1; print("FAIL \(name) \(extra)") }
}
let dt: Float = 1 / Tune.tickRate

func humans(_ botSlots: Set<Int> = []) -> [PlayerInfo] {
    Role.allCases.map { r in
        var p = PlayerInfo.bot(r)
        p.isBot = botSlots.contains(Int(r.rawValue))
        p.deviceID = UInt32(r.rawValue) + 1
        return p
    }
}
func mk(day: Int = 1, bots: Set<Int> = []) -> Simulation {
    let s = Simulation(players: humans(bots), seed: 7)
    for i in 0..<4 where bots.contains(i) { s.setBot(slot: i, true) }
    s.start(day: day)
    return s
}
func run(_ s: Simulation, _ secs: Float) {
    for _ in 0..<Int((secs / dt).rounded()) {
        s.world.spawnTimer = 1e9; s.world.carTimer = 1e9
        s.tick(dt: dt, inputs: [:])
        _ = s.takeEvents()
    }
}
func toShift(_ s: Simulation) { var n = 0; while s.world.phase != .shift && n < 3000 { run(s, 0.5); n += 1 } }
func park(_ s: Simulation) { for c in s.world.staffMembers { c.pos = V3(20.5, 0, 15.5); c.lastPos = c.pos } }

// 1. roles + bots
do {
    let s = mk(day: 1, bots: [2])
    check("prep: no tasks", s.world.tasks.allSatisfy { $0.kind == .none })
    toShift(s); park(s); run(s, 3)
    let t = s.world.tasks
    check("cook gets bake/deliver/yeet", [.bakePizzas, .deliverPizzas, .yeet].contains(t[0].kind), "\(t[0].kind)")
    check("cashier gets cashier task", [.deliverPizzas, .collectCash, .yeet].contains(t[1].kind), "\(t[1].kind)")
    check("bot janitor none", t[2].kind == .none)
    check("security gets patrol/trouble/yeet", [.patrol, .stopTrouble, .yeet].contains(t[3].kind), "\(t[3].kind)")
    check("targets/reward/time sane", t[0].target > 0 && t[0].reward >= 15 && t[0].timeLeft > 55 && t[0].timeLeft <= 100, "\(t[0])")
}

// 2. progress + completion pays + rolls
do {
    let s = mk(); toShift(s); park(s); run(s, 3)
    let w = s.world
    var guardN = 0
    while w.tasks[0].kind != .bakePizzas && guardN < 200 { w.tasks[0] = TaskSnap(); w.dayValues["task.t0"] = 0.01; run(s, 0.1); guardN += 1 }
    let t0 = w.tasks[0]
    check("have bake task", t0.kind == .bakePizzas)
    w.stats[0].pizzasMade += 2; run(s, 0.2)
    check("progress from stats", w.tasks[0].progress == 2, "\(w.tasks[0].progress)")
    let m0 = w.money
    w.stats[0].pizzasMade += Int32(t0.target); run(s, 0.2)
    check("done flag + paid", w.tasks[0].done && w.money == m0 + Int(t0.reward), "money \(w.money - m0) reward \(t0.reward)")
    run(s, 2.6)
    check("card cleared after 2.5s", w.tasks[0].kind == .none)
    run(s, 2.2)
    check("new task after gap", w.tasks[0].kind != .none && !w.tasks[0].done)
    check("varies", w.tasks[0].kind != .bakePizzas)
}

// 3. patrol
do {
    let s = mk(); toShift(s); park(s); run(s, 1)
    let w = s.world
    let sec = w.staff(slot: 3)!
    w.tasks[3] = TaskSnap(); Tasks.start(w, 3, sec, .patrol)
    var ok = true
    var visited = 0
    for _ in 0..<3 {
        let p = w.tasks[3].point
        let g = w.level.cell(at: p)
        if !(w.level.walkable(g, rule: .anywhere) && !w.level.isLockedArea(p)) { ok = false }
        sec.pos = V3(xz: p); run(s, 0.1)
        if w.tasks[3].done || w.tasks[3].progress > 0 { visited += 1 }
    }
    check("patrol points walkable + unlocked", ok)
    check("patrol completes after 3", w.tasks[3].done, "\(w.tasks[3])")
    // far-away new points and no locked areas over many picks
    var bad = 0, near = 0
    for _ in 0..<300 { let p = Tasks.pickCheckpoint(w, from: V2(20, 15), minDist: 6); if w.level.isLockedArea(p) || !w.level.walkable(w.level.cell(at: p), rule: .anywhere) { bad += 1 }; if dist2D(p, V2(20, 15)) < 6 { near += 1 } }
    check("300 checkpoints valid", bad == 0 && near == 0, "bad \(bad) near \(near)")
}

// 4. goblin preempt
do {
    let s = mk(day: 3); toShift(s); park(s); run(s, 3)
    let w = s.world
    w.goblinTime = 30
    run(s, 0.2)
    check("goblin time -> bonk for all humans", w.tasks.allSatisfy { $0.kind == .bonkGoblins }, "\(w.tasks.map { $0.kind })")
    w.goblinTime = 0; run(s, 0.2)
    check("goblin end -> bonk replaced", w.tasks.allSatisfy { $0.kind != .bonkGoblins })
}

// 5. expiry rolls quietly
do {
    let s = mk(); toShift(s); park(s); run(s, 3)
    let w = s.world
    let k = w.tasks[1].kind
    let m0 = w.money
    w.tasks[1].timeLeft = 0.05; run(s, 0.3)
    check("expiry rolls new task", w.tasks[1].kind != .none && w.tasks[1].kind != k && w.tasks[1].timeLeft > 50 && !w.tasks[1].done, "\(w.tasks[1])")
    check("no money for expiry", w.money == m0, "money \(w.money - m0)")
}

// 6. day start clears
do {
    let s = mk(); toShift(s); park(s); run(s, 3)
    check("tasks active", s.world.tasks[0].kind != .none)
    s.world.phase = .results; run(s, 0.1)
    check("results clears tasks", s.world.tasks.allSatisfy { $0.kind == .none })
}

// 7. boba counting
do {
    let s = mk(day: 6); s.world.unlocked.insert(.bobaBar); toShift(s); park(s); run(s, 1)
    let w = s.world
    let c = w.staff(slot: 1)!
    w.tasks[1] = TaskSnap(); Tasks.start(w, 1, c, .makeBoba)
    c.setCarry(.boba, 2); run(s, 0.1)
    check("boba progress from cups", w.tasks[1].progress == 2, "\(w.tasks[1].progress)")
}

// 8. snapshot round trip
do {
    let s = mk(); toShift(s); park(s); run(s, 3)
    let snap = s.makeSnapshot()
    if let msg = NetMessage.decode(NetMessage.snapshot(snap).encode()), case let .snapshot(back) = msg {
        check("snapshot carries tasks", back.global.tasks == s.world.tasks && back.global.tasks[0].kind != .none)
    } else { check("snapshot decodes", false) }
}

print(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
exit(failures == 0 ? 0 : 1)
