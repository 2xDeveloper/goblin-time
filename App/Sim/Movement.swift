import Foundation
import simd

// Integrates every character and loose item each tick.
// Keep the public signatures (the client uses `walk` to move its own player with no lag).

enum Movement {
    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        let level = sim.level

        // Pass 1: everything that moves by itself.
        for c in w.characters where !c.dead {
            sanitize(c, level: level)
            switch c.mode {
            case .normal: stepNormal(sim, c, dt: dt)
            case .knocked: stepKnocked(c, dt: dt, level: level)
            case .held: break
            case .flying: stepFlying(sim, c, dt: dt)
            case .slipping: stepSlipping(c, dt: dt, level: level)
            case .diving: stepDiving(c, dt: dt, level: level)
            }
        }

        // Pass 2: held characters ride on their holder (after the holder moved).
        for c in w.characters where !c.dead && c.mode == .held {
            if let h = w.char(c.heldBy), h.mode == .normal, h.holding == c.id {
                c.pos = V3(h.pos.x, h.pos.y + Tune.heldHeight, h.pos.z)
                c.yaw = h.yaw + .pi / 2
                c.vel = .zero
            } else {
                if let h = w.char(c.heldBy), h.holding == c.id { h.holding = 0 }
                c.heldBy = 0
                c.mode = .knocked; c.modeTime = 0.8; c.vel = .zero
                c.needsRepath = true
                c.pos.y = 0
            }
        }

