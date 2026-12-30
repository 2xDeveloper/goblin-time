import Foundation
import SceneKit
import UIKit
import simd

// The pose solver: turns a CharSnap into target joint values (solve), then pushes the smoothed values onto the
// rig nodes and drives the face, props and effects (pose). Conventions:
//   arm fwd  > 0 swings the arm forward/up (3.1 = straight up), out > 0 spreads it away from the body,
//   elbowFwd > 0 bends the forearm forward/up, elbowOut > 0 bends it outward/up (flex).
//   pitch    > 0 leans forward (face down), < 0 leans back (face up).

private func easeOut(_ x: Float) -> Float { let u = saturate(x); return 1 - (1 - u) * (1 - u) }
private func easeInOut(_ x: Float) -> Float { let u = saturate(x); return u * u * (3 - 2 * u) }

extension CharacterNode {
    @inline(__always) private func arm(_ side: Int, _ f: Float, _ o: Float, _ ef: Float, _ ez: Float = 0) {
        let b = side == 0 ? CJ.aL : CJ.aR
        tgt[b] = f; tgt[b + 1] = o; tgt[b + 2] = ef; tgt[b + 3] = ez
    }
    @inline(__always) private func arms2(_ f: Float, _ o: Float, _ ef: Float, _ ez: Float = 0) {
        arm(0, f, o, ef, ez); arm(1, f, o, ef, ez)
    }
    @inline(__always) private func leg(_ side: Int, _ f: Float, _ o: Float = 0.05) {
        let b = side == 0 ? CJ.legL : CJ.legR
        tgt[b] = f; tgt[b + 1] = o
    }

