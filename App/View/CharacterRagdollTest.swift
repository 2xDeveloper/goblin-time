import Foundation
import simd

// Debug scene for tuning the ragdolls: `-harness ragdoll [-ragset 1]`
// (good camera: -camat 10.5 24 -camdist 14). Fake snapshots on the street in front of the shop with the same root
// motion the host sim produces, plus the GameEvents that go with it, four lanes each:
//   set 0: slap (knock slide) | grab, carry overhead, throw arc, land | banana-peel slip | security tackle
//   set 1: flop emote | fist fight (standing whiplash) | car hit | wobbly runner + pizza carrier (sharp turns)
// Not used by the game. Allocates freely (test only).

final class RagdollTestScene {
    static let shared = RagdollTestScene()
    private var lastT: Float = -1
    private let set = Int(DebugFlags.value("-ragset") ?? "") ?? 0
    private let level = Level.shared
    private var chars: [CharSnap] = []
    private var events: [GameEvent] = []
    private var cars: [CarSnap] = []
    private var prev: Float = 0
    private var now: Float = 0

    func frame(t: Float) -> (WorldSnapshot, [GameEvent]) {
        var s = WorldSnapshot()
        s.tick = UInt32(t * 30); s.time = Double(t)
        s.global.phase = .shift
        s.stations = level.stations.map { _ in StationSnap() }
        s.tables = level.tables.map { _ in TableSnap() }
        prev = (lastT < 0 || lastT > t) ? t : lastT
        now = t
        lastT = t
        chars.removeAll(); events.removeAll(); cars.removeAll()
        if set == 1 {
            flopLane(x: 6); fightLane(x: 9); carLane(x: 12.5); runnerLane(x: 16)
        } else {
            slapLane(x: 6); throwLane(x: 9); slipLane(x: 12); tackleLane(x: 15)
        }
        s.chars = chars
        s.cars = cars
        return (s, events)
    }

    // MARK: helpers

    /// Phase u in [0, period) and the cycle number.
    private func phase(_ period: Float, _ off: Float = 0) -> (u: Float, n: Int) {
        let tt = now + off
        let n = Int(floor(tt / period))
        return (tt - Float(n) * period, n)
    }

    /// Did phase `at` get crossed this frame?
    private func crossed(_ period: Float, _ at: Float, _ off: Float = 0) -> Bool {
        let a = prev + off, b = now + off
        if b <= a { return false }
        let k = floor((b - at) / period)
        let tk = at + k * period
        return tk > a && tk <= b
    }

    private func make(_ id: EntityID, _ kind: CharKind, sub: UInt8 = 0, slot: Int8 = -1, seed: UInt32) -> CharSnap {
        var c = CharSnap()
        c.id = id; c.kind = kind; c.sub = sub; c.slot = slot; c.seed = seed
        return c
    }

    private func ev(_ k: EventKind, _ p: V3, a: EntityID, b: EntityID = 0, value: Int32 = 0) {
        events.append(GameEvent(kind: k, pos: p, a: a, b: b, value: value))
    }

    /// Distance covered by a velocity v0 decaying as exp(-k t) after time t.
    private func slide(_ v0: Float, _ k: Float, _ t: Float) -> Float { v0 * (1 - exp(-k * t)) / k }

    // MARK: set 0

    /// Cook slaps a customer: knocked 1.2 s sliding 5.5 m/s (decay 7/s), gets up, walks back.
    private func slapLane(x: Float) {
        let P: Float = 3.6, hitAt: Float = 1.0
        let (u, _) = phase(P)
        var a = make(101, .staff, sub: 0, slot: 0, seed: 1)
        a.pos = V3(x, 0, 22.4); a.yaw = 0
        a.action = .slap
        a.actionSeq = UInt8(truncatingIfNeeded: Int(floor((now - hitAt + 0.18) / P)) + 10)
        var v = make(102, .customer, sub: 0, seed: 77)
        let base = V3(x, 0, 23.4)
        let pushed = slide(5.5, 7, 1.2)
        v.yaw = .pi
        if u < hitAt {
            v.pos = base
        } else if u < hitAt + 1.2 {
            v.mode = .knocked; v.flags = [.dizzy]
            v.pos = base + V3(0, 0, slide(5.5, 7, u - hitAt))
        } else if u < 2.8 {
            v.pos = base + V3(0, 0, pushed)
        } else {
            let k = saturate((u - 2.8) / 0.6)
            v.pos = base + V3(0, 0, pushed * (1 - k)); v.speed = k < 1 ? pushed / 0.6 : 0
        }
        if crossed(P, hitAt) {
            ev(.slap, base, a: a.id, b: v.id)
            ev(.knock, base, a: v.id, b: a.id)
        }
        chars.append(a); chars.append(v)
    }

