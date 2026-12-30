import Foundation
import simd

// Bot scenarios for the bigger shop: hired workers, claims between bots of one role, boba, locked areas.
// Same harness as main.swift (makeSim / step / run): only Bots + Movement run, so each test checks what the bots decide.

/// A hired worker like Economy spawns them: staff, slot -1, bot, role from the hire id.
@discardableResult
func addHired(_ sim: Simulation, _ id: UpgradeID, at p: V2) -> Character {
    let c = sim.world.spawn(.staff, at: p)
    c.slot = -1; c.isBot = true; c.hired = id
    c.role = id.hireRole ?? .cashier
    c.flags.insert(.bot)
    return c
}

// step() does not run Kitchen, so this plays the boba machine / counter the way Kitchen does:
// standing at a machine with free hands makes a cup every Tune.bobaTime; standing at the counter with cups drops them.
var bobaMade = 0
func bobaKitchen(_ sim: Simulation, _ dt: Float) {
    let w = sim.world, L = sim.level
    for c in w.staffMembers where c.mode == .normal {
        for m in L.bobaMachines where w.stations[m].unlocked && w.isAt(c, m, radius: 0.6) {
            guard !c.isCarrying || c.carryKind == .boba, c.carryCount < w.carryCapacity(c) else { continue }
            let t = (c.vars["test.bobaT"] ?? 0) + dt
            if t >= Tune.bobaTime { c.vars["test.bobaT"] = 0; c.setCarry(.boba, c.carryCount + 1); bobaMade += 1 } else { c.vars["test.bobaT"] = t }
        }
        if c.carryKind == .boba, w.isAt(c, L.bobaCounter, radius: 0.6) {
            let st = w.stations[L.bobaCounter]
            st.count += c.carryCount; st.stackKind = .boba; c.setCarry(.none, 0)
        }
    }
}
func runBoba(_ sim: Simulation, _ secs: Float) { run(sim, secs) { bobaKitchen(sim, 1 / Tune.tickRate) } }
func addBobaCustomer(_ sim: Simulation, cups: Int, at p: V2 = V2(21.5, 12.5)) -> Character {
    let ch = addCustomer(sim, at: p, ai: .waitFood)
    ch.order = 1; ch.extraKind = .boba; ch.extraOrder = cups
    return ch
}

