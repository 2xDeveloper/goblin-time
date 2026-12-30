import Foundation
import simd

// AI for staff slots with no human (and the -autopilot debug flag).
// Bots act ONLY like a player would: set c.wish (via sim.paths.goTo) and append c.presses.
// Layout: Bots.swift = entry point + shared helpers. BotsCook / BotsCashier / BotsJanitor / BotsSecurity = one role each.
// Task state lives in c.vars / c.refs under the "bot." prefix:
//   bot.think  seconds until the next decision      bot.fast  1 = re-decide quickly (security in a fight)
//   bot.has/tx/tz/arr  current walk target           bot.hasF/fx/fz  point to face once arrived
//   bot.lock   seconds to keep the current walk without re-deciding
//   bot.cl.k / bot.cl.until / refs bot.cl.id   the one thing this bot has claimed (see Claim): 2-3 bots sharing a role
//              (hired workers + player-slot bots) skip what a teammate already claimed. Claims expire by themselves.

enum Bots {
    static func drive(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world
        c.wish = .zero
        guard !c.dead else { return }
        switch w.phase {
        case .prep, .shift, .lastCall: break
        default:
            c.vars["bot.think"] = 0; c.vars["bot.lock"] = 0
            c.vars["bot.cl.k"] = 0                   // claims never carry over to the next day
            return                                   // lobby / results / game over: do nothing
        }
        if c.mode == .held {                         // wriggle free like a human mashing the button
            let t = (c.vars["bot.mash"] ?? 0) - dt
            if t <= 0 { c.presses.append(ButtonPress(button: .mash)); c.vars["bot.mash"] = 0.11 } else { c.vars["bot.mash"] = t }
            c.vars["bot.think"] = 0
            return
        }
        guard c.canAct else { c.vars["bot.think"] = 0; c.vars["bot.lock"] = 0; return }   // knocked, flying, stunned...

        let lock = (c.vars["bot.lock"] ?? 0)
        if lock > 0 {
            c.vars["bot.lock"] = lock - dt
            follow(sim, c)
            return
        }
        var t = (c.vars["bot.think"] ?? 0) - dt
        if t <= 0 {
            clearTask(c)
            if w.phase == .prep {
                go(c, prepSpot(sim, c), arrive: 0.25)
            } else if c.hired == .hireBarista {
                thinkBarista(sim, c)
            } else {
                switch c.role {
                case .cook: thinkCook(sim, c)
                case .cashier: thinkCashier(sim, c)
                case .janitor: thinkJanitor(sim, c)
                case .security: thinkSecurity(sim, c)
                }
            }
            t = interval(w, c)
        }
        c.vars["bot.think"] = t
        follow(sim, c)
    }

    // MARK: Timing

    static func interval(_ w: World, _ c: Character) -> Float {
        let hustle = Float(w.level(.botHustle))
        var base: Float = (c.vars["bot.fast"] ?? 0) > 0 ? 0.12 : 0.4
        base /= (1 + 0.22 * hustle)
        let j = Float(hash32(c.seed &+ w.tick) & 0xFF) / 255
        return clampf(base * (0.85 + 0.3 * j), 0.08, 0.6)
    }

    // MARK: Claims (light coordination between bots that share a role)

    enum Claim: Float { case oven = 1, register, cash, mess, table, bin, trouble, boba, prep, extinguisher, shelf, boxer }

    /// Say "I'm on it" for `secs` seconds. A bot holds one claim at a time (its current target); re-claim on every decision.
    static func claim(_ sim: Simulation, _ c: Character, _ k: Claim, _ id: UInt32, secs: Float = 2.5) {
        c.vars["bot.cl.k"] = k.rawValue
        c.refs["bot.cl.id"] = id
        c.vars["bot.cl.until"] = Float(sim.world.time) + secs
    }

    /// Has a different bot claimed this (and is still alive and acting)?
    static func claimedByOther(_ sim: Simulation, _ c: Character, _ k: Claim, _ id: UInt32) -> Bool {
        let now = Float(sim.world.time)
        for o in sim.world.characters where o !== c && o.kind == .staff && o.isBot && !o.dead {
            guard (o.vars["bot.cl.k"] ?? 0) == k.rawValue, o.refs["bot.cl.id"] == id, (o.vars["bot.cl.until"] ?? 0) > now else { continue }
            return true
        }
        return false
    }

    /// Where a bot waits during prep: its role spot; hired workers spread out so they don't stack.
    static func prepSpot(_ sim: Simulation, _ c: Character) -> V2 {
        let L = sim.level
        if c.hired == .hireBarista, L.isOpen(.bobaBar) { return baristaIdle(sim, c) }
        var p = L.roleSpawns[min(Int(c.role.rawValue), 3)]
        if c.hired != nil { p.x += Float(Int(c.id % 3) - 1) * 0.9 }
        return p
    }

    // MARK: Walking + presses

    static func clearTask(_ c: Character) {
        c.vars["bot.has"] = 0; c.vars["bot.hasF"] = 0; c.vars["bot.fast"] = 0
    }

