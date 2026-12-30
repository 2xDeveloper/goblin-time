import Foundation
import simd

// Customer flow helpers: line bookkeeping, entering, ordering, food pickup, paying, seating, eating, leaving.

extension Customers {

    // MARK: Bookkeeping

    /// Keeps each line compact: spots are re-numbered 0..n-1 in current order. Returns the members per line.
    static func compactQueues(_ sim: Simulation) -> [Int] {
        let w = sim.world
        var lists: [[Character]] = [[], []]
        for c in w.characters where c.kind == .customer && !c.dead {
            let inLine = c.ai == .queue || c.ai == .ordering || c.ai == .waitFood
            if inLine && c.register >= 0 && c.register < 2 && c.queueSpot >= 0 {
                lists[c.register].append(c)
            } else if c.queueSpot >= 0 || (c.register >= 0 && !inLine) {
                if !inLine { c.queueSpot = -1; c.register = -1 }   // Chaos took them out of the line
            }
        }
        var counts = [0, 0]
        for r in 0..<2 {
            lists[r].sort { ($0.queueSpot, $0.id) < ($1.queueSpot, $1.id) }
            var n = 0
            for c in lists[r] {
                if n >= lineMax { c.queueSpot = -1; c.register = -1; c.ai = .enter; continue }
                c.queueSpot = n
                n += 1
            }
            counts[r] = n
        }
        return counts
    }

    /// Frees seat reservations whose owner is gone or no longer heading to / sitting at that seat.
    static func validateSeats(_ sim: Simulation) {
        let w = sim.world
        for t in w.tables.indices {
            for s in 0..<w.tables[t].seats.count {
                let id = w.tables[t].seats[s]
                if id == 0 { continue }
                if let c = w.char(id), c.ai == .toSeat || c.ai == .eating, c.table == t, c.seat == s { continue }
                w.tables[t].seats[s] = 0
                if let c = w.char(id), c.table == t, c.seat == s {
                    c.table = -1; c.seat = -1
                    c.flags.remove([.sitting, .eating, .filming])
                }
            }
        }
    }

    /// Gives up the line spot and any seat.
    static func releaseSpots(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        c.register = -1
        c.queueSpot = -1
        c.work = 0
        c.vars[bobaKey] = 0
        c.vars[bobaSpotKey] = nil
        if c.table >= 0 && c.table < w.tables.count && c.seat >= 0 && c.seat < w.tables[c.table].seats.count {
            if w.tables[c.table].seats[c.seat] == c.id { w.tables[c.table].seats[c.seat] = 0 }
        }
        c.table = -1; c.seat = -1
        c.flags.remove([.sitting, .eating, .filming, .waiting])
    }

    static func leaveAngry(_ sim: Simulation, _ c: Character, penalty: Bool) {
        let w = sim.world
        releaseSpots(sim, c)
        c.ai = .leaveAngry
        c.flags.insert(.angry)
        c.vars["cu.leaveT"] = 0
        if penalty { w.changeRep(Tune.angryLeaveRep) }
        w.lostToday += 1
        w.bubble(c, Lines.pick(Lines.angryLeave, &w.rng), force: true)
        w.voice(c, mood: 2)
        w.emit(.customerAngry, at: c.pos, a: c.id)
        w.emit(.customerLeave, at: c.pos, a: c.id, value: 1)
    }

    static func patienceOut(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        if c.custType == .complainer || c.custType == .driver {
            releaseSpots(sim, c)
            c.ai = .rage
            c.aiTimer = 0
            c.trouble = true
            c.flags.insert(.angry)
            c.anim = .rage
            w.emit(.complainerRage, at: c.pos, a: c.id)
            w.bubble(c, Lines.pick(Lines.complainer, &w.rng), force: true)
            w.voice(c, mood: 2)
        } else {
            leaveAngry(sim, c, penalty: true)
        }
    }

    // MARK: Entering

