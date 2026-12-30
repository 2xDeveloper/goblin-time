import Foundation
import SceneKit
import UIKit

// Shared geometry/material cache + tiny node helpers for the characters. All geometries are shared between
// characters (same shape + color = same SCNGeometry instance), so 40 people cost a handful of meshes.

enum CharGfx {
    private static let lock = NSLock()
    private static var geos: [String: SCNGeometry] = [:]
    private static var mats: [String: SCNMaterial] = [:]

    static func ui(_ c: RGB, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: alpha)
    }
    static func key(_ c: RGB) -> String { "\(Int(c.r * 255)).\(Int(c.g * 255)).\(Int(c.b * 255))" }
    static func mix(_ a: RGB, _ b: RGB, _ t: Float) -> RGB {
        RGB(lerpf(a.r, b.r, t), lerpf(a.g, b.g, t), lerpf(a.b, b.b, t))
    }
    static func shade(_ c: RGB, _ f: Float) -> RGB { RGB(min(1, c.r * f), min(1, c.g * f), min(1, c.b * f)) }
    static let white = RGB(1, 1, 1)
    static let black = RGB(0.06, 0.06, 0.08)

    /// Soft PBR material (shared): cloth/skin/hair are matte-ish, `rough` lower = shinier (shoes, plastic).
    static func mat(_ c: RGB, rough: Float = 0.66) -> SCNMaterial {
        let k = "m" + key(c) + "r\(Int(rough * 100))"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = ui(c)
        m.roughness.contents = CGFloat(rough)
        m.metalness.contents = CGFloat(0)
        // lift the shadow side a touch so PBR does not go muddy under the toy-bright ambient
        m.emission.contents = ui(RGB(c.r * 0.07, c.g * 0.07, c.b * 0.07))
        mats[k] = m
        return m
    }
    /// Skin: a little warmer and smoother than cloth.
    static func skinMat(_ c: RGB) -> SCNMaterial {
        let k = "sk" + key(c)
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = ui(c)
        m.roughness.contents = CGFloat(0.5)
        m.metalness.contents = CGFloat(0)
        m.emission.contents = ui(RGB(c.r * 0.12, c.g * 0.07, c.b * 0.05))
        mats[k] = m
        return m
    }
    /// Unlit bright material (flames, stars, tears, glow).
    static func glow(_ c: RGB, alpha: CGFloat = 1) -> SCNMaterial {
        let k = "g" + key(c) + "\(alpha)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = ui(c, alpha: alpha)
        m.isDoubleSided = true
        if alpha < 1 { m.transparency = alpha; m.writesToDepthBuffer = false }
        mats[k] = m
        return m
    }

    static func cached(_ k: String, _ make: () -> SCNGeometry) -> SCNGeometry {
        lock.lock()
        if let g = geos[k] { lock.unlock(); return g }
        lock.unlock()
        let g = make()
        lock.lock(); geos[k] = g; lock.unlock()
        return g
    }

    static func sphere(_ r: Float, _ c: RGB, seg: Int = 16) -> SCNGeometry {
        cached("s\(r)\(seg)" + key(c)) {
            let g = SCNSphere(radius: CGFloat(r)); g.segmentCount = seg; g.firstMaterial = mat(c); return g
        }
    }
    static func glowSphere(_ r: Float, _ c: RGB, seg: Int = 10) -> SCNGeometry {
        cached("gs\(r)\(seg)" + key(c)) {
            let g = SCNSphere(radius: CGFloat(r)); g.segmentCount = seg; g.firstMaterial = glow(c); return g
        }
    }
    static func capsule(_ r: Float, _ h: Float, _ c: RGB, seg: Int = 14) -> SCNGeometry {
        cached("c\(r)_\(h)\(seg)" + key(c)) {
            let g = SCNCapsule(capRadius: CGFloat(r), height: CGFloat(h))
            g.radialSegmentCount = seg; g.heightSegmentCount = 1; g.capSegmentCount = 6
            g.firstMaterial = mat(c); return g
        }
    }
    static func box(_ w: Float, _ h: Float, _ l: Float, _ c: RGB, chamfer: Float = 0.02) -> SCNGeometry {
        cached("b\(w)_\(h)_\(l)_\(chamfer)" + key(c)) {
            let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: CGFloat(chamfer))
            g.chamferSegmentCount = 2
            g.firstMaterial = mat(c); return g
        }
    }
    static func cone(_ top: Float, _ bottom: Float, _ h: Float, _ c: RGB, seg: Int = 10, glowing: Bool = false) -> SCNGeometry {
        cached("cn\(top)_\(bottom)_\(h)\(seg)\(glowing)" + key(c)) {
            let g = SCNCone(topRadius: CGFloat(top), bottomRadius: CGFloat(bottom), height: CGFloat(h))
            g.radialSegmentCount = seg; g.heightSegmentCount = 1
            g.firstMaterial = glowing ? glow(c) : mat(c); return g
        }
    }
    static func cyl(_ r: Float, _ h: Float, _ c: RGB, seg: Int = 18) -> SCNGeometry {
        cached("cy\(r)_\(h)\(seg)" + key(c)) {
            let g = SCNCylinder(radius: CGFloat(r), height: CGFloat(h))
            g.radialSegmentCount = seg; g.heightSegmentCount = 1
            g.firstMaterial = mat(c); return g
        }
    }
    static func torus(_ ring: Float, _ pipe: Float, _ c: RGB, ringSeg: Int = 22, pipeSeg: Int = 8) -> SCNGeometry {
        cached("t\(ring)_\(pipe)\(ringSeg)" + key(c)) {
            let g = SCNTorus(ringRadius: CGFloat(ring), pipeRadius: CGFloat(pipe))
            g.ringSegmentCount = ringSeg; g.pipeSegmentCount = pipeSeg
            g.firstMaterial = mat(c); return g
        }
    }
    /// Flat extruded shape (mouths, stars, headband). `path` is built in unit space and cached by `id`.
    static func shape(_ id: String, depth: Float, _ c: RGB, glowing: Bool = false, path: () -> UIBezierPath) -> SCNGeometry {
        cached("sh\(id)\(depth)\(glowing)" + key(c)) {
            let p = path()
            p.flatness = 0.003
            let g = SCNShape(path: p, extrusionDepth: CGFloat(depth))
            g.firstMaterial = glowing ? glow(c) : mat(c)
            return g
        }
    }

    // MARK: node helpers
    @discardableResult
    static func node(_ g: SCNGeometry?, _ x: Float = 0, _ y: Float = 0, _ z: Float = 0, in parent: SCNNode? = nil) -> SCNNode {
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(x, y, z)
        parent?.addChildNode(n)
        return n
    }
    static func pivot(_ x: Float, _ y: Float, _ z: Float, in parent: SCNNode) -> SCNNode {
        let n = SCNNode()
        n.position = SCNVector3(x, y, z)
        parent.addChildNode(n)
        return n
    }

    // MARK: shapes
    static func starPath(points: Int = 5, outer: CGFloat = 1, inner: CGFloat = 0.45) -> UIBezierPath {
        let p = UIBezierPath()
        for i in 0..<(points * 2) {
            let a = CGFloat(i) * .pi / CGFloat(points) - .pi / 2
            let r = i % 2 == 0 ? outer : inner
            let pt = CGPoint(x: cos(a) * r, y: -sin(a) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.close()
        return p
    }
    /// Upper half ring (headband), unit outer radius.
    static func arcPath(thick: CGFloat) -> UIBezierPath {
        let p = UIBezierPath()
        p.addArc(withCenter: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: true)
        p.addArc(withCenter: .zero, radius: 1 - thick, startAngle: .pi, endAngle: 0, clockwise: false)
        p.close()
        return p
    }
}

extension CharGfx {
    /// Soft fake shadow under every character (reads well from the high camera).
    static var shadowDisc: SCNGeometry {
        cached("shadowDisc") {
            let g = SCNCylinder(radius: 0.42, height: 0.01)
            g.radialSegmentCount = 20
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = UIColor(white: 0, alpha: 0.28)
            m.transparency = 0.28
            m.writesToDepthBuffer = false
            g.firstMaterial = m
            return g
        }
    }
    /// Player color ring under staff.
    static func ringGeo(_ c: RGB) -> SCNGeometry {
        cached("ring" + key(c)) {
            let g = SCNTube(innerRadius: 0.5, outerRadius: 0.6, height: 0.02)
            g.radialSegmentCount = 28
            g.firstMaterial = glow(c)
            return g
        }
    }
    /// Mouth outlines in unit space (y up, x +-0.3).
    static func mouthPath(_ id: String) -> UIBezierPath {
        let p = UIBezierPath()
        switch id {
        case "grin":
            p.move(to: CGPoint(x: -0.3, y: 0.02)); p.addLine(to: CGPoint(x: 0.3, y: 0.02))
            p.addQuadCurve(to: CGPoint(x: -0.3, y: 0.02), controlPoint: CGPoint(x: 0, y: -0.6))
        case "flat":
            p.append(UIBezierPath(roundedRect: CGRect(x: -0.2, y: -0.03, width: 0.4, height: 0.06), cornerRadius: 0.03))
        case "o":
            p.append(UIBezierPath(ovalIn: CGRect(x: -0.09, y: -0.12, width: 0.18, height: 0.24)))
        case "smirk":
            p.move(to: CGPoint(x: -0.22, y: -0.02))
            p.addQuadCurve(to: CGPoint(x: 0.28, y: 0.1), controlPoint: CGPoint(x: 0.05, y: -0.26))
            p.addQuadCurve(to: CGPoint(x: -0.22, y: -0.02), controlPoint: CGPoint(x: 0.05, y: -0.14))
        default:
            p.move(to: CGPoint(x: -0.28, y: 0))
            p.addQuadCurve(to: CGPoint(x: 0.28, y: 0), controlPoint: CGPoint(x: 0, y: -0.3))
            p.addQuadCurve(to: CGPoint(x: -0.28, y: 0), controlPoint: CGPoint(x: 0, y: -0.17))
        }
        p.close()
        return p
    }
}

extension CharGfx {
    static func skinSphere(_ r: Float, _ c: RGB, seg: Int = 14) -> SCNGeometry {
        cached("ss\(r)\(seg)" + key(c)) {
            let g = SCNSphere(radius: CGFloat(r)); g.segmentCount = seg; g.firstMaterial = skinMat(c); return g
        }
    }
    static func skinCapsule(_ r: Float, _ h: Float, _ c: RGB, seg: Int = 12) -> SCNGeometry {
        cached("sc\(r)_\(h)\(seg)" + key(c)) {
            let g = SCNCapsule(capRadius: CGFloat(r), height: CGFloat(h))
            g.radialSegmentCount = seg; g.heightSegmentCount = 1; g.capSegmentCount = 5
            g.firstMaterial = skinMat(c); return g
        }
    }
    static func skinCyl(_ r: Float, _ h: Float, _ c: RGB, seg: Int = 12) -> SCNGeometry {
        cached("scy\(r)_\(h)\(seg)" + key(c)) {
            let g = SCNCylinder(radius: CGFloat(r), height: CGFloat(h))
            g.radialSegmentCount = seg; g.heightSegmentCount = 1; g.firstMaterial = skinMat(c); return g
        }
    }
    /// Open ring (apron band, cuffs): a short tube.
    static func tube(_ inner: Float, _ outer: Float, _ h: Float, _ c: RGB, seg: Int = 22) -> SCNGeometry {
        cached("tb\(inner)_\(outer)_\(h)\(seg)" + key(c)) {
            let g = SCNTube(innerRadius: CGFloat(inner), outerRadius: CGFloat(outer), height: CGFloat(h))
            g.radialSegmentCount = seg; g.heightSegmentCount = 1; g.firstMaterial = mat(c); return g
        }
    }
    /// The shop logo: a pizza slice, unit size, extruded; faces +z.
    static func logoSlice(_ c: RGB) -> SCNGeometry {
        shape("logoSlice", depth: 0.02, c) {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 0, y: -0.5))
            p.addLine(to: CGPoint(x: 0.42, y: 0.34))
            p.addQuadCurve(to: CGPoint(x: -0.42, y: 0.34), controlPoint: CGPoint(x: 0, y: 0.62))
            p.close()
            return p
        }
    }
    /// Flat round patch (logo disc, badge) facing +z.
    static func disc(_ c: RGB, depth: Float = 0.012) -> SCNGeometry {
        shape("disc", depth: depth, c) { UIBezierPath(ovalIn: CGRect(x: -0.5, y: -0.5, width: 1, height: 1)) }
    }
}
