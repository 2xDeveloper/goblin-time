import Foundation
import simd

// Physics headless tests: movement, collision, pathfinding, combat, items. Prints PASS/FAIL lines.
//   bash tools/headless.sh Tests/HeadlessPhysics

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("PASS \(name)") } else { failures += 1; print("FAIL \(name) \(detail())") }
}

let dt: Float = 1 / Tune.tickRate
let level = Level.shared

func makeSim(_ seed: UInt32 = 7) -> Simulation {
    Simulation(players: Role.allCases.map { PlayerInfo.bot($0) }, seed: seed)
}
@discardableResult func staff(_ sim: Simulation, _ role: Role, _ x: Float, _ z: Float, yaw: Float = 0) -> Character {
    let c = sim.world.spawn(.staff, at: V2(x, z))
    c.role = role; c.slot = Int(role.rawValue); c.yaw = yaw
    return c
}
@discardableResult func customer(_ sim: Simulation, _ x: Float, _ z: Float) -> Character {
    let c = sim.world.spawn(.customer, at: V2(x, z))
    c.ai = .idle
    return c
}
/// One physics tick (what Simulation does for these two systems), then presses are consumed.
func step(_ sim: Simulation, _ n: Int = 1) {
    for _ in 0..<n {
        Combat.update(sim, dt: dt)
        Movement.update(sim, dt: dt)
        for c in sim.world.characters { c.presses.removeAll() }
        sim.world.compact()
    }
}
func press(_ c: Character, _ b: ButtonKind, _ e: Emote = .none) { c.presses.append(ButtonPress(button: b, emote: e)) }
func events(_ sim: Simulation) -> [GameEvent] { let e = sim.world.events; sim.world.events.removeAll(); return e }
func insideSolid(_ c: Character) -> Bool { level.isSolid(level.cell(at: c.pos2)) }
func finite(_ c: Character) -> Bool { c.pos.x.isFinite && c.pos.y.isFinite && c.pos.z.isFinite && c.vel.x.isFinite && c.vel.y.isFinite && c.vel.z.isFinite && c.yaw.isFinite }

// MARK: 1. random walks never end inside a solid cell

do {
    let sim = makeSim(1)
    var cs: [Character] = []
    for i in 0..<30 {
        let p = level.nearestWalkable(V2(Float(2 + (i * 7) % 20) + 0.5, Float(3 + (i * 5) % 18) + 0.5))
        let c = i < 4 ? staff(sim, Role.allCases[i], p.x, p.y) : customer(sim, p.x, p.y)
        if i >= 4 && i % 3 == 0 { c.baseSpeed = 12 }  // very fast: tunnelling test
        cs.append(c)
    }
    var rng = Rng(seed: 99)
    var bad = 0, nan = 0
    for t in 0..<6000 {
        for c in cs where t % 15 == 0 {
            let a = rng.range(0, 2 * .pi)
            c.wish = V2(sin(a), cos(a)) * rng.range(0.2, 1.0)
        }
        step(sim)
        for c in cs {
            if !finite(c) { nan += 1 }
            if insideSolid(c) { bad += 1 }
            if c.pos.x < 0 || c.pos.z < 0 || c.pos.x > Float(level.width) || c.pos.z > Float(level.height) { bad += 1 }
        }
    }
    check("random walks never inside solid cell / off map", bad == 0 && nan == 0, "bad=\(bad) nan=\(nan)")
    // walking straight into a wall stops at the wall
    let s2 = makeSim(2)
    let w = customer(s2, 19.5, 12.5)
    w.wish = V2(-1, 0)
    step(s2, 120)
    check("walk into west wall stops at the wall", w.pos.x >= 16 + w.radius - 0.01 && w.pos.x < 16.6, "x=\(w.pos.x)")
    // counter blocks the player
    let w2 = customer(s2, 19.5, 12.5)
    w2.wish = V2(0, -1)
    step(s2, 200)
    check("counter blocks walking north", w2.pos.z >= 9 - 0.01, "z=\(w2.pos.z)")
}

// MARK: 2/3. pathfinding

let sim0 = makeSim(3)
let pf = sim0.paths