    func solve(_ s: CharSnap, dt: Float, time: Float) {
        for i in 0..<CJ.count { tgt[i] = 0 }
        let ph = phaseOff
        let t = time
        let sp = s.speed
        var anim = s.anim
        let f = s.flags
        if f.contains(.onFire) && anim == .none { anim = .panic }
        let sitting = f.contains(.sitting) || anim == .sit
        let mode = s.mode
        let moving = sp > 0.25 && mode == .normal && !sitting
        let walkAmt: Float = moving ? saturate(sp / 2.6) : 0
        let isSneak = anim == .sneak
        if moving { walkPhase += sp * dt * (isSneak ? 1.7 : 2.3) }
        let sw = sin(walkPhase)
        let breathe = sin(t * 2.2 + ph)
        var yellMood: Float = 0          // forces the angry face
        var mouth: Float = 0
        var lid: Float = lidBaseNow
        var showSlice = false
        var tears = f.contains(.crying)

        // ---- idle + walk base ----
        tgt[CJ.bodyY] = breathe * 0.012
        tgt[CJ.hRoll] = sin(t * 0.9 + ph) * 0.05
        tgt[CJ.hPitch] = sin(t * 0.7 + ph * 2) * 0.03
        arms2(0.04, 0.13, 0.0)
        tgt[CJ.aL + 1] = 0.13 + breathe * 0.03; tgt[CJ.aR + 1] = 0.13 - breathe * 0.03
        tgt[CJ.aL] = sin(t * 1.3 + ph) * 0.05; tgt[CJ.aR] = -sin(t * 1.3 + ph) * 0.05
        leg(0, 0); leg(1, 0)
        let shoeLvl = rig.shoeBuilt
        let skating = moving && shoeLvl >= 3 && sp > 1 && !isSneak
        let wheelShoes = moving && shoeLvl == 2 && sp > 1 && !isSneak
        if skating {
            skateStride(sp: sp, dt: dt, level: shoeLvl)
        } else if wheelShoes {
            wheelShoeStride(sp: sp, dt: dt)
        } else if moving {
            let a = 0.8 * walkAmt
            leg(0, sw * a, 0.05); leg(1, -sw * a, 0.05)
            arm(0, -sw * a * 1.05, 0.1, 0.25 + 0.5 * walkAmt * max(0, -sw)); arm(1, sw * a * 1.05, 0.1, 0.25 + 0.5 * walkAmt * max(0, sw))
            tgt[CJ.bodyY] += abs(sin(walkPhase)) * 0.075 * walkAmt
            tgt[CJ.roll] = sw * 0.08 * walkAmt
            tgt[CJ.twist] = sw * 0.12 * walkAmt
            tgt[CJ.pitch] = 0.07 + min(sp, 5.5) * 0.03
            tgt[CJ.hRoll] += -sw * 0.06 * walkAmt
            tgt[CJ.hPitch] += abs(sin(walkPhase + 1.2)) * 0.06 * walkAmt
        }

        // ---- carrying ----
        let carrying = s.carryCount > 0 && mode == .normal
        if carrying {
            let n = Float(min(Int(s.carryCount), 10))
            let wob = sin(t * 8 + ph) * 0.03 * (0.3 + n / 10)
            arm(0, 1.3 + wob, -0.24, 0.2); arm(1, 1.3 - wob, -0.24, 0.2)
            tgt[CJ.pitch] += -0.06 - n * 0.008
            tgt[CJ.roll] += sin(t * 4.3 + ph) * 0.03 * (n / 10 + 0.3)
        }

        // ---- sitting overlay ----
        if sitting {
            tgt[CJ.bodyY] = -0.3 + breathe * 0.008
            leg(0, 1.5, 0.1); leg(1, 1.5, 0.1)
            if !carrying { arm(0, 0.55, 0.05, 0.9); arm(1, 0.55, 0.05, 0.9) }
            tgt[CJ.pitch] = 0.03
        }

        // ---- animations ----
        switch anim {
        case .work:
            let k = sin(t * 11 + ph)
            arm(0, 1.0 + k * 0.4, 0.1, 0.5 + k * 0.2); arm(1, 1.0 - k * 0.4, 0.1, 0.5 - k * 0.2)
            tgt[CJ.pitch] = 0.2 + k * 0.05; tgt[CJ.bodyY] += -0.04 + abs(k) * 0.02
            tgt[CJ.hPitch] = 0.2
            mouth = 0.0
        case .eat:
            showSlice = true
            let chew = sin(t * 15 + ph)
            arm(1, 1.0, -0.15, 2.0); arm(0, 0.35, 0.2, 0.9)
            tgt[CJ.hPitch] = -0.12 + chew * 0.03
            mouth = 0.2 + max(0, chew) * 0.3
        case .rage:
            yellMood = 1
            let k = sin(t * 14 + ph)
            leg(0, max(0, k) * 0.7, 0.2); leg(1, max(0, -k) * 0.7, 0.2)
            arm(0, 0.9 + sin(t * 33) * 0.25, 0.35, 1.2); arm(1, 0.9 + sin(t * 33 + 1) * 0.25, 0.35, 1.2)
            tgt[CJ.bodyY] = abs(k) * 0.09
            tgt[CJ.pitch] = 0.22
            tgt[CJ.roll] = sin(t * 28) * 0.06
            tgt[CJ.hRoll] = sin(t * 30) * 0.12
            tgt[CJ.hPitch] = 0.25
            mouth = 0.55 + sin(t * 20) * 0.15
        case .sneak:
            tgt[CJ.bodyY] = -0.2; tgt[CJ.pitch] = 0.28
            arm(0, 1.6, 0.3, 1.0); arm(1, 1.6, 0.3, 1.0)
            if !moving { leg(0, 0.35); leg(1, -0.2) } else { leg(0, sw * 0.45 + 0.3); leg(1, -sw * 0.45 + 0.3) }
            tgt[CJ.hPitch] = -0.1; tgt[CJ.hYaw] = sin(t * 2 + ph) * 0.6
            lid = max(lid, 0.3)
        case .panic:
            let k = sin(t * 12 + ph)
            arm(0, 3.0 + k * 0.4, 0.45 + k * 0.1, 0.2); arm(1, 3.0 - k * 0.4, 0.45 - k * 0.1, 0.2)
            if !moving { tgt[CJ.bodyY] = abs(sin(t * 9 + ph)) * 0.12; leg(0, sin(t * 18) * 0.5); leg(1, -sin(t * 18) * 0.5) }
            tgt[CJ.hRoll] = sin(t * 17) * 0.14
            tgt[CJ.roll] += sin(t * 9) * 0.05
            mouth = 0.85
        case .film:
            arm(1, 1.55, -0.1, 1.5); arm(0, 1.0, -0.2, 1.7)
            tgt[CJ.hPitch] = 0.05; tgt[CJ.roll] = sin(t * 1.8 + ph) * 0.05
            tgt[CJ.hYaw] = sin(t * 1.3 + ph) * 0.2
            mouth = 0.1 + max(0, sin(t * 8)) * 0.2
        case .fight:
            let k = sin(t * 15 + ph)
            arm(0, 1.0 + k * 1.0, 0.3, 1.3); arm(1, 1.0 - k * 1.0, 0.3, 1.3)
            tgt[CJ.bodyY] = abs(sin(t * 15)) * 0.1
            tgt[CJ.twist] = k * 0.5
            tgt[CJ.pitch] = 0.2
            tgt[CJ.hRoll] = sin(t * 11) * 0.2
            leg(0, sin(t * 9) * 0.4, 0.2); leg(1, -sin(t * 9) * 0.4, 0.2)
            yellMood = 1; mouth = 0.5
        case .cheer:
            let k = abs(sin(t * 9 + ph))
            arm(0, 3.0, 0.5, 0.2); arm(1, 3.0, 0.5, 0.2)
            tgt[CJ.bodyY] = k * 0.2
            leg(0, k * 0.5); leg(1, k * 0.5)
            mouth = 0.8; tgt[CJ.hPitch] = -0.15
        case .cry:
            tears = true
            let k = sin(t * 17 + ph)
            arm(0, 1.7, -0.45, 2.3); arm(1, 1.7, -0.45, 2.3)
            tgt[CJ.bodyY] = -0.03 + k * 0.012
            tgt[CJ.pitch] = 0.18; tgt[CJ.hPitch] = 0.3 + k * 0.03
            tgt[CJ.roll] = sin(t * 2.4) * 0.05
            mouth = 0.6 + k * 0.1
        case .dance:
            switch s.emote {
            case .griddy:
                let k = sin(t * 8 + ph)
                leg(0, max(0, k) * 0.9, 0.25); leg(1, max(0, -k) * 0.9, 0.25)
                arm(0, 0.8 + k * 0.7, 0.5, 0.9); arm(1, 0.8 - k * 0.7, 0.5, 0.9)
                tgt[CJ.bodyY] = abs(k) * 0.07 - 0.06
                tgt[CJ.roll] = k * 0.1; tgt[CJ.twist] = k * 0.2
                tgt[CJ.hRoll] = -k * 0.15; mouth = 0.15
            case .laugh:
                let k = sin(t * 20 + ph)
                arm(1, 1.5, -0.15, 0.0); arm(0, 0.9, -0.35, 1.7)
                tgt[CJ.pitch] = -0.32 + k * 0.05
                tgt[CJ.bodyY] = abs(k) * 0.03
                tgt[CJ.hPitch] = -0.35; tgt[CJ.hRoll] = k * 0.06
                mouth = 1.0; lid = 0.6
                leg(0, 0.1); leg(1, -0.1)
            case .auraFarm:
                let k = sin(t * 1.9 + ph)
                tgt[CJ.roll] = k * 0.12; tgt[CJ.twist] = k * 0.15; tgt[CJ.bodyY] = -abs(k) * 0.03
                arm(1, 0.4, 1.1, 0.0, 0.5 + sin(t * 6) * 0.4); arm(0, 0.15, 0.25, 0.4)
                tgt[CJ.hPitch] = -0.18; tgt[CJ.hRoll] = -k * 0.12
                lid = 0.5; mouth = 0.0
                leg(0, 0.0 + max(0, k) * 0.2); leg(1, max(0, -k) * 0.2)
            case .flex:
                let k = sin(t * 12)
                arm(0, 0.2, 1.45, 0.0, 1.7); arm(1, 0.2, 1.45, 0.0, 1.7)
                tgt[CJ.bodyY] = 0.02 + abs(k) * 0.015
                tgt[CJ.pitch] = -0.08; tgt[CJ.hPitch] = -0.12
                leg(0, 0.0, 0.3); leg(1, 0.0, 0.3)
                mouth = 0.25; yellMood = 0.6
            case .sixSeven:
                let k = sin(t * 7.5 + ph)
                arm(0, 1.25 + k * 0.55, -0.05, 0.9); arm(1, 1.25 - k * 0.55, -0.05, 0.9)
                tgt[CJ.bodyY] = abs(k) * 0.03
                tgt[CJ.hPitch] = 0.05; tgt[CJ.hRoll] = k * 0.12
                mouth = 0.1; lid = 0.35
            default:
                arms2(3.0, 0.4, 0.2)
            }
        case .inspect:
            let k = sin(t * 22)
            arm(0, 1.05, -0.35, 1.5); arm(1, 1.2 + k * 0.05, -0.15, 1.8 + k * 0.15)
            tgt[CJ.hPitch] = 0.32; tgt[CJ.pitch] = 0.06
            tgt[CJ.hYaw] = sin(t * 0.8 + ph) * 0.2
            lid = max(lid, 0.3)
        case .mop:
            let k = sin(t * 5 + ph)
            arm(0, 1.0, -0.1, 0.1); arm(1, 1.0, -0.05, 0.2)
            tgt[CJ.pitch] = 0.22; tgt[CJ.twist] = k * 0.35
            tgt[CJ.bodyY] = -0.03
            tgt[CJ.hPitch] = 0.2
            if !moving { leg(0, k * 0.25); leg(1, -k * 0.25) }
        case .wait:
            let k = max(0, sin(t * 8 + ph))
            arm(0, 0.75, -0.55, 2.2); arm(1, 0.75, -0.55, 2.2)
            if !moving { leg(0, k * 0.35) }
            tgt[CJ.hRoll] = sin(t * 1.1 + ph) * 0.1 + 0.05
            tgt[CJ.roll] = sin(t * 1.4 + ph) * 0.03
            lid = max(lid, 0.2)
        case .order:
            let k = sin(t * 5 + ph), k2 = sin(t * 4.1 + ph + 1)
            arm(0, 0.9 + k * 0.3, 0.3, 1.2 + k2 * 0.4); arm(1, 0.9 + k2 * 0.3, 0.3, 1.2 + k * 0.4)
            tgt[CJ.hPitch] = 0.08 + max(0, k) * 0.1
            tgt[CJ.hRoll] = sin(t * 2.3 + ph) * 0.1
            mouth = max(0, sin(t * 11 + ph)) * 0.45
        default: break
        }

        // ---- manager: clipboard in one hand, bossy idle ----
        if rig.isManager && mode == .normal && !sitting && !carrying { managerIdle(t: t, ph: ph, moving: moving, breathe: breathe) }

        // ---- physical modes ----
        switch mode {
        case .knocked:
            let ft = modeT
            let k = min(ft / 0.3, 1)
            let backOut = 1 + 2.70158 * pow(k - 1, 3) + 1.70158 * pow(k - 1, 2)   // easeOutBack: overshoot then settle
            tgt[CJ.pitch] = -1.5 * backOut
            tgt[CJ.bodyY] = -0.22 + abs(sin(ft * 12)) * exp(-ft * 5) * 0.2
            tgt[CJ.bodyZ] = -0.1
            let burst = max(0, sin(t * 2.3 + ph * 3) - 0.55) * 2.2
            let tw = sin(t * 31 + ph) * 0.18 * burst
            arm(0, 0.5 + tw, 1.15, 0.2); arm(1, 0.5 - tw, 1.15, 0.2)
            leg(0, 0.1 - tw * 0.5, 0.5); leg(1, 0.1 + tw * 0.5, 0.5)
            tgt[CJ.hPitch] = -0.1; tgt[CJ.hRoll] = tw * 0.4
            tgt[CJ.roll] = 0; tgt[CJ.twist] = 0
            mouth = 0.3 + burst * 0.2; lid = 0
        case .held:
            let k = sin(t * 21 + ph), k2 = sin(t * 17 + ph + 2)
            tgt[CJ.pitch] = 1.4
            tgt[CJ.bodyY] = -0.12
            arm(0, 2.0 + k * 1.1, 0.7 + k2 * 0.3, 0.2); arm(1, 2.0 - k * 1.1, 0.7 - k2 * 0.3, 0.2)
            leg(0, k2 * 0.9, 0.3); leg(1, -k2 * 0.9, 0.3)
            tgt[CJ.hPitch] = -0.7; tgt[CJ.hRoll] = k * 0.2
            tgt[CJ.roll] = k2 * 0.1
            mouth = 0.9; yellMood = 0.5
        case .flying:
            let k = sin(t * 19 + ph)
            tgt[CJ.tumble] = 1
            tgt[CJ.bodyY] = -0.05
            arm(0, 1.8 + k, 1.2, 0.3); arm(1, 1.8 - k, 1.2, 0.3)
            leg(0, 0.7 + k * 0.7, 0.4); leg(1, 0.7 - k * 0.7, 0.4)
            mouth = 1.0; yellMood = 0.4; tgt[CJ.hPitch] = -0.2
        case .slipping:
            let k = sin(t * 9)
            tgt[CJ.pitch] = -1.0 + k * 0.05
            tgt[CJ.bodyY] = 0.18 + abs(sin(modeT * 10)) * 0.05
            leg(0, 1.4 + k * 0.2, 0.25); leg(1, 1.2 - k * 0.2, 0.25)
            tgt[CJ.wmL] = 1; tgt[CJ.wmR] = 1
            arm(0, 0, 0.5, 0.2); arm(1, 0, 0.5, 0.2)
            mouth = 1.0; tgt[CJ.hPitch] = -0.3
        case .diving:
            tgt[CJ.pitch] = 1.45
            tgt[CJ.bodyY] = -0.22
            arm(0, 3.1, 0.12, 0.0); arm(1, 3.1, 0.12, 0.0)
            leg(0, -0.25, 0.15); leg(1, -0.1, 0.2)
            tgt[CJ.hPitch] = -1.0
            mouth = 0.8; yellMood = 1
        default: break
        }

        // ---- one-shot actions ----
        var showToolOverride = false
        if actionKind != .none && actionT < actionDuration(actionKind) {
            let u = actionT / actionDuration(actionKind)
            switch actionKind {
            case .slap:
                let a = u < 0.3 ? 0 : easeOut((u - 0.3) / 0.4)
                arm(1, lerpf(-0.9, 1.9, a), lerpf(1.7, -0.2, a), lerpf(0.4, 0.2, a))
                tgt[CJ.twist] = lerpf(-0.7, 0.8, a); tgt[CJ.pitch] = 0.1 + 0.12 * a
                mouth = max(mouth, 0.3)
            case .grab:
                let sn = sin(u * .pi)
                arms2(1.55, lerpf(0.7, -0.1, easeOut(u)), 0.2)
                tgt[CJ.pitch] = 0.2 * sn; tgt[CJ.bodyZ] = 0.1 * sn
            case .throwChar:
                let h = u < 0.35 ? 0 : easeOut((u - 0.35) / 0.4)
                arms2(lerpf(3.0, 1.0, h), 0.3, lerpf(0.1, 0.3, h))
                tgt[CJ.pitch] = lerpf(-0.32, 0.5, h); tgt[CJ.bodyZ] = 0.15 * h
                tgt[CJ.bodyY] += 0.06 * (1 - h)
                mouth = u > 0.3 ? 0.8 : 0.3; yellMood = 0.7
            case .throwItem:
                let h = u < 0.35 ? 0 : easeOut((u - 0.35) / 0.4)
                arm(1, lerpf(2.9, 0.7, h), 0.2, lerpf(1.3, 0.1, h))
                tgt[CJ.twist] = lerpf(0.5, -0.4, h); tgt[CJ.pitch] = lerpf(-0.15, 0.3, h)
            case .tackle:
                tgt[CJ.pitch] = 0.65; tgt[CJ.bodyZ] = 0.2; tgt[CJ.bodyY] = -0.12
                arms2(3.0, 0.1, 0); leg(0, -0.5); leg(1, -0.2)
                mouth = 0.8; yellMood = 1
            case .mopSwing:
                arms2(1.0, -0.05, 0.2)
                tgt[CJ.twist] = lerpf(-1.7, 1.7, easeInOut(u)); tgt[CJ.pitch] = 0.18
                mouth = 0.6; yellMood = 0.6
            case .yell where rig.isManager:
                // points a finger and leans in: stabs it at whoever is slacking
                let lean = easeOut(u * 5)
                arm(1, 1.55 + sin(actionT * 24) * 0.1, 0.05, 0.05)
                arm(0, 1.05, -0.3, 1.5)
                tgt[CJ.pitch] = 0.42 * lean; tgt[CJ.bodyZ] = 0.16 * lean; tgt[CJ.hPitch] = 0.18
                tgt[CJ.hRoll] = sin(actionT * 30) * 0.1
                tgt[CJ.twist] = -0.2 * lean
                mouth = 1.0; yellMood = 1
            case .yell:
                tgt[CJ.pitch] = 0.38 * min(1, u * 6); tgt[CJ.hPitch] = 0.3
                tgt[CJ.hRoll] = sin(actionT * 40) * 0.16
                tgt[CJ.bodyZ] = 0.1
                arms2(-0.2, 0.12, 0.0)
                mouth = 1.0; yellMood = 1
            case .turbo:
                let p = abs(sin(u * .pi * 3))
                arm(1, 2.9 + p * 0.2, 0.3, 0.2); arm(0, 0.1, 0.3, 1.0)
                tgt[CJ.bodyY] = abs(sin(u * .pi * 2)) * 0.16
                tgt[CJ.pitch] = -0.12; mouth = 0.75; yellMood = 0.8
            case .spray:
                arms2(1.5, 0.1, 0.0)
                tgt[CJ.pitch] = -0.14; tgt[CJ.roll] = sin(actionT * 36) * 0.05
                tgt[CJ.bodyY] = sin(actionT * 30) * 0.01
                mouth = 0.4
            case .eat:
                showSlice = true
                let chew = sin(actionT * 18)
                arm(1, 1.0, -0.15, 2.0); arm(0, 0.35, 0.2, 0.9)
                tgt[CJ.hPitch] = -0.12; mouth = 0.2 + max(0, chew) * 0.35
            case .escape:
                let k = sin(actionT * 38)
                tgt[CJ.twist] = k * 0.55; tgt[CJ.roll] = sin(actionT * 31) * 0.2
                arm(0, 1.0 + k, 1.1, 0.3); arm(1, 1.0 - k, 1.1, 0.3)
                leg(0, k * 0.8, 0.3); leg(1, -k * 0.8, 0.3)
                tgt[CJ.bodyY] = abs(k) * 0.08; mouth = 0.6
            case .bite:
                let sn = sin(u * .pi)
                tgt[CJ.bodyZ] = 0.32 * sn; tgt[CJ.pitch] = 0.5 * sn; tgt[CJ.hPitch] = 0.5 * sn
                arms2(1.3, 0.4, 0.5); leg(0, -0.5 * sn); leg(1, 0.3 * sn)
                mouth = u < 0.45 ? u / 0.45 : 0
                yellMood = 0.8
            case .flex:
                arm(0, 0.2, 1.45, 0.0, 1.7); arm(1, 0.2, 1.45, 0.0, 1.7)
                tgt[CJ.bodyY] = 0.03; tgt[CJ.pitch] = -0.08
                mouth = 0.25; yellMood = 0.6
                leg(0, 0, 0.3); leg(1, 0, 0.3)
            case .none: break
            }
            showToolOverride = actionKind == .mopSwing || actionKind == .spray
        }
        // wind/spin weights
        if tgt[CJ.wmL] > 0.5 { wmPhase += dt * 17 }
        if tgt[CJ.tumble] > 0.5 { tumblePhase += dt * 9 }
        if anim == .panic && mode == .normal { /* panic waves via sin above */ }

        // ---- mood / face ----
        var madness = yellMood
        if f.contains(.angry) || anim == .rage { madness = 1 }
        if s.kind == .customer && s.mood < 140 { madness = max(madness, saturate((140 - Float(s.mood)) / 110) * 0.9) }
        tgt[CJ.brow] = madness
        tgt[CJ.frown] = saturate((madness - 0.15) * 1.6)
        var red: Float = 0
        if f.contains(.angry) || anim == .rage { red = 1 } else if s.kind == .customer && s.mood < 100 { red = saturate((100 - Float(s.mood)) / 100) * 0.6 }
        tgt[CJ.red] = red
        if f.contains(.dizzy) { mouth = max(mouth, 0.35) }
        if f.contains(.onFire) { mouth = max(mouth, 0.9) }
        if f.contains(.splat) { mouth = max(mouth, 0.5) }
        tgt[CJ.mouth] = mouth
        tgt[CJ.lid] = lid
        self.showSlice = showSlice
        self.tearsOn = tears
        self.toolOut = showToolOverride
    }

