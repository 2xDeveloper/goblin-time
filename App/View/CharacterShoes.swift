import Foundation
import SceneKit
import UIKit

// Shoes (sneakers -> rocket skates), the manager's suit and the hired-worker badge. Foot groups live in
// `rig.shoeNodes` (one per leg, at the ankle, floor = y -0.02 in group space) and are rebuilt only when the level changes.

private let wheelColors: [RGB] = [RGB(1, 0.35, 0.65), RGB(1, 0.85, 0.2), RGB(0.3, 0.85, 1), RGB(0.5, 1, 0.4)]

extension CharRig {
    private func glowCyl(_ r: Float, _ h: Float, _ c: RGB) -> SCNGeometry {
        CharGfx.cached("gcy\(r)_\(h)" + CharGfx.key(c)) {
            let g = SCNCylinder(radius: CGFloat(r), height: CGFloat(h))
            g.radialSegmentCount = 14; g.heightSegmentCount = 1
            g.firstMaterial = CharGfx.glow(c); return g
        }
    }

    /// A wheel: pivot (spins around x) with a rolling cylinder and a hub bar so the spin reads.
    private func addWheel(_ r: Float, _ w: Float, _ col: RGB, glowing: Bool, _ x: Float, _ y: Float, _ z: Float, in g: SCNNode) {
        let piv = CharGfx.pivot(x, y, z, in: g)
        let cyl = CharGfx.node(glowing ? glowCyl(r, w, col) : CharGfx.cyl(r, w, col, seg: 14), 0, 0, 0, in: piv)
        cyl.eulerAngles.z = Float.pi / 2
        let hubCol = glowing ? RGB(0.05, 0.08, 0.12) : CharGfx.shade(col, 0.55)
        CharGfx.node(CharGfx.box(w + 0.012, r * 1.7, 0.016, hubCol, chamfer: 0.003), 0, 0, 0, in: piv)
        wheels.append(piv)
    }

    private func sneaker(_ g: SCNNode, body: RGB, accent: RGB, raise: Float, soleY: Float) {
        let s = CharGfx.node(CharGfx.sphere(0.15, body), 0, raise, 0, in: g)
        s.scale = SCNVector3(1, 0.62, 1.45)
        CharGfx.node(CharGfx.box(0.275, 0.05, 0.44, RGB(0.86, 0.86, 0.88), chamfer: 0.02), 0, soleY, 0, in: g)
        CharGfx.node(CharGfx.box(0.1, 0.03, 0.04, accent, chamfer: 0.01), 0, raise + 0.02, -0.2, in: g)   // heel tab
        for side in [1, -1] as [Float] {
            let sw = CharGfx.node(CharGfx.capsule(0.018, 0.2, accent, seg: 8), side * 0.142, raise + 0.005, 0.02, in: g)
            sw.eulerAngles.x = Float.pi / 2 - 0.4
        }
    }