func pathOK(_ pts: [V2], from: V2, rule: WalkRule) -> (Bool, String) {
    var prev = from
    for p in pts {
        let len = simd_distance(prev, p)
        let n = max(1, Int(len / 0.1))
        for i in 0...n {
            let q = prev + (p - prev) * (Float(i) / Float(n))
            let g = level.cell(at: q)
            if !level.walkable(g, rule: rule) { return (false, "cell \(g.x),\(g.z) at \(q.x),\(q.y)") }
        }
        prev = p
    }
    return (true, "")
}

do {
    let street = V2(25.5, 25.5)
    var allGood = true
    var detail = ""
    let targets: [V2] = [V2(19.5, 12.5), V2(25.5, 10.5), V2(28.5, 10.5), V2(27.5, 17.5), V2(18.5, 4.5), V2(32.5, 11.5), V2(22.5, 7.5), V2(0.5, 20.5)]
    for t in targets {
        let p = pf.path(from: street, to: t, rule: .customer)
        let (ok, d) = pathOK(p, from: street, rule: .customer)
        if !ok { allGood = false; detail += " [\(t)->\(d)]" }
        // never in the kitchen / room
        for q in p { let z = level.zone(at: q); if z == .kitchen || z == .room { allGood = false; detail += " zone \(z) at \(q)" } }
    }
    check("customer paths from the street never enter kitchen/rooms/lane/side door", allGood, detail)

    let pk = pf.path(from: street, to: level.standPos(level.prep), rule: .anywhere)
    let (ok2, d2) = pathOK(pk, from: street, rule: .anywhere)
    let goal = level.standPos(level.prep)
    check("anywhere path street -> prep stand exists, walkable, ends at goal", !pk.isEmpty && ok2 && simd_distance(pk.last ?? .zero, goal) < 0.01, "\(d2) last=\(String(describing: pk.last))")

    // door squeeze: path from the dining room out the entrance
    let out = pf.path(from: V2(19.5, 12.5), to: V2(25.5, 24.5), rule: .anywhere)
    check("path out through the entrance", !out.isEmpty && pathOK(out, from: V2(19.5, 12.5), rule: .anywhere).0 && simd_distance(out.last ?? .zero, V2(25.5, 24.5)) < 0.01)

    // goTo drives a body through the real collision to the prep stand without getting stuck
    let s = makeSim(4)
    let c = s.world.spawn(.customer, at: street)
    var arrived = false
    var ticks = 0
    while ticks < 30 * 40 {
        arrived = s.paths.goTo(c, goal, rule: .anywhere, arrive: 0.3)
        if arrived { break }
        step(s)
        ticks += 1
    }
    check("goTo walks street -> prep stand", arrived && simd_distance(c.pos2, goal) < 0.4, "ticks=\(ticks) pos=\(c.pos2)")
    // customer rule target inside the kitchen -> never enters
    let c2 = s.world.spawn(.customer, at: street)
    var maxKitchen = 0
    for _ in 0..<600 {
        _ = s.paths.goTo(c2, V2(21.5, 5.5), rule: .customer, arrive: 0.3)
        step(s)
        if level.zone(at: c2.pos2) == .kitchen { maxKitchen += 1 }
    }
    check("customer-rule goTo to a kitchen point never enters the kitchen", maxKitchen == 0, "ticks in kitchen=\(maxKitchen)")
    // goal moves -> replans
    let c3 = s.world.spawn(.customer, at: V2(19.5, 12.5))
    _ = s.paths.goTo(c3, V2(19.5, 17.5), rule: .anywhere)
    let g1 = c3.pathGoal
    _ = s.paths.goTo(c3, V2(27.5, 12.5), rule: .anywhere)
    check("goTo replans when the goal moves", g1 != c3.pathGoal && simd_distance(c3.pathGoal, V2(27.5, 12.5)) < 0.01)
}

// MARK: 4. slap

