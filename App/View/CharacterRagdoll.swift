import Foundation
import SceneKit
import simd

// A small floppy ragdoll (a cartoon, not an exact simulation) for one CharacterNode.
// 13 particles: a rigid 6-point torso (pelvis, neck, shoulders, hips), head, elbows, hands, feet. Position-based
// dynamics in small substeps: distance constraints, a rigid-torso projection, soft joint limits (neck cone, leg
// swing, elbow bend side), hands kept out of the belly, and a bouncy floor with friction. Spring "muscles" pull the
// limbs toward the procedural pose (in the ragdoll's own torso frame) by a mode-dependent amount.
// CharPhys (CharacterPhys.swift) picks the mode and springs the torso to the snapshot root; this file is the solver
// plus reading/writing the rig nodes. Space: the CharacterNode's parent space ("world", y up, floor at y = 0).
// Zero allocations per frame: every buffer is allocated once in init.

/// Particle indices. "L" = rig side 0 (+x), "R" = rig side 1 (-x).
enum RagP {
    static let pelvis = 0, chest = 1, shL = 2, shR = 3, hipL = 4, hipR = 5   // rigid torso = 0..<6
    static let head = 6, elL = 7, hdL = 8, elR = 9, hdR = 10, ftL = 11, ftR = 12
    static let torsoN = 6
    static let count = 13
}

/// What CharPhys asks of the ragdoll this frame (plain values, rebuilt every frame).
struct RagDrive {
    var gScale: Float = 1
    /// Torso translation spring toward `anchor` (velocity target `anchorVel`). y is ignored unless `anchorY`.
    var anchor = V3.zero
    var anchorVel = V3.zero
    var anchorK: Float = 0
    var anchorD: Float = 0
    var anchorY = true
    /// Whole-torso spring toward a rigid target frame: pelvis at `orientPos`, axes `orientRot`.
    var orientK: Float = 0
    var orientD: Float = 0
    var orientRot = matrix_identity_float3x3
    var orientPos = V3.zero
    /// Limb muscles toward the procedural pose (or the pose frozen at activation).
    var muscleK: Float = 0
    var muscleD: Float = 0
    var frozenPose = false
    var drag: Float = 0.3            // air drag on head/limbs (1/s): limbs trail when the body moves fast
    var damp: Float = 0.35           // overall velocity damping (1/s)
    var friction: Float = 12         // floor friction (1/s)
}

@inline(__always) func ragNorm(_ a: V3, _ fallback: V3) -> V3 {
    let l2 = simd_length_squared(a)
    return (l2 > 1e-12 && l2.isFinite) ? a / l2.squareRoot() : fallback
}

@inline(__always) func ragFinite(_ a: V3) -> Bool { a.x.isFinite && a.y.isFinite && a.z.isFinite }

/// Rotation about +y (same as SceneKit eulerAngles.y = a).
@inline(__always) func ragRotY(_ a: Float) -> simd_float3x3 {
    let c = cos(a), s = sin(a)
    return simd_float3x3(columns: (V3(c, 0, -s), V3(0, 1, 0), V3(s, 0, c)))
}

/// Shortest-arc rotation taking unit vector `a` onto unit vector `b` (safe when they point opposite ways).
func ragArc(_ a: V3, _ b: V3) -> simd_quatf {
    let d = simd_dot(a, b)
    if d < -0.9995 {
        var axis = simd_cross(V3(1, 0, 0), a)
        if simd_length_squared(axis) < 1e-6 { axis = simd_cross(V3(0, 0, 1), a) }
        return simd_quatf(angle: .pi, axis: simd_normalize(axis))
    }
    let c = simd_cross(a, b)
    let s = ((1 + d) * 2).squareRoot()
    return simd_normalize(simd_quatf(ix: c.x / s, iy: c.y / s, iz: c.z / s, r: s * 0.5))
}

final class CharRagdoll {
    static let gravity: Float = 22

