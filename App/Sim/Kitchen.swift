import Foundation
import simd

// Station logic + staff auto-interactions with stations
// (prep, ovens, shelf, tray, register manning, cash piles, boxer, window manning, kitchen bin, extinguisher mount).
//
// Everything is automatic: stand on a stand spot and items move one at a time every Tune.transferInterval.
// Scratch state: c.vars["kitchen.lock"] (station index + 1 the character just dropped at; can't take from it until
// they step > 1.3 m away), c.vars["kitchen.working"], world.dayValues["boxer.in"], world.dayValues["kitchen.cook.S.I"].

enum Kitchen {
    static let lockKey = "kitchen.lock"
    static let workKey = "kitchen.working"
    static let boxerInKey = "boxer.in"
    static let lockDistance: Float = 1.3
    static let extinguisherReturnTime: Float = 6
    static let boxerInputCap: Float = 24
    /// Who loaded oven slot I of station S (player slot), so turbo and burnt stats go to the right cook.
    static let cookKeys: [[String]] = (0..<40).map { s in (0..<8).map { "kitchen.cook.\(s).\($0)" } }

    static func cookKey(_ station: Int, _ slot: Int) -> String {
        if station >= 0 && station < cookKeys.count && slot >= 0 && slot < 8 { return cookKeys[station][slot] }
        return "kitchen.cook.\(station).\(slot)"
    }

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        switch w.phase {
        case .lobby, .results, .gameOver: return
        default: break
        }
        ensureSetup(w)
        let staff = w.staffMembers
        updateManned(w, staff)
        tickOvens(w, dt: dt)
        for c in staff { interact(sim, c, dt: dt) }
        extinguisherUpkeep(w, dt: dt)
    }

    // MARK: Setup

    /// Stack kinds + extinguisher on the wall. Safe to call every tick.
    static func ensureSetup(_ w: World) {
        let l = w.level
        if w.stations[l.shelf].stackKind == .none { w.stations[l.shelf].stackKind = .pizza }
        if w.stations[l.tray].stackKind == .none { w.stations[l.tray].stackKind = .pizza }
        if w.stations[l.boxer].stackKind == .none { w.stations[l.boxer].stackKind = .box }
        if w.stations[l.bobaCounter].stackKind == .none { w.stations[l.bobaCounter].stackKind = .boba }
    }

    /// Fresh stations for a new run (called by Economy.beginGame after resetStations()).
    static func initStations(_ w: World) {
        ensureSetup(w)
        w.stations[w.level.extinguisherMount].count = 1
        w.stations[w.level.extinguisherMount].timer = 0
    }

    // MARK: Manned flags

    static func updateManned(_ w: World, _ staff: [Character]) {
        for st in w.stations {
            var best: Character? = nil
            var bestD = Float.greatestFiniteMagnitude
            for c in staff where c.mode == .normal && !c.dead {
                for s in st.def.stands {
                    let d = simd_distance(w.level.center(s), c.pos2)
                    if d <= 0.75 && d < bestD { bestD = d; best = c }
                }
            }
            st.manned = best != nil
            st.mannedBy = best?.id ?? 0
            if !st.manned && (st.def.kind == .prep || st.def.kind == .bobaMachine) { st.progress = 0 }
            if st.def.kind == .boxer && (!st.manned || (w.dayValues[boxerInKey] ?? 0) <= 0) { st.progress = 0 }
        }
    }

    // MARK: Oven timers

    static func tickOvens(_ w: World, dt: Float) {
        let bake = Tune.bakeTime * (1 - Tune.ovenSpeedPerLevel * Float(w.level(.ovenSpeed)))
        for st in w.stations where st.def.kind == .oven && st.unlocked && !st.onFire {
            let at = V3(xz: st.def.center)
            for i in st.slots.indices {
                switch st.slots[i].state {
                case 1:
                    var cookSlot = -1
                    var mul: Float = 1
                    if let v = w.dayValues[cookKey(st.index, i)] {
                        cookSlot = Int(v)
                        if cookSlot >= 0, let cook = w.staff(slot: cookSlot), cook.turboTime > 0 { mul = 2 }
                    }
                    st.slots[i].t += dt * mul
                    if st.slots[i].t >= bake {
                        st.slots[i].state = 2; st.slots[i].t = 0
                        w.emit(.ovenDone, at: at, a: cookSlot >= 0 ? (w.staff(slot: cookSlot)?.id ?? 0) : 0)
                    }
                case 2:
                    st.slots[i].t += dt
                    if st.slots[i].t >= Tune.burnAfter {
                        st.slots[i].state = 3; st.slots[i].t = 0
                        var cookID: EntityID = 0
                        if let v = w.dayValues[cookKey(st.index, i)], v >= 0, let cook = w.staff(slot: Int(v)) {
                            cookID = cook.id
                            w.stat(cook.slot) { $0.burnt += 1 }
                        }
                        w.emit(.ovenBurnt, at: at, a: cookID)
                        w.popup(Lines.pick(Lines.burnt, &w.rng), at: at, style: .bad)
                    }
                case 3:
                    st.slots[i].t += dt
                    if st.slots[i].t >= Tune.fireAfter && !st.onFire {
                        st.onFire = true
                        let g = st.def.stands.first ?? st.def.cells.first ?? GridPos(0, 0)
                        w.fires.append(FireCell(x: g.x, z: g.z))
                        w.emit(.fireStart, at: V3(xz: w.level.center(g)))
                        w.banner(Lines.pick(Lines.fire, &w.rng))
                    }
                default:
                    break
                }
                if st.onFire { break }
            }
        }
    }

    // MARK: Staff interactions

    private static func stopWork(_ c: Character) {
        if (c.vars[workKey] ?? 0) == 1 {
            c.vars[workKey] = 0
            if c.anim == .work { c.anim = .none }
            c.work = 0
        }
    }

    static func interact(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        c.transferTimer = min(c.transferTimer + dt, 1)
        guard c.canAct, c.holding == 0, c.heldBy == 0 else { stopWork(c); return }

        // Lock: after dropping at a station you can't take from it until you step away.
        if let lk = c.vars[lockKey], lk != 0 {
            let si = Int(abs(lk)) - 1
            if si < 0 || si >= w.stations.count {
                c.vars[lockKey] = nil
            } else if w.stations[si].def.stands.allSatisfy({ simd_distance(w.level.center($0), c.pos2) > lockDistance }) {
                c.vars[lockKey] = nil
            }
        }
        // Positive lock = dropped here (can't take back); negative = took from here (can't drop back).
        let lockV = Int(c.vars[lockKey] ?? 0)
        let noTakeAt = lockV > 0 ? lockV - 1 : -1
        let noDropAt = lockV < 0 ? -lockV - 1 : -1

        var working = false
        var did = false
        let cap = w.carryCapacity(c)

        for st in w.stations where st.unlocked && w.isAt(c, st.index) {
            let at = V3(xz: st.def.center)
            let ready = !did && c.transferTimer >= Tune.transferInterval
            switch st.def.kind {
            case .prep:
                // Only make as much dough as the ovens can take right now: a hand full of leftover dough blocks
                // picking the finished pizzas up (one kind at a time) and they burn.
                if (c.carryKind == .none || c.carryKind == .dough) && c.carryCount < min(cap, freeOvenSlots(w)) && st.mannedBy == c.id {
                    working = true
                    st.progress += dt / Tune.doughTime * w.workSpeed(c)
                    if st.progress >= 1 {
                        st.progress -= 1
                        c.setCarry(.dough, c.carryCount + 1)
                        w.emit(.prepDone, at: c.pos, a: c.id)
                        if c.carryCount >= cap { st.progress = 0 }
                    }
                    c.work = min(st.progress, 1)
                }

            case .oven:
                guard !st.onFire, ready else { break }
                if c.carryKind == .dough, c.carryCount > 0, let si = st.slots.firstIndex(where: { $0.state == 0 }) {
                    st.slots[si] = OvenSlot(state: 1, t: 0)
                    w.dayValues[cookKey(st.index, si)] = Float(c.slot)
                    c.setCarry(.dough, c.carryCount - 1)
                    w.emit(.ovenIn, at: at, a: c.id)
                    did = true
                } else if (c.carryKind == .none || c.carryKind == .pizza), c.carryCount < cap,
                          let si = st.slots.firstIndex(where: { $0.state == 2 }) {
                    st.slots[si] = OvenSlot()
                    c.setCarry(.pizza, c.carryCount + 1)
                    w.stat(c.slot) { $0.pizzasMade += 1 }
                    w.emit(.pickup, at: at, a: c.id)
                    did = true
                } else if (c.carryKind == .none || c.carryKind == .burnt), c.carryCount < cap,
                          let si = st.slots.firstIndex(where: { $0.state == 3 }) {
                    st.slots[si] = OvenSlot()
                    c.setCarry(.burnt, c.carryCount + 1)
                    w.emit(.pickup, at: at, a: c.id)
                    did = true
                } else if c.carryKind == .dough, c.carryCount > 0, freeOvenSlots(w) == 0,
                          st.slots.contains(where: { $0.state == 2 || $0.state == 3 }) {
                    // Dough in hand, every slot taken, a pizza waiting: set the dough down so the pizza can be taken
                    // (otherwise it burns and starts a fire).
                    Combat.drop(sim, c)
                    did = true
                }

            case .shelf:
                guard ready else { break }
                if c.carryKind == .pizza, c.carryCount > 0, noDropAt != st.index {
                    if st.count < Tune.shelfCap {
                        st.count += 1
                        st.stackKind = .pizza
                        c.setCarry(.pizza, c.carryCount - 1)
                        c.vars[lockKey] = Float(st.index + 1)
                        w.emit(.drop, at: at, a: c.id)
                        did = true
                    }
                } else if (c.carryKind == .none || c.carryKind == .pizza), c.carryCount < cap, st.count > 0, noTakeAt != st.index {
                    st.count -= 1
                    c.setCarry(.pizza, c.carryCount + 1)
                    c.vars[lockKey] = -Float(st.index + 1)
                    w.emit(.pickup, at: at, a: c.id)
                    did = true
                }

            case .tray:
                guard ready else { break }
                if c.carryKind == .pizza, c.carryCount > 0, st.count < Tune.trayCap {
                    st.count += 1
                    st.stackKind = .pizza
                    c.setCarry(.pizza, c.carryCount - 1)
                    w.stat(c.slot) { $0.pizzasDelivered += 1 }
                    w.emit(.drop, at: at, a: c.id)
                    did = true
                }

            case .boxer:
                let inp = w.dayValues[boxerInKey] ?? 0
                if ready {
                    if c.carryKind == .pizza, c.carryCount > 0, inp < boxerInputCap {
                        w.dayValues[boxerInKey] = inp + 1
                        c.setCarry(.pizza, c.carryCount - 1)
                        w.stat(c.slot) { $0.pizzasDelivered += 1 }
                        w.emit(.drop, at: at, a: c.id)
                        did = true
                    } else if (c.carryKind == .none || c.carryKind == .box), c.carryCount < cap, st.count > 0 {
                        st.count -= 1
                        c.setCarry(.box, c.carryCount + 1)
                        w.emit(.pickup, at: at, a: c.id)
                        did = true
                    }
                }
                if st.mannedBy == c.id, (w.dayValues[boxerInKey] ?? 0) > 0, st.count < Tune.boxCap {
                    working = true
                    st.progress += dt / Tune.boxTime * w.workSpeed(c)
                    if st.progress >= 1 {
                        st.progress = 0
                        w.dayValues[boxerInKey] = max(0, (w.dayValues[boxerInKey] ?? 0) - 1)
                        st.count += 1
                        st.stackKind = .box
                    }
                    c.work = min(st.progress, 1)
                }

            case .bobaMachine:
                // Boba Bar: whoever stands at the machine (empty hands or already holding cups) brews one cup at a time.
                if (c.carryKind == .none || c.carryKind == .boba) && c.carryCount < cap && st.mannedBy == c.id {
                    working = true
                    st.progress += dt / Tune.bobaTime * w.workSpeed(c)
                    if st.progress >= 1 {
                        st.progress -= 1
                        c.setCarry(.boba, c.carryCount + 1)
                        w.emit(.bobaDone, at: at, a: c.id)
                        if c.carryCount >= cap { st.progress = 0 }
                    }
                    c.work = min(st.progress, 1)
                }

            case .bobaCounter:
                // Staff only drop cups here; customers take them from the Party Room side.
                guard ready else { break }
                if c.carryKind == .boba, c.carryCount > 0, st.count < Tune.bobaCounterCap {
                    st.count += 1
                    st.stackKind = .boba
                    c.setCarry(.boba, c.carryCount - 1)
                    c.vars[lockKey] = Float(st.index + 1)
                    w.emit(.drop, at: at, a: c.id)
                    did = true
                }

            case .cashPile, .windowCash:
                guard ready, st.cash > 0 else { break }
                let chunk = min(st.cash, max(3, st.cash / 4))
                st.cash -= chunk
                w.addMoney(chunk, at: V3(xz: st.def.center, y: 1), by: c.slot)
                did = true

            case .kitchenBin:
                guard ready else { break }
                if (c.carryKind == .burnt || c.carryKind == .trash), c.carryCount > 0 {
                    c.setCarry(c.carryKind, c.carryCount - 1)
                    w.emit(.trashDump, at: at, a: c.id)
                    did = true
                }

            case .extinguisherMount:
                guard ready else { break }
                if st.count > 0, c.isCarrying, c.carryKind != .extinguisher, !w.fires.isEmpty {
                    Combat.drop(sim, c)      // fire: free the hands first
                    did = true
                } else if st.count > 0, c.carryKind == .none {
                    st.count = 0
                    c.setCarry(.extinguisher, 1)
                    w.emit(.pickup, at: at, a: c.id)
                    did = true
                }

            default:
                break   // window, register: only the manned flag
            }
        }

        if did { c.transferTimer = 0 }
        if working {
            c.anim = .work
            c.vars[workKey] = 1
        } else {
            stopWork(c)
        }
    }

    /// Empty oven slots across the ovens that are bought and not on fire.
    static func freeOvenSlots(_ w: World) -> Int {
        var n = 0
        for o in w.level.ovens {
            let st = w.stations[o]
            guard st.unlocked, !st.onFire else { continue }
            for s in st.slots where s.state == 0 { n += 1 }
        }
        return n
    }

    // MARK: Extinguisher

    static func extinguisherUpkeep(_ w: World, dt: Float) {
        let mount = w.stations[w.level.extinguisherMount]
        guard mount.count == 0 else { mount.timer = 0; return }
        // One that has lain on the floor a while (thrown somewhere odd, dropped and forgotten) goes back on the wall.
        for it in w.items where !it.dead && it.kind == .extinguisher && it.resting && it.age > 20 { it.dead = true }
        let exists = w.characters.contains { !$0.dead && $0.carryKind == .extinguisher && $0.carryCount > 0 }
            || w.items.contains { !$0.dead && $0.kind == .extinguisher }
        if exists {
            mount.timer = 0
        } else {
            mount.timer += dt
            if mount.timer >= extinguisherReturnTime { mount.count = 1; mount.timer = 0 }
        }
    }
}
