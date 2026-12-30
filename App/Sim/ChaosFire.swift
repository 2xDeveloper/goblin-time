import Foundation
import simd

// Oven fires: Kitchen adds the first cell, Chaos spreads it, burns rep, scares customers and sets people on fire.
// The extinguisher (Combat's spray) calls `extinguish`.

extension Chaos {
    static func fireCenter(_ f: FireCell) -> V2 { V2(Float(f.x) + 0.5, Float(f.z) + 0.5) }

    static func updateFire(_ sim: Simulation, _ dt: Float, active: Bool) {
        let w = sim.world
        guard !w.fires.isEmpty else { return }
        let level = sim.level
        if active { w.changeRep(-Tune.fireRepPerSecond * dt) }

        // Spread to a neighboring kitchen floor cell now and then
        let n = w.fires.count
        for i in 0..<n {
            w.fires[i].age += dt
            guard w.fires[i].age >= Tune.fireSpreadTime else { continue }
            w.fires[i].age = 0
            guard w.fires.count < Tune.fireMaxCells, w.rng.chance(0.7) else { continue }
            let f = w.fires[i]
            var options: [GridPos] = []
            for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let g = GridPos(f.x + dx, f.z + dz)
                if level.walkable(g, rule: .anywhere) && level.zone(g) == .kitchen && !w.fires.contains(where: { $0.x == g.x && $0.z == g.z }) {
                    options.append(g)
                }
            }
            if !options.isEmpty {
                let g = options[w.rng.int(options.count)]
                w.fires.append(FireCell(x: g.x, z: g.z))
            }
        }

        // People touching flames catch fire; customers near the flames panic
        for c in w.characters where !c.dead && c.mode != .held {
            for f in w.fires {
                let d = simd_distance(fireCenter(f), c.pos2)
                if d <= 0.6 {
                    if c.fireTime <= 0 {
                        c.flags.insert(.onFire)
                        w.emit(.fireTouch, at: c.pos, a: c.id)
                    }
                    c.fireTime = 3
                }
                if d <= 4 && c.kind == .customer { makePanic(c) }
            }
        }
    }

    /// Put out fire cells within `radius` of `p` (extinguisher spray). Returns cells put out.
    @discardableResult
    static func extinguish(_ sim: Simulation, at p: V2, radius: Float) -> Int {
        let w = sim.world
        guard !w.fires.isEmpty else { return 0 }
        var out = 0
        var kept: [FireCell] = []
        var lastPos = V3.zero
        for var f in w.fires {
            if simd_distance(fireCenter(f), p) <= radius + 0.5 {
                f.intensity -= 0.6
                if f.intensity <= 0 {
                    out += 1
                    lastPos = V3(xz: fireCenter(f))
                    continue
                }
            }
            kept.append(f)
        }
        w.fires = kept
        if kept.isEmpty && out > 0 {
            w.emit(.fireOut, at: lastPos)
            w.popup(pick(w, Lines.fireOut), at: lastPos, style: .good)
            for st in w.stations where st.def.kind == .oven && st.onFire {
                st.onFire = false
                for j in st.slots.indices where st.slots[j].state == 3 { st.slots[j] = OvenSlot() }
            }
        }
        return out
    }
}