    let x: UnsafeMutablePointer<V3>                // positions
    let v: UnsafeMutablePointer<V3>                // velocities
    private let p: UnsafeMutablePointer<V3>        // predicted positions (solver scratch)
    private let vPre: UnsafeMutablePointer<V3>     // velocity before the solve (floor bounce)
    private let rest: UnsafeMutablePointer<V3>     // standing pose in the body frame (meters, pelvis at 0)
    private let tgt: UnsafeMutablePointer<V3>      // procedural limb pose in the body frame (every frame)
    private let frozen: UnsafeMutablePointer<V3>   // limb pose captured at activation (stiff plank flop)
    private let off: UnsafeMutablePointer<V3>      // torso particles: offset from the rest centroid
    private let im: UnsafeMutablePointer<Float>    // inverse mass
    private let rad: UnsafeMutablePointer<Float>   // floor contact radius
    private let mus: UnsafeMutablePointer<Float>   // muscle multiplier
    private let air: UnsafeMutablePointer<Float>   // air drag multiplier
    private let bnc: UnsafeMutablePointer<Float>   // floor bounciness
    private let touch: UnsafeMutablePointer<UInt8> // touching the floor this substep

    let sc: Float
    private let level = Level.shared
    private let tW: Float, tD: Float
    private let upperLen: Float, foreLen: Float, legLen: Float, neckLen: Float
    /// Torso rest centroid (body frame).
    let restC: V3
    // rig constants (vis-local units, before the character scale)
    private let shVis0: V3, shVis1: V3, hipVis0: V3, hipVis1: V3
    private let foreVis: V3, handVis: V3, neckVis: V3, headVis: V3
    private let legVis: Float

    // torso frame fitted from the particles (world)
    private(set) var R = matrix_identity_float3x3
    private(set) var org = V3.zero           // rigid pelvis
    private(set) var cen = V3.zero           // torso centroid
    private var lastUp = V3(0, 1, 0)
    private var lastLat = V3(1, 0, 0)
    // procedural body frame (world), from capture()
    private(set) var procPos = V3.zero
    private(set) var procRot = matrix_identity_float3x3
    /// Hardest floor hit (m/s downward) during the last step: the eyes react to it.
    private(set) var impact: Float = 0
    private var rng: UInt32

    private static func buf3() -> UnsafeMutablePointer<V3> {
        let b = UnsafeMutablePointer<V3>.allocate(capacity: RagP.count)
        b.initialize(repeating: V3.zero, count: RagP.count)
        return b
    }
    private static func buf1(_ v: Float) -> UnsafeMutablePointer<Float> {
        let b = UnsafeMutablePointer<Float>.allocate(capacity: RagP.count)
        b.initialize(repeating: v, count: RagP.count)
        return b
    }

