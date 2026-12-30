import Foundation
import SceneKit
import simd

// Floppy, funny bodies for CharacterNode (purely visual, local to each phone):
//   - hit(from:strength:) / flopOver(): public reactions. WorldRenderer forwards GameEvents via CharPhysHits.
//   - physPre (CharacterWobble.swift): springy head/arms/torso while standing, whiplash, holder arms.
//   - physPost (here): runs a ragdoll (CharacterRagdoll.swift) while knocked / flying / held / slipping / flopping,
//     then a quick stumble back into the procedural pose when the mode returns to .normal.
// The snapshot root stays authoritative: the torso is sprung to it, the head and limbs lag and flop around it.
// At most RagBudget.maxActive ragdolls run at once (closest to the camera focus first); everyone else keeps the
// procedural poses from CharacterPose.swift. Launch with -raghits to slap standing people at random (testing).

enum RagMode: UInt8 { case knocked, flying, held, slipping, flop }

/// Hands out at most `maxActive` ragdolls at a time, preferring characters near the camera focus.
final class RagBudget {
    static let shared = RagBudget()
    static let maxActive = 8

    private let lock = NSLock()
    private var owner = [ObjectIdentifier?](repeating: nil, count: RagBudget.maxActive)
    private var dist2 = [Float](repeating: 0, count: RagBudget.maxActive)
    private var seen = [Float](repeating: -100, count: RagBudget.maxActive)
    private var focus = V3(12.4, 0, 12.2)

    /// The point ragdolls are ranked by (WorldRenderer sets it to the local player / camera target every frame).
    func setFocus(_ p: V3) {
        guard ragFinite(p) else { return }
        lock.lock(); focus = p; lock.unlock()
    }

    /// Ask (every frame) to run a ragdoll. True = go ahead. A closer character can take a far one's slot.
    func request(_ who: ObjectIdentifier, at p: V3, time: Float) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let dx = p.x - focus.x, dz = p.z - focus.z
        var dd = dx * dx + dz * dz
        if !dd.isFinite { dd = 1e6 }
        var free = -1, worst = -1
        var worstD: Float = -1
        for i in 0..<RagBudget.maxActive {
            if owner[i] == who { dist2[i] = dd; seen[i] = time; return true }
            let stale = owner[i] == nil || abs(time - seen[i]) > 0.3
            if stale {
                if free < 0 { free = i }
            } else if dist2[i] > worstD {
                worstD = dist2[i]; worst = i
            }
        }
        var slot = free
        if slot < 0 && worst >= 0 && dd < worstD * 0.6 { slot = worst }
        if slot < 0 { return false }
        owner[slot] = who; dist2[slot] = dd; seen[slot] = time
        return true
    }

    func release(_ who: ObjectIdentifier) {
        lock.lock()
        for i in 0..<RagBudget.maxActive where owner[i] == who { owner[i] = nil }
        lock.unlock()
    }
}

/// Per-character state: root tracking, wobble springs, pending hits and the ragdoll. Owned by CharacterNode.phys.
final class CharPhys {
    static let savedLo = CJ.pitch
    static let savedN = CJ.legR + 2 - CJ.pitch
    static let debugHits = DebugFlags.has("-raghits")

    // root tracking (world)
    var haveRoot = false
    var lastRoot = V3.zero
    var rootVel = V3.zero
    var dv = V3.zero                 // change of the smoothed root velocity this frame
    var lastYaw: Float = 0
    var dYaw: Float = 0
    // wobble springs (radians)
    var tp = WobSpring(), tr = WobSpring()           // torso pitch / roll
    var hp = WobSpring(), hr = WobSpring(), hy = WobSpring()   // head pitch / roll / yaw
    var af = WobSpring()                             // arm swing (both)
    var aoL = WobSpring(), aoR = WobSpring()         // arm spread per side
    var holdW: Float = 0
    var saved = [Float](repeating: 0, count: CharPhys.savedN)
    var savedOn = false
    // hits
    var hitDir = V3(0, 0, -1)
    var hitStr: Float = 0
    var hitAge: Float = 99
    var hitKicked = true
    var whipped = true
    var flopAge: Float = 99
    var debugT: Float = 1
    // ragdoll
    var rag: CharRagdoll?
    var ragOn = false
    var recovering = false
    var recoverT: Float = 0
    var recoverDur: Float = 0.42
    var mode: RagMode = .knocked
    var modeT: Float = 0
    var lastTime: Float = 0
    var plankDone = false
    var twitchT: Float = 0.8
    var flailT: Float = 0.2
    var lift: Float = 0              // torso height over the root the anchor eases toward (held / flying)