do {
    let sim = makeSim(5)
    let a = staff(sim, .cook, 21.5, 12.5, yaw: 0)           // faces +z
    let b = customer(sim, 21.5, 13.5)
    let rep0 = sim.world.rep
    press(a, .slap)
    step(sim)
    check("slap knocks a customer", b.mode == .knocked && b.patience < 0.7 && sim.world.rep < rep0 && sim.world.stats[Int(Role.cook.rawValue)].customersSlapped == 1, "mode=\(b.mode) pat=\(b.patience)")
    press(a, .slap); step(sim)
    check("slap cooldown blocks an immediate second slap", sim.world.stats[0].slaps == 1, "slaps=\(sim.world.stats[0].slaps)")
    step(sim, 90)
    check("slapped customer recovers to normal", b.mode == .normal && !b.flags.contains(.dizzy) && b.needsRepath, "mode=\(b.mode)")
    // slap a teammate: aura popup + stat
    let t = staff(sim, .janitor, 28.5, 14.5, yaw: 0)
    a.pos = V3(28.5, 0, 13.6); a.yaw = 0; a.slapCD = 0
    press(a, .slap); step(sim)
    let ev = events(sim)
    check("slap teammate: teamSlaps + aura popup", t.mode == .knocked && sim.world.stats[0].teamSlaps >= 1 && ev.contains { $0.kind == .popup && $0.value == Int32(PopupStyle.aura.rawValue) })
    // troublemaker
    let k = customer(sim, 16.5, 17.5); k.trouble = true
    let s2 = staff(sim, .security, 16.5, 16.5, yaw: 0)
    press(s2, .slap); step(sim)
    check("slap troublemaker: knock 2s, hits+1, no rep loss", k.mode == .knocked && k.modeTime > 1.5 && k.hits == 1)
    // whiff
    let lone = staff(sim, .cashier, 29.5, 16.5, yaw: 0)
    press(lone, .slap); step(sim)
    check("slap whiff emits slap with b=0", events(sim).contains { $0.kind == .slap && $0.a == lone.id && $0.b == 0 })
}

// MARK: 5. grab, throw, land outside

do {
    let sim = makeSim(6)
    let a = staff(sim, .security, 25.5, 17.5, yaw: 0)
    let v = customer(sim, 25.5, 18.4)
    v.setCarry(.pizza, 3)
    press(a, .grab); step(sim)
    check("grab lifts the customer (held, drops its stack)", v.mode == .held && a.holding == v.id && v.heldBy == a.id && v.carryCount == 0 && !sim.world.items.isEmpty)
    step(sim, 5)
    check("held character rides above the holder", abs(v.pos.y - Tune.heldHeight) < 0.01 && simd_distance(v.pos2, a.pos2) < 0.01)
    _ = events(sim)
    press(a, .grab); step(sim)
    check("second grab throws: flying, launchedBy set", v.mode == .flying && v.launchedBy == a.id && a.holding == 0 && v.heldBy == 0 && sim.world.stats[3].yeets == 1)
    var landed = false
    var evs: [GameEvent] = []
    for _ in 0..<120 { step(sim); evs += events(sim); if v.mode == .knocked { landed = true; break } }
    check("thrown character lands outside the entrance and is knocked", landed && !level.isInside(v.pos2) && evs.contains { $0.kind == .land && $0.a == v.id }, "pos=\(v.pos) mode=\(v.mode)")
    check("landing knocked time = knockLanding", abs(v.modeTime - Tune.knockLanding) < 0.1, "t=\(v.modeTime)")
    step(sim, 80)
    check("lander recovers", v.mode == .normal)

    // thrown against the west wall bounces and stays in the map
    let s2 = makeSim(7)
    let b = staff(s2, .cook, 18.5, 12.5, yaw: -.pi / 2)
    let u = customer(s2, 17.8, 12.5)
    press(b, .grab); step(s2); press(b, .grab); step(s2)
    for _ in 0..<150 { step(s2) }
    check("body thrown into a wall stays legal", !insideSolid(u) && finite(u), "pos=\(u.pos)")
    check("thrown body does not end up in a locked room", !level.isLockedArea(u.pos2), "pos=\(u.pos)")
}

// MARK: 6. bowling

do {
    // A thrown body goes up first and passes over people close by. It hits whoever stands where it comes down, about 6 m away.
    let sim = makeSim(8)
    let a = staff(sim, .cook, 27.5, 12.0, yaw: 0)
    let v = customer(sim, 27.5, 12.8)
    let bystander = customer(sim, 27.5, 18.3)
    press(a, .grab); step(sim); press(a, .grab); step(sim)
    var hit = false
    for _ in 0..<60 { step(sim); if bystander.mode == .knocked { hit = true; break } }
    check("flying body bowls over a bystander", hit && v.launchedBy == a.id, "v.mode=\(v.mode) by.mode=\(bystander.mode)")
}