    init(rig r: CharRig, seed: UInt32) {
        x = CharRagdoll.buf3(); v = CharRagdoll.buf3(); p = CharRagdoll.buf3(); vPre = CharRagdoll.buf3()
        rest = CharRagdoll.buf3(); tgt = CharRagdoll.buf3(); frozen = CharRagdoll.buf3(); off = CharRagdoll.buf3()
        im = CharRagdoll.buf1(1); rad = CharRagdoll.buf1(0.08); mus = CharRagdoll.buf1(0)
        air = CharRagdoll.buf1(0); bnc = CharRagdoll.buf1(0.25)
        touch = UnsafeMutablePointer<UInt8>.allocate(capacity: RagP.count)
        touch.initialize(repeating: 0, count: RagP.count)
        rng = seed | 1

        let s = max(0.2, r.scale)
        sc = s
        tW = max(0.5, r.torsoW); tD = max(0.5, r.torsoD)
        let twoArms = r.arms.count > 1, twoLegs = r.legs.count > 1
        shVis0 = twoArms ? r.arms[0].pivot.simdPosition : V3(0.35, 0.58, 0)
        shVis1 = twoArms ? r.arms[1].pivot.simdPosition : V3(-0.35, 0.58, 0)
        foreVis = twoArms ? r.arms[0].fore.simdPosition : V3(0, -0.22, 0)
        handVis = twoArms ? r.arms[0].hand.simdPosition : V3(0, -0.22, 0)
        hipVis0 = twoLegs ? r.legs[0].simdPosition : V3(0.15, 0, 0)
        hipVis1 = twoLegs ? r.legs[1].simdPosition : V3(-0.15, 0, 0)
        legVis = max(0.2, abs(r.shoeNodes.first?.simdPosition.y ?? -0.5))
        neckVis = r.headPivot.simdPosition
        headVis = r.head.simdPosition
        upperLen = max(0.05, abs(foreVis.y) * s)
        foreLen = max(0.05, abs(handVis.y) * s)
        legLen = legVis * s
        neckLen = max(0.05, abs(headVis.y) * s)

        let down = V3(0, -1, 0)
        rest[RagP.pelvis] = .zero
        rest[RagP.chest] = neckVis * s
        rest[RagP.shL] = shVis0 * s
        rest[RagP.shR] = shVis1 * s
        rest[RagP.hipL] = hipVis0 * s
        rest[RagP.hipR] = hipVis1 * s
        rest[RagP.head] = (neckVis + headVis) * s
        rest[RagP.elL] = (shVis0 + foreVis) * s
        rest[RagP.hdL] = (shVis0 + foreVis + handVis) * s
        rest[RagP.elR] = (shVis1 + foreVis) * s
        rest[RagP.hdR] = (shVis1 + foreVis + handVis) * s
        rest[RagP.ftL] = (hipVis0 + down * legVis) * s
        rest[RagP.ftR] = (hipVis1 + down * legVis) * s
        var c = V3.zero
        for k in 0..<RagP.torsoN { c += rest[k] }
        c /= Float(RagP.torsoN)
        restC = c
        for k in 0..<RagP.torsoN { off[k] = rest[k] - c }
        for i in 0..<RagP.count { tgt[i] = rest[i]; frozen[i] = rest[i] }

        // mass (inverse), floor radius, muscle / air multipliers, bounciness
        let massTable: [Float] = [4, 3, 1.2, 1.2, 1.4, 1.4, 2.2, 0.55, 0.45, 0.55, 0.45, 0.8, 0.8]
        for i in 0..<RagP.count { im[i] = 1 / massTable[i] }
        rad[RagP.pelvis] = 0.24 * tD * s; rad[RagP.chest] = 0.25 * tD * s
        rad[RagP.shL] = 0.07 * s; rad[RagP.shR] = 0.07 * s
        rad[RagP.hipL] = 0.11 * s; rad[RagP.hipR] = 0.11 * s
        rad[RagP.head] = r.headR * 0.92 * s
        rad[RagP.elL] = 0.08 * s; rad[RagP.elR] = 0.08 * s
        rad[RagP.hdL] = 0.1 * s; rad[RagP.hdR] = 0.1 * s
        rad[RagP.ftL] = 0.07 * s; rad[RagP.ftR] = 0.07 * s
        mus[RagP.head] = 0.5
        mus[RagP.elL] = 0.8; mus[RagP.elR] = 0.8
        mus[RagP.hdL] = 1; mus[RagP.hdR] = 1
        mus[RagP.ftL] = 1; mus[RagP.ftR] = 1
        air[RagP.head] = 0.6
        air[RagP.elL] = 0.8; air[RagP.elR] = 0.8
        air[RagP.hdL] = 1.2; air[RagP.hdR] = 1.2
        air[RagP.ftL] = 1; air[RagP.ftR] = 1
        bnc[RagP.head] = 0.5
        bnc[RagP.pelvis] = 0.2; bnc[RagP.chest] = 0.24
    }

    deinit {
        x.deallocate(); v.deallocate(); p.deallocate(); vPre.deallocate()
        rest.deallocate(); tgt.deallocate(); frozen.deallocate(); off.deallocate()
        im.deallocate(); rad.deallocate(); mus.deallocate(); air.deallocate(); bnc.deallocate()
        touch.deallocate()
    }

