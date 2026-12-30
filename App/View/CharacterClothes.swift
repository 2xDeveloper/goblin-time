import Foundation
import SceneKit
import UIKit

// Body parts and clothes for CharRig: legs, torso, arms with hands, the staff uniform (red polo, black apron,
// visor cap, name badge) and the customers' casual clothes. All positions are meters before the overall scale.
// "torso-local" y: the torso node sits at body y 0.34, so local +0.27 is the shoulder line and -0.2 the hem.

enum CasualStyle: Int { case tee = 0, hoodie, jacket, longSleeve }

extension CharRig {
    static let uniformWhite = RGB(0.97, 0.96, 0.93)
    static let capRed = RGB(hex: 0xC8202D)
    static let apronBlack = RGB(0.1, 0.1, 0.12)
    static let traineeGreen = RGB(0.2, 0.78, 0.36)

    // MARK: legs + pelvis
    func buildLegs(pants: RGB, shorts: Bool) {
        let tW = torsoW
        for side in [1, -1] as [Float] {
            let p = CharGfx.pivot(side * 0.14 * tW, 0, 0, in: vis)
            if shorts {
                CharGfx.node(CharGfx.capsule(0.14, 0.3, pants), 0, -0.1, 0, in: p)
                CharGfx.node(CharGfx.skinCapsule(0.092, 0.36, skin), 0, -0.34, 0, in: p)
            } else {
                CharGfx.node(CharGfx.capsule(0.125, 0.4, pants), 0, -0.15, 0, in: p)
                CharGfx.node(CharGfx.capsule(0.1, 0.34, pants), 0, -0.34, 0, in: p)
                if !lite { CharGfx.node(CharGfx.sphere(0.108, pants, seg: 10), 0, -0.26, 0.008, in: p) }   // knee
            }
            shoeNodes.append(CharGfx.pivot(0, -0.5, 0.07, in: p))
            legs.append(p)
        }
        let pelvis = CharGfx.node(CharGfx.sphere(0.22, pants, seg: 14), 0, 0.05, 0, in: vis)
        pelvis.scale = SCNVector3(1.12 * tW, 0.8, 0.92 * min(torsoD, 1.2))
    }

    // MARK: torso
    func buildTorso(shirt: RGB) {
        torso = CharGfx.node(CharGfx.capsule(0.265, 0.68, shirt, seg: 18), 0, 0.34, 0, in: vis)
        torso.scale = SCNVector3(torsoW, 1, torsoD)
        // shoulder yoke: wider chest than waist
        let yoke = CharGfx.node(CharGfx.sphere(0.2, shirt, seg: 14), 0, 0.25, 0, in: torso)
        yoke.scale = SCNVector3(1.4, 0.62, 0.9)
        // neck
        CharGfx.node(CharGfx.skinCyl(0.078, 0.16, skin), 0, 0.7, 0, in: vis)
    }

    // MARK: arms + hands. sleeve: 0 bare, 1 short, 2 long
    func buildArms(shirt: RGB, sleeve: Int, gym: Bool) {
        let tW = torsoW
        let rU: Float = gym ? 0.125 : 0.09
        let rF: Float = gym ? 0.115 : 0.08
        for side in [1, -1] as [Float] {
            let piv = CharGfx.pivot(side * (0.26 * tW + 0.09), 0.58, 0, in: vis)
            let jointCol = sleeve == 0 ? skin : shirt
            if sleeve == 0 {
                CharGfx.node(CharGfx.skinSphere(rU * 1.04, skin, seg: 10), 0, 0, 0, in: piv)
                CharGfx.node(CharGfx.skinCapsule(rU, 0.3, skin), 0, -0.11, 0, in: piv)
            } else if sleeve == 2 {
                CharGfx.node(CharGfx.sphere(rU * 1.04, jointCol, seg: 10), 0, 0, 0, in: piv)
                CharGfx.node(CharGfx.capsule(rU, 0.3, shirt), 0, -0.11, 0, in: piv)
            } else {
                CharGfx.node(CharGfx.skinCapsule(rU * 0.96, 0.3, skin), 0, -0.11, 0, in: piv)
                CharGfx.node(CharGfx.sphere(rU * 1.06, shirt, seg: 10), 0, 0, 0, in: piv)
                CharGfx.node(CharGfx.capsule(rU * 1.1, 0.2, shirt), 0, -0.05, 0, in: piv)   // sleeve
            }
            let el = CharGfx.pivot(0, -0.22, 0, in: piv)
            if sleeve == 2 {
                CharGfx.node(CharGfx.capsule(rF, 0.28, shirt), 0, -0.1, 0, in: el)
                if !lite { CharGfx.node(CharGfx.tube(rF * 0.92, rF * 1.18, 0.05, CharGfx.shade(shirt, 0.82), seg: 12), 0, -0.2, 0, in: el) }   // cuff
            } else {
                CharGfx.node(CharGfx.skinCapsule(rF, 0.28, skin), 0, -0.1, 0, in: el)
            }
            // hand: palm + fingers block + thumb
            let hand = CharGfx.pivot(0, -0.22, 0, in: el)
            let palm = CharGfx.node(CharGfx.skinSphere(0.082, skin, seg: 10), 0, -0.035, 0, in: hand)
            palm.scale = SCNVector3(1.0, 1.1, 0.78)
            if !lite {
                let th = CharGfx.node(CharGfx.skinCapsule(0.031, 0.1, skin, seg: 8), -side * 0.07, -0.03, 0.04, in: hand)
                th.eulerAngles = SCNVector3(0.5, 0, side * 0.5)
            }
            arms.append(Arm(pivot: piv, fore: el, hand: hand))
        }
        if gym { for a in arms { a.pivot.scale = SCNVector3(1.1, 1, 1.1) } }
    }

