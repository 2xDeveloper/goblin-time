import Foundation
import SceneKit
import UIKit
import simd

/// The node tree of one character plus handy references for the animator. Built once per CharacterNode.
final class CharRig {
    struct Arm { let pivot: SCNNode; let fore: SCNNode; let hand: SCNNode }

    // layout (meters, before the overall scale)
    let hip: Float = 0.52
    let neckY: Float = 0.7
    var scale: Float = 1
    var headR: Float = 0.34
    var torsoW: Float = 1
    var torsoD: Float = 1
    var skin = RGB(1, 0.8, 0.6)
    var hairColor = RGB(0.2, 0.15, 0.1)
    var isGoblin = false
    var kind: CharKind = .customer
    var sub: UInt8 = 0
    var role: Role?
    var cType: CustomerType = .normal

    let root = SCNNode()
    let body = SCNNode()          // pivot at hip height (rotated, never scaled)
    let vis = SCNNode()           // uniformly scaled visuals under body
    var torso = SCNNode()
    var headPivot = SCNNode()
    var head = SCNNode()
    var headMat = SCNMaterial()
    var baseSkinUI = UIColor.white
    var eyes: [SCNNode] = []      // sclera / eye base
    var pupils: [SCNNode] = []
    var lids: [SCNNode] = []
    var eyeRad: [Float] = [0.12, 0.12]
    var pupilRad: [Float] = [0.06, 0.06]
    var eyeBase: [SCNVector3] = []
    var lidBase: Float = 0
    var lidSlant: Float = 0
    var brows: [SCNNode] = []
    var browBaseTilt: Float = 0
    var mouth = SCNNode()
    var mouthOpen = SCNNode()
    var arms: [Arm] = []          // 0 = +x side, 1 = -x side
    var legs: [SCNNode] = []
    var shoeNodes: [SCNNode] = []   // one group per foot at the ankle; CharacterShoes.swift rebuilds the children
    var shoeCol = RGB(0.16, 0.13, 0.15)
    var shoeBuilt = -1              // shoe level currently built (-1 = none yet)
    var wheels: [SCNNode] = []      // spinning wheel pivots (wheel shoes / skates)
    var flames: [SCNNode] = []      // rocket exhaust groups (level 5)
    var isManager = false
    var isHired = false             // staff with slot -1: the "trainee" paper hat and name badge
    let ring = SCNNode()
    let shadow = SCNNode()
    var carryAnchor = SCNNode()

    // props (hand-mounted)
    var tool: SCNNode?            // role tool / purse / keys / clipboard, in a hand
    var toolHand = 1
    var toolIsMop = false
    var phone: SCNNode?
    var slice: SCNNode?
    var clipboard: SCNNode?

    var headTop: Float = 2.0
    var lite = false                // crowded scene: customers skip the small details
    var eyeLoose: Float = 1         // 1 = googly pupils, lower = tight natural eyes
    var staffCap = false

    private static let liveLock = NSLock()
    private static var live = 0
    deinit { CharRig.liveLock.lock(); CharRig.live -= 1; CharRig.liveLock.unlock() }