    func rnd() -> Float {
        rng = rng &* 1664525 &+ 1013904223
        return Float((rng >> 8) & 0xFFFF) / 65535
    }

    // MARK: Rig in

    /// Read the procedural pose CharacterNode.pose() just wrote: body frame (world) + limb targets (body frame).
    func capture(rig r: CharRig, root: V3, yaw: Float) {
        let ry = ragRotY(yaw)
        let bp: V3 = r.body.simdPosition
        let bq: simd_float3x3 = simd_float3x3(r.body.simdOrientation)
        procPos = root + ry * bp
        procRot = ry * bq
        guard r.arms.count > 1, r.legs.count > 1 else { return }
        let down = V3(0, -legVis, 0)
        for side in 0..<2 {
            let a = r.arms[side]
            let sh = side == 0 ? shVis0 : shVis1
            let qu = a.pivot.simdOrientation
            let el = sh + qu.act(foreVis)
            let qf = qu * a.fore.simdOrientation
            let hd = el + qf.act(handVis)
            let hip = side == 0 ? hipVis0 : hipVis1
            let ft = hip + r.legs[side].simdOrientation.act(down)
            tgt[side == 0 ? RagP.elL : RagP.elR] = el * sc
            tgt[side == 0 ? RagP.hdL : RagP.hdR] = hd * sc
            tgt[side == 0 ? RagP.ftL : RagP.ftR] = ft * sc
        }
        tgt[RagP.head] = (neckVis + r.headPivot.simdOrientation.act(headVis)) * sc
    }

    /// Start from the captured procedural pose, everything moving with `vel`.
    func seed(vel: V3) {
        let vv = ragFinite(vel) ? vel : .zero
        for i in 0..<RagP.count {
            let local = i < RagP.torsoN ? rest[i] : tgt[i]
            var q = procPos + procRot * local
            if !ragFinite(q) { q = procPos + rest[i] }
            if !ragFinite(q) { q = rest[i] }
            if q.y < rad[i] { q.y = rad[i] }
            x[i] = q; p[i] = q; v[i] = vv
            frozen[i] = tgt[i]
        }
        lastUp = ragNorm(procRot.columns.1, V3(0, 1, 0))
        lastLat = ragNorm(procRot.columns.0, V3(1, 0, 0))
        fit(x)
    }

    // MARK: Impulses

    /// A hit: the chest and head get shoved along `dir` (unit, horizontal), limbs scatter.
    func kick(dir: V3, strength s: Float) {
        let up = V3(0, 1, 0)
        for i in 0..<RagP.count {
            var k: V3
            switch i {
            case RagP.chest: k = dir * (2.4 + 3.2 * s) + up * (0.8 + 1.4 * s)
            case RagP.head: k = dir * (3.4 + 4.6 * s) + up * (0.6 + 1.0 * s)
            case RagP.shL, RagP.shR: k = dir * (2.0 + 2.8 * s) + up * (0.8 + 1.2 * s)
            case RagP.pelvis, RagP.hipL, RagP.hipR: k = dir * (1.2 + 1.8 * s) + up * (0.7 + 0.9 * s)
            default:
                let r3 = V3(rnd() - 0.5, rnd() * 0.8, rnd() - 0.5) * (2.4 + 3.6 * s)
                k = dir * (1.0 + 2.0 * s) + r3
            }
            v[i] += k
        }
    }

    /// Tumble: angular velocity `w` (axis * rad/s, world) around the torso centroid.
    func spin(_ w: V3) {
        fit(x)
        for i in 0..<RagP.count { v[i] += simd_cross(w, x[i] - cen) }
    }

    func push(_ i: Int, _ dv: V3) {
        guard i >= 0 && i < RagP.count else { return }
        v[i] += dv
    }

    func pushTorso(_ dv: V3) {
        for k in 0..<RagP.torsoN { v[k] += dv }
    }

    // MARK: Solver