    // MARK: staff uniform
    func buildStaffUniform(slot: Int) {
        let tW = torsoW, tD = torsoD
        let white = CharRig.uniformWhite
        // polo collar (white) + placket
        for side in [1, -1] as [Float] {
            let c = CharGfx.node(CharGfx.box(0.1, 0.04, 0.06, white, chamfer: 0.015), side * 0.072 * tW, 0.305, 0.12 * tD, in: torso)
            c.eulerAngles = SCNVector3(-0.5, side * -0.35, side * -0.55)
        }
        if !lite {
            CharGfx.node(CharGfx.box(0.035, 0.12, 0.012, CharGfx.shade(Palette.uniformShirt, 0.8), chamfer: 0.004), 0, 0.22, 0.205 * tD, in: torso)
        }
        // "N" logo patch, left chest
        let patch = CharGfx.node(CharGfx.disc(white), 0.105 * tW, 0.13, 0.252 * tD, in: torso)
        patch.scale = SCNVector3(0.115, 0.115, 1)
        patch.eulerAngles.y = 0.38
        let n = CharGfx.node(CharGfx.logoSlice(Palette.uniformShirt), 0, 0, 0.006, in: patch)
        n.scale = SCNVector3(0.62, 0.62, 0.6)
        // name badge, right chest, with the player color on top
        let col = slot < 0 ? CharRig.traineeGreen : Palette.playerColors[max(0, min(slot, 3))]
        let badge = CharGfx.node(CharGfx.box(0.135, 0.075, 0.014, white, chamfer: 0.006), -0.1 * tW, 0.13, 0.25 * tD, in: torso)
        badge.eulerAngles.y = -0.38
        CharGfx.node(CharGfx.box(0.135, 0.022, 0.016, col, chamfer: 0.003), 0, 0.027, 0.002, in: badge)
        CharGfx.node(CharGfx.box(0.09, 0.012, 0.016, RGB(0.25, 0.25, 0.3), chamfer: 0.002), -0.01, -0.012, 0.002, in: badge)
        CharGfx.node(CharGfx.box(0.06, 0.01, 0.016, RGB(0.45, 0.45, 0.5), chamfer: 0.002), -0.025, -0.03, 0.002, in: badge)
        // black waist apron + skirt panel + pocket
        let apron = CharRig.apronBlack
        CharGfx.node(CharGfx.tube(0.256, 0.284, 0.25, apron), 0, -0.06, 0, in: torso)
        let skirt = CharGfx.node(CharGfx.box(0.36, 0.3, 0.035, apron, chamfer: 0.012), 0, -0.2, 0.225 * tD, in: torso)
        skirt.eulerAngles.x = -0.1
        CharGfx.node(CharGfx.box(0.17, 0.1, 0.02, RGB(0.2, 0.2, 0.24), chamfer: 0.008), 0, 0.03, 0.022, in: skirt)
        CharGfx.node(CharGfx.box(0.17, 0.012, 0.024, RGB(0.55, 0.55, 0.6), chamfer: 0.002), 0, 0.075, 0.022, in: skirt)   // pocket stitch
        if role == .security {
            let star = CharGfx.node(CharGfx.shape("star", depth: 0.02, RGB(1, 0.8, 0.2), glowing: false, path: { CharGfx.starPath() }), -0.125 * tW, 0.235, 0.2 * tD, in: torso)
            star.scale = SCNVector3(0.07, 0.07, 1)
            star.eulerAngles.y = -0.55
        }
    }

