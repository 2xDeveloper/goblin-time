import Foundation
import simd

// Bots: the COOK. Keeps ovens full, nothing burning, pizzas moving to the shelf / tray / boxer.

extension Bots {
    static func thinkCook(_ sim: Simulation, _ c: Character) {
        let w = sim.world, L = sim.level
        let cap = w.carryCapacity(c)

        // LET HIM COOK when it's getting busy.
        if c.carryKind != .extinguisher, c.abilityCD <= 0, c.turboTime <= 0, customersWaiting(w) >= 2 {
            var busy = c.isCarrying
            if !busy { for o in L.ovens where w.stations[o].slots.contains(where: { $0.state != 0 }) { busy = true } }
            if busy { press(c, .ability) }
        }

        // ---- Fire: grab the extinguisher and spray.
        var nearest: FireCell? = nil
        var nd = Float.greatestFiniteMagnitude
        for f in w.fires {
            let d = simd_distance(c.pos2, L.center(GridPos(f.x, f.z)))
            if d < nd { nd = d; nearest = f }
        }
        let extTaken = w.staffMembers.contains { $0 !== c && $0.carryKind == .extinguisher } || claimedByOther(sim, c, .extinguisher, 0)
        if let f = nearest, c.carryKind == .extinguisher || !extTaken {
            let fp = L.center(GridPos(f.x, f.z))
            if c.carryKind == .extinguisher {
                go(c, fp, arrive: 1.6, face: fp)
                if nd < Tune.sprayRange - 0.4, simd_dot(normOrZero(fp - c.pos2), c.facing) > 0.8 { press(c, .ability) }
                c.vars["bot.fast"] = 1
                return
            }
            if !c.isCarrying {
                claim(sim, c, .extinguisher, 0, secs: 3)
                go(c, standPos(sim, c, L.extinguisherMount))
                return
            }
            if w.fires.contains(where: { $0.age > 4 }) { press(c, .drop); return }   // fire is winning: drop the load
        } else if nearest?.x == nil, c.carryKind == .extinguisher {
            // Fire's out: give the extinguisher back (set it down at the mount) and step away so it isn't re-grabbed.
            let sp = standPos(sim, c, L.extinguisherMount)
            if simd_distance(c.pos2, sp) < 0.6 {
                press(c, .drop)
                go(c, sp + V2(0, 2.6), arrive: 0.3)
                c.vars["bot.lock"] = 1.5
            } else {
                go(c, sp)
            }
            return
        }

        // ---- Look at the ovens.
        var free = 0, baking = 0
        var doneExists = false, burntExists = false
        var pickOven = -1
        var pickScore = -Float.greatestFiniteMagnitude
        let canTakeBurnt = !c.isCarrying
        let canTakeDone = (!c.isCarrying || c.carryKind == .pizza) && c.carryCount < cap
        var ovens: [Int] = []
        for o in L.ovens {
            let s = w.stations[o]
            guard s.unlocked, !s.onFire else { continue }
            ovens.append(o)
            var score: Float = 0
            var hot = false
            for slot in s.slots {
                switch slot.state {
                case 0: free += 1
                case 1: baking += 1
                case 2:
                    doneExists = true
                    if slot.t > 3 { hot = true }
                    if canTakeDone { score = max(score, 1 + slot.t / Tune.burnAfter) }
                case 3:
                    burntExists = true
                    hot = true
                    if canTakeBurnt { score = max(score, 2 + slot.t / Tune.fireAfter) }
                default: break
                }
            }
            // Another cook already has this oven: leave it to them unless it's about to burn.
            let taken = claimedByOther(sim, c, .oven, UInt32(o))
            if taken && !hot { score = 0 }
            if score > 0 {
                let sc = score * 10 - simd_distance(c.pos2, L.standPos(o)) * 0.3 - (taken ? 12 : 0)
                if sc > pickScore { pickScore = sc; pickOven = o }
            }
        }
        let urgent = burntExists || ovens.contains { o in w.stations[o].slots.contains { $0.state == 2 && $0.t > 3 } }
        let waitingFood = customersWaiting(w)

        // ---- Carrying burnt: dump it.
        if c.carryKind == .burnt {
            go(c, standPos(sim, c, L.kitchenBin))
            return
        }

        // ---- Carrying pizzas: collect more if an oven is done nearby, otherwise deliver.
        if c.carryKind == .pizza {
            let tray = w.stations[L.tray]
            let starved = tray.count == 0 && waitingFood > 0
            if !(starved && c.carryCount >= 2), c.carryCount < cap, pickOven >= 0 {
                claim(sim, c, .oven, UInt32(pickOven))
                go(c, standPos(sim, c, pickOven))
                return
            }
            deliver(sim, c)
            return
        }

        // ---- Carrying dough: put it in the ovens.
        if c.carryKind == .dough {
            let want = urgent ? 1 : min(cap, max(free, 1))
            if free > 0 {
                if c.carryCount >= want {
                    let o = bestLoadOven(sim, c, ovens, carry: c.carryCount)
                    claim(sim, c, .oven, UInt32(o))
                    go(c, standPos(sim, c, o))
                } else {
                    goPrep(sim, c, ovens)
                }
                return
            }
            // No free slot but pizzas are cooked / burning and my hands are blocked: put the extra dough down.
            if doneExists || burntExists {
                press(c, .drop)
                return
            }
            go(c, idleSpot(sim, c, ovens))
            return
        }

        // ---- Took boxes at the box station: hand them to the car at the window.
        if c.carryKind == .box, w.cars.contains(where: { !$0.dead && $0.state == 2 && $0.got < $0.order }) {
            go(c, standPos(sim, c, L.window))
            return
        }

        // ---- Empty-handed (or holding something odd).
        if c.isCarrying { press(c, .drop); return }
        if pickOven >= 0 {
            claim(sim, c, .oven, UInt32(pickOven))
            go(c, standPos(sim, c, pickOven))
            return
        }
        if free > 0 && needDough(w, baking: baking) {
            goPrep(sim, c, ovens)
            return
        }
        go(c, idleSpot(sim, c, ovens))
    }

