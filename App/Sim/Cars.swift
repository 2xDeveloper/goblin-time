import Foundation
import simd

// Drive-thru cars: arrive, queue, order, get boxes at the window, pay, leave (or rage).
// Cars drive north (-z) along the lane. Stop 0 is the window.

enum Cars {
    static let maxCars = 4
    static let gap: Float = 4.6
    static let boxInterval: Float = 0.35

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        let lv = sim.level

        // Spawning
        if w.isUnlocked(.driveThru) && w.phase == .shift {
            w.carTimer -= dt
            if w.carTimer <= 0 {
                w.carTimer = Tune.carInterval(day: w.day) * w.rng.range(0.8, 1.2)
                let active = w.cars.filter { !$0.dead && $0.state < 3 }.count
                let tailClear = !w.cars.contains { !$0.dead && $0.pos.z > lv.carSpawnZ - gap }
                if active < maxCars && tailClear {
                    let car = Car(id: w.newID(), pos: V3(lv.laneX, 0, lv.carSpawnZ), color: UInt8(w.rng.int(6)))
                    w.cars.append(car)
                    w.emit(.carArrive, at: car.pos, value: Int32(car.id))
                }
            }
        }
        if w.cars.isEmpty { return }

        // Waiting cars in lane order (front first).
        let waiting = w.cars.filter { !$0.dead && $0.state < 3 }.sorted { $0.pos.z < $1.pos.z }
        for (k, car) in waiting.enumerated() {
            driveIn(sim, car, index: k, ahead: k > 0 ? waiting[k - 1] : nil, dt: dt)
        }
        for car in w.cars where !car.dead {
            if car.state == 2 { serve(sim, car, dt: dt) }
            else if car.state >= 3 { leaving(sim, car, dt: dt) }
        }
        hitPeople(sim, dt: dt)
    }

    private static func driveIn(_ sim: Simulation, _ car: Car, index k: Int, ahead: Car?, dt: Float) {
        let lv = sim.level
        let stop = lv.carStops[min(k, lv.carStops.count - 1)]
        var target = stop
        if let a = ahead { target = max(target, a.pos.z + gap) }
        let before = car.pos.z
        if car.pos.z > target { car.pos.z = max(target, car.pos.z - Tune.carSpeed * dt) }
        car.pos.x = lv.laneX
        car.yaw = .pi
        car.speed = (before - car.pos.z) / max(dt, 1e-4)
        let atTarget = abs(car.pos.z - target) < 0.05
        if k == 0 && atTarget && abs(target - lv.carStops[0]) < 0.05 {
            if car.state != 2 {
                car.state = 2
                car.order = Tune.carOrderRange.lowerBound + sim.world.rng.int(Tune.carOrderRange.count)
                car.got = 0
                car.patience = 1
                car.honkTimer = 0
                car.honk = false
                sim.world.dayValues[key(car)] = 0
            }
        } else if atTarget {
            car.state = 1
        } else {
            car.state = 0
        }
    }

    private static func key(_ car: Car) -> String { "car.\(car.id).xfer" }

    private static func serve(_ sim: Simulation, _ car: Car, dt: Float) {
        let w = sim.world
        let lv = sim.level
        car.speed = 0
        car.patience = max(0, car.patience - dt / Tune.carPatience)

        // Boxes from staff at the window.
        let xk = key(car)
        let xfer = (w.dayValues[xk] ?? 0) - dt
        w.dayValues[xk] = xfer
        if car.got < car.order && xfer <= 0 {
            if let s = w.staffAt(lv.window).first(where: { $0.carryKind == .box && $0.carryCount > 0 }) {
                s.setCarry(.box, s.carryCount - 1)
                car.got += 1
                w.dayValues[xk] = boxInterval
                w.stat(s.slot) { $0.pizzasDelivered += 1 }
                w.emit(.drop, at: car.pos, a: s.id)
            }
        }

        let windowPos = V3(xz: lv.stations[lv.window].center)
        if car.got >= car.order {
            let amount = car.order * w.pizzaPrice + 2
            w.stations[lv.windowCash].cash += amount
            w.emit(.sale, at: windowPos, value: Int32(amount))
            w.popup("+$\(amount)", at: windowPos, style: .money)
            w.servedToday += 1
            w.changeRep(Tune.happyRep)
            car.state = 3
            car.honk = false
            w.dayValues[xk] = nil
            return
        }

        // Honking
        if car.patience < 0.4 {
            car.honkTimer -= dt
            if car.honkTimer <= 0 {
                car.honkTimer = 3
                car.honk = true
                w.emit(.carHonk, at: car.pos)
                w.popup("HONK", at: car.pos, style: .bad)
            }
            if car.honkTimer < 2.6 { car.honk = false }
        }

        if car.patience <= 0 {
            car.state = 4
            car.honk = false
            w.dayValues[xk] = nil
            w.changeRep(-6)
            w.lostToday += 1
            w.emit(.carLeave, at: car.pos, value: 1)
            if w.rng.chance(0.35) {
                let d = Customers.spawn(sim, type: .driver)
                if let d = d {
                    d.pos = V3(lv.laneX - 1.2, 0, car.pos.z)
                    d.lastPos = d.pos
                    d.ai = .rage
                    d.trouble = true
                    d.flags.insert(.angry)
                    d.anim = .rage
                    d.patience = 0
                    w.emit(.complainerRage, at: d.pos, a: d.id)
                    w.bubble(d, Lines.pick(Lines.complainer, &w.rng), force: true)
                    w.voice(d, mood: 2)
                }
            }
        }
    }

    private static func leaving(_ sim: Simulation, _ car: Car, dt: Float) {
        let lv = sim.level
        let before = car.pos.z
        car.pos.z -= Tune.carSpeed * (car.state == 4 ? 1.25 : 1) * dt
        car.speed = (before - car.pos.z) / max(dt, 1e-4)
        if car.pos.z <= lv.carExitZ {
            if car.state == 3 { sim.world.emit(.carLeave, at: car.pos, value: 0) }
            car.dead = true
        }
    }

    /// Moving cars launch anyone in their footprint.
    private static func hitPeople(_ sim: Simulation, dt: Float) {
        let w = sim.world
        for car in w.cars where !car.dead && car.speed > 1 {
            for c in w.characters where !c.dead && c.mode != .held && c.mode != .flying {
                let dx = c.pos.x - car.pos.x
                let dz = c.pos.z - car.pos.z
                guard abs(dx) <= 1.0, abs(dz) <= 1.9 else { continue }
                if w.time - Double(c.vars["car.hitT"] ?? -10) < 1.5 { continue }
                c.vars["car.hitT"] = Float(w.time)
                let side: Float = dx >= 0 ? 1 : -1
                let fwd = dirOf(yaw: car.yaw) * 3
                Combat.launch(sim, c, vel: V3(side * 4 + fwd.x, 6, fwd.y), by: 0)
                w.emit(.carHit, at: c.pos, a: c.id)
                w.popup("-1000 AURA", at: c.pos, style: .aura)
            }
        }
    }
}