        separate(w, level: level, dt: dt)
        PhysicsItems.update(sim, dt: dt)
    }

    // MARK: - Pure helpers (shared with the client)

    /// Pure walking step (no physics modes). Same code on host and client so prediction matches.
    static func walk(from pos: V3, yaw: Float, wish: V2, speed: Float, radius: Float, dt: Float, level: Level) -> (pos: V3, yaw: Float) {
        var wv = wish
        if !wv.x.isFinite || !wv.y.isFinite { wv = .zero }
        let target = pos.xz + wv * speed * dt
        let p = collide(target, radius: radius, level: level)
        let y = simd_length(wv) > 0.05 ? angleLerp(yaw, yawOf(wv), min(1, Tune.turnRate * dt)) : yaw
        return (V3(p.x, pos.y, p.y), y)
    }

    /// Pushes a circle out of solid cells (walls, counters, furniture, map edge).
    static func collide(_ p: V2, radius: Float, level: Level) -> V2 {
        collide(p, radius: radius, level: level, lowPass: false)
    }

    /// `lowPass`: only walls (closed expansion walls too) and the map edge are solid (a body flying above counters and furniture).
    static func collide(_ p: V2, radius r: Float, level: Level, lowPass: Bool) -> V2 {
        var q = p
        if !q.x.isFinite || !q.y.isFinite { q = V2(Float(level.width) / 2, Float(level.height) - 6) }
        q.x = clampf(q.x, r, Float(level.width) - r)
        q.y = clampf(q.y, r, Float(level.height) - r)
        let eps: Float = 0.001
        for _ in 0..<4 {
            var moved = false
            let x0 = Int(floor(q.x - r)), x1 = Int(floor(q.x + r))
            let z0 = Int(floor(q.y - r)), z1 = Int(floor(q.y + r))
            for gz in z0...z1 { for gx in x0...x1 {
                if !solid(level, gx, gz, lowPass) { continue }
                let cx = clampf(q.x, Float(gx), Float(gx + 1))
                let cz = clampf(q.y, Float(gz), Float(gz + 1))
                let dx = q.x - cx, dz = q.y - cz
                let d2 = dx * dx + dz * dz
                if d2 >= r * r { continue }
                if d2 > 1e-8 {
                    let d = d2.squareRoot()
                    let k = (r + eps - d) / d
                    q.x += dx * k; q.y += dz * k
                } else {
                    // center is inside the cell: leave through the nearest face
                    let l = q.x - Float(gx), rr = Float(gx + 1) - q.x
                    let t = q.y - Float(gz), b = Float(gz + 1) - q.y
                    let m = min(min(l, rr), min(t, b))
                    if m == l { q.x = Float(gx) - r - eps }
                    else if m == rr { q.x = Float(gx + 1) + r + eps }
                    else if m == t { q.y = Float(gz) - r - eps }
                    else { q.y = Float(gz + 1) + r + eps }
                }
                moved = true
            } }
            if !moved { break }
        }
        q.x = clampf(q.x, r, Float(level.width) - r)
        q.y = clampf(q.y, r, Float(level.height) - r)
        // Last resort: never end inside a solid cell.
        if solid(level, Int(floor(q.x)), Int(floor(q.y)), lowPass) {
            q = level.nearestWalkable(q)
        }
        return q
    }

    @inline(__always) private static func solid(_ level: Level, _ x: Int, _ z: Int, _ lowPass: Bool) -> Bool {
        let g = GridPos(x, z)
        if lowPass {
            let t = level.type(g)
            return t == .wall || t == .expansion
        }
        return level.isSolid(g)
    }

    // MARK: - Normal walking

    private static func stepNormal(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world, level = sim.level
        if c.kind == .staff {
            if simd_length(c.wish) > 0.05 && simd_length(c.wish) < Tune.sneakFactor { c.flags.insert(.sneaking) }
            else { c.flags.remove(.sneaking) }
        }
        if c.clientDriven {
            // Position came from the owner; only keep it legal.
            let p = collide(c.pos.xz, radius: c.radius, level: level)
            c.pos = V3(p.x, 0, p.y)
            return
        }
        if c.flags.contains(.sitting) { c.vel = .zero; return }
        if c.stunTime > 0 { return }
        var speed = w.moveSpeed(c)
        if c.holding != 0 { speed *= 0.85 }
        let r = walk(from: c.pos, yaw: c.yaw, wish: c.wish, speed: speed, radius: c.radius, dt: dt, level: level)
        c.pos = V3(r.pos.x, 0, r.pos.z)
        c.yaw = r.yaw
    }

    // MARK: - Knocked / slipping / diving

    /// Slide `c` along its velocity with wall collision (kills the velocity component into the wall).
    private static func slide(_ c: Character, dt: Float, level: Level) {
        let target = c.pos.xz + c.vel.xz * dt
        let p = collide(target, radius: c.radius, level: level)
        let push = p - target
        let pl = simd_length(push)
        if pl > 1e-4 {
            let n = push / pl
            let vn = simd_dot(c.vel.xz, n)
            if vn < 0 {
                let v = c.vel.xz - n * vn
                c.vel = V3(v.x, 0, v.y)
            }
        }
        c.pos = V3(p.x, 0, p.y)
    }

    private static func stepKnocked(_ c: Character, dt: Float, level: Level) {
        c.pos.y = 0
        if c.flags.contains(.sitting) { c.vel = .zero }
        else if simd_length(c.vel.xz) > 0.02 {
            slide(c, dt: dt, level: level)
            let f = expf(-7 * dt)
            c.vel = V3(c.vel.x * f, 0, c.vel.z * f)
        } else {
            c.vel = .zero
        }
        c.modeTime -= dt
        if c.modeTime <= 0 {
            c.mode = .normal
            c.modeTime = 0
            c.vel = .zero
            c.flags.remove(.dizzy)
            c.needsRepath = true
        }
    }

    private static func stepSlipping(_ c: Character, dt: Float, level: Level) {
        c.pos.y = 0
        var v = c.vel.xz
        let l = simd_length(v)
        if l < 0.01 { v = c.facing * 3.5 }
        else if l < 3.5 && c.modeTime > 0.3 { v = v / l * 3.5 }
        let f = expf(-0.9 * dt)
        v *= f
        c.vel = V3(v.x, 0, v.y)
        slide(c, dt: dt, level: level)
        c.modeTime -= dt
        if c.modeTime <= 0 {
            c.mode = .knocked
            c.modeTime = 0.7
            c.vel = c.vel * 0.5
            c.flags.insert(.dizzy)
            c.needsRepath = true
        }
    }

    private static func stepDiving(_ c: Character, dt: Float, level: Level) {
        c.pos.y = 0
        let f = expf(-3 * dt)
        c.vel = V3(c.vel.x * f, 0, c.vel.z * f)
        if simd_length(c.vel.xz) > 0.5 { c.yaw = yawOf(c.vel.xz) }
        slide(c, dt: dt, level: level)
        c.modeTime -= dt
        if c.modeTime <= 0 {
            c.mode = .knocked
            c.modeTime = 0.45
            c.vel = c.vel * 0.4
            c.needsRepath = true
        }
    }

    // MARK: - Flying (thrown bodies)

    private static func stepFlying(_ sim: Simulation, _ c: Character, dt: Float) {
        let w = sim.world, level = sim.level
        let flyT = (c.vars["phys.flyT"] ?? 0) + dt
        c.vars["phys.flyT"] = flyT
        c.vel.y -= Tune.gravity * dt
        let np = c.pos + c.vel * dt
        let hp = collide(np.xz, radius: c.radius, level: level, lowPass: np.y > 1.3)
        var vh = c.vel.xz
        let push = hp - np.xz
        let pl = simd_length(push)
        if pl > 1e-4 {
            let n = push / pl
            let vn = simd_dot(vh, n)
            if vn < 0 { vh = (vh - n * (2 * vn)) * 0.4 }
        }
        c.pos = V3(hp.x, np.y, hp.y)
        c.vel = V3(vh.x, c.vel.y, vh.y)

        // Bowling: hit anyone we fly into.
        for o in w.characters where !o.dead && o.id != c.id {
            if o.mode == .flying || o.mode == .held || o.mode == .knocked { continue }
            if o.flags.contains(.sitting) || o.flags.contains(.hidden) || o.heldBy != 0 { continue }
            if o.id == c.launchedBy && flyT < 0.25 { continue }
            if o.id == c.holding { continue }
            if abs(o.pos.y - c.pos.y) > 1.7 { continue }
            let reach = c.radius + o.radius + 0.1
            let d = o.pos.xz - c.pos.xz
            if simd_length_squared(d) > reach * reach { continue }
            var dir = normOrZero(c.vel.xz)
            if dir == .zero { dir = normOrZero(d) }
            Combat.knock(sim, o, dir: dir, force: 5.5, time: Tune.flyingHitKnock, by: c.launchedBy != 0 ? c.launchedBy : c.id)
            w.emit(.bonk, at: o.pos, a: c.id, b: o.id)
            if let t = w.char(c.launchedBy), t.kind == .staff, o.kind == .staff, t.id != o.id {
                w.stat(t.slot) { $0.teamSlaps += 1 }
            }
            c.vel = V3(c.vel.x * 0.7, c.vel.y, c.vel.z * 0.7)
        }

        // Landing.
        if (c.pos.y <= 0 && c.vel.y < 0) || flyT > 6 || c.pos.y > 60 {
            c.pos.y = 0
            let p = collide(c.pos.xz, radius: c.radius, level: level)
            c.pos = V3(p.x, 0, p.y)
            c.vel = V3(c.vel.x * 0.35, 0, c.vel.z * 0.35)
            c.mode = .knocked
            c.modeTime = Tune.knockLanding
            c.flags.insert(.dizzy)
            c.needsRepath = true
            c.vars["phys.flyT"] = 0
            w.emit(.land, at: c.pos, a: c.id)
            Chaos.landed(sim, c, outside: !level.isInside(c.pos2))
        }
    }

    // MARK: - Soft separation

    private static func separate(_ w: World, level: Level, dt: Float) {
        var movers: [Character] = []
        movers.reserveCapacity(48)
        for c in w.characters where !c.dead && c.mode == .normal && !c.flags.contains(.hidden) { movers.append(c) }
        let n = movers.count
        if n < 2 { return }
        let k: Float = min(0.6, 14 * dt)
        for i in 0..<n {
            let a = movers[i]
            let aFixed = a.flags.contains(.sitting) || a.clientDriven
            for j in (i + 1)..<n {
                let b = movers[j]
                let bFixed = b.flags.contains(.sitting) || b.clientDriven
                if aFixed && bFixed { continue }
                let dx = a.pos.x - b.pos.x, dz = a.pos.z - b.pos.z
                let minD = (a.radius + b.radius) * 0.92
                let d2 = dx * dx + dz * dz
                if d2 >= minD * minD { continue }
                let dist = d2.squareRoot()
                var nx: Float, nz: Float, overlap: Float
                if dist < 1e-4 {
                    let ang = Float((a.id &* 31 &+ b.id) % 628) / 100
                    nx = sin(ang); nz = cos(ang); overlap = minD
                } else {
                    nx = dx / dist; nz = dz / dist; overlap = minD - dist
                }
                let amt = overlap * k
                let wa: Float = aFixed ? 0 : (bFixed ? 1 : 0.5)
                let wb: Float = bFixed ? 0 : (aFixed ? 1 : 0.5)
                if wa > 0 {
                    let p = collide(V2(a.pos.x + nx * amt * wa, a.pos.z + nz * amt * wa), radius: a.radius, level: level)
                    a.pos = V3(p.x, a.pos.y, p.y)
                }
                if wb > 0 {
                    let p = collide(V2(b.pos.x - nx * amt * wb, b.pos.z - nz * amt * wb), radius: b.radius, level: level)
                    b.pos = V3(p.x, b.pos.y, p.y)
                }
            }
        }
    }

    // MARK: - Safety

    private static func sanitize(_ c: Character, level: Level) {
        var bad = false
        if !c.pos.x.isFinite || !c.pos.y.isFinite || !c.pos.z.isFinite { bad = true }
        if !c.vel.x.isFinite || !c.vel.y.isFinite || !c.vel.z.isFinite { c.vel = .zero }
        if !c.wish.x.isFinite || !c.wish.y.isFinite { c.wish = .zero }
        if !c.yaw.isFinite { c.yaw = 0 }
        if bad {
            let lp = (c.lastPos.x.isFinite && c.lastPos.z.isFinite) ? c.lastPos.xz : Level.shared.exitPoint
            let p = level.nearestWalkable(lp)
            c.pos = V3(p.x, 0, p.y)
            c.vel = .zero
            if c.mode == .flying || c.mode == .held { c.mode = .knocked; c.modeTime = 0.5 }
        }
    }
}
