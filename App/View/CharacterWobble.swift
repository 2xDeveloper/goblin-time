import Foundation
import SceneKit
import simd

// Springy secondary motion while a character is on its feet (mode .normal):
// the head bobbles and lags turns, arms swing loose, the torso sways with inertia (lags when starting, overshoots
// when stopping, swings out on sharp turns), and hits on a standing body snap the head/torso away (whiplash).
// The offsets are added to the smoothed pose values (`cur`) right before pose() and taken back off right after
// (CharacterPhys.swift), so the procedural animator's own smoothing never sees them. Also raises the arms while
// holding someone overhead. A handful of springs per character: no SceneKit calls, no allocations.

/// Damped spring around 0. Implicit Euler, so it stays stable at any frame time.
struct WobSpring {
    var x: Float = 0
    var v: Float = 0

    mutating func step(_ w: Float, _ z: Float, _ dt: Float, _ lim: Float) {
        v = (v - dt * w * w * x) / (1 + dt * 2 * z * w + dt * dt * w * w)
        x += v * dt
        if x > lim { x = lim; if v > 0 { v = 0 } } else if x < -lim { x = -lim; if v < 0 { v = 0 } }
        if !x.isFinite || !v.isFinite { x = 0; v = 0 }
    }

    mutating func zero() { x = 0; v = 0 }
}

extension CharacterNode {
    /// Hook (CharacterNode.apply, before pose()): drive the wobble springs and add their offsets to `cur`.
    func physPre(_ s: CharSnap, dt: Float, time: Float) {
        let ph = phys
        ph.track(root: s.pos, yaw: yawCur, dt: dt)
        let live = s.mode == .normal && !ph.ragOn
        let sy = sin(yawCur), cy = cos(yawCur)
        if live {
            // inertia from the root's velocity change, in the character's frame (forward = +z, left = +x)
            let dvx = clampf(ph.dv.x, -3, 3), dvz = clampf(ph.dv.z, -3, 3)
            let dF = dvx * sy + dvz * cy
            let dL = dvx * cy - dvz * sy
            ph.tp.v -= dF * 0.62         // starting: lean back; stopping: pitch forward and overshoot (~10 deg)
            ph.tr.v += dL * 0.62         // turning: sway to the outside of the turn
            ph.hp.v -= dF * 1.05
            ph.hr.v += dL * 1.05
            ph.af.v -= dF * 1.3          // arms trail behind, then swing through
            ph.aoL.v -= dL * 1.3
            ph.aoR.v += dL * 1.3
            ph.hy.x -= clampf(ph.dYaw, -0.5, 0.5) * 0.35  // the head lags turns, then catches up
        }
        // whiplash: a fresh hit on a standing body snaps the head and torso away from the hitter
        if !ph.whipped && ph.hitAge < 0.15 {
            ph.whipped = true
            if live {
                let k = ph.hitStr
                let dF = ph.hitDir.x * sy + ph.hitDir.z * cy
                let dL = ph.hitDir.x * cy - ph.hitDir.z * sy
                ph.tp.v += dF * k * 7
                ph.tr.v -= dL * k * 7
                ph.hp.v += dF * k * 16
                ph.hr.v -= dL * k * 16
                ph.hy.v += (rnd() - 0.5) * k * 16
                ph.af.v -= dF * k * 6
                ph.aoL.v += k * 9
                ph.aoR.v += k * 9
                for i in 0..<pupV.count { pupV[i] += SIMD2(rnd() - 0.5, rnd() - 0.5) * (40 * k) }
            }
        }
        if live {
            ph.tp.step(10, 0.22, dt, 0.42)
            ph.tr.step(10, 0.22, dt, 0.42)
            ph.hp.step(13, 0.2, dt, 0.6)
            ph.hr.step(13, 0.2, dt, 0.6)
            ph.hy.step(9, 0.28, dt, 0.7)
            ph.af.step(8, 0.22, dt, 0.8)
            ph.aoL.step(8, 0.22, dt, 0.8)
            ph.aoR.step(8, 0.22, dt, 0.8)
        } else {
            ph.zeroWobble()
        }

        // holding someone overhead: arms go up under them
        let acting = actionKind != .none && actionT < actionDuration(actionKind)
        let holdTarget: Float = (s.holding != 0 && s.mode == .normal && !acting && !ph.ragOn) ? 1 : 0
        ph.holdW += (holdTarget - ph.holdW) * (1 - exp(-12 * dt))
        if ph.holdW < 0.001 { ph.holdW = 0 }
        if !live && ph.holdW == 0 { return }

        // offsets go into cur for pose(); physPost puts the saved values back
        let lo = CharPhys.savedLo
        for k in 0..<CharPhys.savedN { ph.saved[k] = cur[lo + k] }
        ph.savedOn = true
        if live {
            let ak: Float = s.carryCount > 0 ? 0.25 : 1     // keep the hands on a carried stack
            let tk: Float = 1 - min(Float(s.carryCount), 10) * 0.04   // tall stacks sway a bit less
            let tp = ph.tp.x * tk, tr = ph.tr.x * tk
            cur[CJ.pitch] += tp
            cur[CJ.roll] += tr
            cur[CJ.legL] += tp; cur[CJ.legR] += tp           // feet stay planted under the sway
            cur[CJ.legL + 1] -= tr; cur[CJ.legR + 1] += tr
            cur[CJ.hPitch] += ph.hp.x
            cur[CJ.hRoll] += ph.hr.x
            cur[CJ.hYaw] += ph.hy.x
            let swing = (ph.af.x + tp * 0.6) * ak             // arms hang loose: they mostly stay vertical
            cur[CJ.aL] += swing
            cur[CJ.aR] += swing
            cur[CJ.aL + 1] += (ph.aoL.x - tr * 0.6) * ak
            cur[CJ.aR + 1] += (ph.aoR.x + tr * 0.6) * ak
        }
        let k = ph.holdW
        if k > 0 {
            cur[CJ.aL] = lerpf(cur[CJ.aL], 2.8, k); cur[CJ.aR] = lerpf(cur[CJ.aR], 2.8, k)
            cur[CJ.aL + 1] = lerpf(cur[CJ.aL + 1], 0.28, k); cur[CJ.aR + 1] = lerpf(cur[CJ.aR + 1], 0.28, k)
            cur[CJ.aL + 2] = lerpf(cur[CJ.aL + 2], 0.45, k); cur[CJ.aR + 2] = lerpf(cur[CJ.aR + 2], 0.45, k)
            cur[CJ.aL + 3] = lerpf(cur[CJ.aL + 3], 0, k); cur[CJ.aR + 3] = lerpf(cur[CJ.aR + 3], 0, k)
        }
    }
}