func hiredWorkerTests() {
    // ---------------------------------------------------------- claims between bots of one role
    do {
        // 3 cooks (player-slot bot + 2 hired), one finished pizza in the only oven: ONE goes for it, one makes dough.
        let (sim, c1) = makeSim(role: .cook, at: V2(27.5, 5.5))
        let L = sim.level
        let c2 = addHired(sim, .hireCook, at: V2(19.5, 5.5))
        let c3 = addHired(sim, .hireCook, at: V2(24.5, 5.5))
        sim.world.stations[L.ovens[0]].slots[0] = OvenSlot(state: 2, t: 1)
        run(sim, 4)
        let cooks = [c1, c2, c3]
        let atOven = cooks.filter { near($0.pos2, stand(sim, L.ovens[0]), 0.7) }.count
        let atPrep = cooks.filter { near($0.pos2, stand(sim, L.prep), 0.7) }.count
        check("3 cooks: exactly one takes the done pizza", atOven == 1, "atOven \(atOven) at \(cooks.map { f2($0.pos2) })")
        check("3 cooks: exactly one works the prep table", atPrep == 1, "atPrep \(atPrep)")
        var close = 0
        for i in 0..<3 { for j in (i + 1)..<3 where simd_distance(cooks[i].pos2, cooks[j].pos2) < 0.6 { close += 1 } }
        check("3 cooks: nobody stands on top of a teammate", close == 0, "pairs \(close)")
    }
    do {
        // Two cooks, a done pizza in each of two ovens: they split up.
        let (sim, c1) = makeSim(role: .cook, unlock: [.oven2], at: V2(22.5, 5.5))
        let L = sim.level
        let c2 = addHired(sim, .hireCook, at: V2(22.5, 6.5))
        sim.world.stations[L.ovens[0]].slots[0] = OvenSlot(state: 2, t: 1)
        sim.world.stations[L.ovens[1]].slots[0] = OvenSlot(state: 2, t: 1)
        run(sim, 3)
        let a = near(c1.pos2, stand(sim, L.ovens[0]), 0.7) || near(c2.pos2, stand(sim, L.ovens[0]), 0.7)
        let b = near(c1.pos2, stand(sim, L.ovens[1]), 0.7) || near(c2.pos2, stand(sim, L.ovens[1]), 0.7)
        check("2 cooks, 2 done ovens: one cook each", a && b, "\(f2(c1.pos2)) \(f2(c2.pos2))")
    }
    do {
        // Player-slot cashier bot + hired cashier: one customer at the front of register 0: only one stands there.
        let (sim, c1) = makeSim(role: .cashier, at: V2(25.5, 5.5))
        let L = sim.level
        let c2 = addHired(sim, .hireCashier, at: V2(21.5, 5.5))
        let cust = addCustomer(sim, at: V2(25.5, 9.5), ai: .ordering)
        cust.queueSpot = 0; cust.register = 0
        run(sim, 4)
        let at = [c1, c2].filter { near($0.pos2, stand(sim, L.registers[0]), 0.6) }.count
        check("2 cashiers: one customer, one register taken", at == 1, "at \(at)")
    }
    do {
        // Two janitors, two messes: each takes a different one.
        let (sim, j1) = makeSim(role: .janitor, at: V2(20.5, 12.5))
        let j2 = addHired(sim, .hireJanitor, at: V2(21.5, 12.5))
        let m1 = sim.world.addMess(.spill, at: V2(24.5, 15.5))
        let m2 = sim.world.addMess(.spill, at: V2(27.5, 15.5))
        run(sim, 4)
        let on1 = [j1, j2].filter { near($0.pos2, m1.pos, 0.4) }.count
        let on2 = [j1, j2].filter { near($0.pos2, m2.pos, 0.4) }.count
        check("2 janitors, 2 messes: one each", on1 == 1 && on2 == 1, "\(f2(j1.pos2)) \(f2(j2.pos2))")
    }
    do {
        // Two janitors, one dirty table: only one goes.
        let (sim, j1) = makeSim(role: .janitor, at: V2(20.5, 13.5))
        let j2 = addHired(sim, .hireJanitor, at: V2(21.5, 13.5))
        sim.world.tables[0].dirty = true
        run(sim, 3)
        let seats = sim.level.tables[0].seats.map { sim.level.center($0) }
        let at = [j1, j2].filter { nearAny($0.pos2, seats, 0.4) }.count
        check("2 janitors, 1 dirty table: one cleans it", at == 1, "at \(at)")
    }
    do {
        // Player-slot security bot + hired bouncer, one thief: one chases, the other keeps the post. Then two troublemakers: they split.
        let (sim, s1) = makeSim(role: .security, at: V2(27.5, 17.5))
        let s2 = addHired(sim, .hireSecurity, at: V2(25.5, 17.5))
        let thief = addCustomer(sim, at: V2(23.5, 14.5), ai: .dash, type: .thief)
        thief.trouble = true
        run(sim, 2)
        let chasing = [s1, s2].filter { simd_distance($0.pos2, thief.pos2) < 2.0 }.count
        let idle = [s1, s2].filter { simd_distance($0.pos2, thief.pos2) > 3.0 }.count
        check("2 security, 1 thief: only one chases", chasing == 1 && idle == 1, "d1 \(f2(simd_distance(s1.pos2, thief.pos2))) d2 \(f2(simd_distance(s2.pos2, thief.pos2)))")
        let complainer = addCustomer(sim, at: V2(30.5, 14.5), ai: .rage, type: .complainer)
        complainer.trouble = true
        run(sim, 3)
        let nearThief = [s1, s2].filter { simd_distance($0.pos2, thief.pos2) < 2.0 }.count
        let nearComplainer = [s1, s2].filter { simd_distance($0.pos2, complainer.pos2) < 2.0 }.count
        check("2 security, thief + complainer: one each", nearThief == 1 && nearComplainer == 1, "thief \(nearThief) complainer \(nearComplainer)")
    }
    do {
        // Hired security throws troublemakers out like the security bot: knocked complainer -> grab, carry to the door, throw.
        let (sim, _) = makeSim(role: .security, at: V2(27.5, 17.5))
        for s in sim.world.staffMembers { s.isBot = false }
        let h = addHired(sim, .hireSecurity, at: V2(27.5, 17.5))
        let complainer = addCustomer(sim, at: V2(21.5, 12.5), ai: .rage, type: .complainer)
        complainer.trouble = true; complainer.mode = .knocked; complainer.modeTime = 999
        var grabbed = false
        var throwPos: V2? = nil
        run(sim, 14) {
            if h.presses.contains(where: { $0.button == .grab }) {
                if h.holding == 0 && !grabbed { grabbed = true; h.holding = complainer.id; complainer.heldBy = h.id; complainer.mode = .held; complainer.pos = h.pos }
                else if grabbed && throwPos == nil { throwPos = h.pos2 }
            }
            if complainer.mode == .held { complainer.pos = h.pos }
        }
        check("hired security: grabs and throws a troublemaker out the door", grabbed && (throwPos.map { near($0, Bots.throwSpot, 0.8) } ?? false), throwPos.map { f2($0) } ?? "never threw")
    }

    // ---------------------------------------------------------- boba
    do {
        let (sim, _) = makeSim(role: .cashier, unlock: [.partyRoom, .bobaBar], at: V2(25.5, 7.5))
        let L = sim.level
        for s in sim.world.staffMembers { s.isBot = false }
        let b = addHired(sim, .hireBarista, at: V2(12.5, 6.5))     // starts inside the wing
        _ = addBobaCustomer(sim, cups: 2); _ = addBobaCustomer(sim, cups: 2); _ = addBobaCustomer(sim, cups: 1)
        bobaMade = 0
        runBoba(sim, 40)
        let counter = sim.world.stations[L.bobaCounter]
        check("barista: keeps the boba counter stocked (demand 5 + 2 spare)", counter.count >= 7 && counter.count <= Tune.bobaCounterCap, "counter \(counter.count) made \(bobaMade)")
        let made = bobaMade
        runBoba(sim, 8)
        check("barista: counter stocked -> stops making cups and idles in the Boba Bar", bobaMade == made && b.pos.x < 15 && b.pos.z < 8, "made \(bobaMade - made) at \(f2(b.pos2))")
        check("barista: never carries anything but boba", !b.isCarrying || b.carryKind == .boba)
        counter.count = 1
        runBoba(sim, 25)
        check("barista: counter runs low -> restocks", counter.count >= 7, "counter \(counter.count)")
    }
    do {
        let (sim, _) = makeSim(role: .cashier, unlock: [.partyRoom, .bobaBar], at: V2(25.5, 7.5))
        for s in sim.world.staffMembers { s.isBot = false }
        let b = addHired(sim, .hireBarista, at: V2(12.5, 6.5))
        runBoba(sim, 20)       // nobody wants boba
        let n = sim.world.stations[sim.level.bobaCounter].count
        check("barista: no demand -> only the 2 spare cups, then idle in the bar", n <= 2 && b.pos.x < 15, "counter \(n) at \(f2(b.pos2))")
    }
    do {
        // No barista: the cashier bot covers boba when nothing is more urgent.
        let (sim, c) = makeSim(role: .cashier, unlock: [.partyRoom, .bobaBar], at: V2(13.5, 6.5))   // starts inside the wing
        let L = sim.level
        _ = addBobaCustomer(sim, cups: 2); _ = addBobaCustomer(sim, cups: 2)
        runBoba(sim, 30)
        check("cashier, no barista: covers boba", sim.world.stations[L.bobaCounter].count >= 4, "counter \(sim.world.stations[L.bobaCounter].count) at \(f2(c.pos2))")
    }
    do {
        // With a barista on the payroll the cashier leaves boba alone.
        let (sim, c) = makeSim(role: .cashier, unlock: [.partyRoom, .bobaBar], at: V2(25.5, 7.5))
        _ = addHired(sim, .hireBarista, at: V2(8.5, 5.5))
        _ = addBobaCustomer(sim, cups: 2)
        run(sim, 3)
        check("cashier, barista hired: stays on the registers", c.pos.x > 16, f2(c.pos2))
    }
    do {
        // Boba Bar not bought: a barista (or cashier) never goes there.
        let (sim, c) = makeSim(role: .cashier, at: V2(25.5, 7.5))
        let b = addHired(sim, .hireBarista, at: V2(25.5, 10.5))
        _ = addBobaCustomer(sim, cups: 2)
        run(sim, 6)
        check("boba: bar still locked -> nobody goes in", !sim.level.isLockedArea(b.pos2) && !sim.level.isLockedArea(c.pos2) && b.pos.x > 16, f2(b.pos2))
    }

    do {
        // The Pathfinder rebuilds its grid when expansion walls open: routes lead through the new rooms.
        let (sim, _) = makeSim(role: .cashier, unlock: [.partyRoom, .bobaBar], at: V2(25.5, 7.5))
        let path = sim.paths.path(from: V2(25.5, 10.5), to: V2(8.5, 14.5), rule: .anywhere)
        let ok = (path.last.map { near($0, V2(8.5, 14.5), 0.5) } ?? false) && !path.contains { $0.y > 20 }
        check("pathfinder routes through a newly opened expansion wall", ok, "path ends \(path.last.map { f2($0) } ?? "nowhere"), \(path.count) points")
    }

    // ---------------------------------------------------------- nothing targets anything in a locked area
    do {
        let (sim, j) = makeSim(role: .janitor, at: V2(20.5, 12.5))
        let L = sim.level
        _ = sim.world.addMess(.slime, at: V2(8.5, 5.5))       // inside the closed boba bar
        _ = sim.world.addMess(.slime, at: V2(8.5, 14.5))      // inside the closed party room
        run(sim, 4)
        check("locked areas: janitor ignores messes behind closed walls", !L.isLockedArea(j.pos2) && near(j.pos2, stand(sim, L.mopBucket)), f2(j.pos2))
    }
    do {
        let (sim, s) = makeSim(role: .security, at: V2(27.5, 17.5))
        let L = sim.level
        let k = addCustomer(sim, at: V2(8.5, 14.5), ai: .rage, type: .complainer); k.trouble = true      // somehow inside the closed party room
        _ = sim.world.spawn(.goblin, at: V2(8.5, 5.5))
        run(sim, 4)
        check("locked areas: security does not chase into closed rooms", !L.isLockedArea(s.pos2) && near(s.pos2, stand(sim, L.securityPost)), f2(s.pos2))
    }
    do {
        // Open party room: now they do.
        let (sim, s) = makeSim(role: .security, unlock: [.partyRoom], at: V2(27.5, 17.5))
        let k = addCustomer(sim, at: V2(8.5, 14.5), ai: .rage, type: .complainer); k.trouble = true
        run(sim, 8)
        check("open party room: security goes there", s.pos.x < 14, f2(s.pos2))
    }

    // ---------------------------------------------------------- misc
    do {
        // Prep: hired workers spread out instead of stacking on the role spot.
        let (sim, _) = makeSim(role: .cook, at: V2(19.5, 5.5))
        sim.world.phase = .prep
        let h1 = addHired(sim, .hireCook, at: V2(25.5, 5.5)), h2 = addHired(sim, .hireCook, at: V2(26.5, 5.5))
        run(sim, 8)
        check("prep: hired cooks do not stack", simd_distance(h1.pos2, h2.pos2) > 0.3, "\(f2(h1.pos2)) \(f2(h2.pos2))")
    }
    do {
        // Claims expire and never carry across days.
        let (sim, c1) = makeSim(role: .cook, at: V2(22.5, 5.5))
        let L = sim.level
        let c2 = addHired(sim, .hireCook, at: V2(18.5, 5.5))
        sim.world.stations[L.ovens[0]].slots[0] = OvenSlot(state: 2, t: 1)
        run(sim, 0.5)
        check("claims: one is set while heading for an oven", Bots.claimedByOther(sim, c2, .oven, UInt32(L.ovens[0])) || Bots.claimedByOther(sim, c1, .oven, UInt32(L.ovens[0])))
        sim.world.phase = .results
        run(sim, 0.3)
        check("claims: cleared when the day is over", !Bots.claimedByOther(sim, c2, .oven, UInt32(L.ovens[0])) && !Bots.claimedByOther(sim, c1, .oven, UInt32(L.ovens[0])))
        sim.world.phase = .shift
        for c in [c1, c2] { c.vars["bot.cl.k"] = Bots.Claim.oven.rawValue; c.refs["bot.cl.id"] = 5; c.vars["bot.cl.until"] = Float(sim.world.time) + 1 }
        run(sim, 1.5)
        check("claims: expire by themselves", !Bots.claimedByOther(sim, c1, .oven, 5))
    }
}
