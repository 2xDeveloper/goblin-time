import Foundation
import simd

// Spawning (types by day), walking in, queues, ordering, getting pizza from the tray,
// paying, seating, eating, tips, leaving, patience. Hands troublemakers to Chaos via AI states.
// Flow helpers (queue, seating, leaving) live in CustomersFlow.swift.

enum Customers {
    static let lineMax = 7

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        if w.phase == .shift { spawnTick(sim, dt: dt) }
        validateSeats(sim)
        var counts = compactQueues(sim)
        for c in w.characters where c.kind == .customer && !c.dead {
            step(sim, c, dt: dt, counts: &counts)
        }
    }

    // MARK: Spawning

    static func spawnTick(_ sim: Simulation, dt: Float) {
        let w = sim.world
        var rate: Float = w.goblinTime > 0 ? 0.5 : 1      // goblin time: half as many customers
        if w.isUnlocked(.partyRoom) { rate *= 1.15 }        // a bigger shop draws a bigger crowd
        w.spawnTimer -= dt * rate
        guard w.spawnTimer <= 0 else { return }
        w.spawnTimer = Tune.spawnInterval(day: w.day) * w.rng.range(0.7, 1.3)
        if w.customers.count >= maxCustomers(w) { return }
        spawn(sim, type: rollType(w))
    }

    /// Soft cap on customers in the shop; the Party Room makes room for more.
    static func maxCustomers(_ w: World) -> Int {
        Tune.maxCustomers(day: w.day) + (w.isUnlocked(.partyRoom) ? Tune.partyRoomCustomers : 0)
    }

    static func rollType(_ w: World) -> CustomerType {
        let chances = Tune.troubleChances(day: w.day)
        var r = w.rng.float()
        for t in CustomerType.allCases {
            guard let p = chances[t], p > 0 else { continue }
            if r < p { return t }
            r -= p
        }
        return .normal
    }

    /// Spawns one customer of `type` at a street spawn point and starts it walking in. Returns nil if full.
    @discardableResult
    static func spawn(_ sim: Simulation, type: CustomerType) -> Character? {
        let w = sim.world
        if w.customers.count >= maxCustomers(w) + 10 { return nil }   // hard cap (debug spawns may exceed the soft one)
        let base = w.rng.pick(sim.level.customerSpawns)
        let jitter = V2(w.rng.range(-0.3, 0.3), w.rng.range(-0.3, 0.3))
        let c = w.spawn(.customer, at: base + jitter)
        c.custType = type
        c.baseSpeed = Tune.customerSpeed
        c.patienceMax = Tune.patience(day: w.day) * (1 + Tune.patiencePerLevel * Float(w.level(.patience)))
        c.patience = 1
        c.order = type == .gymBro ? 4 + w.rng.int(3) : 1 + w.rng.int(3)
        c.dineIn = type == .dasher ? true : w.rng.chance(Tune.dineInChance)
        c.paid = false
        c.yaw = .pi
        if type == .thief {
            c.trouble = true
            c.ai = .steal          // Chaos takes over
            return c
        }
        // Once the Boba Bar is open, a share of customers want a drink with it (gym bros always get 2).
        if type != .dasher && w.isUnlocked(.bobaBar) && (type == .gymBro || w.rng.chance(Tune.bobaChance)) {
            c.extraKind = .boba
            c.extraOrder = type == .gymBro ? 2 : Tune.bobaOrderRange.lowerBound + w.rng.int(Tune.bobaOrderRange.count)
            c.extraGot = 0
        }
        c.ai = .enter
        return c
    }

    // MARK: Per-customer brain

    static func step(_ sim: Simulation, _ c: Character, dt: Float, counts: inout [Int]) {
        let w = sim.world
        let lv = sim.level
        if c.custType == .streamer { streamerTick(sim, c, dt: dt) }

        // Chaos (or staff) states: hands off.
        if c.ai.rawValue >= AIState.rage.rawValue { return }
        if c.ai == .idle { c.ai = .enter }

        // Hit/thrown by staff: normal customers storm off.
        if c.ai != .leave && c.ai != .leaveAngry && pushedAround(w, c) {
            leaveAngry(sim, c, penalty: false)
        }

        let inLineState = c.ai == .queue || c.ai == .ordering || c.ai == .waitFood
        let milling = c.ai == .enter && lv.isInside(c.pos2)
        if inLineState || milling {
            var rate = dt / max(c.patienceMax, 1)
            if messNear(w, c.pos2) { rate *= 1.5 }
            c.patience = max(0, c.patience - rate)
            if c.patience <= 0 { patienceOut(sim, c); return }
            if c.patience < 0.45 {
                if (c.vars["cu.imp"] ?? 0) == 0 {
                    c.vars["cu.imp"] = 1
                    w.bubble(c, Lines.pick(Lines.impatient, &w.rng), force: true)
                    w.voice(c, mood: 1)
                }
            } else if c.patience > 0.55 { c.vars["cu.imp"] = 0 }
            if c.patience < 0.3 { c.flags.insert(.angry) } else { c.flags.remove(.angry) }
        }

        // Knocked, flying, held...: paused. Combat sets needsRepath; we resume walking afterwards.
        if c.mode != .normal || c.stunTime > 0 {
            c.wish = .zero
            return
        }

        if c.custType == .gymBro && (inLineState) {
            let t = (c.vars["cu.flex"] ?? w.rng.range(2, 6)) - dt
            if t <= 0 { c.doAction(.flex); c.vars["cu.flex"] = w.rng.range(4, 8) } else { c.vars["cu.flex"] = t }
        }

        switch c.ai {
        case .enter: stepEnter(sim, c, dt: dt, counts: &counts)
        case .waitFood where (c.vars[bobaKey] ?? 0) > 0: stepBoba(sim, c, dt: dt)
        case .queue, .ordering, .waitFood: stepLine(sim, c, dt: dt)
        case .seekSeat: stepSeekSeat(sim, c, dt: dt)
        case .toSeat: stepToSeat(sim, c, dt: dt)
        case .eating: stepEating(sim, c, dt: dt)
        case .leave, .leaveAngry: stepLeave(sim, c, dt: dt)
        default: break
        }
    }

    static func streamerTick(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        let cd = max(0, (c.vars["cu.viralCD"] ?? 0) - dt)
        c.vars["cu.viralCD"] = cd
        guard cd <= 0, sim.level.isInside(c.pos2), !c.dead else { return }
        for o in w.characters where o.id != c.id && !o.dead && (o.mode == .knocked || o.mode == .flying || o.mode == .slipping) {
            if dist2D(o.pos, c.pos) < 6 {
                c.vars["cu.viralCD"] = 6
                w.emit(.viral, at: c.pos, a: c.id, b: o.id)
                w.popup(Lines.pick(Lines.viral, &w.rng), at: c.pos, style: .huge)
                w.bubble(c, Lines.pick(Lines.streamer, &w.rng), force: true)
                w.changeRep(0.5)
                return
            }
        }
    }

    static func messNear(_ w: World, _ p: V2) -> Bool {
        for m in w.messes where !m.dead && simd_distance(m.pos, p) < 2 { return true }
        return false
    }

    /// Normal customers who were slapped, grabbed or thrown by staff leave angry.
    static func pushedAround(_ w: World, _ c: Character) -> Bool {
        guard c.mode == .knocked || c.mode == .flying || c.mode == .held else { return false }
        if let by = w.char(c.launchedBy), by.kind == .staff { return true }
        if c.mode == .held, let h = w.char(c.heldBy), h.kind == .staff { return true }
        return false
    }
}
