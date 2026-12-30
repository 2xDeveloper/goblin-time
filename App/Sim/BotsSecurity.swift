import Foundation
import simd

// Bots: SECURITY. Chase thieves (tackle), slap complainers / fighters / goblins, grab the knocked ones and throw them out the door.

extension Bots {
    /// Inside the shop, standing just in front of the door, facing the street: a throw from here lands outside.
    static let throwSpot = Level.shared.throwSpot

    static func thinkSecurity(_ sim: Simulation, _ c: Character) {
        let w = sim.world, L = sim.level

        // Holding a troublemaker: carry them to the door and throw.
        if c.holding != 0, w.char(c.holding) != nil {
            carryOut(c)
            c.vars["bot.fast"] = 1
            return
        }

        // Pick the closest troublemaker that is still in play.
        var best: Character? = nil
        var bestScore = Float.greatestFiniteMagnitude
        let stickyID = c.refs["bot.target"] ?? 0
        for ch in w.characters where !ch.dead {
            guard ch.kind == .goblin || (ch.kind == .customer && ch.trouble) else { continue }
            if ch.flags.contains(.ejected) || ch.ai == .ejected { continue }
            if ch.heldBy != 0 || ch.mode == .held || ch.mode == .flying { continue }
            guard nearShop(L, ch.pos2), !L.isLockedArea(ch.pos2) else { continue }
            if (ch.vars["chaos.mgrHold"] ?? 0) > 0 { continue }          // the manager is handling this complainer
            if claimedByOther(sim, c, .trouble, ch.id) { continue }       // another bouncer has them
            var s = simd_distance(c.pos2, ch.pos2)
            if ch.mode == .knocked && ch.kind != .goblin { s -= 2 }    // finish the grab
            if ch.id == stickyID { s -= 1.5 }
            if s < bestScore { bestScore = s; best = ch }
        }
        guard let t = best else {
            c.refs["bot.target"] = 0
            go(c, standPos(sim, c, L.securityPost))
            return
        }
        c.refs["bot.target"] = t.id
        claim(sim, c, .trouble, t.id)

        let tp = t.pos2
        let d = simd_distance(c.pos2, tp)
        let dir = normOrZero(tp - c.pos2)
        let facingDot = simd_dot(dir, c.facing)
        if d < 6 { c.vars["bot.fast"] = 1 }

        // Knocked (and not a goblin): grab them.
        if t.mode == .knocked && t.kind != .goblin {
            go(c, tp, arrive: 0.8, face: tp)
            if d < 1.3 && facingDot > 0.6 { press(c, .grab) }
            return
        }

        // Runners (thieves, dashers): chase, then tackle.
        let runner = t.custType == .thief || t.custType == .dasher || t.ai == .dash || t.ai == .flee || t.ai == .steal
        if runner && t.kind == .customer {
            go(c, tp + t.wish * t.baseSpeed * 0.25, arrive: 0.8, face: tp)
            if d <= 3.5, d > 1.2, facingDot > 0.9, c.abilityCD <= 0, !innocentInLine(w, c, target: t, maxDist: d + 0.3) {
                press(c, .ability)
                return
            }
            if d < Tune.slapRange - 0.15, facingDot > 0.7, c.slapCD <= 0, !innocentInLine(w, c, target: t, maxDist: d + 0.2) {
                press(c, .slap)
            }
            return
        }

        // Complainers, fighters, drivers, goblins: get close and slap.
        go(c, tp, arrive: 0.9, face: tp)
        if d < Tune.slapRange - 0.15, facingDot > 0.7, c.slapCD <= 0, !innocentInLine(w, c, target: t, maxDist: d + 0.2) {
            press(c, .slap)
        }
    }

    /// Walk the held troublemaker to the entrance, face the street and throw.
    private static func carryOut(_ c: Character) {
        let street = V2(throwSpot.x, throwSpot.y + 8)
        let d = simd_distance(c.pos2, throwSpot)
        if d > 0.6 {
            if c.pos.z < 17.0 && abs(c.pos.x - throwSpot.x) > 0.8 {
                go(c, V2(throwSpot.x, 16.6), arrive: 0.4)               // line up north of the door, then walk south
            } else {
                go(c, throwSpot, arrive: 0.25, face: street)
            }
        } else {
            go(c, throwSpot, arrive: 0.2, face: street)
            if abs(angleDelta(c.yaw, 0)) < 0.3 { press(c, .grab) }      // yaw 0 = facing +z = out the door
        }
    }

    private static func nearShop(_ L: Level, _ p: V2) -> Bool {
        p.x > L.interiorMin.x - 3 && p.x < L.interiorMax.x + 3 && p.y > L.interiorMin.y - 3 && p.y < L.interiorMax.y + 3
    }
}