    /// Security grabs a complainer, carries them overhead and throws them forward; they fly, land, lie there, walk back.
    private func throwLane(x: Float) {
        let P: Float = 5.4, grabAt: Float = 0.6, throwAt: Float = 2.2
        let (u, _) = phase(P)
        var h = make(201, .staff, sub: 3, slot: 3, seed: 2)
        h.pos = V3(x, 0, 22.3)
        // turn while carrying so the body swings around
        h.yaw = (u > 1.0 && u < throwAt) ? sin((u - 1.0) * 4) * 0.7 : 0
        let seq = Int(floor(now / P)) * 2 + (u >= grabAt ? 1 : 0) + (u >= throwAt ? 1 : 0)
        h.actionSeq = UInt8(truncatingIfNeeded: seq)
        h.action = u >= throwAt ? .throwChar : .grab
        var v = make(202, .customer, sub: CustomerType.complainer.rawValue, seed: 78)
        let start = V3(x, 0, 23.2)
        let vz: Float = 4, vy: Float = 7, y0: Float = Tune.heldHeight
        let tf = (vy + (vy * vy + 2 * Tune.gravity * y0).squareRoot()) / Tune.gravity
        let land = V3(x, 0, h.pos.z + vz * tf)
        let lieEnd = throwAt + tf + Tune.knockLanding
        let restPos = land + V3(0, 0, slide(vz * 0.35, 7, Tune.knockLanding))
        v.flags = [.angry]
        if u < grabAt {
            v.pos = start; v.yaw = .pi; v.anim = .rage
        } else if u < throwAt {
            v.mode = .held; v.heldBy = h.id; h.holding = v.id
            v.pos = h.pos + V3(0, Tune.heldHeight, 0); v.yaw = h.yaw + .pi / 2
        } else if u < throwAt + tf {
            let tt = u - throwAt
            v.mode = .flying; v.yaw = .pi / 2
            v.pos = V3(x, max(0.05, y0 + vy * tt - 0.5 * Tune.gravity * tt * tt), h.pos.z + vz * tt)
        } else if u < lieEnd {
            v.mode = .knocked; v.flags = [.dizzy]
            v.pos = land + V3(0, 0, slide(vz * 0.35, 7, u - throwAt - tf)); v.yaw = .pi / 2
        } else {
            let k = saturate((u - lieEnd - 0.2) / max(0.2, P - lieEnd - 0.3))
            v.pos = restPos + (start - restPos) * k
            v.yaw = .pi; v.speed = k > 0 && k < 1 ? simd_distance(restPos, start) / max(0.2, P - lieEnd - 0.3) : 0
        }
        if crossed(P, grabAt) { ev(.grab, start, a: h.id, b: v.id) }
        if crossed(P, throwAt) { ev(.yeet, h.pos + V3(0, Tune.heldHeight, 0), a: h.id, b: v.id) }
        if crossed(P, throwAt + tf) { ev(.land, land, a: v.id) }
        chars.append(h); chars.append(v)
    }

    /// A customer runs, hits a puddle: slips 1.1 s (3.5 m/s, decay 0.9/s), knocked 0.7 s, walks back.
    private func slipLane(x: Float) {
        let P: Float = 4.2, slipAt: Float = 0.6
        let (u, _) = phase(P)
        var c = make(301, .customer, sub: CustomerType.gymBro.rawValue, seed: 79)
        let z0: Float = 21.6
        let zs = z0 + 4 * slipAt
        let zSlip = zs + slide(3.5, 0.9, Tune.slipTime)
        let zEnd = zSlip + slide(3.5 * exp(-0.9 * Tune.slipTime) * 0.5, 7, 0.7)
        let downEnd = slipAt + Tune.slipTime + 0.7
        c.flags = [.wet]
        if u < slipAt {
            c.pos = V3(x, 0, z0 + 4 * u); c.yaw = 0; c.speed = 4
        } else if u < slipAt + Tune.slipTime {
            c.mode = .slipping; c.yaw = 0; c.speed = 3
            c.pos = V3(x, 0, zs + slide(3.5, 0.9, u - slipAt))
        } else if u < downEnd {
            c.mode = .knocked; c.flags = [.dizzy, .wet]; c.yaw = 0
            c.pos = V3(x, 0, zSlip + slide(3.5 * exp(-0.9 * Tune.slipTime) * 0.5, 7, u - slipAt - Tune.slipTime))
        } else {
            let k = saturate((u - downEnd - 0.3) / max(0.2, P - downEnd - 0.4))
            c.pos = V3(x, 0, zEnd + (z0 - zEnd) * k); c.yaw = .pi
            c.speed = k > 0 && k < 1 ? (zEnd - z0) / max(0.2, P - downEnd - 0.4) : 0
        }
        if crossed(P, slipAt) { ev(.slip, V3(x, 0, zs), a: c.id) }
        chars.append(c)
    }