    init(kind: CharKind, sub: UInt8, look: CharacterLook, slot: Int) {
        let parent = root
        self.kind = kind; self.sub = sub
        isGoblin = kind == .goblin
        isManager = kind == .manager
        isHired = kind == .staff && slot < 0
        if kind == .staff { role = Role(rawValue: sub) }
        if kind == .customer { cType = CustomerType(rawValue: sub) ?? .normal }
        CharRig.liveLock.lock(); CharRig.live += 1; lite = kind == .customer && CharRig.live > 14; CharRig.liveLock.unlock()
        staffCap = kind == .staff
        let skinIdx = Int(look.skin) % Palette.skins.count
        skin = isGoblin ? Palette.goblinSkin : Palette.skins[skinIdx]
        hairColor = Palette.hairColors[Int(look.hairColor) % Palette.hairColors.count]
        let wf: Float = [0.86, 1.0, 1.16][Int(look.width) % 3]
        let bf: Float = [1.0, 1.12, 1.3][Int(look.belly) % 3]
        let hf: Float = [0.92, 1.0, 1.1][Int(look.height) % 3]
        headR = [0.26, 0.3, 0.35, 0.42][Int(look.headSize) % 4]
        scale = hf
        var tW = wf, tD = bf
        if isGoblin { scale = 0.66; headR = 0.4; tW = 0.9; tD = 1.2 }
        if cType == .gymBro { tW = 1.25 }
        torsoW = tW; torsoD = tD
        let R = headR

        // colors
        var shirt = Palette.shirts[Int(look.shirt) % Palette.shirts.count]
        var pants = Palette.pants[Int(look.pants) % Palette.pants.count]
        var shoe = RGB(0.16, 0.13, 0.15)
        var sleeve = 1
        var shorts = false
        var casual: CasualStyle? = nil
        if kind == .customer {
            let st = casualStyle(look: look)
            casual = st
            sleeve = st == .tee ? 1 : 2
            let h = Int(look.pants) &+ Int(look.shirt) &* 2 &+ Int(look.eyeColor)
            shorts = st == .tee && h % 3 == 0 && cType == .normal
            let shoes: [RGB] = [RGB(0.93, 0.93, 0.95), RGB(0.14, 0.14, 0.17), RGB(0.8, 0.2, 0.2), RGB(0.55, 0.57, 0.62), RGB(0.25, 0.4, 0.75)]
            shoe = shoes[h % shoes.count]
        }
        if kind == .staff { shirt = Palette.uniformShirt; pants = Palette.uniformPants; shoe = RGB(0.11, 0.11, 0.13) }
        if kind == .inspector { shirt = Palette.inspectorSuit; pants = CharGfx.shade(Palette.inspectorSuit, 0.8); shoe = RGB(0.08, 0.07, 0.07); sleeve = 2 }
        if isManager {
            let jacket = sub & 1 == 0 ? RGB(0.14, 0.18, 0.32) : RGB(0.38, 0.4, 0.44)   // navy or gray suit
            shirt = jacket; pants = CharGfx.shade(jacket, 0.85); shoe = RGB(0.07, 0.06, 0.06); sleeve = 2
        }
        if isGoblin { shirt = skin; pants = skin; shoe = CharGfx.shade(skin, 0.85); sleeve = 0 }
        if cType == .thief { shirt = RGB(0.1, 0.1, 0.13); pants = RGB(0.1, 0.1, 0.13); shoe = RGB(0.1, 0.1, 0.1); sleeve = 2 }
        if cType == .gymBro { sleeve = 0 }

        // root pieces
        parent.addChildNode(body)
        body.addChildNode(vis)
        body.position = SCNVector3(0, hip, 0)
        shadow.addChildNode(SCNNode(geometry: CharGfx.shadowDisc))
        parent.addChildNode(shadow)
        if kind == .staff {
            let col = slot < 0 ? RGB(0.62, 0.64, 0.68) : Palette.playerColors[max(0, min(slot, 3))]
            let r = SCNNode(geometry: CharGfx.ringGeo(col))
            r.position = SCNVector3(0, 0.03, 0)
            ring.addChildNode(r)
            parent.addChildNode(ring)
        }

        // body
        buildLegs(pants: pants, shorts: shorts)
        shoeCol = shoe
        buildShoes(level: 0)
        buildTorso(shirt: shirt)
        if kind == .staff { buildStaffUniform(slot: slot) }
        if isManager { buildSuit() }
        if kind == .inspector { buildInspectorSuit() }
        if let st = casual { buildCasual(st, shirt: shirt, look: look) }
        if isGoblin {
            let cloth = CharGfx.node(CharGfx.box(0.26, 0.22, 0.04, RGB(0.55, 0.36, 0.2), chamfer: 0.02), 0, 0.0, 0.2 * tD, in: vis)
            cloth.eulerAngles.x = -0.12
        }
        buildArms(shirt: shirt, sleeve: sleeve, gym: cType == .gymBro)

        // head
        headPivot = CharGfx.pivot(0, neckY, 0, in: vis)
        let hg = SCNSphere(radius: CGFloat(R)); hg.segmentCount = 28
        headMat = (CharGfx.skinMat(skin).copy() as? SCNMaterial) ?? CharGfx.skinMat(skin)
        hg.firstMaterial = headMat
        baseSkinUI = CharGfx.ui(skin)
        head = SCNNode(geometry: hg)
        head.position = SCNVector3(0, R * 0.86, 0)
        head.scale = SCNVector3(1, 0.95, 0.98)
        headPivot.addChildNode(head)

        buildFace(look: look)
        buildEars(look: look)
        buildHair(look: look)
        buildFacialHair(look: look)
        buildGear()
        buildProps()

        // stack anchor (in front of the chest)
        carryAnchor.position = SCNVector3(0, 0.56 * scale, 0.52 * max(1, tD * 0.95) * scale)
        body.addChildNode(carryAnchor)

        // overall scale applies to the visual parts only (carryAnchor lives inside body, so it scales too)
        vis.scale = SCNVector3(scale, scale, scale)
        shadow.scale = SCNVector3(scale * (isGoblin ? 1 : 1) * (0.9 + tW * 0.15), 1, scale * (0.9 + tW * 0.15))
        ring.scale = SCNVector3(scale, 1, scale)
        body.position = SCNVector3(0, hip * scale, 0)

        var top = hip + neckY + R * 0.86 + R * 0.95
        switch look.hair {
        case 2: top += R * 0.5
        case 3: top += R * 0.35
        case 4: top += R * 0.4
        case 6: top += R * 0.5
        case 7: top += R * 0.3
        case 11: top += R * 0.2
        default: break
        }
        if kind == .inspector { top += 0.12 }
        if kind == .staff { top += R * 0.4 }
        if isGoblin { top += 0.05 }
        headTop = top * scale + 0.12
    }