    func step(dt: Float, drive d: RagDrive) {
        let t = min(max(dt, 0.0005), 0.05)
        let n = max(1, min(6, Int((t * 240).rounded(.up))))
        let h = t / Float(n)
        impact = 0
        for _ in 0..<n { substep(h, d) }
    }

    private func substep(_ h: Float, _ d: RagDrive) {
        let N = RagP.count, T = RagP.torsoN
        fit(x)
        var vc = V3.zero
        for k in 0..<T { vc += v[k] }
        vc /= Float(T)
        // torso translation spring, shared by the whole torso so it adds no spin
        var aT = V3.zero
        if d.anchorK > 0 {
            var e: V3 = d.anchor - cen
            var ev: V3 = vc - d.anchorVel
            if !d.anchorY { e.y = 0; ev.y = 0 }
            aT = e * d.anchorK - ev * d.anchorD
        }
        let g = V3(0, -CharRagdoll.gravity * d.gScale, 0)
        let damp = exp(-d.damp * h)
        for i in 0..<N {
            var a: V3 = g
            if i < T {
                a += aT
                if d.orientK > 0 {
                    let tp: V3 = d.orientPos + d.orientRot * rest[i]
                    let dvel: V3 = v[i] - d.anchorVel
                    a += (tp - x[i]) * d.orientK - dvel * d.orientD
                }
            } else {
                let mk = d.muscleK * mus[i]
                if mk > 0 {
                    let local: V3 = d.frozenPose ? frozen[i] : tgt[i]
                    let tp: V3 = org + R * local
                    let dvel: V3 = v[i] - vc
                    a += (tp - x[i]) * mk - dvel * (d.muscleD * mus[i])
                }
                a -= v[i] * (d.drag * air[i])
            }
            let vi: V3 = (v[i] + a * h) * damp
            vPre[i] = vi
            p[i] = x[i] + vi * h
            touch[i] = 0
        }
        for _ in 0..<2 {
            dist(RagP.chest, RagP.head, neckLen)
            dist(RagP.shL, RagP.elL, upperLen); dist(RagP.elL, RagP.hdL, foreLen)
            dist(RagP.shR, RagP.elR, upperLen); dist(RagP.elR, RagP.hdR, foreLen)
            dist(RagP.hipL, RagP.ftL, legLen); dist(RagP.hipR, RagP.ftR, legLen)
            projectTorso()
            limits()
            ground()
        }
        levelCollide()
        let fr = exp(-d.friction * h)
        for i in 0..<N {
            var vi: V3 = (p[i] - x[i]) / h
            if touch[i] != 0 {
                let vin = vPre[i].y
                if touch[i] == 1 && vin < -1 {
                    vi.y = max(vi.y, -vin * bnc[i])
                    impact = max(impact, -vin)
                }
                vi.x *= fr; vi.z *= fr
            }
            let sp2 = simd_length_squared(vi)
            if sp2 > 900 { vi *= 30 / sp2.squareRoot() }
            v[i] = vi
            x[i] = p[i]
        }
    }

    @inline(__always) private func dist(_ a: Int, _ b: Int, _ len: Float) {
        let d: V3 = p[b] - p[a]
        let l = simd_length(d)
        if l < 1e-6 { return }
        let wa = im[a], wb = im[b]
        let corr: V3 = d * ((l - len) / (l * (wa + wb)))
        p[a] += corr * wa
        p[b] -= corr * wb
    }

    /// Fit the torso frame (R, cen, org) to the six torso particles of `q`.
    private func fit(_ q: UnsafeMutablePointer<V3>) {
        let up = ragNorm(q[RagP.chest] - q[RagP.pelvis], lastUp)
        var lat: V3 = (q[RagP.shL] + q[RagP.hipL]) - (q[RagP.shR] + q[RagP.hipR])
        lat -= up * simd_dot(lat, up)
        var l = ragNorm(lat, .zero)
        if l == .zero {
            let ll: V3 = lastLat - up * simd_dot(lastLat, up)
            l = ragNorm(ll, ragNorm(simd_cross(up, V3(0, 0, 1)), V3(1, 0, 0)))
        }
        let fwd = simd_cross(l, up)
        R = simd_float3x3(columns: (l, up, fwd))
        var c = V3.zero
        for k in 0..<RagP.torsoN { c += q[k] }
        cen = c / Float(RagP.torsoN)
        org = cen - R * restC
        lastUp = up; lastLat = l
    }