    /// Red visor cap with the logo. Trainees (hired) get a green stripe over the top and on the brim.
    func buildCap(hired: Bool) {
        let R = headR
        let red = CharRig.capRed
        let crown = CharGfx.node(CharGfx.sphere(R * 1.05, red, seg: 20), 0, 0.98 * R, -0.03 * R, in: head)
        crown.scale = SCNVector3(1, 0.56, 1.03)
        let brim = CharGfx.node(CharGfx.box(R * 0.98, R * 0.05, R * 0.46, CharGfx.shade(red, 0.9), chamfer: R * 0.02), 0, 0.77 * R, 1.0 * R, in: head)
        brim.eulerAngles.x = 0.12
        let logo = CharGfx.node(CharGfx.disc(CharRig.uniformWhite), 0, 0.98 * R, 1.015 * R, in: head)
        logo.scale = SCNVector3(R * 0.34, R * 0.34, 1)
        logo.eulerAngles.x = -0.35
        let n = CharGfx.node(CharGfx.logoSlice(Palette.uniformShirt), 0, 0, 0.006, in: logo)
        n.scale = SCNVector3(0.62, 0.62, 0.6)
        CharGfx.node(CharGfx.sphere(R * 0.07, CharGfx.shade(red, 0.8), seg: 6), 0, 1.5 * R, -0.03 * R, in: head)   // button
        if hired {
            let g = CharRig.traineeGreen
            let top = CharGfx.node(CharGfx.box(R * 0.2, R * 0.035, R * 1.95, g, chamfer: R * 0.012), 0, 1.51 * R, -0.03 * R, in: head)
            top.eulerAngles.x = 0.0
            CharGfx.node(CharGfx.box(R * 0.98, R * 0.058, R * 0.1, g, chamfer: R * 0.01), 0, 0.77 * R + R * 0.005, 1.2 * R, in: head).eulerAngles.x = 0.12
        }
    }

    // MARK: customers
    /// Picks the outfit from the look so every customer is stable but different.
    func casualStyle(look: CharacterLook) -> CasualStyle {
        switch cType {
        case .complainer: return .longSleeve
        case .thief: return .hoodie
        case .streamer: return .hoodie
        case .driver: return .jacket
        case .dasher: return .tee
        default: break
        }
        let h = Int(look.shirt) &+ Int(look.pants) &* 3 &+ Int(look.hairColor) &* 5 &+ Int(look.skin)
        return CasualStyle(rawValue: h % 4) ?? .tee
    }

    func buildCasual(_ st: CasualStyle, shirt: RGB, look: CharacterLook) {
        let tW = torsoW, tD = torsoD
        _ = tW
        let dark = CharGfx.shade(shirt, 0.82)
        switch st {
        case .tee:
            if cType == .gymBro { break }
            // collar ring + a chest graphic
            CharGfx.node(CharGfx.torus(0.082, 0.016, dark, ringSeg: 14, pipeSeg: 6), 0, 0.34, 0.0, in: torso)
            if Int(look.hair) % 2 == 0 && !lite {
                let g = CharGfx.node(CharGfx.box(0.14, 0.1, 0.012, CharGfx.mix(shirt, CharGfx.white, 0.7), chamfer: 0.004), 0, 0.12, 0.255 * tD, in: torso)
                CharGfx.node(CharGfx.box(0.1, 0.03, 0.014, CharGfx.shade(shirt, 0.6), chamfer: 0.002), 0, 0.01, 0.002, in: g)
            }
        case .hoodie:
            let hood = CharGfx.node(CharGfx.sphere(0.17, shirt, seg: 12), 0, 0.28, -0.1 * tD, in: torso)
            hood.scale = SCNVector3(1.15, 0.62, 0.8)
            CharGfx.node(CharGfx.box(0.26, 0.11, 0.03, dark, chamfer: 0.012), 0, -0.04, 0.252 * tD, in: torso)   // kangaroo pocket
            if !lite {
                for sx in [1, -1] as [Float] {
                    CharGfx.node(CharGfx.capsule(0.01, 0.12, CharGfx.white, seg: 6), sx * 0.045, 0.17, 0.25 * tD, in: torso)
                }
            }
        case .jacket:
            let inner = cType == .driver ? RGB(1, 0.85, 0.2) : (look.shirt % 2 == 0 ? RGB(0.95, 0.95, 0.95) : RGB(0.2, 0.22, 0.28))
            CharGfx.node(CharGfx.box(0.14, 0.46, 0.012, inner, chamfer: 0.004), 0, 0.06, 0.264 * tD, in: torso)
            for sx in [1, -1] as [Float] {   // front panels + collar flaps
                let panel = CharGfx.node(CharGfx.box(0.075, 0.5, 0.02, shirt, chamfer: 0.008), sx * 0.115 * tW, 0.04, 0.252 * tD, in: torso)
                panel.eulerAngles.y = sx * 0.38
                let flap = CharGfx.node(CharGfx.box(0.09, 0.05, 0.04, dark, chamfer: 0.015), sx * 0.075 * tW, 0.31, 0.12 * tD, in: torso)
                flap.eulerAngles = SCNVector3(-0.5, 0, sx * -0.5)
            }
        case .longSleeve:
            let band = CharGfx.node(CharGfx.tube(0.262, 0.277, 0.06, CharGfx.mix(shirt, CharGfx.white, 0.6), seg: 20), 0, 0.12, 0, in: torso)
            _ = band
            CharGfx.node(CharGfx.torus(0.082, 0.016, dark, ringSeg: 14, pipeSeg: 6), 0, 0.34, 0.0, in: torso)
        }
    }

