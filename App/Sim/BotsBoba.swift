import Foundation
import simd

// Bots: BOBA. The hired barista (hired == .hireBarista, a cashier-role bot that only does boba) and the cashier bot
// when nobody was hired for it. Stand at a free boba machine until the cups are in hand, carry them to the boba counter.

extension Bots {
    /// Cups that customers inside still want (not counting leavers).
    static func bobaDemand(_ w: World) -> Int {
        var n = 0
        for ch in w.characters where ch.kind == .customer && !ch.dead && ch.extraKind == .boba && ch.extraOrder > ch.extraGot {
            switch ch.ai {
            case .leave, .leaveAngry, .ejected, .panic: continue
            default: n += ch.extraOrder - ch.extraGot
            }
        }
        return n
    }

    static func hasBarista(_ w: World) -> Bool {
        w.characters.contains { $0.kind == .staff && $0.hired == .hireBarista && !$0.dead }
    }

    /// Where the barista waits when the counter is stocked.
    static func baristaIdle(_ sim: Simulation, _ c: Character) -> V2 {
        V2(6.5 + Float(c.id % 2) * 3.0, 6.0)
    }

    static func thinkBarista(_ sim: Simulation, _ c: Character) {
        let L = sim.level
        if c.isCarrying, c.carryKind != .boba { press(c, .drop); return }
        if !L.isOpen(.bobaBar) {                       // hired before the Boba Bar exists: wait near the registers
            go(c, prepSpot(sim, c))
            return
        }
        if bobaStep(sim, c, cover: false) { return }
        go(c, baristaIdle(sim, c))
    }

    /// One boba decision. Returns true if it set a task (making cups, or carrying them to the counter).
    /// `cover` = a cashier helping out: only when the cups wanted are more than the counter + hands hold.
    @discardableResult
    static func bobaStep(_ sim: Simulation, _ c: Character, cover: Bool) -> Bool {
        let w = sim.world, L = sim.level
        guard L.isOpen(.bobaBar), w.stations[L.bobaCounter].unlocked else { return false }
        let counter = w.stations[L.bobaCounter].count
        let cap = w.carryCapacity(c)
        let demand = bobaDemand(w)
        let mine = c.carryKind == .boba ? c.carryCount : 0
        let others = carried(w, .boba) - mine
        let stock = counter + others
        let target = min(Tune.bobaCounterCap, demand + 2)
        if mine == 0 {
            if c.isCarrying { return false }
            if cover { if demand <= stock { return false } }
            else if stock >= target { return false }
        }
        if counter >= Tune.bobaCounterCap { return mine > 0 ? deliverBoba(sim, c) : false }
        let need = max(1, target - stock)
        let starved = counter == 0 && demand > 0
        if mine > 0, mine >= min(cap, need) || (starved && mine >= 2) || mine >= cap { return deliverBoba(sim, c) }
        // Make more cups.
        var best = -1
        var bs = Float.greatestFiniteMagnitude
        for m in L.bobaMachines where w.stations[m].unlocked {
            var s = simd_distance(c.pos2, L.standPos(m))
            if claimedByOther(sim, c, .boba, UInt32(m)) { s += 6 }
            if w.staffAt(m).contains(where: { $0 !== c }) { s += 4 }
            if s < bs { bs = s; best = m }
        }
        guard best >= 0 else { return mine > 0 ? deliverBoba(sim, c) : false }
        claim(sim, c, .boba, UInt32(best))
        go(c, standPos(sim, c, best))
        return true
    }

    private static func deliverBoba(_ sim: Simulation, _ c: Character) -> Bool {
        go(c, standPos(sim, c, sim.level.bobaCounter))
        return true
    }
}