    static func stepEnter(_ sim: Simulation, _ c: Character, dt: Float, counts: inout [Int]) {
        let w = sim.world
        let lv = sim.level
        if !lv.isInside(c.pos2) {
            c.anim = .none
            sim.paths.goTo(c, sim.level.lobbyWait, rule: .customer, arrive: 0.4)
            return
        }
        // Inside: join the shortest open line of an unlocked register.
        var best = -1
        for r in 0..<2 {
            if r == 1 && !w.isUnlocked(.register2) { continue }
            if counts[r] >= lineMax { continue }
            if best < 0 || counts[r] < counts[best] { best = r }
        }
        if best >= 0 {
            c.register = best
            c.queueSpot = counts[best]
            counts[best] += 1
            c.ai = .queue
            c.aiTimer = 0
            return
        }
        // Both lines full: mill around near the entrance.
        c.aiTimer -= dt
        if c.aiTimer <= 0 || c.aiTarget == .zero {
            c.aiTarget = V2(w.rng.range(21, 29), w.rng.range(16.6, 18.6))
            c.aiTimer = w.rng.range(2, 4)
        }
        c.anim = .wait
        sim.paths.goTo(c, c.aiTarget, rule: .customer, arrive: 0.3, speedMul: 0.6)
    }

    // MARK: Line: queue -> ordering -> waitFood

    static func stepLine(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        let lv = sim.level
        guard c.register >= 0, c.register < 2, c.queueSpot >= 0, c.queueSpot < lineMax else {
            c.register = -1; c.queueSpot = -1; c.ai = .enter
            return
        }
        let r = c.register
        let spot = lv.center(lv.queueLines[r][c.queueSpot])
        let arrived = sim.paths.goTo(c, spot, rule: .customer, arrive: 0.15)
        guard arrived || simd_distance(c.pos2, spot) < 0.3 else {
            c.anim = .none
            return
        }
        c.wish = .zero
        c.yaw = angleLerp(c.yaw, .pi, min(1, Tune.turnRate * dt))

        switch c.ai {
        case .queue:
            c.anim = .wait
            if c.queueSpot == 0 { c.ai = .ordering; c.aiTimer = 0 }

        case .ordering:
            if c.queueSpot != 0 { c.ai = .queue; c.work = 0; return }
            if w.stations[lv.registers[r]].manned {
                c.aiTimer += dt
                c.anim = .order
            } else {
                c.aiTimer = max(0, c.aiTimer - dt)
                c.anim = .wait
            }
            c.work = saturate(c.aiTimer / Tune.orderTime)
            if c.aiTimer >= Tune.orderTime {
                c.work = 0
                c.flags.insert(.waiting)
                c.ai = .waitFood
                c.aiTimer = 0
                c.vars["cu.talk"] = 0.7
                c.vars["cu.xfer"] = 0.3
                w.voice(c, mood: 0)
            }

        case .waitFood:
            let talk = (c.vars["cu.talk"] ?? 0) - dt
            c.vars["cu.talk"] = talk
            c.anim = talk > 0 ? .order : .wait
            let xfer = (c.vars["cu.xfer"] ?? 0) - dt
            c.vars["cu.xfer"] = xfer
            if c.got < c.order && xfer <= 0 {
                let tray = w.stations[lv.tray]
                if tray.count > 0 && (tray.stackKind == .pizza || tray.stackKind == .none) {
                    tray.count -= 1
                    c.got += 1
                    c.setCarry(.pizza, c.got)
                    c.vars["cu.xfer"] = 0.3
                    w.emit(.pickup, at: c.pos, a: c.id)
                }
            }
            if c.got >= c.order { finishOrder(sim, c, register: r) }

        default: break
        }
    }

