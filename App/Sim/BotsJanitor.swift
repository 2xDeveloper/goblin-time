import Foundation
import simd

// Bots: the JANITOR. Trash bags, bin, messes, dirty tables, mop swings.

extension Bots {
    static func thinkJanitor(_ sim: Simulation, _ c: Character) {
        let w = sim.world, L = sim.level
        let now = Float(w.time)

        // MOP SWING: a pile of messes in front, or a goblin (as long as nobody innocent is in the arc).
        if c.abilityCD <= 0 {
            var messes = 0
            var goblin = false
            var innocent = false
            let f = c.facing
            for m in w.messes where !m.dead && m.kind != .wet && m.kind != .foam {
                let d = m.pos - c.pos2
                let l = simd_length(d)
                if l <= 1.5, l < 0.3 || simd_dot(d / l, f) > 0.3 { messes += 1 }
            }
            for o in w.characters where o !== c && !o.dead {
                let d = o.pos2 - c.pos2
                let l = simd_length(d)
                guard l <= Tune.mopRange + 0.3, l < 0.2 || simd_dot(d / l, f) > 0 else { continue }
                if o.kind == .goblin { if l <= 1.6 { goblin = true } }
                else if o.kind != .customer || !o.trouble { innocent = true }
            }
            if (messes >= 3 || goblin) && !innocent { press(c, .ability) }
        }

        let bin = w.stations[L.bin]
        let full = bin.count >= Tune.binCap

        // Trash bag -> dumpster outside.
        if c.carryKind == .trashBag { go(c, standPos(sim, c, L.dumpster)); return }
        // Full bin and free hands -> take the bag.
        if full, !c.isCarrying, !claimedByOther(sim, c, .bin, 0) {
            claim(sim, c, .bin, 0)
            go(c, standPos(sim, c, L.bin))
            return
        }
        // Carrying trash -> bin.
        if c.carryKind == .trash {
            let sp = standPos(sim, c, L.bin)
            if full && simd_distance(c.pos2, sp) < 0.9 { press(c, .drop) }   // bin is full and I'm stuck with leftovers
            else { go(c, sp) }
            return
        }
        if c.isCarrying { press(c, .drop); return }

        // Messes inside the building: slippery / gross ones first, nearest first. Never .wet (dries by itself) or foam.
        let skipID = c.refs["bot.skip"] ?? 0
        let skipping = skipID != 0 && now < (c.vars["bot.skipUntil"] ?? 0)
        let stickyID = c.refs["bot.mess"] ?? 0
        var best: Mess? = nil
        var bestScore = -Float.greatestFiniteMagnitude
        for m in w.messes where !m.dead && m.kind != .wet && m.kind != .foam && L.isInside(m.pos) && !L.isLockedArea(m.pos) {
            if skipping && m.id == skipID { continue }
            if claimedByOther(sim, c, .mess, m.id) { continue }       // a teammate is already on that one
            var s = -simd_distance(c.pos2, m.pos)
            switch m.kind {
            case .slime, .vomit, .spill, .poop: s += 6
            default: break
            }
            if m.id == stickyID { s += 3 }
            if s > bestScore { bestScore = s; best = m }
        }
        if let m = best {
            claim(sim, c, .mess, m.id)
            if m.id != stickyID { c.refs["bot.mess"] = m.id; c.vars["bot.messSince"] = now }
            else if now - (c.vars["bot.messSince"] ?? now) > 9 {       // can't reach it: ignore it for a while
                c.refs["bot.skip"] = m.id; c.vars["bot.skipUntil"] = now + 12; c.refs["bot.mess"] = 0
            }
            go(c, L.nearestWalkable(m.pos), arrive: 0.2)
            return
        }
        c.refs["bot.mess"] = 0

        // Dirty tables: stand at a seat until it's clean.
        var tbl = -1
        var td = Float.greatestFiniteMagnitude
        let stickyT = Int(c.vars["bot.tbl"] ?? -1)
        for (i, t) in w.tables.enumerated() where t.unlocked && t.dirty && i < L.tables.count {
            if claimedByOther(sim, c, .table, UInt32(i)) { continue }
            var d = simd_distance(c.pos2, L.tables[i].center)
            if i == stickyT { d -= 2 }
            if d < td { td = d; tbl = i }
        }
        if tbl >= 0 {
            c.vars["bot.tbl"] = Float(tbl)
            claim(sim, c, .table, UInt32(tbl))
            var seat = L.center(L.tables[tbl].seats[0])
            var sd = Float.greatestFiniteMagnitude
            for g in L.tables[tbl].seats {
                let p = L.center(g)
                let d = simd_distance(p, c.pos2)
                if d < sd { sd = d; seat = p }
            }
            go(c, seat, arrive: 0.25)
            return
        }
        c.vars["bot.tbl"] = -1

        // Idle at the mop bucket.
        go(c, standPos(sim, c, L.mopBucket))
    }
}