    func buildShoes(level lvlIn: Int) {
        let lvl = max(0, min(5, lvlIn))
        if lvl == shoeBuilt { return }
        shoeBuilt = lvl
        wheels.removeAll(keepingCapacity: true)
        flames.removeAll(keepingCapacity: true)
        for g in shoeNodes {
            for c in g.childNodes { c.removeFromParentNode() }
            switch lvl {
            case 0:
                // proper shoe: rounded upper, toe cap, white sole, dark heel counter
                let up = CharGfx.node(CharGfx.sphere(0.135, shoeCol, seg: 12), 0, 0.06, 0.015, in: g)
                up.scale = SCNVector3(0.98, 0.62, 1.5)
                if !lite {
                    let toe = CharGfx.node(CharGfx.sphere(0.075, CharGfx.shade(shoeCol, 1.25), seg: 8), 0, 0.045, 0.17, in: g)
                    toe.scale = SCNVector3(1.25, 0.7, 1.05)
                    CharGfx.node(CharGfx.box(0.23, 0.045, 0.43, RGB(0.9, 0.9, 0.9), chamfer: 0.02), 0, -0.0, 0.03, in: g)
                } else {
                    CharGfx.node(CharGfx.box(0.23, 0.045, 0.43, RGB(0.9, 0.9, 0.9), chamfer: 0.02), 0, 0.0, 0.03, in: g)
                }
            case 1:
                sneaker(g, body: RGB(1, 1, 1), accent: RGB(1, 0.35, 0.2), raise: 0.055, soleY: 0.0)
            case 2:
                sneaker(g, body: RGB(0.97, 0.97, 1), accent: RGB(0.2, 0.85, 0.85), raise: 0.12, soleY: 0.07)
                addWheel(0.055, 0.075, RGB(0.25, 0.9, 0.9), glowing: false, 0, 0.035, -0.15, in: g)
            case 3:
                let cream = RGB(0.96, 0.93, 0.9), pink = RGB(0.95, 0.3, 0.6)
                CharGfx.node(CharGfx.box(0.21, 0.2, 0.34, cream, chamfer: 0.06), 0, 0.14, -0.02, in: g)
                let toe = CharGfx.node(CharGfx.sphere(0.115, cream), 0, 0.12, 0.17, in: g)
                toe.scale = SCNVector3(0.95, 0.85, 1.1)
                CharGfx.node(CharGfx.cyl(0.125, 0.07, pink, seg: 14), 0, 0.26, -0.03, in: g)
                CharGfx.node(CharGfx.box(0.215, 0.035, 0.3, pink, chamfer: 0.01), 0, 0.06, -0.02, in: g)
                CharGfx.node(CharGfx.box(0.07, 0.03, 0.42, RGB(0.35, 0.35, 0.4), chamfer: 0.008), 0, 0.035, 0, in: g)
                CharGfx.node(CharGfx.sphere(0.03, pink, seg: 8), 0, 0.04, 0.27, in: g)   // toe stop
                for k in 0..<4 { addWheel(0.047, 0.085, wheelColors[k], glowing: false, 0, 0.027, -0.15 + Float(k) * 0.1, in: g) }
            case 4:
                let ink = RGB(0.1, 0.1, 0.15), neon = RGB(0.2, 0.95, 1)
                CharGfx.node(CharGfx.box(0.17, 0.21, 0.32, ink, chamfer: 0.06), 0, 0.17, -0.02, in: g)
                let toe = CharGfx.node(CharGfx.sphere(0.09, ink), 0, 0.14, 0.17, in: g)
                toe.scale = SCNVector3(0.95, 0.8, 1.35)
                CharGfx.node(CharGfx.cyl(0.1, 0.05, neon, seg: 14), 0, 0.3, -0.03, in: g)
                for sd in [1, -1] as [Float] {
                    CharGfx.node(CharGfx.box(0.012, 0.03, 0.34, neon, chamfer: 0.004), sd * 0.088, 0.14, 0.02, in: g)
                }
                CharGfx.node(CharGfx.box(0.05, 0.03, 0.46, RGB(0.78, 0.8, 0.86), chamfer: 0.008), 0, 0.075, 0.0, in: g)
                for k in 0..<4 { addWheel(0.05, 0.07, neon, glowing: true, 0, 0.03, -0.165 + Float(k) * 0.11, in: g) }
            default:
                let steel = RGB(0.28, 0.29, 0.34), red = RGB(0.9, 0.12, 0.14), fire = RGB(1, 0.55, 0.12)
                CharGfx.node(CharGfx.box(0.18, 0.22, 0.33, steel, chamfer: 0.06), 0, 0.17, -0.02, in: g)
                let toe = CharGfx.node(CharGfx.sphere(0.095, red), 0, 0.14, 0.17, in: g)
                toe.scale = SCNVector3(0.95, 0.8, 1.35)
                CharGfx.node(CharGfx.cyl(0.105, 0.05, red, seg: 14), 0, 0.31, -0.03, in: g)
                CharGfx.node(CharGfx.box(0.05, 0.03, 0.46, RGB(0.78, 0.8, 0.86), chamfer: 0.008), 0, 0.075, 0.0, in: g)
                for k in 0..<4 { addWheel(0.05, 0.07, fire, glowing: true, 0, 0.03, -0.165 + Float(k) * 0.11, in: g) }
                // booster strapped behind the heel
                let tube = CharGfx.node(CharGfx.cyl(0.05, 0.2, red, seg: 12), 0, 0.15, -0.25, in: g)
                tube.eulerAngles.x = Float.pi / 2
                CharGfx.node(CharGfx.box(0.2, 0.035, 0.05, steel, chamfer: 0.008), 0, 0.15, -0.16, in: g)
                let nozzle = CharGfx.node(CharGfx.cone(0.035, 0.065, 0.08, steel, seg: 12), 0, 0.15, -0.39, in: g)
                nozzle.eulerAngles.x = Float.pi / 2
                // exhaust (hidden until the character moves fast)
                let fl = CharGfx.pivot(0, 0.15, -0.43, in: g)
                let big = CharGfx.node(CharGfx.cone(0, 0.055, 0.34, fire, seg: 8, glowing: true), 0, 0, -0.17, in: fl)
                big.eulerAngles.x = -Float.pi / 2
                let core = CharGfx.node(CharGfx.cone(0, 0.03, 0.2, RGB(1, 0.95, 0.5), seg: 8, glowing: true), 0, 0, -0.1, in: fl)
                core.eulerAngles.x = -Float.pi / 2
                for _ in 0..<3 { CharGfx.node(CharGfx.glowSphere(0.02, RGB(1, 0.85, 0.3), seg: 6), 0, 0, -0.3, in: fl) }
                fl.isHidden = true
                flames.append(fl)
            }
        }
    }
}