    /// Skating stride (shoe level 3+): alternating side pushes with long glides, leaning forward and into turns,
    /// arms out wide for balance. Writes only targets, so the wobble springs and the ragdoll still layer on top.
    private func skateStride(sp: Float, dt: Float, level: Int) {
        skPhase += dt * (1.7 + min(sp, 7) * 0.42)
        let sw = sin(skPhase)
        let thr: Float = 0.45 + 0.07 * Float(level - 3)          // pro/rocket skates glide longer
        let p0 = max(0, sw - thr) / (1 - thr), p1 = max(0, -sw - thr) / (1 - thr)
        let push = p0 - p1
        let spd = min(sp, 7)
        leg(0, 0.2 - 0.62 * p0 + 0.12 * p1, 0.05 + 0.55 * p0)
        leg(1, 0.2 - 0.62 * p1 + 0.12 * p0, 0.05 + 0.55 * p1)
        let turn = clampf(angleDelta(lastYawCur, yawCur) / max(dt, 0.001), -6, 6)   // rad/s
        let lean = clampf(turn * 0.06 * min(spd, 5) / 3, -0.4, 0.4)
        tgt[CJ.bodyY] = -0.07 + 0.03 * max(p0, p1)
        tgt[CJ.pitch] = 0.2 + spd * 0.025
        tgt[CJ.roll] = push * 0.1 - lean
        tgt[CJ.twist] = -push * 0.18
        let wide = 0.85 + 0.12 * (1 - abs(push))
        arm(0, 0.15 + 0.45 * p1 - 0.2 * p0, wide + 0.25 * p0, 0.12, 0.1)
        arm(1, 0.15 + 0.45 * p0 - 0.2 * p1, wide + 0.25 * p1, 0.12, 0.1)
        tgt[CJ.hRoll] = -push * 0.05
        tgt[CJ.hPitch] = -0.12
    }