    // MARK: inspector + manager suits (torso-local coords)
    func buildInspectorSuit() {
        let tD = torsoD
        CharGfx.node(CharGfx.box(0.15, 0.42, 0.014, CharGfx.white, chamfer: 0.004), 0, 0.07, 0.262 * tD, in: torso)
        let tie = CharGfx.node(CharGfx.box(0.06, 0.28, 0.02, RGB(0.85, 0.15, 0.2), chamfer: 0.01), 0, 0.07, 0.27 * tD, in: torso)
        tie.eulerAngles.z = 0
        CharGfx.node(CharGfx.box(0.22, 0.045, 0.05, CharGfx.white, chamfer: 0.012), 0, 0.3, 0.14 * tD, in: torso)
    }

    /// The manager's suit (positions fixed to the real torso: shoulders at local +0.26).
    func buildSuit() {
        let tD = torsoD, tW = torsoW
        let white = RGB(0.97, 0.97, 0.98)
        let tieCol = RGB(1, 0.2, 0.5), stripe = RGB(1, 0.9, 0.1)
        let lapelCol = sub & 1 == 0 ? RGB(0.1, 0.13, 0.25) : RGB(0.3, 0.32, 0.36)
        CharGfx.node(CharGfx.box(0.2 * tW, 0.4, 0.02, white, chamfer: 0.008), 0, 0.07, 0.262 * tD, in: torso)          // shirt
        let collar = CharGfx.node(CharGfx.box(0.22 * tW, 0.045, 0.05, white, chamfer: 0.015), 0, 0.3, 0.14 * tD, in: torso)
        collar.eulerAngles.x = -0.3
        let tie = CharGfx.node(CharGfx.box(0.07, 0.3, 0.02, tieCol, chamfer: 0.01), 0, 0.05, 0.275 * tD, in: torso)
        for y in [0.05, -0.02, -0.09] as [Float] {
            CharGfx.node(CharGfx.box(0.07, 0.03, 0.024, stripe, chamfer: 0.004), 0, y - 0.05, 0.0, in: tie)
        }
        CharGfx.node(CharGfx.sphere(0.04, tieCol, seg: 10), 0, 0.22, 0.272 * tD, in: torso)                              // knot
        for side in [1, -1] as [Float] {   // lapels
            let l = CharGfx.node(CharGfx.box(0.07, 0.34, 0.022, lapelCol, chamfer: 0.01), side * 0.13 * tW, 0.1, 0.255 * tD, in: torso)
            l.eulerAngles = SCNVector3(0, side * 0.38, -side * 0.22)
        }
        let cord = CharGfx.node(CharGfx.box(0.012, 0.3, 0.012, RGB(0.2, 0.8, 0.9), chamfer: 0.003), -0.15 * tW, 0.1, 0.262 * tD, in: torso)
        cord.eulerAngles = SCNVector3(0, -0.5, 0.06)
        let badge = CharGfx.node(CharGfx.box(0.1, 0.13, 0.016, white, chamfer: 0.008), -0.16 * tW, -0.07, 0.262 * tD, in: torso)
        badge.eulerAngles.y = -0.5
        CharGfx.node(CharGfx.box(0.06, 0.05, 0.006, RGB(0.9, 0.3, 0.3), chamfer: 0.002), 0, 0.02, 0.01, in: badge)
        CharGfx.node(CharGfx.box(0.07, 0.06, 0.02, white, chamfer: 0.006), 0.15 * tW, 0.1, 0.262 * tD, in: torso).eulerAngles.z = 0.3   // pocket square
    }

}
