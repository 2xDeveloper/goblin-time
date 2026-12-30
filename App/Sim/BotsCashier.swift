import Foundation
import simd

// Bots: the CASHIER. Takes orders, keeps the tray stocked, runs the drive-thru, collects cash, yells at chaos.

extension Bots {
    static func thinkCashier(_ sim: Simulation, _ c: Character) {
        let w = sim.world, L = sim.level
        let cap = w.carryCapacity(c)

        // MA'AM.: lots of angry people nearby, or a raging complainer close.
        if c.abilityCD <= 0 {
            var low = 0
            var rager = false
            for ch in w.characters where ch.kind == .customer && !ch.dead {
                let d = simd_distance(ch.pos2, c.pos2)
                let waiting = ch.ai == .queue || ch.ai == .ordering || ch.ai == .waitFood || ch.ai == .seekSeat
                if d <= 6, waiting, ch.patience < 0.35 { low += 1 }
                if d <= 4, ch.ai == .rage, ch.custType == .complainer || ch.custType == .driver { rager = true }
            }
            if low >= 3 || rager { press(c, .ability) }
        }

        // Hands full of something that isn't my job: put it down.
        if c.carryKind == .boba { if bobaStep(sim, c, cover: true) { return } }
        if c.isCarrying, c.carryKind != .pizza, c.carryKind != .box { press(c, .drop); return }

        // 1. The driver at the window loses patience and there are pizzas for the car: skip the registers and go to step 3.
        let driveOn = w.isUnlocked(.driveThru) && w.stations[L.window].unlocked
        let hasCarFood = c.carryKind == .box || (!c.isCarrying && pizzasAtBoxer(w) > 0)
        let carFirst = driveOn && hasCarFood && impatientCar(w) != nil && !claimedByOther(sim, c, .boxer, 0)
        if carFirst { claim(sim, c, .boxer, 0) }

        // 2. A customer at the front of a line and nobody taking the order: stand at that register.
        var bestReg = -1
        var bestPatience: Float = 9
        for (i, r) in L.registers.enumerated() where w.stations[r].unlocked && !carFirst {
            var front: Character? = nil
            for ch in w.characters where ch.kind == .customer && !ch.dead && ch.queueSpot == 0 && ch.register == i
                && (ch.ai == .queue || ch.ai == .ordering) && !ch.flags.contains(.waiting) { front = ch }
            guard let f = front else { continue }
            if w.staffAt(r).contains(where: { $0 !== c }) { continue }
            if claimedByOther(sim, c, .register, UInt32(i)) { continue }
            if f.patience < bestPatience { bestPatience = f.patience; bestReg = i }
        }
        if bestReg >= 0 {
            claim(sim, c, .register, UInt32(bestReg))
            go(c, standPos(sim, c, L.registers[bestReg]))
            return
        }

        // 3. Drive-thru hand-off: boxes in hand -> window; car waiting and boxes ready -> fetch them.
        let boxer = w.stations[L.boxer]
        // Boxes only get made while somebody stands at the box station, so a hand-off needs me there until the
        // car at the window has all its boxes in my hands (or the station has nothing left to make).
        let boxIn = w.dayValues[Kitchen.boxerInKey] ?? 0
        let atWindow = w.cars.first(where: { !$0.dead && $0.state == 2 && $0.got < $0.order })
        if c.carryKind == .box {
            if !driveOn { press(c, .drop); return }
            let need = atWindow.map { $0.order - $0.got } ?? 0
            if boxIn > 0, c.carryCount < min(need, cap), w.isAt(c, L.boxer) {
                go(c, standPos(sim, c, L.boxer))            // keep boxing: the next box is coming
            } else {
                go(c, standPos(sim, c, L.window))
            }
            return
        }
        if driveOn, !c.isCarrying, boxer.count > 0 || boxIn > 0, atWindow != nil {
            go(c, standPos(sim, c, L.boxer))
            return
        }

        // 4. Tray stocking (customers take their pizza from the tray) and drive-thru boxing.
        let tray = w.stations[L.tray], shelf = w.stations[L.shelf]
        var otherCashierPizza = 0                        // a teammate cashier is already bringing these to the tray
        for o in w.staffMembers where o !== c && o.role == .cashier && o.carryKind == .pizza { otherCashierPizza += o.carryCount }
        let trayNeed = tray.count < Tune.trayCap ? max(0, foodDemand(w) - tray.count - otherCashierPizza) : 0
        let carNeed = driveOn ? max(0, min(carDemand(w), 4) - boxer.count) : 0
        if c.carryKind == .pizza {
            let toTray = trayNeed > 0 || carNeed == 0
            let want = toTray ? min(cap, max(1, trayNeed)) : min(cap, max(1, carNeed))
            if c.carryCount < want, shelf.count > 0, w.isAt(c, L.shelf) {
                go(c, standPos(sim, c, L.shelf))              // still grabbing more
            } else if toTray {
                go(c, standPos(sim, c, tray.count < Tune.trayCap ? L.tray : L.shelf))
            } else {
                go(c, standPos(sim, c, L.boxer))
            }
            return
        }
        if shelf.count > 0, trayNeed > 0 || carNeed > 0,
           !(claimedByOther(sim, c, .shelf, 0) && trayNeed <= cap && carNeed <= cap) {      // one cashier is enough for a small need
            claim(sim, c, .shelf, 0)
            go(c, standPos(sim, c, L.shelf))
            return
        }

        // 5. Boba: with no barista on the payroll the cashier keeps the boba counter stocked when nothing else is urgent.
        if !hasBarista(w), bobaStep(sim, c, cover: true) { return }

        // 6. Cash piles when nothing is urgent.
        var cashStation = -1
        var cashBest = 0
        var piles = L.cashPiles
        piles.append(L.windowCash)
        for p in piles {
            let s = w.stations[p]
            guard s.unlocked else { continue }
            let here = w.isAt(c, p, radius: 0.6)
            guard s.cash > 40 || (here && s.cash > 0) else { continue }
            if claimedByOther(sim, c, .cash, UInt32(p)) { continue }
            if s.cash > cashBest { cashBest = s.cash; cashStation = p }
        }
        if cashStation >= 0 {
            claim(sim, c, .cash, UInt32(cashStation))
            go(c, standPos(sim, c, cashStation))
            return
        }

        // 7. Idle at the busier register (a register a teammate already stands at or has claimed counts as taken).
        var idleReg = 0
        var bestScore = -Float.greatestFiniteMagnitude
        var allTaken = true
        for (i, r) in L.registers.enumerated() where w.stations[r].unlocked {
            var n = 0
            for ch in w.characters where ch.kind == .customer && !ch.dead && ch.register == i && (ch.ai == .queue || ch.ai == .ordering) { n += 1 }
            let taken = w.staffAt(r).contains { $0 !== c } || claimedByOther(sim, c, .register, UInt32(i))
            if !taken { allTaken = false }
            let sc = Float(n) - (taken ? 100 : 0)
            if sc > bestScore { bestScore = sc; idleReg = i }
        }
        let regStand = standPos(sim, c, L.registers[idleReg])
        if allTaken && !w.isAt(c, L.registers[idleReg]) {
            // Every register has a cashier: wait just behind the counter instead of piling onto the same spot.
            let side: Float = c.id % 2 == 0 ? 1.5 : -1.5
            let p = regStand + V2(side, -1.2)
            if L.walkable(L.cell(at: p), rule: .anywhere), L.zone(at: p) == .kitchen {
                go(c, p)
                return
            }
        }
        claim(sim, c, .register, UInt32(idleReg))
        go(c, regStand)
    }
}