    /// A dive (10.5 m/s, decay 3/s) knocks a goblin 3 s (7 m/s push); the diver lands 0.45 s; both walk back.
    private func tackleLane(x: Float) {
        let P: Float = 5.2, diveAt: Float = 0.8
        let (u, n) = phase(P)
        var d = make(401, .customer, sub: 0, seed: 80)
        var g = make(402, .goblin, seed: 81)
        let z0: Float = 21.7, gz: Float = 23.6
        let reach: Float = 0.87
        let hitT = -log(1 - (gz - reach - z0) * 3 / Tune.tackleSpeed) / 3
        let hitAt = diveAt + hitT
        let zHit = z0 + slide(Tune.tackleSpeed, 3, hitT)
        let vHit = Tune.tackleSpeed * exp(-3 * hitT) * 0.2
        let zDiveEnd = zHit + slide(vHit, 3, 0.05)
        let zDown = zDiveEnd + slide(vHit * exp(-0.15) * 0.4, 7, 0.45)
        d.actionSeq = UInt8(truncatingIfNeeded: n + (u >= diveAt ? 1 : 0))
        d.action = .tackle
        if u < diveAt {
            d.pos = V3(x, 0, z0); d.yaw = 0
        } else if u < hitAt {
            d.mode = .diving; d.yaw = 0; d.speed = 9
            d.pos = V3(x, 0, z0 + slide(Tune.tackleSpeed, 3, u - diveAt))
        } else if u < hitAt + 0.05 {
            d.mode = .diving; d.yaw = 0
            d.pos = V3(x, 0, zHit + slide(vHit, 3, u - hitAt))
        } else if u < hitAt + 0.5 {
            d.mode = .knocked; d.yaw = 0
            d.pos = V3(x, 0, zDiveEnd + slide(vHit * 0.4, 7, u - hitAt - 0.05))
        } else {
            let k = saturate((u - hitAt - 1.2) / 1.0)
            d.pos = V3(x, 0, zDown + (z0 - zDown) * k); d.yaw = .pi
            d.speed = k > 0 && k < 1 ? (zDown - z0) : 0
        }
        let gEnd = gz + slide(7, 7, Tune.tackleKnock)
        if u < hitAt {
            g.pos = V3(x, 0, gz); g.yaw = .pi
        } else if u < hitAt + Tune.tackleKnock {
            g.mode = .knocked; g.flags = [.dizzy]; g.yaw = .pi
            g.pos = V3(x, 0, gz + slide(7, 7, u - hitAt))
        } else {
            let k = saturate((u - hitAt - Tune.tackleKnock) / max(0.2, P - hitAt - Tune.tackleKnock - 0.1))
            g.pos = V3(x, 0, gEnd + (gz - gEnd) * k); g.yaw = .pi
            g.speed = k > 0 && k < 1 ? 2.5 : 0
        }
        if crossed(P, hitAt) {
            ev(.tackleHit, V3(x, 0, gz), a: d.id, b: g.id)
            ev(.knock, V3(x, 0, gz), a: g.id, b: d.id)
        }
        chars.append(d); chars.append(g)
    }

    // MARK: set 1

    /// The flop emote: emote event + knocked 1.6 s in place (like PhysicsAbilities.emote).
    private func flopLane(x: Float) {
        let P: Float = 3.6, at: Float = 0.8
        let (u, _) = phase(P)
        var c = make(501, .staff, sub: 1, slot: 1, seed: 3)
        c.pos = V3(x, 0, 23.4); c.yaw = 0.6
        if u >= at && u < at + 1.6 { c.mode = .knocked }
        if crossed(P, at) { ev(.emote, c.pos, a: c.id, value: Int32(Emote.flop.rawValue)) }
        chars.append(c)
    }