    deinit { RagBudget.shared.release(ObjectIdentifier(self)) }

    func track(root: V3, yaw: Float, dt: Float) {
        if !haveRoot || !ragFinite(root) {
            haveRoot = ragFinite(root)
            lastRoot = root; lastYaw = yaw
            rootVel = .zero; dv = .zero; dYaw = 0
            return
        }
        let step: V3 = root - lastRoot
        if simd_length_squared(step) > 9 || dt <= 0 {
            rootVel = .zero; dv = .zero      // teleport: no inertia kick
        } else {
            let raw: V3 = step / dt
            let k = 1 - exp(-dt / 0.045)
            var nv: V3 = rootVel + (raw - rootVel) * k
            let l2 = simd_length_squared(nv)
            if !l2.isFinite { nv = .zero } else if l2 > 625 { nv *= 25 / l2.squareRoot() }
            dv = nv - rootVel
            rootVel = nv
        }
        dYaw = angleDelta(lastYaw, yaw)
        if !dYaw.isFinite { dYaw = 0 }
        lastRoot = root; lastYaw = yaw
    }

    func zeroWobble() {
        tp.zero(); tr.zero(); hp.zero(); hr.zero(); hy.zero(); af.zero(); aoL.zero(); aoR.zero()
    }
}

extension CharacterNode {
    // MARK: Public

    /// Visual hit reaction. `from` = where the hit came from (world), `strength` ~0.4 (pizza) ... 1.4 (car).
    /// A standing character gets a whiplash; a ragdolling one (or one the snapshot knocks down within ~0.4 s,
    /// e.g. a client that sees the event before the mode change) gets kicked.
    func hit(from: V3, strength: Float) {
        let ph = phys
        let me = simdPosition
        var d = V3(me.x - from.x, 0, me.z - from.z)
        let l = simd_length(d)
        if l > 0.02 && l.isFinite { d /= l } else { d = -V3(sin(yawCur), 0, cos(yawCur)) }
        let st: Float = strength.isFinite ? clampf(strength, 0, 2) : 0.5
        if ph.hitAge < 0.12 {
            // the same hit reported twice (slap + knock): keep the stronger one
            if st > ph.hitStr { ph.hitStr = st }
            if !ph.hitKicked { ph.hitDir = d }
            return
        }
        ph.hitDir = d; ph.hitStr = st; ph.hitAge = 0
        ph.hitKicked = false; ph.whipped = false
    }

    /// The flop emote: go down stiff as a plank, then go limp.
    func flopOver() { phys.flopAge = 0 }

    // MARK: Hook (CharacterNode.apply, after pose())