    // MARK: face
    private func buildFace(look: CharacterLook) {
        let R = headR
        let eyeCol = isGoblin ? RGB(1, 0.9, 0.2) : RGB(1, 1, 1)
        let irisCol = isGoblin ? RGB(0.05, 0.05, 0.05) : Palette.eyeColors[Int(look.eyeColor) % Palette.eyeColors.count]
        var style = Int(look.eyes)
        if isGoblin { style = 0 }
        var sR: [Float] = [0.28 * R, 0.28 * R]
        var pR: [Float] = [0.15 * R, 0.15 * R]
        var scl = SCNVector3(1, 1, 1)
        eyeLoose = style == 0 ? 0.62 : 0.38
        switch style {
        case 1: sR = [0.27 * R, 0.27 * R]; pR = [0.15 * R, 0.15 * R]; lidBase = 0.5
        case 2: sR = [0.27 * R, 0.27 * R]; pR = [0.15 * R, 0.15 * R]; lidBase = 0.22; lidSlant = 0.9
        case 3: sR = [0.3 * R, 0.3 * R]; pR = [0.23 * R, 0.23 * R]; scl = SCNVector3(0.92, 1.25, 0.7)
        case 4: sR = [0.13 * R, 0.13 * R]; pR = [0.0, 0.0]
        case 5: sR = [0.38 * R, 0.23 * R]; pR = [0.2 * R, 0.12 * R]
        default: break
        }
        let sclera = RGB(0.97, 0.97, 0.98)
        let eyeFill = isGoblin ? eyeCol : sclera
        for i in 0..<2 {
            let side: Float = i == 0 ? 1 : -1
            let x = side * 0.42 * R, y = 0.16 * R, z = 0.7 * R
            let col: RGB = style == 4 ? CharGfx.black : eyeFill
            let e = CharGfx.node(CharGfx.sphere(sR[i], col, seg: lite ? 8 : 14), x, y, z, in: head)
            e.scale = scl
            eyes.append(e)
            eyeBase.append(SCNVector3(x, y, z))
            eyeRad[i] = sR[i]; pupilRad[i] = pR[i]
            let p: SCNNode
            if style == 4 {
                p = SCNNode()
                e.addChildNode(p)
            } else {
                // googly eyes: big black pupil. natural eyes: colored iris with a black pupil and a highlight
                let iris = (style == 0 && !isGoblin) ? CharGfx.black : irisCol
                p = CharGfx.node(CharGfx.sphere(pR[i], iris, seg: lite ? 8 : 12), 0, 0, sR[i] * 0.75, in: e)
                if isGoblin {
                    p.scale = SCNVector3(0.45, 1.5, 1)   // slit pupil
                } else if !lite {
                    if style != 0 {
                        CharGfx.node(CharGfx.sphere(pR[i] * 0.52, CharGfx.black, seg: 8), 0, 0, pR[i] * 0.62, in: p)
                    }
                    CharGfx.node(CharGfx.sphere(pR[i] * (style == 3 ? 0.3 : 0.24), CharGfx.white, seg: 6), pR[i] * 0.38, pR[i] * 0.4, pR[i] * 0.78, in: p)
                    if style == 3 {
                        CharGfx.node(CharGfx.sphere(pR[i] * 0.15, CharGfx.white, seg: 6), -pR[i] * 0.4, -pR[i] * 0.35, pR[i] * 0.85, in: p)
                    }
                }
            }
            pupils.append(p)
            let lid = CharGfx.node(CharGfx.skinSphere(sR[i] * 1.12, skin, seg: lite ? 8 : 12), 0, sR[i] * 1.3, sR[i] * 0.05, in: e)
            lid.scale = SCNVector3(1 / scl.x, 1 / scl.y, 1 / scl.z)
            lids.append(lid)
        }
        // brows
        let bcol = CharGfx.shade(hairColor, 0.75)
        if look.brows != 0 {
            let bk = Int(look.brows)
            for i in 0..<2 {
                let side: Float = i == 0 ? 1 : -1
                var w: Float = 0.36 * R, h: Float = 0.1 * R, x: Float = 0.42 * R
                switch bk {
                case 2: w = 0.42 * R; h = 0.16 * R
                case 3: w = 0.5 * R; h = 0.12 * R; x = 0.25 * R
                case 4: w = 0.36 * R; h = 0.1 * R
                default: break
                }
                let b = CharGfx.node(CharGfx.box(w, h, 0.09 * R, bcol, chamfer: h * 0.4), side * x, 0.66 * R, 0.62 * R + 0.02, in: head)
                brows.append(b)
            }
            browBaseTilt = bk == 4 ? -0.4 : 0
        }
        // nose
        let noseCol = CharGfx.mix(skin, RGB(0.9, 0.35, 0.35), 0.15)
        var nose = Int(look.nose)
        if isGoblin { nose = 2 }
        switch nose {
        case 0: CharGfx.node(CharGfx.sphere(0.1 * R, noseCol, seg: 10), 0, -0.1 * R, 0.96 * R, in: head)
        case 1: CharGfx.node(CharGfx.sphere(0.17 * R, noseCol, seg: 12), 0, -0.1 * R, 0.93 * R, in: head)
        case 2:
            let len: Float = isGoblin ? 0.8 * R : 0.38 * R
            let n = CharGfx.node(CharGfx.capsule(0.075 * R, len, noseCol, seg: 10), 0, -0.1 * R, 0.95 * R + len * 0.4, in: head)
            n.eulerAngles.x = isGoblin ? 1.9 : 1.571
        case 3:
            let n = CharGfx.node(CharGfx.cone(0, 0.11 * R, 0.36 * R, noseCol, seg: 10), 0, -0.1 * R, 0.95 * R + 0.12 * R, in: head)
            n.eulerAngles.x = 1.571
        default: break
        }
        // mouth (shape follows the look; mood flips it into a frown; open mouth is a second node)
        let mcol = RGB(0.28, 0.07, 0.09)
        let mm = Int(look.mouth)
        mouth.position = SCNVector3(0, -0.4 * R, 0.9 * R)
        head.addChildNode(mouth)
        let mpath: String
        switch mm {
        case 1: mpath = "grin"
        case 2: mpath = "flat"
        case 3: mpath = "o"
        case 4: mpath = "smirk"
        default: mpath = "smile"
        }
        let mg = CharGfx.shape("mouth" + mpath, depth: 0.05, mcol, path: { CharGfx.mouthPath(mpath) })
        let mshape = CharGfx.node(mg, 0, 0, 0, in: mouth)
        mshape.scale = SCNVector3(R * 1.0, R * 1.0, R)
        if mm == 1 {
            let teeth = CharGfx.node(CharGfx.box(0.5, 0.08, 0.04, CharGfx.white, chamfer: 0.01), 0, -0.05, 0.02, in: mshape)
            teeth.name = "teeth"
        }
        if mm == 5 {
            let t = CharGfx.node(CharGfx.box(0.13, 0.17, 0.05, CharGfx.white, chamfer: 0.02), 0, -0.14, 0.01, in: mshape)
            t.name = "teeth"
            CharGfx.node(CharGfx.box(0.13, 0.17, 0.05, CharGfx.white, chamfer: 0.02), 0.12, -0.14, 0.01, in: mshape)
        }
        if isGoblin {
            let t1 = CharGfx.node(CharGfx.cone(0, 0.04, 0.12, CharGfx.white, seg: 6), -0.1, 0.06, 0.02, in: mshape)
            t1.scale = SCNVector3(1, 1, 1)
            CharGfx.node(CharGfx.cone(0, 0.04, 0.12, CharGfx.white, seg: 6), 0.1, 0.06, 0.02, in: mshape)
        }
        mouthOpen.position = SCNVector3(0, -0.42 * R, 0.88 * R)
        head.addChildNode(mouthOpen)
        let om = CharGfx.node(CharGfx.sphere(0.22 * R, mcol, seg: 14), 0, 0, 0, in: mouthOpen)
        om.scale = SCNVector3(1, 1, 0.45)
        let tongue = CharGfx.node(CharGfx.sphere(0.15 * R, RGB(0.95, 0.38, 0.45), seg: 10), 0, -0.1 * R, 0.03 * R, in: mouthOpen)
        tongue.scale = SCNVector3(1.1, 0.5, 0.4)
        mouthOpen.scale = SCNVector3(0.01, 0.01, 0.01)
        mouthOpen.isHidden = true
    }