    /// Wheel shoes (shoe level 2): short walking steps, then the feet come together and the character coasts on the heel wheels.
    private func wheelShoeStride(sp: Float, dt: Float) {
        skPhase += dt * (1.2 + min(sp, 6) * 0.5)
        let sw = sin(skPhase)
        let step = saturate((abs(sw) - 0.4) / 0.6)             // 0 during the glide, 1 mid-step
        let v = (sw < 0 ? -1 : 1) * step
        leg(0, v * 0.45 + 0.1, 0.05); leg(1, -v * 0.45 + 0.1, 0.05)
        arm(0, -v * 0.5, 0.2, 0.2); arm(1, v * 0.5, 0.2, 0.2)
        tgt[CJ.bodyY] = -0.02 + step * 0.03
        tgt[CJ.pitch] = 0.05 + (1 - step) * -0.1 + min(sp, 5) * 0.02
        tgt[CJ.roll] = v * 0.05
        tgt[CJ.twist] = v * 0.08
        tgt[CJ.hPitch] = 0.02
    }

    /// Manager: chest out, clipboard held up in the left hand, taps it with a pen, now and then points at someone.
    private func managerIdle(t: Float, ph: Float, moving: Bool, breathe: Float) {
        arm(0, 1.05 + breathe * 0.02, -0.3, 1.5)
        tgt[CJ.pitch] = min(tgt[CJ.pitch], -0.03) + (moving ? 0.1 : 0)
        tgt[CJ.hPitch] = -0.1
        if moving { return }
        let u = (t / 7 + ph * 0.1).truncatingRemainder(dividingBy: 1)
        let pw = easeInOut((u - 0.62) / 0.08) - easeInOut((u - 0.86) / 0.08)   // point window
        let tap = max(0, sin(t * 14)) * 0.3
        // tapping pose vs pointing pose
        let a1f = lerpf(1.1 + tap * 0.4, 1.55, pw)
        let a1o = lerpf(-0.12, 0.1, pw)
        let a1e = lerpf(1.7 - tap, 0.05, pw)
        arm(1, a1f, a1o, a1e)
        tgt[CJ.hYaw] = sin(t * 0.45 + ph) * 0.35 + pw * 0.5
        tgt[CJ.twist] = -pw * 0.2
        tgt[CJ.bodyZ] = pw * 0.05
        tgt[CJ.mouth] = pw * 0.35
    }