    // MARK: Cook helpers

    /// Do we want more pizzas in the pipeline? Stock (shelf + tray + baking + carried) vs. what's coming.
    private static func needDough(_ w: World, baking: Int) -> Bool {
        let L = w.level
        let shelf = w.stations[L.shelf], tray = w.stations[L.tray]
        var inOven = 0
        for o in L.ovens { for s in w.stations[o].slots where s.state == 1 || s.state == 2 { inOven += 1 } }
        let stock = shelf.count + tray.count + inOven + carriedPizzas(w) + carried(w, .dough)
        let demand = foodDemand(w) + 2 * customersInLine(w) + carDemand(w)
        return stock < demand + 6 && shelf.count < Tune.shelfCap - 3
    }

    /// Make dough at the prep table, unless another cook is already working it (then wait by an oven instead).
    private static func goPrep(_ sim: Simulation, _ c: Character, _ ovens: [Int]) {
        let L = sim.level
        let other = sim.world.staffAt(L.prep).contains { $0 !== c } || claimedByOther(sim, c, .prep, 0)
        if other && !sim.world.isAt(c, L.prep) {
            go(c, idleSpot(sim, c, ovens))
            return
        }
        claim(sim, c, .prep, 0)
        go(c, standPos(sim, c, L.prep))
        c.vars["bot.fast"] = 1
    }

    /// Oven that can take the most of my dough (and is close).
    private static func bestLoadOven(_ sim: Simulation, _ c: Character, _ ovens: [Int], carry: Int) -> Int {
        var best = ovens.first ?? sim.level.ovens[0]
        var bs = -Float.greatestFiniteMagnitude
        for o in ovens {
            let free = sim.world.stations[o].slots.filter { $0.state == 0 }.count
            guard free > 0 else { continue }
            var s = Float(min(free, carry)) * 2 - simd_distance(c.pos2, sim.level.standPos(o)) * 0.15
            if claimedByOther(sim, c, .oven, UInt32(o)) { s -= 2.5 }
            if s > bs { bs = s; best = o }
        }
        return best
    }

    /// Where to wait with nothing to do: at the oven that finishes next (empty hands pick up the pizza by themselves).
    private static func idleSpot(_ sim: Simulation, _ c: Character, _ ovens: [Int]) -> V2 {
        var best = -1
        var bt = Float.greatestFiniteMagnitude
        for o in ovens {
            for s in sim.world.stations[o].slots where s.state == 1 {
                let left = Tune.bakeTime - s.t
                if left < bt { bt = left; best = o }
            }
        }
        if best < 0 { best = ovens.first ?? sim.level.ovens[0] }
        let sp = standPos(sim, c, best)
        // Somebody else already waits on that spot (2-3 cooks): wait beside it instead of pushing.
        let w = sim.world, L = sim.level
        func taken(_ p: V2) -> Bool { w.staffMembers.contains { $0 !== c && simd_distance($0.pos2, p) < 0.9 } }
        if taken(sp) {
            for off in [V2(1.2, 0.7), V2(-1.2, 0.7), V2(0, 1.6), V2(2.2, 0.7), V2(-2.2, 0.7)] {
                let p = sp + off
                if L.walkable(L.cell(at: p), rule: .anywhere), L.zone(at: p) == .kitchen, !taken(p) { return p }
            }
        }
        return sp
    }

    /// Carrying pizzas: boxer if a driver loses patience, tray if customers are starving, boxer for other cars, else the shelf.
    private static func deliver(_ sim: Simulation, _ c: Character) {
        let w = sim.world, L = sim.level
        let tray = w.stations[L.tray], shelf = w.stations[L.shelf], boxer = w.stations[L.boxer]
        let trayOK = tray.count < Tune.trayCap
        let driveOn = boxer.unlocked && w.stations[L.window].unlocked
        if driveOn, let car = impatientCar(w), pizzasAtBoxer(w) + carried(w, .box) < car.order - car.got {
            go(c, standPos(sim, c, L.boxer)); return
        }
        if trayOK, tray.count == 0, customersWaiting(w) > 0 {
            go(c, standPos(sim, c, L.tray)); return
        }
        if driveOn, carDemand(w) > boxer.count {
            go(c, standPos(sim, c, L.boxer)); return
        }
        if shelf.count < Tune.shelfCap - 1 {
            go(c, standPos(sim, c, L.shelf)); return
        }
        go(c, standPos(sim, c, trayOK ? L.tray : L.shelf))
    }
}