    private func buildEars(look: CharacterLook) {
        let R = headR
        for side in [1, -1] as [Float] {
            if isGoblin {
                let e = CharGfx.node(CharGfx.cone(0, 0.5 * R, 1.25 * R, skin, seg: 12), side * (R * 1.2), R * 0.3, -R * 0.1, in: head)
                e.eulerAngles = SCNVector3(0, 0, -side * 1.35)
                e.scale = SCNVector3(1, 1, 0.3)
                let inner = CharGfx.node(CharGfx.cone(0, 0.3 * R, 0.9 * R, RGB(0.9, 0.55, 0.6), seg: 8), 0, -0.04 * R, 0.1 * R, in: e)
                _ = inner
            } else {
                let big = look.ears == 1
                let e = CharGfx.node(CharGfx.skinSphere((big ? 0.34 : 0.2) * R, skin, seg: 10), side * R * 0.96, 0, 0, in: head)
                e.scale = SCNVector3(0.45, 1, 0.8)
            }
        }
    }

    private func buildFacialHair(look: CharacterLook) {
        let R = headR
        if isGoblin || look.facial == 0 { return }
        let col = hairColor
        switch look.facial {
        case 1:
            CharGfx.node(CharGfx.capsule(0.05 * R, 0.5 * R, col, seg: 8), 0, -0.24 * R, 0.93 * R, in: head).eulerAngles.z = 1.571
        case 2:
            let b = CharGfx.node(CharGfx.sphere(R * 0.88, col, seg: 16), 0, -0.64 * R, 0.2 * R, in: head)
            b.scale = SCNVector3(1.0, 0.5, 0.95)
        case 3:
            let b = CharGfx.node(CharGfx.sphere(R * 0.24, col, seg: 10), 0, -0.68 * R, 0.78 * R, in: head)
            b.scale = SCNVector3(0.8, 1.1, 0.8)
        default:
            let b = CharGfx.node(CharGfx.sphere(R * 0.95, CharGfx.mix(skin, CharGfx.black, 0.32), seg: 16), 0, -0.55 * R, 0.1 * R, in: head)
            b.scale = SCNVector3(1.0, 0.55, 1.0)
        }
    }