    func actionDuration(_ a: ActionKind) -> Float {
        switch a {
        case .slap: return 0.38
        case .grab: return 0.5
        case .throwChar: return 0.6
        case .throwItem: return 0.45
        case .tackle: return 0.45
        case .mopSwing: return 0.7
        case .yell: return 0.9
        case .turbo: return 0.75
        case .spray: return 1.2
        case .eat: return 0.7
        case .escape: return 0.8
        case .bite: return 0.5
        case .flex: return 1.1
        case .none: return 0
        }
    }

    var lidBaseNow: Float { rig.lidBase }

    // MARK: apply to nodes
    func pose(_ s: CharSnap, dt: Float, time: Float) {
        let r = rig
        let c = cur
        let sc = r.scale
        // physics for squash, bobble, eyes
        let vel = V2((s.pos.x - lastPos.x) / dt, (s.pos.z - lastPos.z) / dt)
        let acc = (vel - lastVel) / dt
        let yv = (c[CJ.bodyY] - lastBodyY) / dt
        lastPos = s.pos; lastVel = vel; lastBodyY = c[CJ.bodyY]
        let yawRate = angleDelta(lastYawCur, yawCur) / dt
        lastYawCur = yawCur
        // landing detection while moving vertically
        sqV += (-150 * sq - 13 * sqV) * dt
        sq = clampf(sq + sqV * dt, -0.45, 0.45)
        // head bobble springs (lag behind the body)
        hbPV += (-210 * hbP - 9 * hbPV - yv * 9 - clampf(abs(vel.x) + abs(vel.y), 0, 6) * 0.3 * sin(time * 17)) * dt
        hbP = clampf(hbP + hbPV * dt, -0.6, 0.6)
        hbRV += (-190 * hbR - 8 * hbRV - yawRate * 0.5) * dt
        hbR = clampf(hbR + hbRV * dt, -0.6, 0.6)

        // body
        let sy = 1 + sq
        let sxz = 1 - sq * 0.45
        r.vis.scale = SCNVector3(sc * sxz, sc * sy, sc * sxz)
        var pitch = c[CJ.pitch]
        pitch += c[CJ.tumble] * tumblePhase
        r.body.position = SCNVector3(0, (r.hip * sy + c[CJ.bodyY]) * sc, c[CJ.bodyZ] * sc)
        r.body.eulerAngles = SCNVector3(pitch, c[CJ.twist], c[CJ.roll])
        r.headPivot.eulerAngles = SCNVector3(c[CJ.hPitch] + hbP, c[CJ.hYaw], c[CJ.hRoll] + hbR)

        // arms + legs
        let wmL = c[CJ.wmL], wmR = c[CJ.wmR]
        let wm = wrapPi(wmPhase)
        for side in 0..<2 {
            let b = side == 0 ? CJ.aL : CJ.aR
            let sg: Float = side == 0 ? 1 : -1
            var fwd = c[b]
            fwd += (side == 0 ? wmL : wmR) * (wm + (side == 0 ? 0 : 2.4))
            r.arms[side].pivot.eulerAngles = SCNVector3(-fwd, 0, sg * c[b + 1])
            r.arms[side].fore.eulerAngles = SCNVector3(-c[b + 2], 0, sg * c[b + 3])
            let lb = side == 0 ? CJ.legL : CJ.legR
            r.legs[side].eulerAngles = SCNVector3(-c[lb], 0, sg * c[lb + 1])
        }

        // carry anchor wobble
        let n = Float(min(Int(s.carryCount), 10))
        carryAnchor.position = SCNVector3(0, (0.56 + sin(time * 9 + phaseOff) * 0.012 * n / 4) * sc, r.carryAnchor.position.z)
        carryAnchor.eulerAngles = SCNVector3(0, 0, sin(time * 4.3 + phaseOff) * 0.04 * min(1, n / 6))

        // shadow stays on the floor
        r.shadow.position = SCNVector3(0, 0.025 - s.pos.y, 0)
        let hs = 1 / (1 + max(0, s.pos.y) * 0.45)
        r.shadow.scale = SCNVector3(hs, 1, hs)

        faceUpdate(s, dt: dt, time: time, acc: acc, yv: yv)
        shoeUpdate(s, dt: dt, time: time)
        propsUpdate(s)
        fx?.update(s, anim: s.anim == .none && s.flags.contains(.onFire) ? .panic : s.anim, t: time, dt: dt, tearsOn: tearsOn)
    }