// MARK: 7. thrown items

do {
    let sim = makeSim(9)
    let a = staff(sim, .cashier, 19.5, 12.5, yaw: .pi / 2)  // faces +x
    let t = customer(sim, 23, 12.5)
    a.setCarry(.pizza, 3)
    press(a, .grab); step(sim)
    check("grab while carrying throws one item", a.carryCount == 2 && sim.world.items.count == 1 && sim.world.items[0].thrownBy == a.id)
    var splatted = false
    for _ in 0..<40 { step(sim); if t.splatTime > 0 { splatted = true; break } }
    check("thrown pizza splats the target (flag, knock, item consumed)", splatted && t.flags.contains(.splat) && t.mode == .knocked && sim.world.items.isEmpty, "splat=\(t.splatTime) mode=\(t.mode)")
    check("splat event emitted", events(sim).contains { $0.kind == .splat && $0.a == t.id })
    step(sim, 200)
    check("splat flag clears after 3 s", !t.flags.contains(.splat) && t.splatTime == 0)

    // pizza that hits the floor fast leaves a splat mess
    let s2 = makeSim(10)
    let b = staff(s2, .cashier, 19.5, 12.5, yaw: .pi / 2)
    b.setCarry(.pizza, 1)
    press(b, .grab); step(s2, 60)
    check("pizza hitting the floor fast becomes a splat mess", s2.world.messes.contains { $0.kind == .splat } && s2.world.items.isEmpty)

    // drop + no instant re-pickup, pick up after leaving and returning
    let s3 = makeSim(11)
    let d = staff(s3, .cook, 19.5, 12.5, yaw: 0)
    d.setCarry(.dough, 4)
    press(d, .drop); step(s3, 30)
    check("drop puts the stack down as one loose item and does not re-grab it", d.carryCount == 0 && s3.world.items.count == 1 && s3.world.items[0].count == 4 && s3.world.items[0].resting, "carry=\(d.carryCount) items=\(s3.world.items.count)")
    d.wish = V2(0, -1); step(s3, 30); d.wish = V2(0, 1); step(s3, 45); d.wish = .zero; step(s3, 5)
    check("walking back over the item picks it up", d.carryCount == 4 && d.carryKind == .dough && s3.world.items.isEmpty, "carry=\(d.carryCount) items=\(s3.world.items.count)")
    // cash
    let m0 = s3.world.money
    s3.world.spawnItem(.cash, count: 25, at: V3(d.pos.x + 0.3, 0.2, d.pos.z))
    step(s3, 40)
    check("walking over cash adds money", s3.world.money == m0 + 25, "money=\(s3.world.money)")
    // capacity limit
    let cap = s3.world.carryCapacity(d)
    s3.world.spawnItem(.dough, count: cap + 5, at: V3(d.pos.x, 0.2, d.pos.z + 0.2))
    d.setCarry(.none, 0)
    d.vars["phys.noPick"] = nil
    step(s3, 60)
    check("pickup respects carry capacity", d.carryCount == cap && s3.world.items.count == 1 && s3.world.items[0].count == 5, "carry=\(d.carryCount) cap=\(cap)")
    // old items vanish
    let s4 = makeSim(12)
    let old = s4.world.spawnItem(.box, count: 1, at: V3(19.5, 0, 12.5))
    old.resting = true; old.age = 91
    let cashOld = s4.world.spawnItem(.cash, count: 5, at: V3(20.5, 0, 12.5))
    cashOld.resting = true; cashOld.age = 91
    step(s4, 3)
    check("90 s old items are removed (cash is not)", s4.world.items.count == 1 && s4.world.items[0].kind == .cash)
}

// MARK: 8. abilities, eating, emotes, mash, tackle, extinguisher

