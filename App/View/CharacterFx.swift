import Foundation
import SceneKit
import UIKit

/// Lazily built status effects for one character (flames, steam, pizza splat, speed trail, drips, tears, "!", dizzy stars).
final class CharFx {
    private weak var rig: CharRig?
    private let root: SCNNode          // the CharacterNode (for things that must not tilt with the body)
    private var flames: SCNNode?
    private var steam: [SCNNode] = []
    private var splat: SCNNode?
    private var trail: SCNNode?
    private var drips: [SCNNode] = []
    private var tears: [SCNNode] = []
    private var bang: SCNNode?
    private var stars: SCNNode?
    private var splatT: Float = 0

    init(rig: CharRig, root: SCNNode) { self.rig = rig; self.root = root }

    private func ball(_ r: Float, _ c: RGB, _ x: Float, _ y: Float, _ z: Float, in p: SCNNode, alpha: CGFloat = 1) -> SCNNode {
        let n = SCNNode(geometry: alpha < 1 ? { () -> SCNGeometry in
            let g = SCNSphere(radius: CGFloat(r)); g.segmentCount = 8; g.firstMaterial = CharGfx.glow(c, alpha: alpha); return g
        }() : CharGfx.glowSphere(r, c))
        n.position = SCNVector3(x, y, z)
        p.addChildNode(n)
        return n
    }

