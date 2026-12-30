import Foundation
import simd

// Day flow (prep -> shift -> last call -> results/game over), rent, rep, $ unlock pads,
// upgrades. Awards live in EconomyAwards.swift.

enum Economy {
    static let padRadius: Float = 0.8
    static let coinInterval: Float = 0.15
    static let padDwell: Float = 0.5

    // MARK: Game start

    static func beginGame(_ sim: Simulation, day: Int = 1) {
        let w = sim.world
        let day = max(1, day)

        // Wipe the world.
        for c in w.characters { w.remove(c) }
        w.compact()
        w.items.removeAll(); w.messes.removeAll(); w.cars.removeAll(); w.fires.removeAll()
        w.events.removeAll()

        w.day = day
        w.money = Tune.startMoney
        w.rep = Tune.startRep
        w.upgrades = Array(repeating: 0, count: UpgradeID.allCases.count)
        w.unlocked = []
        w.lose = .none
        w.clock = 0
        w.earnedToday = 0; w.servedToday = 0; w.lostToday = 0
        w.goblinTime = 0; w.inspectorID = 0
        w.spawnTimer = 0; w.carTimer = 0
        w.dayFlags = []; w.dayValues = [:]
        w.stats = Array(repeating: PlayerStats(), count: 4)
        w.pendingResults = nil

        if day > 1 {
            var u: [UnlockID] = []
            if day >= 2 { u += [.oven2, .table3, .table4] }
            if day >= 3 { u += [.driveThru, .register2] }
            if day >= 4 { u += [.oven3, .table5] }
            if day >= 5 { u += [.table6, .partyRoom] }
            if day >= 6 { u += [.bobaBar] }
            for x in u { w.unlocked.insert(x) }
            w.money = Tune.rent(day: day) / 2
        }
        w.resetStations()
        Kitchen.initStations(w)

        spawnStaff(sim)
        startDay(sim)
    }

    private static func spawnStaff(_ sim: Simulation) {
        let w = sim.world
        for slot in 0..<4 {
            let c = w.spawn(.staff, at: sim.level.roleSpawns[slot])
            c.slot = slot
            c.role = Role(rawValue: UInt8(slot)) ?? .cook
            if slot < w.players.count {
                c.isBot = w.players[slot].isBot
                c.name = w.players[slot].name
            } else {
                c.isBot = true
            }
            if c.isBot { c.flags.insert(.bot) }
        }
    }

    private static func startDay(_ sim: Simulation) {
        let w = sim.world
        w.phase = .prep
        w.phaseTimer = Tune.prepCountdown
        w.clock = 0
        w.emit(.dayStart)
        w.banner(Lines.dayIntro(w.day))
    }

    // MARK: Per tick

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        switch w.phase {
        case .lobby, .results, .gameOver:
            return
        default: break
        }

        if w.rep <= 0 {
            endDay(sim, forced: .rep)
            return
        }

        updatePads(sim, dt: dt)