    private func wrapPi(_ a: Float) -> Float {
        var d = a.truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
        return d
    }

    // MARK: face
    private func faceUpdate(_ s: CharSnap, dt: Float, time: Float, acc: V2, yv: Float) {
        let r = rig
        let c = cur
        // eyes: googly pupil springs. local acceleration pushes the pupils the opposite way; gravity pulls them down.
        let cy = cos(yawCur), sy = sin(yawCur)
        let ax = acc.x * cy - acc.y * sy          // local right
        let kickX = clampf(-ax * 0.03, -6, 6)
        let kickY = clampf(-yv * 1.8, -8, 8)
        let jig = clampf(abs(s.speed) * 0.4, 0, 2)
        for i in 0..<2 {
            let phase = Float(i)
            let rest = SIMD2<Float>(0, s.mode == .knocked ? 0 : -0.35)
            var a: SIMD2<Float> = (rest - pup[i]) * 120 - pupV[i] * 9
            a += SIMD2<Float>(kickX * 22, kickY * 14)
            let shake = SIMD2<Float>(sin(time * 23 + phase * 2), cos(time * 19 + phase))
            a += shake * (jig * 10)
            if s.mode == .knocked || s.flags.contains(.dizzy) {
                // dazed: pupils circle
                let angle = time * 7 + phase
                let strength: Float = s.flags.contains(.dizzy) ? 90 : 36
                a += SIMD2<Float>(cos(angle), sin(angle)) * strength
            }
            pupV[i] += a * dt
            pup[i] += pupV[i] * dt
            let l = simd_length(pup[i])
            if l > 1 { pup[i] /= l; pupV[i] *= 0.5 }
            let sR = r.eyeRad[i], pR = r.pupilRad[i]
            if pR > 0 && i < r.pupils.count {
                let lim = (sR - pR * 0.35) * 0.82 * r.eyeLoose
                let px = pup[i].x * lim, py = pup[i].y * lim
                let dd = (sR - pR * 0.45)
                let pz = sqrt(max(0.0001, dd * dd - px * px - py * py))
                r.pupils[i].position = SCNVector3(px, py, pz)
            }
        }
        // blinking + lids
        blinkT -= dt
        if blinkT <= 0 { blinkT = 2 + rnd() * 3.5; blinkPhase = 0 }
        blinkPhase += dt
        let blink: Float = blinkPhase < 0.14 ? sin(blinkPhase / 0.14 * .pi) : 0
        let lidAmt = max(c[CJ.lid], blink)
        let slant = saturate(max(r.lidSlant, c[CJ.brow] * 0.9))
        let madLid = c[CJ.brow] * 0.3
        let lidFinal = max(lidAmt, madLid)
        for i in 0..<2 {
            let sR = r.eyeRad[i]
            let side: Float = i == 0 ? 1 : -1
            let x = -side * slant * sR * 0.6 * (lidFinal > 0.05 ? 1 : 0.0)
            let y = sR * (1.35 - 1.3 * lidFinal) - slant * sR * 0.2 * lidFinal
            r.lids[i].position = SCNVector3(x, y, sR * 0.05)
            r.lids[i].isHidden = lidFinal < 0.04
        }
        // brows: V shape when mad, raised when surprised
        let browTilt = r.browBaseTilt * (1 - c[CJ.brow]) + c[CJ.brow] * 0.6
        let raise: Float = (s.mode == .flying || s.mode == .held || s.flags.contains(.onFire) || s.anim == .panic) ? 0.05 : 0
        for (i, b) in r.brows.enumerated() {
            let side: Float = i == 0 ? 1 : -1
            b.eulerAngles.z = side * browTilt
            b.position.y = r.headR * (0.66 - c[CJ.brow] * 0.1 + raise * 4)
        }
        // mouth: shape flips into a frown; open mouth grows
        let open = c[CJ.mouth]
        let frown = c[CJ.frown]
        r.mouth.scale = SCNVector3(1, 1 - 2 * frown, 1)
        r.mouth.position.y = -r.headR * (0.4 - 0.06 * frown)
        r.mouth.isHidden = open > 0.28
        r.mouthOpen.isHidden = open < 0.08
        if open >= 0.08 {
            let o = saturate(open)
            r.mouthOpen.scale = SCNVector3(0.55 + 0.7 * o, 0.25 + 1.0 * o, 1)
        }
        // red face
        if abs(c[CJ.red] - redCur) > 0.01 {
            redCur = c[CJ.red]
            let col = CharGfx.mix(r.skin, RGB(0.95, 0.15, 0.12), redCur * 0.85)
            r.headMat.diffuse.contents = CharGfx.ui(col)
        }
    }

    // MARK: props
    private func propsUpdate(_ s: CharSnap) {
        let r = rig
        let carrying = s.carryCount > 0
        let eating = showSlice
        let filming = s.anim == .film || s.flags.contains(.filming)
        if let t = r.tool {
            var vis = !carrying && !eating && !filming && s.mode != .knocked
            if r.toolIsMop { vis = vis || toolOut }
            if r.kind == .inspector { vis = s.mode != .held && s.mode != .flying }
            t.isHidden = !vis
        }
        if filming { _ = r.ensurePhone() }
        if let p = r.phone {
            p.isHidden = !(filming || (r.cType == .streamer && !carrying && s.mode == .normal))
            if filming { p.position = SCNVector3(0, -0.12, 0.03); p.eulerAngles = SCNVector3(0, 0, Float.pi) }
            else { p.position = SCNVector3(0, -0.1, 0.05); p.eulerAngles = SCNVector3(0.5, 0, 0) }
        }
        if eating { _ = r.ensureSlice() }
        r.slice?.isHidden = !eating
    }
}