    // MARK: hair
    private func buildHair(look: CharacterLook) {
        let R = headR
        let col = hairColor
        var style = isGoblin ? 0 : Int(look.hair)
        if isManager { style = 11 }
        if cType == .thief { style = 0 }
        if kind == .inspector && style != 0 { style = 1 }
        let staff = kind == .staff
        if staff && [3, 4, 7, 9].contains(style) { style = 1 }   // nothing tall under the cap
        func cap(_ k: Float = 1.04) {
            let c = CharGfx.node(CharGfx.sphere(R * k, col, seg: 18), 0, R * 0.12, -R * 0.14, in: head)
            c.scale = SCNVector3(1, 0.98, 1)
        }
        switch style {
        case 1: cap(1.03)
        case 2:
            if staff {
                cap(1.03)
                CharGfx.node(CharGfx.sphere(R * 0.95, col, seg: 14), 0, -R * 0.05, -R * 0.45, in: head)
            } else {
                CharGfx.node(CharGfx.sphere(R * 1.3, col, seg: 18), 0, R * 0.42, -R * 0.42, in: head)
            }
        case 3:
            cap(1.03)
            let m = CharGfx.node(CharGfx.box(0.16 * R, 0.5 * R, 1.5 * R, col, chamfer: 0.05 * R), 0, R * 1.05, -R * 0.05, in: head)
            m.eulerAngles.x = -0.12
        case 4:
            cap(1.03)
            for i in 0..<7 {
                let a = Float(i) / 7 * 2 * .pi
                let r1: Float = i == 0 ? 0 : 0.55
                let cn = CharGfx.node(CharGfx.cone(0, 0.2 * R, 0.6 * R, col, seg: 6), sin(a) * R * r1, R * (1.0 + (i == 0 ? 0.2 : 0.0)), cos(a) * R * r1 - R * 0.1, in: head)
                cn.eulerAngles = SCNVector3(cos(a) * r1 * 0.9, 0, -sin(a) * r1 * 0.9)
            }
        case 5:
            cap(1.05)
            let back = CharGfx.node(CharGfx.capsule(R * 0.9, R * 2.4, col, seg: 12), 0, -R * 0.35, -R * 0.55, in: head)
            back.scale = SCNVector3(1.0, 1, 0.45)
        case 6:
            cap(1.03)
            if staff { CharGfx.node(CharGfx.sphere(R * 0.36, col, seg: 12), 0, R * 0.45, -R * 1.0, in: head) }
            else { CharGfx.node(CharGfx.sphere(R * 0.38, col, seg: 12), 0, R * 1.15, -R * 0.2, in: head) }
        case 7:
            cap(1.03)
            for (dx, dz) in [(0.0, 0.2), (0.5, -0.1), (-0.5, -0.1), (0.0, -0.5), (0.3, 0.45)] as [(Float, Float)] {
                CharGfx.node(CharGfx.sphere(R * 0.34, col, seg: 10), dx * R, R * 1.0, dz * R, in: head)
            }
        case 8:
            cap(1.04)
            let back = CharGfx.node(CharGfx.capsule(R * 0.5, R * 1.5, col, seg: 10), 0, -R * 0.5, -R * 0.78, in: head)
            back.scale = SCNVector3(1.4, 1, 0.6)
        case 9:
            cap(1.03)
            let f = CharGfx.node(CharGfx.sphere(R * 0.55, col, seg: 12), R * 0.3, R * 0.85, R * 0.3, in: head)
            f.scale = SCNVector3(1.3, 0.45, 1.1)
        case 11:   // manager: slicked back with a hard side part
            cap(1.06)
            let swoop = CharGfx.node(CharGfx.sphere(R * 0.62, col, seg: 12), R * 0.34, R * 0.84, R * 0.22, in: head)
            swoop.scale = SCNVector3(1.25, 0.42, 1.05)
            swoop.eulerAngles.z = -0.18
            CharGfx.node(CharGfx.box(0.035 * R, 0.03 * R, 1.25 * R, CharGfx.shade(col, 1.7), chamfer: 0.01 * R), R * 0.08, R * 1.03, R * 0.02, in: head)
        case 10:
            cap(1.05)
            let bob = CharGfx.node(CharGfx.sphere(R * 1.14, col, seg: 18), 0, -R * 0.12, -R * 0.3, in: head)
            bob.scale = SCNVector3(1.08, 0.92, 1.0)
            let fr = CharGfx.node(CharGfx.sphere(R * 0.8, col, seg: 12), 0, R * 0.72, R * 0.35, in: head)
            fr.scale = SCNVector3(1.1, 0.34, 0.85)
        default: break
        }
    }