    static func finishOrder(_ sim: Simulation, _ c: Character, register r: Int) {
        let w = sim.world
        let lv = sim.level
        let pile = lv.cashPiles[r]
        let spotPos = V3(xz: lv.stations[pile].center)
        if c.custType == .dasher {
            c.paid = false                       // dashers never pay
        } else {
            c.paid = true
            let amount = c.order * w.pizzaPrice
            w.stations[pile].cash += amount
            w.emit(.sale, at: spotPos, a: c.id, value: Int32(amount))
            w.popup("+$\(amount)", at: spotPos, style: .money)
            w.servedToday += 1
            w.changeRep(Tune.happyRep * (c.patience < 0.5 ? 0.5 : 1))
        }
        w.emit(.customerHappy, at: c.pos, a: c.id)
        if w.rng.chance(0.5) {
            w.bubble(c, c.custType == .gymBro ? Lines.pick(Lines.gymBro, &w.rng) : Lines.pick(Lines.happy, &w.rng))
        }
        c.vars["cu.imp"] = 0
        c.register = -1
        c.queueSpot = -1
        c.work = 0
        c.anim = .none
        // Ordered boba too? Walk to the Boba Bar pickup in the Party Room first.
        if c.extraKind == .boba && c.extraOrder > c.extraGot && c.custType != .dasher && w.isUnlocked(.bobaBar) {
            c.vars[bobaKey] = 1
            c.vars[bobaSpotKey] = -1
            c.vars[bobaRegKey] = Float(r)
            c.vars["cu.xfer"] = 0.3
            c.patience = max(c.patience, 0.5)       // the walk across the shop shouldn't kill the order
            c.flags.remove(.angry)
            c.flags.insert(.waiting)
            c.aiTimer = 0
            return
        }
        c.flags.remove([.waiting, .angry])
        finishVisit(sim, c)
    }

    /// Everything's paid and handed over: sit down to eat or take it and go.
    static func finishVisit(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        c.flags.remove([.waiting, .angry])
        c.vars[bobaKey] = 0
        c.vars[bobaSpotKey] = nil
        c.anim = .none
        if c.dineIn {
            c.ai = .seekSeat
            c.vars["cu.seatWait"] = 0
            c.vars["cu.look"] = 0
        } else {
            c.setCarry(.pizza, c.order)
            c.ai = .leave
            c.vars["cu.leaveT"] = 0
            w.emit(.customerLeave, at: c.pos, a: c.id, value: 0)
        }
    }

    // MARK: Boba pickup (Party Room side of the boba counter)

    static let bobaKey = "cu.boba"          // 1 while walking to / waiting at the pickup
    static let bobaSpotKey = "cu.bobaSpot"  // reserved level.bobaPickup index, -1 = none yet
    static let bobaRegKey = "cu.bobaReg"    // register whose cash pile gets the boba money