    func physPost(_ s: CharSnap, dt: Float, time: Float) {
        let ph = phys
        if ph.savedOn {
            let lo = CharPhys.savedLo
            for k in 0..<CharPhys.savedN { cur[lo + k] = ph.saved[k] }
            ph.savedOn = false
        }
        ph.hitAge += dt
        ph.flopAge += dt
        if CharPhys.debugHits && s.mode == .normal && !ph.ragOn {
            ph.debugT -= dt
            if ph.debugT <= 0 {
                ph.debugT = 1.1 + rnd() * 1.6
                let a = rnd() * 6.283
                if rnd() < 0.15 { flopOver() } else { hit(from: s.pos + V3(cos(a), 0, sin(a)), strength: 0.35 + rnd() * 0.65) }
            }
        }

        // which ragdoll the snapshot calls for
        var want: RagMode? = nil
        switch s.mode {
        case .knocked: want = .knocked
        case .flying: want = .flying
        case .held: want = .held
        case .slipping: want = .slipping
        case .normal:
            if (s.anim == .dance && s.emote == .flop) || (CharPhys.debugHits && ph.flopAge < 1.6) { want = .flop }
        case .diving: break
        }
        if want == .knocked && (ph.flopAge < 0.7 || (ph.ragOn && !ph.recovering && ph.mode == .flop)) { want = .flop }

        // hidden for a while, or a new scene clock: drop the old state
        if ph.ragOn && (time - ph.lastTime > 0.3 || time < ph.lastTime - 0.001) { ragStop() }

        let me = ObjectIdentifier(ph)
        if let m = want {
            let ok = RagBudget.shared.request(me, at: s.pos, time: time)
            if !ph.ragOn {
                if ok { ragStart(m, s, time: time) }
            } else if !ok {
                if !ph.recovering { ragRecover(0.22, s) }      // a closer character took the slot
            } else {
                if ph.recovering { ph.recovering = false }      // knocked again while getting up
                if m != ph.mode { ragEnter(m, from: ph.mode, s) }
            }
        } else if ph.ragOn {
            _ = RagBudget.shared.request(me, at: s.pos, time: time)
            if !ph.recovering { ragRecover(0.42, s) }
        }
        if ph.ragOn { ragRun(s, dt: dt, time: time) }
    }

    // MARK: Ragdoll control

    private func ragStart(_ m: RagMode, _ s: CharSnap, time: Float) {
        let ph = phys
        if ph.rag == nil { ph.rag = CharRagdoll(rig: rig, seed: rngState) }
        guard let rag = ph.rag else { return }
        rag.capture(rig: rig, root: s.pos, yaw: yawCur)
        rag.seed(vel: ph.rootVel)
        if !rag.sane(root: s.pos) {
            rag.seed(vel: .zero)
            if !rag.sane(root: s.pos) { RagBudget.shared.release(ObjectIdentifier(ph)); return }
        }
        ph.ragOn = true
        ph.recovering = false
        ph.lastTime = time
        ph.plankDone = false
        ph.twitchT = 0.7 + rnd() * 0.6
        ph.flailT = 0.05
        ph.zeroWobble()
        ragEnter(m, from: nil, s)
        for i in 0..<pupV.count { pupV[i] += SIMD2(rnd() - 0.5, rnd() - 0.5) * 35 }
    }