    private func projectTorso() {
        fit(p)
        for k in 0..<RagP.torsoN { p[k] = cen + R * off[k] }
    }

    private func limits() {
        let up = R.columns.1
        let Rt = R.transpose
        // neck: the head stays in a ~65 degree cone over the chest
        let c = p[RagP.chest]
        let dh: V3 = p[RagP.head] - c
        let lh = simd_length(dh)
        if lh > 1e-5 {
            let dn = dh / lh
            let ca = simd_dot(dn, up)
            if ca < 0.42 {
                let perp = ragNorm(dn - up * ca, R.columns.2)
                let want: V3 = c + (up * 0.42 + perp * 0.9075) * neckLen
                p[RagP.head] += (want - p[RagP.head]) * 0.5
            }
        }
        legLimit(RagP.hipL, RagP.ftL, 1, Rt)
        legLimit(RagP.hipR, RagP.ftR, -1, Rt)
        armLimit(RagP.shL, RagP.elL, RagP.hdL, 1)
        armLimit(RagP.shR, RagP.elR, RagP.hdR, -1)
        // hands and elbows stay out of the belly (two squashed spheres along the spine)
        let c1: V3 = org + R * V3(0, 0.2 * sc, 0)
        let c2: V3 = org + R * V3(0, 0.46 * sc, 0)
        belly(RagP.elL, c1, c2, Rt); belly(RagP.hdL, c1, c2, Rt)
        belly(RagP.elR, c1, c2, Rt); belly(RagP.hdR, c1, c2, Rt)
    }

    /// Legs swing forward a lot, back a little, spread some, cross a little (in the torso frame).
    private func legLimit(_ hi: Int, _ fi: Int, _ sg: Float, _ Rt: simd_float3x3) {
        let base = p[hi]
        let dW: V3 = p[fi] - base
        let l = simd_length(dW)
        if l < 1e-5 { return }
        var b: V3 = Rt * (dW / l)
        var bad = false
        if b.z < -0.45 { b.z = -0.45; bad = true }
        let xo = b.x * sg
        if xo < -0.22 { b.x = -0.22 * sg; bad = true } else if xo > 0.8 { b.x = 0.8 * sg; bad = true }
        if b.y > 0.5 { b.y = 0.5; bad = true }
        if !bad { return }
        b = ragNorm(b, V3(0, -1, 0))
        let want: V3 = base + R * b * legLen
        p[fi] += (want - p[fi]) * 0.6
    }

    /// Elbows prefer to point back/out (no backwards bends), hands don't fold into the shoulder.
    private func armLimit(_ si: Int, _ ei: Int, _ hi: Int, _ sg: Float) {
        let s = p[si]
        let sh: V3 = p[hi] - s
        let l = simd_length(sh)
        let minL = (upperLen + foreLen) * 0.42
        if l < minL {
            let dir: V3 = l > 1e-5 ? sh / l : R * V3(0, -1, 0)
            p[hi] = s + dir * minL
            return
        }
        let a: V3 = sh / l
        let pole: V3 = R * V3(0.4 * sg, -0.3, -0.87)
        var pp: V3 = pole - a * simd_dot(pole, a)
        let ppl = simd_length(pp)
        if ppl < 0.3 { return }
        pp /= ppl
        let e: V3 = p[ei] - s
        let offv: V3 = e - a * simd_dot(e, a)
        let sd = simd_dot(offv, pp)
        if sd < 0 { p[ei] -= pp * (sd * 0.4) }
    }

    private func belly(_ i: Int, _ c1: V3, _ c2: V3, _ Rt: simd_float3x3) {
        let r0 = 0.25 * sc + rad[i]
        pushOut(i, c1, r0, Rt)
        pushOut(i, c2, r0, Rt)
    }