// MARK: - per-frame shoe effects (wheels spin, rocket flames, speed trail)

extension CharacterNode {
    /// Level actually worn: only staff get shoes; DebugFlags `-shoes N` (or `-shoes 2,3,4,5` per slot) forces it.
    static let debugShoes: [Int] = (DebugFlags.value("-shoes") ?? "").split(separator: ",").compactMap { Int($0) }

    func effectiveShoeLevel() -> Int {
        guard rig.kind == .staff else { return 0 }
        if !CharacterNode.debugShoes.isEmpty { return CharacterNode.debugShoes[max(0, slotIndex) % CharacterNode.debugShoes.count] }
        return max(0, min(5, shoeLevel))
    }

    func shoeUpdate(_ s: CharSnap, dt: Float, time: Float) {
        let r = rig
        let lvl = r.shoeBuilt
        if lvl < 2 { trailNode?.isHidden = true; return }
        let live = s.mode == .normal && !phys.ragOn
        let sp = live ? s.speed : 0
        // wheels roll with the ground speed
        if !r.wheels.isEmpty {
            shoeSpin += sp * dt / 0.05 * (lvl >= 3 ? 1 : 0.9)
            if shoeSpin > 1000 { shoeSpin -= 1000 }
            let a = shoeSpin
            for w in r.wheels { w.eulerAngles.x = a }
        }
        if lvl >= 5 {
            let inten = live ? saturate((sp - 2.2) / 2.4) : 0
            for (i, f) in r.flames.enumerated() {
                f.isHidden = inten < 0.05
                if inten < 0.05 { continue }
                let fk = 0.7 + 0.5 * abs(sin(time * 31 + Float(i) * 1.9))
                for (j, c) in f.childNodes.enumerated() {
                    if j < 2 {
                        let m: Float = j == 0 ? 0.7 : 0.5
                        c.scale = SCNVector3(0.6 + 0.4 * inten, fk * (0.3 + m * inten), 0.6 + 0.4 * inten)
                    } else {
                        // sparks: fly back and shrink
                        let u = (time * 3.4 + Float(j) * 0.37 + Float(i) * 0.5).truncatingRemainder(dividingBy: 1)
                        c.position = SCNVector3(sin(Float(j) * 3.1 + time * 9) * 0.05 * u, (cos(Float(j) * 2.3 + time * 7)) * 0.05 * u, -0.25 - u * 0.5 * inten)
                        let k = (1 - u) * inten * 1.3
                        c.scale = SCNVector3(k, k, k)
                    }
                }
            }
            // speed trail: glowing streaks behind the feet
            if trailNode == nil {
                let t = SCNNode()
                for i in 0..<4 {
                    let col = [RGB(1, 0.5, 0.15), RGB(1, 0.85, 0.3), RGB(0.3, 0.85, 1), RGB(1, 0.35, 0.65)][i]
                    let sk = SCNNode(geometry: CharGfx.cone(0.0, 0.07, 1.4, col, seg: 6, glowing: true))
                    sk.eulerAngles.x = -Float.pi / 2
                    sk.position = SCNVector3(Float(i - 1) * 0.16 - 0.08, 0.1 + Float(i % 2) * 0.16, -0.5)
                    t.addChild(sk)
                }
                addChildNode(t)
                trailNode = t
            }
            let ti = live ? saturate((sp - 3) / 2.5) : 0
            trailNode?.isHidden = ti < 0.05
            if ti >= 0.05, let t = trailNode {
                for (i, c) in t.childNodes.enumerated() {
                    let k = (0.7 + 0.3 * abs(sin(time * 17 + Float(i) * 2.2))) * ti
                    let len = 0.35 + k
                    c.scale = SCNVector3(0.5 + 0.5 * k, len, 0.5 + 0.5 * k)
                    c.position.z = -0.25 - 0.7 * len
                }
            }
        } else {
            trailNode?.isHidden = true
        }
    }
}

private extension SCNNode {
    func addChild(_ n: SCNNode) { addChildNode(n) }
}