    func update(_ s: CharSnap, anim: Anim, t: Float, dt: Float, tearsOn: Bool) {
        guard let rig = rig else { return }
        let R = rig.headR
        let f = s.flags

        // flames on the head
        if f.contains(.onFire) {
            if flames == nil {
                let c = SCNNode()
                c.position = SCNVector3(0, R * 0.95, 0)
                rig.head.addChildNode(c)
                for i in 0..<5 {
                    let a = Float(i) / 5 * 2 * .pi
                    let big = i == 0
                    let col = i % 2 == 0 ? RGB(1, 0.5, 0.1) : RGB(1, 0.85, 0.2)
                    let cn = SCNNode(geometry: CharGfx.cone(0, big ? 0.17 : 0.12, big ? 0.5 : 0.36, col, seg: 8, glowing: true))
                    cn.position = SCNVector3(big ? 0 : sin(a) * R * 0.45, big ? 0.2 : 0.1, big ? 0 : cos(a) * R * 0.45)
                    c.addChildNode(cn)
                }
                flames = c
            }
            flames?.isHidden = false
            for (i, n) in (flames?.childNodes ?? []).enumerated() {
                let k = 0.75 + 0.5 * abs(sin(t * (11 + Float(i) * 3) + Float(i) * 1.7))
                n.scale = SCNVector3(1.0 - (k - 1) * 0.3, k, 1.0 - (k - 1) * 0.3)
            }
        } else { flames?.isHidden = true }

        // steam puffs
        if f.contains(.angry) || anim == .rage {
            if steam.isEmpty {
                for _ in 0..<4 { steam.append(ball(R * 0.17, RGB(1, 1, 1), 0, 0, 0, in: rig.head, alpha: 0.75)) }
            }
            for (i, n) in steam.enumerated() {
                let side: Float = i % 2 == 0 ? 1 : -1
                let u = (t * 1.5 + Float(i) * 0.27).truncatingRemainder(dividingBy: 1)
                n.isHidden = false
                n.position = SCNVector3(side * R * (0.95 + u * 0.5), R * (0.2 + u * 1.3), -R * 0.1)
                let sc = sin(u * .pi) * 1.3 + 0.1
                n.scale = SCNVector3(sc, sc, sc)
            }
        } else { for n in steam { n.isHidden = true } }

        // pizza on the face
        if f.contains(.splat) {
            if splat == nil {
                let c = SCNNode()
                c.position = SCNVector3(0, R * 0.12, R * 0.9)
                rig.head.addChildNode(c)
                let sauce = CharGfx.node(CharGfx.sphere(R * 0.8, RGB(0.9, 0.22, 0.14), seg: 14), 0, 0, 0, in: c)
                sauce.scale = SCNVector3(1.0, 0.78, 0.3)
                let cheese = CharGfx.node(CharGfx.sphere(R * 0.68, RGB(1, 0.82, 0.3), seg: 14), 0, R * 0.05, R * 0.07, in: c)
                cheese.scale = SCNVector3(1.0, 0.8, 0.3)
                for (x, y) in [(-0.3, 0.2), (0.35, -0.1), (-0.05, -0.3)] as [(Float, Float)] {
                    let pp = CharGfx.node(CharGfx.sphere(R * 0.2, RGB(0.75, 0.15, 0.12), seg: 8), x * R, y * R, R * 0.15, in: c)
                    pp.scale = SCNVector3(1, 1, 0.4)
                }
                splat = c
                splatT = 0
            }
            splat?.isHidden = false
            splatT += dt
            let sag = min(splatT * 0.06, 0.2)
            splat?.position = SCNVector3(0, R * (0.12 - sag), R * 0.9)
        } else { splat?.isHidden = true; splatT = 0 }

        // turbo trail
        if f.contains(.turbo) {
            if trail == nil {
                let c = SCNNode()
                c.position = SCNVector3(0, 0.0, -0.3)
                rig.body.addChildNode(c)
                for i in 0..<4 {
                    let col = i % 2 == 0 ? RGB(1, 0.5, 0.1) : RGB(1, 0.9, 0.3)
                    let cn = SCNNode(geometry: CharGfx.cone(0, 0.11, 0.7, col, seg: 8, glowing: true))
                    cn.eulerAngles.x = -1.571
                    cn.position = SCNVector3(Float(i - 1) * 0.18 - 0.09, 0.25 + Float(i % 2) * 0.25, -0.2)
                    c.addChildNode(cn)
                }
                trail = c
            }
            trail?.isHidden = false
            for (i, n) in (trail?.childNodes ?? []).enumerated() {
                let k = 0.7 + 0.6 * abs(sin(t * 20 + Float(i) * 2))
                n.scale = SCNVector3(1, k, 1)
            }
        } else { trail?.isHidden = true }

        // wet drips
        if f.contains(.wet) {
            if drips.isEmpty { for _ in 0..<3 { drips.append(ball(0.04, RGB(0.4, 0.7, 1), 0, 0, 0, in: rig.headPivot)) } }
            for (i, n) in drips.enumerated() {
                n.isHidden = false
                let u = (t * 0.9 + Float(i) * 0.33).truncatingRemainder(dividingBy: 1)
                let a = Float(i) * 2.1
                n.position = SCNVector3(sin(a) * R * 0.8, R * 1.5 - u * u * (R * 2.4 + 0.5), cos(a) * R * 0.8)
            }
        } else { for n in drips { n.isHidden = true } }

        // tears
        if tearsOn {
            if tears.isEmpty { for _ in 0..<6 { tears.append(ball(0.035, RGB(0.45, 0.78, 1), 0, 0, 0, in: rig.head)) } }
            for (i, n) in tears.enumerated() {
                let side: Float = i % 2 == 0 ? 1 : -1
                let u = (t * 1.6 + Float(i / 2) * 0.33).truncatingRemainder(dividingBy: 1)
                n.isHidden = false
                n.position = SCNVector3(side * R * (0.5 + u * 0.55), R * (0.05 - u * 0.5) + (u > 0.6 ? -(u - 0.6) * R * 2 : 0), R * (0.9 - u * 0.3))
                let sc: Float = 1.0 - u * 0.4
                n.scale = SCNVector3(sc, sc * 1.4, sc)
            }
        } else { for n in tears { n.isHidden = true } }

        // red "!"
        if f.contains(.trouble) {
            if bang == nil {
                let c = SCNNode()
                root.addChildNode(c)
                let red = RGB(1, 0.18, 0.18)
                let bar = CharGfx.node(CharGfx.capsule(0.05, 0.26, red), 0, 0.13, 0, in: c)
                bar.geometry = SCNCapsule(capRadius: 0.05, height: 0.26)
                bar.geometry?.firstMaterial = CharGfx.glow(red)
                let dot = SCNNode(geometry: CharGfx.glowSphere(0.056, red))
                dot.position = SCNVector3(0, -0.07, 0)
                c.addChildNode(dot)
                c.constraints = [SCNBillboardConstraint()]
                bang = c
            }
            bang?.isHidden = false
            let y = rig.headTop + 0.35 + abs(sin(t * 7)) * 0.1
            bang?.position = SCNVector3(0, y, 0)
            let k = 1 + 0.15 * sin(t * 14)
            bang?.scale = SCNVector3(k, k, k)
        } else { bang?.isHidden = true }

        // dizzy stars
        if f.contains(.dizzy) {
            if stars == nil {
                let c = SCNNode()
                c.position = SCNVector3(0, R * 1.0, 0)
                rig.head.addChildNode(c)
                for i in 0..<3 {
                    let a = Float(i) / 3 * 2 * .pi
                    let st = CharGfx.node(CharGfx.shape("star", depth: 0.04, RGB(1, 0.9, 0.2), glowing: true, path: { CharGfx.starPath() }), sin(a) * R * 1.05, 0, cos(a) * R * 1.05, in: c)
                    st.scale = SCNVector3(0.13, 0.13, 1)
                    st.constraints = [SCNBillboardConstraint()]
                }
                stars = c
            }
            stars?.isHidden = false
            stars?.eulerAngles.y = t * 5
            stars?.position = SCNVector3(0, R * (1.0 + 0.05 * sin(t * 4)), 0)
        } else { stars?.isHidden = true }
    }
}