do {
    let sim = makeSim(13)
    let cook = staff(sim, .cook, 19.5, 5.5)
    press(cook, .ability); step(sim)
    check("cook turbo sets timer, flag, cooldown", cook.turboTime > 5.5 && cook.flags.contains(.turbo) && cook.abilityCD > 17)
    step(sim, 190)
    check("turbo ends and flag clears", cook.turboTime == 0 && !cook.flags.contains(.turbo))

    let cashier = staff(sim, .cashier, 25.5, 12.5)
    let calm = customer(sim, 25.5, 14.0); calm.patience = 0.4
    let rager = customer(sim, 26.5, 14.0); rager.trouble = true
    press(cashier, .ability); step(sim)
    check("cashier yell: calms customers, stuns troublemakers", abs(calm.patience - 0.75) < 0.01 && rager.stunTime > 2.0 && rager.stunTime <= Tune.yellStun)
    rager.wish = V2(1, 0)
    let rx = rager.pos.x; step(sim, 10)
    check("stunned NPC does not walk", abs(rager.pos.x - rx) < 0.001)

    let jan = staff(sim, .janitor, 21.5, 15.5, yaw: 0)
    let vic = customer(sim, 21.5, 16.8)
    let behind = customer(sim, 21.5, 14.0)
    press(jan, .ability); step(sim)
    check("mop swing knocks in front only", vic.mode == .knocked && behind.mode == .normal)

    let sec = staff(sim, .security, 27.5, 16.0, yaw: 0)
    let thief = customer(sim, 27.5, 18.5); thief.trouble = true
    press(sec, .ability); step(sim)
    check("security tackle starts a dive", sec.mode == .diving && sec.vel.z > 9)
    var tackled = false
    for _ in 0..<20 { step(sim); if thief.mode == .knocked { tackled = true; break } }
    check("tackle knocks the target, counts as trouble stopped", tackled && sim.world.stats[3].troubleStopped == 1 && thief.modeTime > 2.5, "thief mode=\(thief.mode)")
    step(sim, 60)
    check("diver belly flops then recovers", sec.mode == .normal || sec.mode == .knocked)
    step(sim, 60)
    check("diver is normal again", sec.mode == .normal)

    // eat
    let eater = staff(sim, .cook, 19.5, 9.5)
    eater.setCarry(.pizza, 2)
    press(eater, .eat); step(sim)
    check("eat consumes one pizza, flag + stat", eater.carryCount == 1 && eater.flags.contains(.eating) && sim.world.stats[0].pizzasEaten == 1)
    var burped = false
    for _ in 0..<40 { step(sim); if events(sim).contains(where: { $0.kind == .burp }) { burped = true; break } }
    check("burp follows about a second later", burped)
    eater.setCarry(.burnt, 2); eater.eatTime = 0
    press(eater, .eat); step(sim)
    check("burnt pizza: vomit mess + knock", eater.mode == .knocked && sim.world.messes.contains { $0.kind == .vomit })

    // emote
    let dancer = staff(sim, .cashier, 29.5, 15.5)
    press(dancer, .emote, .griddy); step(sim)
    check("emote starts a dance", dancer.emote == .griddy && dancer.anim == .dance && dancer.emoteTime > 2)
    dancer.wish = V2(1, 0); step(sim, 2)
    check("moving cancels the dance", dancer.emoteTime == 0 && dancer.emote == .none)
    dancer.wish = .zero
    press(dancer, .emote, .flop); step(sim)
    check("flop knocks yourself without a stat penalty", dancer.mode == .knocked && sim.world.stats[1].timesKnocked == 0)
    step(sim, 70)
    press(dancer, .emote); step(sim)
    check("random emote picks one", dancer.emote != .none)

    // mash
    let sim2 = makeSim(14)
    let a = staff(sim2, .security, 25.5, 12.5, yaw: 0)
    let p = staff(sim2, .cook, 25.5, 13.3)
    press(a, .grab); step(sim2)
    check("staff can grab staff", p.mode == .held)
    for _ in 0..<(Tune.mashToEscape - 1) { press(p, .mash); step(sim2) }
    check("not free before enough mashes", p.mode == .held)
    press(p, .mash); step(sim2)
    check("mashing frees the held character (knocked 0.5 s, holder released)", p.mode == .knocked && a.holding == 0 && p.heldBy == 0)
    // NPC wriggles free by itself
    let n = customer(sim2, 25.5, 11.0)
    a.pos = V3(25.5, 0, 10.2); a.yaw = 0; step(sim2, 120)
    press(a, .grab); step(sim2)
    check("NPC grabbed", n.mode == .held)
    step(sim2, Int(Tune.npcHeldEscape * 30) + 10)
    check("NPC wriggles free after npcHeldEscape", n.mode != .held && a.holding == 0)
    // holder knocked -> held dropped
    let q = customer(sim2, 25.5, 9.8)
    a.pos = V3(25.5, 0, 9.0); a.mode = .normal; a.yaw = 0; a.holding = 0; a.slapCD = 0
    step(sim2, 80)
    press(a, .grab); step(sim2)
    if q.mode == .held {
        Combat.knock(sim2, a, dir: V2(0, -1), force: 3, time: 1, by: 0)
        step(sim2)
        check("knocking the holder drops the held character", q.mode == .knocked && q.heldBy == 0 && a.holding == 0)
    } else { check("knocking the holder drops the held character", false, "q not held mode=\(q.mode)") }

    // extinguisher
    let ex = staff(sim, .cook, 19.5, 7.5, yaw: 0)
    ex.setCarry(.extinguisher, 1)
    let wet = customer(sim, 19.5, 9.3)
    press(ex, .ability); step(sim)
    check("any role sprays with an extinguisher: foam + splat on faces", sim.world.messes.contains { $0.kind == .foam } && wet.splatTime > 1.0 && ex.abilityCD == 0, "splat=\(wet.splatTime)")
    ex.setCarry(.extinguisher, 1)
    press(ex, .grab); step(sim)
    check("grab with an extinguisher just drops it", ex.carryCount == 0 && sim.world.items.contains { $0.kind == .extinguisher && $0.thrownBy == 0 })
}