    /// Mode-start impulses (also on a mode change while already floppy).
    private func ragEnter(_ m: RagMode, from old: RagMode?, _ s: CharSnap) {
        let ph = phys
        ph.mode = m
        ph.modeT = 0
        guard let rag = ph.rag else { return }
        ph.lift = clampf(rag.cen.y - s.pos.y, -3, 3)    // anchors ease from where the torso is now
        let fwd = V3(sin(yawCur), 0, cos(yawCur))
        let flat = V3(ph.rootVel.x, 0, ph.rootVel.z)
        switch m {
        case .flying:
            // tumble head over heels around the axis across the travel direction
            let dir = simd_length_squared(flat) > 1 ? ragNorm(flat, fwd) : fwd
            let axis = ragNorm(simd_cross(V3(0, 1, 0), dir), V3(1, 0, 0))
            rag.spin(axis * (6 + rnd() * 5))
            rag.push(RagP.hdL, V3(rnd() - 0.5, 1.5, rnd() - 0.5) * 3)
            rag.push(RagP.hdR, V3(rnd() - 0.5, 1.5, rnd() - 0.5) * 3)
        case .slipping:
            // banana peel: feet shoot up and forward, the head goes back
            let mv = ragNorm(flat, fwd)
            rag.push(RagP.ftL, mv * 4.5 + V3(0, 6.0, 0))
            rag.push(RagP.ftR, mv * 3.8 + V3(0, 6.6, 0))
            rag.push(RagP.hipL, mv * 1.6 + V3(0, 1.6, 0))
            rag.push(RagP.hipR, mv * 1.6 + V3(0, 1.6, 0))
            rag.push(RagP.pelvis, mv * 1.6 + V3(0, 1.4, 0))
            rag.push(RagP.chest, mv * -0.8)
            rag.push(RagP.head, mv * -2.2)
            rag.push(RagP.hdL, V3(rnd() - 0.5, 4, rnd() - 0.5))
            rag.push(RagP.hdR, V3(rnd() - 0.5, 4, rnd() - 0.5))
        case .flop:
            // tip over (usually backwards) stiff as a board
            let side = rnd() < 0.3 ? fwd : -fwd
            let wob = V3(fwd.z, 0, -fwd.x) * ((rnd() - 0.5) * 0.8)
            let d = ragNorm(side + wob, -fwd)
            rag.push(RagP.chest, d * 1.4)
            rag.push(RagP.head, d * 1.8)
            rag.push(RagP.shL, d * 1.2)
            rag.push(RagP.shR, d * 1.2)
        case .knocked:
            if old == .flying {
                // slap down on landing
                rag.pushTorso(V3(0, -2.6, 0))
                rag.push(RagP.head, V3(0, -1.6, 0))
            }
        case .held:
            break
        }
    }

    /// Hand the body back to the procedural animator: it gets up from where the ragdoll lies.
    private func ragRecover(_ dur: Float, _ s: CharSnap) {
        let ph = phys
        ph.recovering = true
        ph.recoverT = 0
        ph.recoverDur = dur
        guard let rag = ph.rag else { return }
        let (pl, M) = rag.torsoLocal(root: s.pos, yaw: yawCur)
        let pitch = atan2(-M.columns.2.y, M.columns.2.z)
        let twist = asin(clampf(M.columns.2.x, -1, 1))
        let roll = atan2(-M.columns.1.x, M.columns.0.x)
        let sc = max(0.2, rig.scale)
        let by = pl.y / sc - rig.hip, bz = pl.z / sc
        if pitch.isFinite && twist.isFinite && roll.isFinite && by.isFinite && bz.isFinite {
            cur[CJ.pitch] = pitch
            cur[CJ.twist] = twist
            cur[CJ.roll] = roll
            cur[CJ.bodyY] = clampf(by, -1, 1)
            cur[CJ.bodyZ] = clampf(bz, -1, 1)
            cur[CJ.tumble] = 0
            tumblePhase = 0
            sq = 0; sqV = 0
        }
    }

    private func ragStop() {
        let ph = phys
        ph.ragOn = false
        ph.recovering = false
        RagBudget.shared.release(ObjectIdentifier(ph))
    }