    // MARK: gear
    private func buildGear() {
        let R = headR
        if role == .cashier {
            let dark = RGB(0.14, 0.14, 0.17)
            let band = CharGfx.node(CharGfx.shape("arc", depth: 0.05, dark, path: { CharGfx.arcPath(thick: 0.09) }), 0, R * 0.02, 0, in: head)
            band.scale = SCNVector3(R * 1.06, R * 1.06, R * 1.0)
            let cup = CharGfx.node(CharGfx.sphere(R * 0.24, dark, seg: 10), R * 1.04, 0, 0, in: head)
            cup.scale = SCNVector3(0.55, 1, 1)
            let from = SIMD3<Float>(R * 1.02, -R * 0.05, R * 0.1), to = SIMD3<Float>(R * 0.2, -R * 0.42, R * 0.9)
            let mid = (from + to) / 2, dir = to - from, len = simd_length(dir)
            let boom = CharGfx.node(CharGfx.capsule(0.03 * R, len, dark, seg: 6), mid.x, mid.y, mid.z, in: head)
            boom.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(dir))
            CharGfx.node(CharGfx.sphere(R * 0.09, RGB(0.95, 0.2, 0.2), seg: 6), to.x, to.y, to.z, in: head)
        }
        if kind == .staff { buildCap(hired: isHired) }
        if cType == .thief {
            let hood = CharGfx.node(CharGfx.sphere(R * 1.1, RGB(0.1, 0.1, 0.13), seg: 18), 0, R * 0.1, -R * 0.32, in: head)
            hood.scale = SCNVector3(1.04, 1.0, 1.0)
            let mask = CharGfx.node(CharGfx.torus(R * 0.9, R * 0.13, CharGfx.black, ringSeg: 24, pipeSeg: 8), 0, R * 0.16, 0, in: head)
            mask.scale = SCNVector3(1, 1, 1)
        }
        if kind == .inspector {
            let brim = CharGfx.node(CharGfx.cyl(R * 1.12, R * 0.05, RGB(0.2, 0.18, 0.2), seg: 24), 0, R * 0.78, 0, in: head)
            brim.eulerAngles.x = -0.06
            let crown = CharGfx.node(CharGfx.cyl(R * 0.66, R * 0.42, RGB(0.2, 0.18, 0.2), seg: 20), 0, R * 1.0, 0, in: head)
            CharGfx.node(CharGfx.cyl(R * 0.72, R * 0.12, RGB(0.7, 0.2, 0.2), seg: 20), 0, -R * 0.12, 0, in: crown)
        }
    }

    private func buildProps() {
        let metal = RGB(0.78, 0.8, 0.84)
        func mount(_ hand: Int) -> SCNNode {
            let n = SCNNode()
            arms[hand].hand.addChildNode(n)
            return n
        }
        if let role = role {
            let m = mount(1)
            toolHand = 1
            switch role {
            case .cook:
                let s = CharGfx.node(CharGfx.capsule(0.022, 0.32, RGB(0.55, 0.36, 0.2), seg: 6), 0, 0, 0.14, in: m)
                s.eulerAngles.x = 1.571
                CharGfx.node(CharGfx.box(0.15, 0.015, 0.17, metal, chamfer: 0.006), 0, 0, 0.36, in: m)
            case .janitor:
                toolIsMop = true
                let pole = CharGfx.node(CharGfx.capsule(0.025, 1.05, RGB(0.6, 0.45, 0.3), seg: 6), 0, -0.05, 0, in: m)
                _ = pole
                let head = CharGfx.node(CharGfx.sphere(0.15, RGB(0.85, 0.88, 0.92), seg: 10), 0, -0.62, 0, in: m)
                head.scale = SCNVector3(1.4, 0.55, 1.0)
                m.eulerAngles.x = -0.3
            case .security:
                let b = CharGfx.node(CharGfx.capsule(0.035, 0.26, RGB(0.2, 0.2, 0.24), seg: 8), 0, 0, 0.12, in: m)
                b.eulerAngles.x = 1.571
                CharGfx.node(CharGfx.cone(0.065, 0.04, 0.07, RGB(1, 0.95, 0.5), seg: 10, glowing: true), 0, 0, 0.28, in: m).eulerAngles.x = 1.571
            case .cashier: break
            }
            tool = m
        }
        if cType == .complainer {
            let m = mount(0)
            toolHand = 0
            CharGfx.node(CharGfx.box(0.22, 0.17, 0.08, RGB(0.9, 0.3, 0.55), chamfer: 0.03), 0, -0.2, 0, in: m)
            let h = CharGfx.node(CharGfx.torus(0.06, 0.012, RGB(0.9, 0.75, 0.3), ringSeg: 12, pipeSeg: 5), 0, -0.07, 0, in: m)
            h.eulerAngles.x = 1.571
            tool = m
        }
        if cType == .driver {
            let m = mount(1)
            toolHand = 1
            let ringN = CharGfx.node(CharGfx.torus(0.045, 0.01, RGB(0.9, 0.8, 0.3), ringSeg: 12, pipeSeg: 5), 0, -0.1, 0, in: m)
            ringN.eulerAngles.x = 1.571
            CharGfx.node(CharGfx.box(0.04, 0.09, 0.015, RGB(0.9, 0.8, 0.3), chamfer: 0.004), 0, -0.19, 0, in: m)
            CharGfx.node(CharGfx.box(0.05, 0.08, 0.03, RGB(0.15, 0.15, 0.18), chamfer: 0.01), 0.0, -0.28, 0, in: m)
            tool = m
        }
        if isManager {
            let m = mount(0)
            let board = CharGfx.node(CharGfx.box(0.27, 0.35, 0.025, RGB(0.22, 0.22, 0.26), chamfer: 0.01), 0, 0, 0.0, in: m)
            CharGfx.node(CharGfx.box(0.22, 0.29, 0.006, CharGfx.white, chamfer: 0.0), 0, -0.005, 0.016, in: board)
            CharGfx.node(CharGfx.box(0.1, 0.03, 0.02, metal, chamfer: 0.005), 0, 0.17, 0.02, in: board)
            CharGfx.node(CharGfx.box(0.16, 0.012, 0.004, RGB(0.3, 0.3, 0.35), chamfer: 0), 0, 0.05, 0.02, in: board)
            CharGfx.node(CharGfx.box(0.16, 0.012, 0.004, RGB(0.3, 0.3, 0.35), chamfer: 0), 0, 0.0, 0.02, in: board)
            CharGfx.node(CharGfx.box(0.16, 0.012, 0.004, RGB(0.3, 0.3, 0.35), chamfer: 0), 0, -0.05, 0.02, in: board)
            clipboard = m
        }
        if kind == .inspector {
            let m = mount(0)
            let board = CharGfx.node(CharGfx.box(0.26, 0.34, 0.025, RGB(0.55, 0.38, 0.22), chamfer: 0.01), 0, 0, 0.0, in: m)
            CharGfx.node(CharGfx.box(0.22, 0.29, 0.006, CharGfx.white, chamfer: 0.0), 0, -0.005, 0.016, in: board)
            CharGfx.node(CharGfx.box(0.1, 0.03, 0.02, metal, chamfer: 0.005), 0, 0.17, 0.02, in: board)
            clipboard = m
            m.eulerAngles = SCNVector3(0, 0, 0)
        }
        if cType == .streamer {
            _ = ensurePhone()
        }
    }

    func ensurePhone() -> SCNNode {
        if let p = phone { return p }
        let m = SCNNode()
        arms[1].hand.addChildNode(m)
        CharGfx.node(CharGfx.box(0.12, 0.21, 0.02, RGB(0.1, 0.1, 0.12), chamfer: 0.012), 0, 0, 0, in: m)
        CharGfx.node(CharGfx.box(0.1, 0.18, 0.004, RGB(0.55, 0.85, 1.0), chamfer: 0), 0, 0, 0.012, in: m).geometry?.firstMaterial = CharGfx.glow(RGB(0.55, 0.85, 1.0))
        CharGfx.node(CharGfx.sphere(0.014, RGB(1, 0.2, 0.2), seg: 6), 0.035, 0.085, -0.013, in: m)
        m.isHidden = true
        phone = m
        return m
    }

    func ensureSlice() -> SCNNode {
        if let s = slice { return s }
        let m = SCNNode()
        arms[1].hand.addChildNode(m)
        let tri = CharGfx.node(CharGfx.shape("slice", depth: 0.04, RGB(1, 0.78, 0.25), path: {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: -0.55, y: -0.7)); p.addLine(to: CGPoint(x: 0.55, y: -0.7)); p.close()
            return p
        }), 0, -0.1, 0.02, in: m)
        tri.scale = SCNVector3(0.2, 0.2, 1)
        tri.eulerAngles.z = 3.14159
        CharGfx.node(CharGfx.sphere(0.03, RGB(0.85, 0.2, 0.15), seg: 8), 0.0, -0.1, 0.045, in: m)
        CharGfx.node(CharGfx.sphere(0.025, RGB(0.85, 0.2, 0.15), seg: 8), 0.04, -0.14, 0.045, in: m)
        m.isHidden = true
        slice = m
        return m
    }
}