    private func pushOut(_ i: Int, _ c: V3, _ r0: Float, _ Rt: simd_float3x3) {
        let o: V3 = Rt * (p[i] - c)
        let os = V3(o.x / tW, o.y, o.z / tD)
        let l = simd_length(os)
        if l >= r0 || l < 1e-5 { return }
        let k = r0 / l
        let no = V3(os.x * k * tW, os.y * k, os.z * k * tD)
        p[i] = c + R * no
    }

    private func ground() {
        for i in 0..<RagP.count where p[i].y < rad[i] {
            p[i].y = rad[i]
            touch[i] = 1
        }
    }

    // MARK: Level

    /// Height of the solid in a map cell (0 = free). Matches WorldEnv: tall back/west walls, low cutaway walls,
    /// the counter, furniture and stations.
    @inline(__always) private func solidH(_ gx: Int, _ gz: Int) -> Float {
        switch level.type(GridPos(gx, gz)) {
        case .wall: return (gz == 2 || (gx == 2 && gz <= 12)) ? 3 : 0.92
        case .counter: return 1.05
        case .blocked: return 0.9
        default: return 0
        }
    }

    /// Keep particles out of walls, the counter and furniture: back out the side they came in from (never into a
    /// neighboring solid), or up onto the top of something low.
    private func levelCollide() {
        for i in 0..<RagP.count {
            var q = p[i]
            let r = rad[i]
            if !ragFinite(q) { continue }
            let x0 = Int(floor(q.x - r)), x1 = Int(floor(q.x + r))
            let z0 = Int(floor(q.z - r)), z1 = Int(floor(q.z + r))
            if x1 - x0 > 1 || z1 - z0 > 1 { continue }
            var hit: UInt8 = 0     // 1 = landed on top (bounces like the floor), 2 = side (friction only)
            for gz in z0...z1 {
                for gx in x0...x1 {
                    let h = solidH(gx, gz)
                    if h <= 0 || q.y - r >= h { continue }
                    let ex0 = Float(gx) - r, ex1 = Float(gx + 1) + r
                    let ez0 = Float(gz) - r, ez1 = Float(gz + 1) + r
                    if q.x <= ex0 || q.x >= ex1 || q.z <= ez0 || q.z >= ez1 { continue }
                    let o = x[i]
                    let low = q.y - r
                    let okXm = solidH(gx - 1, gz) <= low, okXp = solidH(gx + 1, gz) <= low
                    let okZm = solidH(gx, gz - 1) <= low, okZp = solidH(gx, gz + 1) <= low
                    let okUp = h < 2
                    if okUp && o.y - r >= h - 0.03 { q.y = h + r; hit = 1; continue }
                    if okXm && o.x <= ex0 { q.x = ex0; hit = max(hit, 2); continue }
                    if okXp && o.x >= ex1 { q.x = ex1; hit = max(hit, 2); continue }
                    if okZm && o.z <= ez0 { q.z = ez0; hit = max(hit, 2); continue }
                    if okZp && o.z >= ez1 { q.z = ez1; hit = max(hit, 2); continue }
                    // already inside: take the shortest allowed way out
                    var best: Float = 1e9, axis = -1
                    if okXm && q.x - ex0 < best { best = q.x - ex0; axis = 0 }
                    if okXp && ex1 - q.x < best { best = ex1 - q.x; axis = 1 }
                    if okZm && q.z - ez0 < best { best = q.z - ez0; axis = 2 }
                    if okZp && ez1 - q.z < best { best = ez1 - q.z; axis = 3 }
                    if okUp && h + r - q.y < best { best = h + r - q.y; axis = 4 }
                    switch axis {
                    case 0: q.x = ex0
                    case 1: q.x = ex1
                    case 2: q.z = ez0
                    case 3: q.z = ez1
                    case 4: q.y = h + r; hit = 1
                    default: break
                    }
                    if axis >= 0 && axis < 4 { hit = max(hit, 2) }
                }
            }
            if hit != 0 {
                p[i] = q
                if touch[i] == 0 || hit == 1 { touch[i] = hit }
            }
        }
    }