        switch w.phase {
        case .prep:
            w.phaseTimer -= dt
            if w.phaseTimer <= 0 {
                w.phase = .shift
                w.clock = 0
                w.emit(.doorsOpen)
                w.banner(Lines.pick(Lines.doorsOpen, &w.rng))
            }
        case .shift:
            w.clock += dt
            if w.clock >= Tune.shiftLength {
                w.phase = .lastCall
                w.phaseTimer = Tune.lastCallMax
                w.emit(.lastCall)
                w.banner(Lines.pick(Lines.lastCall, &w.rng))
            }
        case .lastCall:
            w.phaseTimer -= dt
            let inside = w.customers.contains { sim.level.isInside($0.pos2) }
            if !inside || w.phaseTimer <= 0 { endDay(sim, forced: .none) }
        default:
            break
        }
    }

    // MARK: Pads

    private static func updatePads(_ sim: Simulation, dt: Float) {
        let w = sim.world
        guard w.phase == .prep || w.phase == .shift || w.phase == .lastCall else { return }
        var humans: [Character]? = nil
        for i in w.pads.indices {
            let p = w.pads[i]
            guard !p.unlocked, !w.unlocked.contains(p.def.unlock), w.day >= p.def.fromDay else { continue }
            // The Boba Bar sits behind the Party Room: its pad takes no money until that wall is down.
            if p.def.unlock == .bobaBar && !w.unlocked.contains(.partyRoom) { continue }
            if humans == nil { humans = w.staffMembers.filter { !$0.isBot && $0.mode == .normal } }
            let centre = sim.level.center(p.def.cell)
            let dwellKey = "econ.dwell.\(i)"
            guard let c = humans?.first(where: { simd_distance($0.pos2, centre) <= padRadius }) else {
                w.dayValues[dwellKey] = nil
                continue
            }
            // Walking across a pad must not spend the rent: pay only after standing on it for a moment.
            let dwell = (w.dayValues[dwellKey] ?? 0) + dt
            w.dayValues[dwellKey] = dwell
            if dwell < padDwell { continue }

            let rate = max(Float(p.def.cost) / 1.4, 15)
            let accKey = "econ.pad.\(i)"
            let coinKey = "econ.coinT.\(i)"
            let amtKey = "econ.coinAmt.\(i)"
            var acc = (w.dayValues[accKey] ?? 0) + rate * dt
            var pay = Int(acc)
            acc -= Float(pay)
            pay = max(0, min(pay, w.money, p.def.cost - p.paid))
            if w.money <= 0 { acc = 0 }
            w.dayValues[accKey] = min(acc, 2)
            w.money -= pay
            w.pads[i].paid += pay
            w.dayValues[amtKey] = (w.dayValues[amtKey] ?? 0) + Float(pay)
            let t = (w.dayValues[coinKey] ?? 0) + dt
            if t >= coinInterval {
                let amt = Int(w.dayValues[amtKey] ?? 0)
                if amt > 0 { w.emit(.coins, at: V3(xz: centre, y: 1), a: c.id, value: Int32(amt)) }
                w.dayValues[coinKey] = 0
                w.dayValues[amtKey] = 0
            } else {
                w.dayValues[coinKey] = t
            }
            if w.pads[i].paid >= p.def.cost { unlock(sim, padIndex: i) }
        }
    }

    private static func unlock(_ sim: Simulation, padIndex i: Int) {
        let w = sim.world
        let u = w.pads[i].def.unlock
        w.unlocked.insert(u)
        w.pads[i].unlocked = true
        for st in w.stations where st.def.unlock == u { st.unlocked = true }
        for (ti, t) in sim.level.tables.enumerated() where t.unlock == u && ti < w.tables.count { w.tables[ti].unlocked = true }
        let at = V3(xz: sim.level.center(w.pads[i].def.cell))
        w.emit(.unlock, at: at, value: Int32(u.rawValue))
        w.popup("UNLOCKED", at: at, style: .good)
        if u == .driveThru { w.banner("DRIVE-THRU OPEN") }
        if u == .partyRoom || u == .bobaBar {
            // Walls come down by themselves (Level.setUnlocked in the tick); this is the celebration.
            w.emit(.expansion, at: at, value: Int32(u.rawValue))
            w.banner(Lines.pick(Lines.expansion, &w.rng), seconds: 3)
            w.changeRep(5)
        }
        Kitchen.ensureSetup(w)
    }

    // MARK: Day end

    static func endDay(_ sim: Simulation, forced: LoseReason) {
        let w = sim.world
        let l = sim.level

        // Count the tills before closing so nobody loses money to forgetting a cash pile.
        for st in w.stations where (st.def.kind == .cashPile || st.def.kind == .windowCash) && st.cash > 0 {
            let n = st.cash
            st.cash = 0
            w.addMoney(n, at: V3(xz: st.def.center, y: 1))
        }

        var r = DayResults()
        r.day = w.day
        r.earned = w.earnedToday
        r.rent = Tune.rent(day: w.day)
        r.served = w.servedToday
        r.lost = w.lostToday
        r.rep = w.rep
        r.stats = w.stats
        r.awards = EconomyAwards.make(w)

        var lose = forced
        if lose == .none {
            if w.money >= r.rent {
                w.money -= r.rent
                r.paidRent = true
                w.emit(.rentPaid, value: Int32(r.rent))
                w.banner(Lines.pick(Lines.rentPaid, &w.rng) + " -$\(r.rent)")
            } else {
                r.paidRent = false
                lose = .rent
            }
        } else {
            r.paidRent = false
        }
        // Wages for everyone hired. Can't cover them: they all walk out.
        if lose == .none && w.wagesDue > 0 {
            let due = w.wagesDue
            if w.money >= due {
                w.money -= due
                r.wages = due
                w.banner("STAFF PAID -$\(due)", seconds: 2)
            } else {
                quitAll(sim)
            }
        }
        r.moneyAfter = w.money
        r.lose = lose
        w.lose = lose

        if lose != .none {
            w.phase = .gameOver
            w.emit(.gameOver, value: Int32(lose.rawValue))
            w.banner(lose == .rep ? Lines.loseRep : Lines.loseRent, seconds: 4)
        } else {
            w.phase = .results
            w.emit(.dayEnd)
        }

        // Clean the shop.
        for c in w.characters where c.kind != .staff && c.kind != .manager { w.remove(c) }
        for car in w.cars { car.dead = true }
        for it in w.items { it.dead = true }
        for m in w.messes { m.dead = true }
        w.fires.removeAll()
        w.compact()
        for i in w.tables.indices {
            w.tables[i].dirty = false; w.tables[i].tip = 0
            w.tables[i].seats = [0, 0]; w.tables[i].cleanProgress = 0
        }
        for st in w.stations {
            st.progress = 0; st.timer = 0; st.manned = false; st.mannedBy = 0
            switch st.def.kind {
            case .oven:
                st.onFire = false
                st.slots = Array(repeating: OvenSlot(), count: Tune.ovenSlots)
            case .shelf, .tray, .boxer, .bobaCounter: st.count = 0
            case .bin: st.count = 0; st.stackKind = .none
            case .extinguisherMount: st.count = 1
            default: break
            }
        }
        w.dayValues[Kitchen.boxerInKey] = 0
        w.goblinTime = 0
        w.inspectorID = 0
        resetStaff(sim)
        _ = l
        w.pendingResults = r
    }

    /// Payday bounced: every hired worker (and the manager) quits and the hire levels go back to 0.
    static func quitAll(_ sim: Simulation) {
        let w = sim.world
        for c in w.characters where !c.dead && c.hired != nil {
            w.popup("I QUIT", at: c.pos, style: .bad)
            w.remove(c)
        }
        for id in UpgradeID.allCases where id.isHire { w.upgrades[Int(id.rawValue)] = 0 }
        w.banner("PAYDAY BOUNCED. EVERYONE QUIT 💀", seconds: 3.5)
    }

    /// Where a hired worker waits between days (near their job; the barista at the door; the manager at his spot).
    static func hiredHome(_ sim: Simulation, _ c: Character) -> V2 {
        let l = sim.level
        if c.kind == .manager { return l.managerHome }
        guard let h = c.hired, h != .hireBarista, let role = h.hireRole else { return l.hireSpawn }
        return l.roleSpawns[Int(role.rawValue)] + V2(1, 0)
    }

    /// Staff drop everything and go back to their spawn spot.
    private static func resetStaff(_ sim: Simulation) {
        let w = sim.world
        for c in w.staffMembers + w.managers {
            let spawn = c.hired != nil ? hiredHome(sim, c)
                : (c.slot >= 0 && c.slot < sim.level.roleSpawns.count ? sim.level.roleSpawns[c.slot] : sim.level.roleSpawns[0])
            c.setCarry(.none, 0)
            c.holding = 0; c.heldBy = 0
            c.mode = .normal; c.modeTime = 0
            c.pos = V3(xz: spawn); c.lastPos = c.pos
            c.vel = .zero; c.wish = .zero
            c.anim = .none; c.work = 0
            c.stunTime = 0; c.fireTime = 0; c.splatTime = 0; c.turboTime = 0
            c.flags.remove(.onFire); c.flags.remove(.splat); c.flags.remove(.turbo)
            c.presses.removeAll()
            c.vars[Kitchen.lockKey] = nil
            c.vars[Kitchen.workKey] = nil
        }
    }

    // MARK: Between days

    static func nextDay(_ sim: Simulation) {
        let w = sim.world
        guard w.phase == .results else { return }
        w.day += 1
        w.earnedToday = 0; w.servedToday = 0; w.lostToday = 0
        w.stats = Array(repeating: PlayerStats(), count: 4)
        w.dayFlags = []; w.dayValues = [:]
        w.spawnTimer = 0; w.carTimer = 0
        w.goblinTime = 0; w.inspectorID = 0
        resetStaff(sim)
        startDay(sim)
    }

    static func restart(_ sim: Simulation) {
        beginGame(sim, day: 1)
    }

    // MARK: Upgrades + hiring

    static let hireNames = ["Kevin", "Brenda", "Tyrone", "Gary", "Denise", "Craig", "Linda", "Big Mike", "Steve", "Tammy",
                            "Dwayne", "Chad", "Maureen", "Todd", "Janet", "Ricky", "Doug", "Pam"]

    /// A new hire walks in at the HR door and starts working right away.
    @discardableResult
    static func spawnHire(_ sim: Simulation, _ id: UpgradeID) -> Character {
        let w = sim.world
        let p = sim.level.hireSpawn
        if id == .hireManager {
            let m = w.spawn(.manager, at: p)
            m.name = "MANAGER"
            m.hired = id
            m.yaw = .pi
            return m
        }
        let c = w.spawn(.staff, at: p)
        c.slot = -1
        c.role = id.hireRole ?? .cashier
        c.isBot = true
        c.hired = id
        c.flags.insert(.bot)
        c.yaw = .pi
        let used = Set(w.hiredStaff.map { $0.name })
        let free = hireNames.filter { !used.contains($0) }
        c.name = free.isEmpty ? w.rng.pick(hireNames) : w.rng.pick(free)
        w.emit(.hire, at: c.pos, a: c.id, value: Int32(id.rawValue), text: c.name)
        w.popup(Lines.pick(Lines.hire, &w.rng), at: c.pos, style: .good)
        return c
    }

    @discardableResult
    static func buy(_ sim: Simulation, slot: Int, _ id: UpgradeID) -> Bool {
        let w = sim.world
        let lvl = w.level(id)
        guard lvl < Tune.maxLevel(id) else { return false }
        if id == .hireBarista && !w.isUnlocked(.bobaBar) { return false }
        let cost = Tune.upgradeCost(id, level: lvl)
        guard w.money >= cost else { return false }
        w.money -= cost
        w.upgrades[Int(id.rawValue)] = lvl + 1
        let c = w.staff(slot: slot)
        let at = c?.pos ?? .zero
        w.emit(.upgrade, at: at, a: c?.id ?? 0, value: Int32(lvl + 1), text: id.title)
        if id == .moveSpeed {
            // New shoes: a big moment (wheels from tier 2 up).
            w.emit(.skate, at: at, a: c?.id ?? 0, value: Int32(lvl + 1), text: Shoes.name(lvl + 1))
            w.popup(Shoes.name(lvl + 1).uppercased() + "!", at: at, style: .huge)
            if let c = c, Shoes.hasWheels(lvl + 1) { w.bubble(c, Lines.pick(Lines.skates, &w.rng), force: true) }
        } else if id.isHire {
            spawnHire(sim, id)
        } else {
            w.popup("\(id.title) LV \(lvl + 1)", at: at, style: .good)
        }
        return true
    }
}
