import Foundation
import simd

// Loose items: gravity, bounce, friction, rest; thrown items splat faces; auto pickup by staff.

enum PhysicsItems {
    static let splatPopups = ["SPLAT", "PIZZA TO THE FACE", "extra cheese", "saucy", "face value", "dairy assault"]
    static let bagPopups = ["BAGGED", "trash day", "taken out", "garbage time"]
    static let boxPopups = ["BONK", "box office", "special delivery"]

    static let itemRadius: Float = 0.15
    static let pickupRadius: Float = 0.6

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world, level = sim.level
        if w.items.isEmpty { return }
        var pickers: [Character] = []
        for c in w.characters where !c.dead && c.kind == .staff && c.mode == .normal { pickers.append(c) }

        for it in w.items where !it.dead {
            it.age += dt
            if !it.pos.x.isFinite || !it.pos.y.isFinite || !it.pos.z.isFinite || !it.vel.x.isFinite || !it.vel.y.isFinite || !it.vel.z.isFinite {
                it.dead = true; continue
            }
            if !it.resting { step(sim, it, dt: dt, level: level) }
            if it.dead { continue }

            if it.resting {
                if it.age > 90 && it.kind != .cash && it.kind != .extinguisher { it.dead = true; continue }
                for c in pickers {
                    if it.age < 0.25 { break }
                    let dx = c.pos.x - it.pos.x, dz = c.pos.z - it.pos.z
                    if dx * dx + dz * dz > pickupRadius * pickupRadius { continue }
                    if c.vars["phys.noPick"] == Float(it.id) { continue }
                    if pickup(sim, c, it) { break }
                }
            }
        }
        // Forget the "don't pick this up again" memory once the dropper walked away.
        for c in pickers {
            if let id = c.vars["phys.noPick"] {
                var near = false
                for it in w.items where !it.dead && Float(it.id) == id {
                    let dx = c.pos.x - it.pos.x, dz = c.pos.z - it.pos.z
                    if dx * dx + dz * dz < 1.0 { near = true }
                }
                if !near { c.vars["phys.noPick"] = nil }
            }
        }
    }

    private static func step(_ sim: Simulation, _ it: LooseItem, dt: Float, level: Level) {
        let w = sim.world
        it.vel.y -= Tune.gravity * dt
        let np = it.pos + it.vel * dt
        let hp = Movement.collide(np.xz, radius: itemRadius, level: level, lowPass: np.y > 1.0)
        var vh = it.vel.xz
        let push = hp - np.xz
        let pl = simd_length(push)
        if pl > 1e-4 {
            let n = push / pl
            let vn = simd_dot(vh, n)
            if vn < 0 { vh = (vh - n * (2 * vn)) * 0.4 }
        }
        it.pos = V3(hp.x, np.y, hp.y)
        it.vel = V3(vh.x, it.vel.y, vh.y)
        it.yaw += it.spin * dt

        let hSpeed = simd_length(vh)

        // Thrown things hit the first character they touch.
        if it.thrownBy != 0 && hSpeed > 3 && hitCharacter(sim, it, hSpeed: hSpeed) { return }

        // Floor.
        if it.pos.y <= 0 {
            it.pos.y = 0
            if it.thrownBy != 0 && hSpeed > 3 && (it.kind == .pizza || it.kind == .dough || it.kind == .burnt) {
                // pizza hits the floor fast: splat
                let m = w.addMess(.splat, at: it.pos.xz, radius: 0.55)
                _ = m
                it.dead = true
                return
            }
            let p = Movement.collide(it.pos.xz, radius: itemRadius, level: level)
            it.pos = V3(p.x, 0, p.y)
            if it.vel.y < -1.5 {
                it.vel.y = -it.vel.y * 0.4
                it.vel.x *= 0.7; it.vel.z *= 0.7
                it.spin *= 0.6
            } else {
                it.vel.y = 0
                let f = expf(-6 * dt)
                it.vel.x *= f; it.vel.z *= f
                it.spin *= f
                if simd_length(it.vel.xz) < 0.25 {
                    it.vel = .zero; it.spin = 0
                    it.resting = true
                    it.thrownBy = 0
                }
            }
        }
    }

    private static func hitCharacter(_ sim: Simulation, _ it: LooseItem, hSpeed: Float) -> Bool {
        let w = sim.world
        for c in w.characters where !c.dead && c.id != it.thrownBy {
            if c.mode == .held || c.flags.contains(.hidden) { continue }
            if it.pos.y < 0 || it.pos.y > 2.3 { continue }
            let reach = c.radius + 0.22
            let dx = c.pos.x - it.pos.x, dz = c.pos.z - it.pos.z
            if dx * dx + dz * dz > reach * reach { continue }
            // thrown over a flying/held body? skip bodies up in the air far from the item
            if c.mode == .flying && abs(c.pos.y - it.pos.y) > 1.5 { continue }
            let dir = normOrZero(it.vel.xz)
            let by = it.thrownBy
            let thrower = w.char(by)
            switch it.kind {
            case .pizza, .dough, .burnt:
                c.splatTime = 3
                c.flags.insert(.splat)
                Combat.knock(sim, c, dir: dir, force: 2.5, time: 0.6, by: by)
                w.emit(.splat, at: c.pos, a: c.id, b: by)
                w.popup(Lines.pick(splatPopups, &w.rng), at: c.pos, style: .bad)
                if c.kind == .customer && !c.trouble { c.patience = max(0, c.patience - 0.2) }
                it.dead = true
            case .trashBag:
                Combat.knock(sim, c, dir: dir, force: 3.5, time: 1.4, by: by)
                w.addMess(.trash, at: c.pos2, radius: 0.6)
                w.emit(.bonk, at: c.pos, a: by, b: c.id)
                w.popup(Lines.pick(bagPopups, &w.rng), at: c.pos, style: .bad)
                it.dead = true
            case .cash:
                continue
            default:
                // box, trash, extinguisher: plain bonk, item bounces off
                Combat.knock(sim, c, dir: dir, force: 3, time: it.kind == .trash ? 0.7 : 1.0, by: by)
                w.emit(.bonk, at: c.pos, a: by, b: c.id)
                w.popup(Lines.pick(boxPopups, &w.rng), at: c.pos, style: .bad)
                it.vel = V3(-it.vel.x * 0.3, max(it.vel.y, 1.5), -it.vel.z * 0.3)
                it.thrownBy = 0
            }
            if let t = thrower, t.kind == .staff, c.kind == .staff, t.id != c.id { w.stat(t.slot) { $0.teamSlaps += 1 } }
            return true
        }
        return false
    }

    /// Staff picks an item up (auto pickup, or the grab button). Returns true if anything was taken.
    @discardableResult
    static func pickup(_ sim: Simulation, _ c: Character, _ it: LooseItem) -> Bool {
        let w = sim.world
        guard !it.dead, it.count > 0, it.kind != .none else { return false }
        switch it.kind {
        case .cash:
            w.addMoney(it.count, at: it.pos, by: c.slot)
            w.popup("+$\(it.count)", at: c.pos, style: .money)
            it.dead = true
            return true
        case .extinguisher:
            guard c.carryCount == 0 else { return false }
            c.setCarry(.extinguisher, 1)
            it.dead = true
            w.emit(.pickup, at: c.pos, a: c.id)
            return true
        default:
            guard c.carryCount == 0 || c.carryKind == it.kind else { return false }
            let cap = min(w.carryCapacity(c), it.kind.maxStack)
            let room = cap - c.carryCount
            let take = min(room, it.count)
            guard take > 0 else { return false }
            c.setCarry(it.kind, c.carryCount + take)
            it.count -= take
            if it.count <= 0 { it.dead = true }
            w.emit(.pickup, at: c.pos, a: c.id)
            return true
        }
    }
}