    private func ragRun(_ s: CharSnap, dt: Float, time: Float) {
        let ph = phys
        guard let rag = ph.rag else { ph.ragOn = false; return }
        ph.modeT += dt
        ph.lastTime = time
        let root = s.pos
        let sc = max(0.2, rig.scale)
        rag.capture(rig: rig, root: root, yaw: yawCur)
        var d = RagDrive()
        d.anchorVel = ph.rootVel
        var w: Float = 1
        if ph.recovering {
            // stumble up: everything springs toward the procedural pose harder and harder, then blends out
            ph.recoverT += dt
            let u = saturate(ph.recoverT / max(ph.recoverDur, 0.05))
            if u >= 1 { ragStop(); return }
            let e = u * u * (3 - 2 * u)
            let k = lerpf(7, 34, e)
            d.orientK = k * k; d.orientD = 2 * 0.85 * k
            d.orientRot = rag.procRot; d.orientPos = rag.procPos
            d.muscleK = k * k; d.muscleD = 2 * 0.8 * k
            d.damp = 1
            let b = saturate((u - 0.3) / 0.7)
            w = 1 - b * b * (3 - 2 * b)
        } else {
            switch ph.mode {
            case .knocked:
                knockedDrive(&d, root)
            case .flop:
                if !ph.plankDone && ph.modeT < 0.85 && rag.uprightness > 0.35 {
                    d.anchor = V3(root.x, 0, root.z); d.anchorY = false
                    d.anchorK = 9; d.anchorD = 6
                    d.frozenPose = true
                    d.muscleK = 34 * 34; d.muscleD = 2 * 0.9 * 34
                    d.damp = 0.2
                } else {
                    ph.plankDone = true
                    knockedDrive(&d, root)
                }
            case .flying:
                ph.lift += (0.75 * sc - ph.lift) * (1 - exp(-10 * dt))
                d.anchor = root + V3(0, ph.lift, 0)
                d.anchorK = 20 * 20; d.anchorD = 2 * 0.8 * 20
                d.muscleK = 8 * 8; d.muscleD = 2 * 0.45 * 8
                d.drag = 1.8; d.damp = 0.15
            case .held:
                // lying across the holder's raised arms, face down, wriggling
                let fwd = V3(sin(yawCur), 0, cos(yawCur))
                let face = V3(0, -1, 0)
                let lat = simd_cross(fwd, face)
                let wig = sin(time * 5.3 + phaseOff) * 0.22 + (actionKind == .escape && actionT < 0.8 ? sin(time * 23) * 0.5 : 0)
                let cw = cos(wig), sw = sin(wig)
                let lat2: V3 = lat * cw + face * sw
                let face2: V3 = face * cw - lat * sw
                let rot = simd_float3x3(columns: (lat2, fwd, face2))
                // the sim sets held yaw = holder yaw + pi/2: rest on the raised hands, just in front of the head
                let holderFwd = V3(sin(yawCur - .pi / 2), 0, cos(yawCur - .pi / 2))
                ph.lift += (0.1 - ph.lift) * (1 - exp(-10 * dt))
                let cT: V3 = root + V3(0, ph.lift, 0) + holderFwd * 0.22
                d.orientRot = rot
                d.orientPos = cT - rot * rag.restC
                d.orientK = 16 * 16; d.orientD = 2 * 0.5 * 16
                d.muscleK = 7 * 7; d.muscleD = 2 * 0.35 * 7
                d.drag = 1.2
            case .slipping:
                d.anchor = V3(root.x, 0, root.z); d.anchorY = false
                d.anchorK = 8 * 8; d.anchorD = 2 * 0.8 * 8
                d.muscleK = 5 * 5; d.muscleD = 2 * 0.5 * 5
                d.gScale = 1.6
                d.drag = 0.4
            }
            // a pending hit lands on the ragdoll
            if !ph.hitKicked && ph.hitAge < 0.45 {
                ph.hitKicked = true
                rag.kick(dir: ph.hitDir, strength: ph.hitStr)
            }
            jiggle(rag, s, dt: dt)
        }
        rag.step(dt: dt, drive: d)
        if !rag.sane(root: root) {
            rag.seed(vel: .zero)
            if !rag.sane(root: root) { ragStop(); return }
        }
        rag.write(rig: rig, root: root, yaw: yawCur, w: w)
        if rag.impact > 3.5 {
            let k = min(rag.impact, 12) * 4
            for i in 0..<pupV.count { pupV[i] += SIMD2(rnd() - 0.5, rnd() - 0.5) * k }
        }
    }

    private func knockedDrive(_ d: inout RagDrive, _ root: V3) {
        d.anchor = V3(root.x, 0, root.z); d.anchorY = false
        d.anchorK = 9 * 9; d.anchorD = 2 * 0.8 * 9
        d.muscleK = 3.2 * 3.2; d.muscleD = 2 * 0.6 * 3.2
        d.damp = phys.modeT > 1.0 ? 1.6 : 0.35
        d.drag = 0.3
    }