    static func freeBobaSpot(_ sim: Simulation, _ c: Character) -> Int {
        let w = sim.world
        let lv = sim.level
        var taken = Set<Int>()
        for o in w.characters where o.kind == .customer && !o.dead && o.id != c.id && o.ai == .waitFood && (o.vars[bobaKey] ?? 0) > 0 {
            let sp = Int(o.vars[bobaSpotKey] ?? -1)
            if sp >= 0 { taken.insert(sp) }
        }
        var best = -1
        var bestD = Float.greatestFiniteMagnitude
        for (i, g) in lv.bobaPickup.enumerated() where !taken.contains(i) {
            let d = simd_distance(c.pos2, lv.center(g))
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    static func stepBoba(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        let lv = sim.level
        var spot = Int(c.vars[bobaSpotKey] ?? -1)
        if spot < 0 {
            spot = freeBobaSpot(sim, c)
            if spot >= 0 { c.vars[bobaSpotKey] = Float(spot) }
        }
        if spot < 0 {
            // All pickup spots busy: hang around the Party Room, tapping a foot.
            c.anim = .wait
            sim.paths.goTo(c, V2(4.5 + Float(c.seed % 4), 10.6), rule: .customer, arrive: 0.5, speedMul: 0.8)
            return
        }
        let target = lv.center(lv.bobaPickup[spot])
        let arrived = sim.paths.goTo(c, target, rule: .customer, arrive: 0.15)
        // Only the real spot counts (a path that dead-ends at a wall also reports "arrived").
        guard (arrived && simd_distance(c.pos2, target) < 0.5) || simd_distance(c.pos2, target) < 0.3 else { c.anim = .none; return }
        c.wish = .zero
        c.yaw = angleLerp(c.yaw, .pi, min(1, Tune.turnRate * dt))
        c.anim = .wait
        let xfer = (c.vars["cu.xfer"] ?? 0) - dt
        c.vars["cu.xfer"] = xfer
        let counter = w.stations[lv.bobaCounter]
        if xfer <= 0 && c.extraGot < c.extraOrder && counter.count > 0 {
            counter.count -= 1
            c.extraGot += 1
            c.vars["cu.xfer"] = 0.3
            w.emit(.pickup, at: c.pos, a: c.id)
        }
        // Waited ~22 s at the pickup with nobody making boba: give up on it (pay only for what they got) and move on.
        // Add-ons should be bonus money, not a rep trap when nobody is on boba duty.
        let waited = (c.vars["cu.bobaWait"] ?? 0) + dt
        c.vars["cu.bobaWait"] = waited
        if waited > 22 && c.extraGot < c.extraOrder {
            if c.extraGot == 0 {
                w.bubble(c, "forget the boba", force: true)
                c.extraOrder = 0
                c.extraKind = .none
                finishVisit(sim, c)
                return
            }
            c.extraOrder = c.extraGot
        }
        if c.extraGot >= c.extraOrder {
            let reg = min(max(Int(c.vars[bobaRegKey] ?? 0), 0), lv.cashPiles.count - 1)
            let pile = lv.cashPiles[reg]
            let at = V3(xz: lv.stations[pile].center)
            let amount = c.extraOrder * Tune.bobaPrice
            w.stations[pile].cash += amount
            w.emit(.sale, at: at, a: c.id, value: Int32(amount))
            w.popup("+$\(amount)", at: at, style: .money)
            if w.rng.chance(0.5) { w.bubble(c, Lines.pick(Lines.boba, &w.rng)) }
            finishVisit(sim, c)
        }
    }

    // MARK: Seating

    static func findSeat(_ sim: Simulation, _ c: Character) -> (Int, Int)? {
        let w = sim.world
        let lv = sim.level
        var best: (Int, Int)? = nil
        var bestD = Float.greatestFiniteMagnitude
        for t in w.tables.indices where w.tables[t].unlocked && !w.tables[t].dirty {
            for s in 0..<w.tables[t].seats.count where w.tables[t].seats[s] == 0 && s < lv.tables[t].seats.count {
                let d = simd_distance(c.pos2, lv.center(lv.tables[t].seats[s]))
                if d < bestD { bestD = d; best = (t, s) }
            }
        }
        return best
    }

    static func stepSeekSeat(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        c.anim = .none
        let look = (c.vars["cu.look"] ?? 0) - dt
        c.vars["cu.look"] = look
        if look <= 0 {
            c.vars["cu.look"] = 0.4
            if let (t, s) = findSeat(sim, c) {
                w.tables[t].seats[s] = c.id
                c.table = t; c.seat = s
                c.ai = .toSeat
                c.vars["cu.seatT"] = 0
                c.patience = 1
                c.flags.remove(.angry)
                return
            }
        }
        // No clean seat: loiter in the dining area and get grumpy.
        let wait = (c.vars["cu.seatWait"] ?? 0) + dt
        c.vars["cu.seatWait"] = wait
        c.patience = max(0, 1 - wait / Tune.seatWaitPatience)
        if (c.vars["cu.noSeatSaid"] ?? 0) == 0 {
            c.vars["cu.noSeatSaid"] = 1
            w.bubble(c, Lines.pick(Lines.noSeat, &w.rng), force: true)
        }
        if c.patience < 0.3 { c.flags.insert(.angry) }
        if wait >= Tune.seatWaitPatience {
            c.ai = .leave
            c.vars["cu.leaveT"] = 0
            c.flags.insert(.angry)
            w.changeRep(-2)                       // grumpy, but not a lost customer
            w.emit(.customerLeave, at: c.pos, a: c.id, value: 1)
            return
        }
        let loiter = c.pos2.x < 15 ? V2(8.5 + Float(c.seed % 5), 10.4) : V2(18.5 + Float(c.seed % 6), 9.6)
        sim.paths.goTo(c, loiter, rule: .customer, arrive: 0.3, speedMul: 0.7)
    }

    static func stepToSeat(_ sim: Simulation, _ c: Character, dt: Float) {
        let lv = sim.level
        guard c.table >= 0, c.table < lv.tables.count, c.seat >= 0, c.seat < lv.tables[c.table].seats.count else {
            c.ai = .seekSeat; c.table = -1; c.seat = -1
            return
        }
        let seatC = lv.center(lv.tables[c.table].seats[c.seat])
        c.anim = .none
        let t = (c.vars["cu.seatT"] ?? 0) + dt
        c.vars["cu.seatT"] = t
        let arrived = sim.paths.goTo(c, seatC, rule: .customer, arrive: 0.12)
        if arrived || t > 25 {
            let tableC = lv.tables[c.table].center
            c.pos = V3(seatC.x, c.pos.y, seatC.y)
            // long tables: face straight across the table (north side faces south and vice versa)
            c.yaw = lv.tables[c.table].width > 1 ? (seatC.y < tableC.y ? 0 : .pi) : yawOf(tableC - seatC)
            c.wish = .zero
            c.flags.insert([.sitting, .eating])
            if c.custType == .streamer { c.anim = .film; c.flags.insert(.filming) } else { c.anim = .eat }
            c.setCarry(.none, 0)
            c.ai = .eating
            if (c.vars["cu.eatSet"] ?? 0) == 0 || c.aiTimer <= 0 {
                c.aiTimer = Tune.eatTime * sim.world.rng.range(0.85, 1.15)
            }
            c.vars["cu.eatSet"] = 1
        }
    }

    static func stepEating(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        let lv = sim.level
        guard c.table >= 0, c.table < lv.tables.count, c.seat >= 0, c.seat < lv.tables[c.table].seats.count else {
            c.ai = .leave; c.vars["cu.leaveT"] = 0; c.flags.remove([.sitting, .eating, .filming])
            return
        }
        let seatC = lv.center(lv.tables[c.table].seats[c.seat])
        if simd_distance(c.pos2, seatC) > 0.5 {           // got bumped off the chair: walk back
            c.ai = .toSeat
            c.vars["cu.seatT"] = 0
            c.flags.remove([.sitting, .eating, .filming])
            return
        }
        c.wish = .zero
        c.aiTimer -= dt
        if w.rng.chance(Tune.spillChancePerCustomerSecond * 3 * dt) {
            let tableC = lv.tables[c.table].center
            let away = normOrZero(seatC - tableC)
            w.addMess(.spill, at: seatC + away * 0.6 + V2(0, 0.4))
        }
        if c.aiTimer <= 0 { finishEating(sim, c) }
    }

    static func finishEating(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        let t = c.table, s = c.seat
        if t >= 0 && t < w.tables.count {
            w.tables[t].dirty = true
            if c.custType != .dasher {
                let range = Tune.tipRange
                var tip = range.lowerBound + w.rng.int(range.count)
                if c.patience > 0.7 { tip += 2 }
                w.tables[t].tip += tip
            }
            if s >= 0 && s < w.tables[t].seats.count && w.tables[t].seats[s] == c.id { w.tables[t].seats[s] = 0 }
        }
        c.table = -1; c.seat = -1
        c.flags.remove([.sitting, .eating, .filming])
        c.anim = .none
        c.setCarry(.none, 0)
        c.vars["cu.eatSet"] = 0
        if c.custType == .dasher {
            c.ai = .dash                  // Chaos takes over
            c.aiTimer = 0
            c.trouble = true
        } else {
            c.ai = .leave
            c.vars["cu.leaveT"] = 0
            w.emit(.customerLeave, at: c.pos, a: c.id, value: 0)
        }
    }

    // MARK: Leaving

    static func stepLeave(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        let lv = sim.level
        c.anim = c.ai == .leaveAngry ? .rage : .none
        let t = (c.vars["cu.leaveT"] ?? 0) + dt
        c.vars["cu.leaveT"] = t
        var exit = lv.customerSpawns[0]
        var bestD = Float.greatestFiniteMagnitude
        for p in lv.customerSpawns {
            let d = simd_distance(p, c.pos2)
            if d < bestD { bestD = d; exit = p }
        }
        let arrived = sim.paths.goTo(c, exit, rule: .customer, arrive: 0.8, speedMul: c.ai == .leaveAngry ? 1.15 : 1)
        if (arrived && !lv.isInside(c.pos2)) || t > 45 { w.remove(c) }
    }
}