    /// Choose where to walk (kept until the next decision). `face` = point to turn toward once there.
    static func go(_ c: Character, _ p: V2, arrive: Float = 0.25, face: V2? = nil) {
        c.vars["bot.has"] = 1; c.vars["bot.tx"] = p.x; c.vars["bot.tz"] = p.y; c.vars["bot.arr"] = arrive
        if let f = face { c.vars["bot.hasF"] = 1; c.vars["bot.fx"] = f.x; c.vars["bot.fz"] = f.y }
    }

    static func follow(_ sim: Simulation, _ c: Character) {
        guard (c.vars["bot.has"] ?? 0) > 0 else { return }
        let target = V2(c.vars["bot.tx"] ?? 0, c.vars["bot.tz"] ?? 0)
        let arrive = c.vars["bot.arr"] ?? 0.25
        let arrived = sim.paths.goTo(c, target, rule: .anywhere, arrive: arrive)
        if arrived, (c.vars["bot.hasF"] ?? 0) > 0 {
            // A tiny stick push turns the character without really moving (like a thumb resting on the stick).
            let f = V2(c.vars["bot.fx"] ?? 0, c.vars["bot.fz"] ?? 0)
            let d = f - c.pos2
            if simd_length(d) > 0.05, abs(angleDelta(c.yaw, yawOf(d))) > 0.2 { c.wish = normOrZero(d) * 0.07 }
        }
    }

    static func press(_ c: Character, _ b: ButtonKind) {
        if !c.presses.contains(where: { $0.button == b }) { c.presses.append(ButtonPress(button: b)) }
    }

    // MARK: Station helpers

    /// The stand spot of `station` to walk to: nearest one that no other staff member is already standing on.
    static func standPos(_ sim: Simulation, _ c: Character, _ station: Int) -> V2 {
        let def = sim.level.stations[station]
        guard !def.stands.isEmpty else { return def.center }
        var best = sim.level.center(def.stands[0])
        var bs = Float.greatestFiniteMagnitude
        let staff = sim.world.staffMembers
        for g in def.stands {
            let p = sim.level.center(g)
            var s = simd_distance(p, c.pos2)
            for o in staff where o !== c && simd_distance(o.pos2, p) < 0.7 { s += 3 }
            if s < bs { bs = s; best = p }
        }
        return best
    }

    // MARK: World questions

    static func isWaitingForFood(_ ch: Character) -> Bool {
        ch.kind == .customer && !ch.dead && (ch.ai == .waitFood || ch.flags.contains(.waiting)) && ch.got < ch.order
    }
    /// Pizzas customers inside are still waiting for.
    static func foodDemand(_ w: World) -> Int {
        var n = 0
        for ch in w.characters where isWaitingForFood(ch) { n += ch.order - ch.got }
        return n
    }
    /// Customers that are queueing, ordering or waiting for food.
    static func customersWaiting(_ w: World) -> Int {
        var n = 0
        for ch in w.characters where ch.kind == .customer && !ch.dead && (ch.ai == .queue || ch.ai == .ordering || ch.ai == .waitFood) { n += 1 }
        return n
    }
    static func customersInLine(_ w: World) -> Int {
        var n = 0
        for ch in w.characters where ch.kind == .customer && !ch.dead && (ch.ai == .queue || ch.ai == .ordering) { n += 1 }
        return n
    }
    /// Boxes the cars in the lane still want.
    static func carDemand(_ w: World) -> Int {
        var n = 0
        for car in w.cars where !car.dead && (car.state == 1 || car.state == 2) { n += max(0, car.order - car.got) }
        return n
    }
    /// The car at the window, once its driver has waited for a while. Bots then serve it before the people inside.
    static func impatientCar(_ w: World) -> Car? {
        w.cars.first { !$0.dead && $0.state == 2 && $0.got < $0.order && $0.patience < 0.7 }
    }
    /// Pizzas at the box station, boxed or not.
    static func pizzasAtBoxer(_ w: World) -> Int {
        w.stations[w.level.boxer].count + Int(w.dayValues[Kitchen.boxerInKey] ?? 0)
    }
    /// Everything of one kind that staff carry right now.
    static func carried(_ w: World, _ kind: ItemKind) -> Int {
        var n = 0
        for s in w.characters where s.kind == .staff && !s.dead && s.carryKind == kind { n += s.carryCount }
        return n
    }
    static func carriedPizzas(_ w: World) -> Int {
        var n = 0
        for s in w.characters where s.kind == .staff && !s.dead && s.carryKind == .pizza { n += s.carryCount }
        return n
    }

    /// True if an innocent (a teammate or a non-troublemaker) stands in a thin corridor ahead of `c`, closer than `maxDist`.
    static func innocentInLine(_ w: World, _ c: Character, target t: Character?, maxDist: Float, width: Float = 0.55) -> Bool {
        let f = c.facing
        for o in w.characters where o !== c && o !== t && !o.dead {
            switch o.kind {
            case .goblin: continue
            case .customer: if o.trouble { continue }
            case .staff, .inspector, .manager: break
            }
            if o.mode == .held || o.mode == .flying { continue }
            let d = o.pos2 - c.pos2
            let along = simd_dot(d, f)
            guard along > 0, along < maxDist else { continue }
            if abs(d.x * f.y - d.y * f.x) < width { return true }
        }
        return false
    }
}