// MARK: 9. modes: slipping, knocked slide, extreme launches

do {
    let sim = makeSim(15)
    let c = customer(sim, 23.5, 12.5)
    c.mode = .slipping; c.modeTime = Tune.slipTime; c.vel = V3(1, 0, 0)
    let x0 = c.pos.x
    step(sim, 20)
    check("slipping slides at least the minimum speed", c.pos.x - x0 > 1.5, "dx=\(c.pos.x - x0)")
    step(sim, 40)
    check("slipping ends in a short knock then normal", c.mode == .normal || c.mode == .knocked)
    step(sim, 40)
    check("slipper is normal again", c.mode == .normal)
    // knocked slides with friction and stops before the wall
    let k = customer(sim, 19.5, 12.5)
    Combat.knock(sim, k, dir: V2(1, 0), force: 6, time: 2, by: 0)
    step(sim, 60)
    check("knocked body slides then stops (friction)", k.pos.x > 19.9 && k.pos.x < 22 && simd_length(k.vel) < 0.1, "x=\(k.pos.x)")
    // launch a flying body straight at the ceiling-high speed
    let f = customer(sim, 21.5, 12.5)
    Combat.launch(sim, f, vel: V3(30, 12, -30), by: 0)
    step(sim, 300)
    check("violent launch ends legal and recovered", !insideSolid(f) && finite(f) && f.mode != .flying)
}

// MARK: 10. fuzz + perf