    // MARK: Checks

    /// False if anything went non-finite or the body flew away from the root.
    func sane(root: V3) -> Bool {
        for i in 0..<RagP.count {
            if !ragFinite(x[i]) || !ragFinite(v[i]) { return false }
        }
        return simd_length_squared(x[RagP.pelvis] - root) < 36
    }

    /// How upright the torso is (1 = standing, 0 = lying, -1 = upside down).
    var uprightness: Float { R.columns.1.y }

    /// Torso pose relative to the node (position of the pelvis + axes), for handing back to the animator.
    func torsoLocal(root: V3, yaw: Float) -> (pos: V3, rot: simd_float3x3) {
        fit(x)
        let iry = ragRotY(-yaw)
        return (iry * (org - root), iry * R)
    }

    // MARK: Rig out

    @inline(__always) private func setQ(_ n: SCNNode, _ q: simd_quatf, _ w: Float) {
        n.simdOrientation = w > 0.999 ? q : simd_slerp(n.simdOrientation, q, w)
    }

    @inline(__always) private func setP(_ n: SCNNode, _ pos: V3, _ w: Float) {
        n.simdPosition = w > 0.999 ? pos : simd_mix(n.simdPosition, pos, V3(repeating: w))
    }

    /// Pose the rig from the particles. `w` = 1 ragdoll only, < 1 blends with what pose() already wrote.
    func write(rig r: CharRig, root: V3, yaw: Float, w wIn: Float) {
        let w = saturate(wIn)
        if w < 0.001 { return }
        fit(x)
        let iry = ragRotY(-yaw)
        let Rt = R.transpose
        // body (hip pivot) + uniform scale (no squash while floppy)
        let bl: simd_float3x3 = iry * R
        setP(r.body, iry * (org - root), w)
        setQ(r.body, simd_quatf(bl), w)
        let sv = V3(repeating: sc)
        r.vis.simdScale = w > 0.999 ? sv : simd_mix(r.vis.simdScale, sv, V3(repeating: w))
        guard r.arms.count > 1, r.legs.count > 1 else { return }
        let down = V3(0, -1, 0)
        for side in 0..<2 {
            let si = side == 0 ? RagP.shL : RagP.shR
            let ei = side == 0 ? RagP.elL : RagP.elR
            let hi = side == 0 ? RagP.hdL : RagP.hdR
            let sW: V3 = org + R * rest[si]
            let d1 = ragNorm(Rt * (x[ei] - sW), down)
            let qu = ragArc(down, d1)
            let eW: V3 = sW + R * qu.act(V3(0, -upperLen, 0))
            let d2 = ragNorm(qu.inverse.act(Rt * (x[hi] - eW)), down)
            setQ(r.arms[side].pivot, qu, w)
            setQ(r.arms[side].fore, ragArc(down, d2), w)
            let hpi = side == 0 ? RagP.hipL : RagP.hipR
            let fi = side == 0 ? RagP.ftL : RagP.ftR
            let hW: V3 = org + R * rest[hpi]
            let dl = ragNorm(Rt * (x[fi] - hW), down)
            setQ(r.legs[side], ragArc(down, dl), w)
        }
        let nW: V3 = org + R * rest[RagP.chest]
        let dh = ragNorm(Rt * (x[RagP.head] - nW), V3(0, 1, 0))
        setQ(r.headPivot, ragArc(V3(0, 1, 0), dh), w)
        // the shadow follows the torso, not the root
        let cl: V3 = iry * (cen - root)
        setP(r.shadow, V3(cl.x, 0.025 - root.y, cl.z), w)
        let hs = 1 / (1 + max(0, cen.y - 0.35) * 0.45)
        let ss = V3(hs, 1, hs)
        r.shadow.simdScale = w > 0.999 ? ss : simd_mix(r.shadow.simdScale, ss, V3(repeating: w))
    }
}