    /// Two customers in a fist fight: slaps back and forth, nobody goes down (standing whiplash).
    private func fightLane(x: Float) {
        var a = make(601, .customer, sub: 0, seed: 82)
        var b = make(602, .customer, sub: CustomerType.driver.rawValue, seed: 83)
        a.pos = V3(x, 0, 22.8); a.yaw = 0; a.anim = .fight; a.flags = [.angry]
        b.pos = V3(x, 0, 23.7); b.yaw = .pi; b.anim = .fight; b.flags = [.angry]
        let P: Float = 1.1
        let (_, n) = phase(P)
        a.action = .slap; a.actionSeq = UInt8(truncatingIfNeeded: n)
        let (_, n2) = phase(P, 0.55)
        b.action = .slap; b.actionSeq = UInt8(truncatingIfNeeded: n2)
        if crossed(P, 0.2) { ev(.slap, b.pos, a: a.id, b: b.id) }
        if crossed(P, 0.75) { ev(.slap, a.pos, a: b.id, b: a.id) }
        chars.append(a); chars.append(b)
    }

    /// A car clips a customer: launched (side 4, up 6, along 3), flies, lands, knocked 1.5 s.
    private func carLane(x: Float) {
        let P: Float = 4.4, hitAt: Float = 1.0
        let (u, _) = phase(P)
        let zc: Float = 25.2
        let carX = x + 2.5 - (u - hitAt) * 7        // drives along -x, its nose reaches the victim at hitAt
        cars.append(CarSnap(id: 990, pos: V3(carX, 0, zc), yaw: -.pi / 2, color: 2, state: 3, mood: 255, order: 0, got: 0, honk: false))
        var c = make(701, .customer, sub: CustomerType.streamer.rawValue, seed: 84)
        let start = V3(x + 0.6, 0, zc - 0.4)
        let vel = V3(-3, 6, -4)
        let tf = 2 * vel.y / Tune.gravity
        let land = start + V3(vel.x * tf, 0, vel.z * tf)
        if u < hitAt {
            c.pos = start; c.yaw = -.pi / 2; c.anim = .film
        } else if u < hitAt + tf {
            let tt = u - hitAt
            c.mode = .flying; c.yaw = -.pi / 2
            c.pos = start + V3(vel.x * tt, max(0.05, 0.05 + vel.y * tt - 0.5 * Tune.gravity * tt * tt), vel.z * tt)
        } else if u < hitAt + tf + Tune.knockLanding {
            c.mode = .knocked; c.flags = [.dizzy]; c.yaw = -.pi / 2
            c.pos = land
        } else {
            let k = saturate((u - hitAt - tf - Tune.knockLanding) / max(0.2, P - hitAt - tf - Tune.knockLanding - 0.1))
            c.pos = land + (start - land) * k; c.yaw = .pi / 2; c.speed = k > 0 && k < 1 ? 2.5 : 0
        }
        if crossed(P, hitAt) { ev(.carHit, start, a: c.id) }
        chars.append(c)
    }

    /// Wobble check: a runner sprints back and forth with instant stops/turns, a carrier walks a square.
    private func runnerLane(x: Float) {
        var r = make(801, .staff, sub: 2, slot: 2, seed: 4)
        let (u, _) = phase(2.4)
        let z0: Float = 21.8, z1: Float = 25.4
        let leg: Float = (z1 - z0) / Tune.staffSpeed
        if u < leg { r.pos = V3(x, 0, z0 + Tune.staffSpeed * u); r.yaw = 0; r.speed = Tune.staffSpeed }
        else if u < 1.2 { r.pos = V3(x, 0, z1); r.yaw = 0 }
        else if u < 1.2 + leg { r.pos = V3(x, 0, z1 - Tune.staffSpeed * (u - 1.2)); r.yaw = .pi; r.speed = Tune.staffSpeed }
        else { r.pos = V3(x, 0, z0); r.yaw = .pi }
        chars.append(r)
        var c = make(802, .customer, sub: 0, seed: 85)
        let side: Float = 1.6
        let (q, _) = phase(4 * side / 3.2)
        let k = Int(q / (side / 3.2)), f = (q - Float(k) * side / 3.2) * 3.2
        let corners = [V2(x + 1.6, 21.8), V2(x + 1.6 + side, 21.8), V2(x + 1.6 + side, 21.8 + side), V2(x + 1.6, 21.8 + side)]
        let p0 = corners[k % 4], p1 = corners[(k + 1) % 4]
        let dir = normOrZero(p1 - p0)
        let pp = p0 + dir * f
        c.pos = V3(pp.x, 0, pp.y); c.yaw = yawOf(dir); c.speed = 3.2
        c.carryKind = .pizza; c.carryCount = 6
        chars.append(c)
    }
}