do {
    let sim = makeSim(21)
    var cs: [Character] = []
    for i in 0..<30 {
        let p = level.nearestWalkable(V2(Float(2 + (i * 7) % 22) + 0.5, Float(3 + (i * 11) % 22) + 0.5))
        let c: Character
        if i < 4 { c = staff(sim, Role.allCases[i], p.x, p.y) }
        else if i < 8 { c = sim.world.spawn(.goblin, at: p) }
        else { c = customer(sim, p.x, p.y) }
        c.yaw = Float(i)
        cs.append(c)
    }
    var rng = Rng(seed: 31337)
    let buttons: [ButtonKind] = [.slap, .grab, .ability, .emote, .eat, .mash, .drop]
    var nan = 0, solid = 0, stuckFlying = 0
    var worstTick: Double = 0, totalTime: Double = 0
    let ticks = 10_000
    for t in 0..<ticks {
        let w = sim.world
        for c in cs where !c.dead {
            if t % 12 == 0 {
                let a = rng.range(0, 2 * .pi)
                c.wish = V2(sin(a), cos(a)) * rng.range(0, 1)
            }
            if c.kind == .staff {
                if rng.chance(0.25) { press(c, buttons[rng.int(buttons.count)], Emote.allCases[rng.int(Emote.allCases.count)]) }
                if c.carryCount == 0 && rng.chance(0.02) { c.setCarry([.pizza, .dough, .burnt, .box, .trash, .extinguisher][rng.int(6)], 1 + rng.int(4)) }
            } else if c.kind == .customer && t % 5 == 0 && rng.chance(0.3) {
                // NPC pathing load
                _ = sim.paths.goTo(c, V2(rng.range(1, 24), rng.range(1, 25)), rule: rng.chance(0.5) ? .customer : .anywhere, arrive: 0.4)
            }
            if rng.chance(0.002) { Combat.launch(sim, c, vel: V3(rng.range(-12, 12), rng.range(2, 9), rng.range(-12, 12)), by: 0) }
            if rng.chance(0.002) { Combat.knock(sim, c, dir: V2(rng.range(-1, 1), rng.range(-1, 1)), force: rng.range(0, 12), time: rng.range(0.3, 2), by: 0) }
            if rng.chance(0.001) { c.mode = .slipping; c.modeTime = 1; c.vel = V3(rng.range(-6, 6), 0, rng.range(-6, 6)) }
        }
        if rng.chance(0.01) { w.spawnItem(.pizza, count: 1, at: V3(rng.range(4, 20), 1, rng.range(4, 19)), vel: V3(rng.range(-8, 8), rng.range(0, 6), rng.range(-8, 8))).thrownBy = cs[0].id }
        let t0 = Date()
        Combat.update(sim, dt: dt)
        Movement.update(sim, dt: dt)
        let el = Date().timeIntervalSince(t0)
        totalTime += el; worstTick = max(worstTick, el)
        for c in w.characters { c.presses.removeAll() }
        w.compact()
        w.events.removeAll(keepingCapacity: true)
        for c in cs {
            if !finite(c) { nan += 1 }
            if c.mode != .held && !(c.mode == .flying && c.pos.y > 1.3) && insideSolid(c) { solid += 1; if solid < 6 { print("   solid: mode=\(c.mode) pos=\(c.pos) vel=\(c.vel) t=\(t)") } }
        }
        for it in w.items where !(it.pos.x.isFinite && it.pos.y.isFinite && it.pos.z.isFinite) { nan += 1 }
        if t % 600 == 599 { for c in cs where c.mode == .flying && (c.vars["phys.flyT"] ?? 0) > 7 { stuckFlying += 1 } }
    }
    check("10k-tick fuzz: no NaN, never inside solid, no stuck flyers", nan == 0 && solid == 0 && stuckFlying == 0, "nan=\(nan) solid=\(solid) stuckFlying=\(stuckFlying)")
    print(String(format: "PERF fuzz 30 chars (+pathing): avg %.3f ms/tick, worst %.3f ms (Combat+Movement)", totalTime / Double(ticks) * 1000, worstTick * 1000))
    // holds are consistent after fuzz
    var holdsOK = true
    for c in cs where !c.dead {
        if c.holding != 0, let h = sim.world.char(c.holding), h.heldBy != c.id { holdsOK = false }
        if c.mode == .held, sim.world.char(c.heldBy) == nil { holdsOK = false }
    }
    check("hold links consistent after fuzz", holdsOK)
}

do {
    // path planning cost
    let pfp = Pathfinder(level: level)
    var rng = Rng(seed: 5)
    let n = 2000
    let t0 = Date()
    var total = 0
    for _ in 0..<n {
        let a = V2(rng.range(3.5, 20.5), rng.range(3.5, 19.5)), b = V2(rng.range(0.5, 25), rng.range(0.5, 26))
        total += pfp.path(from: a, to: b, rule: rng.chance(0.5) ? .customer : .anywhere).count
    }
    let ms = Date().timeIntervalSince(t0) * 1000 / Double(n)
    print(String(format: "PERF path(): %.4f ms per plan (avg %.1f waypoints)", ms, Double(total) / Double(n)))
    check("path planning is cheap (< 1 ms avg)", ms < 1.0, "ms=\(ms)")
}

print(failures == 0 ? "ALL PASS" : "FAILURES: \(failures)")
exit(failures == 0 ? 0 : 1)