    /// Twitches on the floor, flailing in the air.
    private func jiggle(_ rag: CharRagdoll, _ s: CharSnap, dt: Float) {
        let ph = phys
        switch ph.mode {
        case .knocked, .flop:
            if ph.modeT < 0.6 || (ph.mode == .flop && !ph.plankDone) { return }
            ph.twitchT -= dt
            if ph.twitchT > 0 { return }
            ph.twitchT = (s.flags.contains(.dizzy) ? 0.35 : 0.6) + rnd() * 0.9
            let up = 1.6 + rnd() * 1.8
            rag.push(limb(Int(rnd() * 4.99)), V3((rnd() - 0.5) * 2.4, up, (rnd() - 0.5) * 2.4))
        case .held, .flying:
            ph.flailT -= dt
            if ph.flailT > 0 { return }
            let escaping = actionKind == .escape && actionT < 0.8
            ph.flailT = (escaping ? 0.05 : 0.08) + rnd() * 0.12
            let amp: Float = ph.mode == .held ? (escaping ? 5 : 3.2) : 2.4
            rag.push(limb(Int(rnd() * 3.99)), V3(rnd() - 0.5, rnd() - 0.35, rnd() - 0.5) * (amp * 2))
        case .slipping:
            break
        }
    }

    @inline(__always) private func limb(_ i: Int) -> Int {
        switch i {
        case 0: return RagP.hdL
        case 1: return RagP.hdR
        case 2: return RagP.ftL
        case 3: return RagP.ftR
        default: return RagP.head
        }
    }
}

/// GameEvents -> visual hit reactions. Called by WorldRenderer.handle(events:snapshot:) for every event.
enum CharPhysHits {
    static func react(_ e: GameEvent, actors: ActorSet, snapshot: WorldSnapshot) {
        switch e.kind {
        case .slap: hit(actors, snapshot, victim: e.b, by: e.a, 0.75)
        case .knock: if e.b != 0 { hit(actors, snapshot, victim: e.a, by: e.b, 0.6) }
        case .tackleHit: hit(actors, snapshot, victim: e.b, by: e.a, 1.15)
        case .bonk: hit(actors, snapshot, victim: e.b, by: e.a, 0.85)
        case .goblinBonk: if e.b != 0 { hit(actors, snapshot, victim: e.a, by: e.b, 0.8) }
        case .splat: if e.b != 0 { hit(actors, snapshot, victim: e.a, by: e.b, 0.45) }
        case .yeet:
            // thrown along the thrower's facing
            guard e.b != 0, let n = actors.entries[e.b]?.node else { return }
            let yaw = snapshot.char(e.a)?.yaw ?? n.yawCur
            let f = dirOf(yaw: yaw)
            n.hit(from: n.simdPosition - V3(f.x, 0, f.y), strength: 0.9)
        case .carHit:
            guard e.a != 0, let n = actors.entries[e.a]?.node else { return }
            let me = n.simdPosition
            var from = me - V3(sin(n.yawCur), 0, cos(n.yawCur))
            var best: Float = 1e9
            for c in snapshot.cars {
                let dd = dist2D(c.pos, me)
                if dd < best { best = dd; from = c.pos }
            }
            n.hit(from: from, strength: 1.4)
        case .emote:
            if e.value == Int32(Emote.flop.rawValue) { actors.entries[e.a]?.node.flopOver() }
        default:
            break
        }
    }

    private static func hit(_ actors: ActorSet, _ snap: WorldSnapshot, victim: EntityID, by: EntityID, _ s: Float) {
        guard victim != 0, victim != by, let n = actors.entries[victim]?.node else { return }
        var from: V3? = nil
        if by != 0 { from = actors.entries[by]?.node.simdPosition ?? snap.char(by)?.pos }
        n.hit(from: from ?? (n.simdPosition - V3(sin(n.yawCur), 0, cos(n.yawCur))), strength: s)
    }
}
