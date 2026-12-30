import Foundation
import SceneKit
import UIKit

// Shared cached materials, geometry helpers, generated textures and item/stack visuals.

enum WK {
    private static let lock = NSRecursiveLock()
    private static var mats: [String: SCNMaterial] = [:]
    private static var geos: [String: SCNGeometry] = [:]
    private static var imgs: [String: UIImage] = [:]

    // MARK: Colors

    static func ui(_ hex: UInt32, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }
    static func ui(_ c: RGB, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: a)
    }
    static func hex(_ c: RGB) -> UInt32 {
        let r = UInt32(max(0, min(255, c.r * 255)))
        let g = UInt32(max(0, min(255, c.g * 255)))
        let b = UInt32(max(0, min(255, c.b * 255)))
        return (r << 16) | (g << 8) | b
    }

    // MARK: Materials

    /// Shared cached material. `emit` != 0 adds a glow color. Never mutate the result; use `fresh` for animated ones.
    static func mat(_ hex: UInt32, emit: UInt32 = 0, alpha: CGFloat = 1, shiny: Bool = false) -> SCNMaterial {
        let key = "m\(hex)/\(emit)/\(Int(alpha * 100))/\(shiny)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[key] { return m }
        let m = fresh(hex, emit: emit, alpha: alpha, shiny: shiny)
        mats[key] = m
        return m
    }

    /// A new, unshared material (for things whose color/glow changes at runtime). Physically based:
    /// matte = painted/plastic (roughness 0.6), shiny = glossy plastic/paint, or brushed metal when the color is a grey.
    static func fresh(_ hex: UInt32, emit: UInt32 = 0, alpha: CGFloat = 1, shiny: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = ui(hex)
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        let mx = max(r, max(g, b)), mn = min(r, min(g, b))
        let sat = mx > 0 ? (mx - mn) / mx : 0
        var rough: CGFloat = 0.62, metal: CGFloat = 0
        if shiny {
            if sat < 0.12 && mx > 0.5 { metal = 0.9; rough = 0.33 } else { rough = 0.3 }
        }
        m.roughness.contents = NSNumber(value: Double(rough))
        m.metalness.contents = NSNumber(value: Double(metal))
        if emit != 0 { m.emission.contents = ui(emit) }
        if alpha < 1 { m.transparency = alpha; m.writesToDepthBuffer = false }
        return m
    }

    /// Constant-lit glowing material (no shading): neon, screens, rings.
    static func glow(_ hex: UInt32, alpha: CGFloat = 1) -> SCNMaterial {
        let key = "g\(hex)/\(Int(alpha * 100))"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = ui(hex)
        if alpha < 1 { m.transparency = alpha; m.writesToDepthBuffer = false }
        mats[key] = m
        return m
    }

    /// Material showing a generated image. `lit` false = constant (unshaded). `decal` = alpha blended, no depth write.
    static func imgMat(_ key: String, lit: Bool = true, decal: Bool = false, make: () -> UIImage) -> SCNMaterial {
        let k = "i\(key)/\(lit)/\(decal)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = lit ? .physicallyBased : .constant
        m.diffuse.contents = make()
        m.diffuse.mipFilter = .linear
        if lit { m.roughness.contents = NSNumber(value: 0.7); m.metalness.contents = NSNumber(value: 0.0) }
        if decal { m.writesToDepthBuffer = false; m.blendMode = .alpha }
        mats[k] = m
        return m
    }

    // MARK: Images

    static func image(_ key: String, _ size: CGSize, opaque: Bool = false, _ draw: (CGContext) -> Void) -> UIImage {
        lock.lock(); defer { lock.unlock() }
        if let i = imgs[key] { return i }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = opaque
        let img = UIGraphicsImageRenderer(size: size, format: f).image { ctx in draw(ctx.cgContext) }
        imgs[key] = img
        return img
    }

    static func roundedFont(_ s: CGFloat, _ w: UIFont.Weight = .heavy) -> UIFont {
        let base = UIFont.systemFont(ofSize: s, weight: w)
        if let d = base.fontDescriptor.withDesign(.rounded) { return UIFont(descriptor: d, size: s) }
        return base
    }

    /// Text on an optional rounded background. Shrinks to fit. Emoji work.
    static func textImage(_ text: String, _ w: Int, _ h: Int, size: CGFloat, fg: UInt32 = 0xFFFFFF, bg: UInt32? = nil,
                          corner: CGFloat = 0, outline: UInt32? = nil, border: UInt32? = nil) -> UIImage {
        let k = "t\(text)|\(w)|\(h)|\(size)|\(fg)|\(bg ?? 1)|\(corner)|\(outline ?? 1)|\(border ?? 1)"
        return image(k, CGSize(width: w, height: h)) { _ in
            let rect = CGRect(x: 0, y: 0, width: w, height: h)
            if let bg = bg {
                let p = UIBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerRadius: corner)
                ui(bg).setFill(); p.fill()
                if let b = border { ui(b).setStroke(); p.lineWidth = 5; p.stroke() }
            }
            var fs = size
            var font = roundedFont(fs)
            var sz = (text as NSString).size(withAttributes: [.font: font])
            while sz.width > CGFloat(w) - 14 && fs > 8 { fs -= 2; font = roundedFont(fs); sz = (text as NSString).size(withAttributes: [.font: font]) }
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ui(fg)]
            if let o = outline { attrs[.strokeColor] = ui(o); attrs[.strokeWidth] = -7 }
            (text as NSString).draw(at: CGPoint(x: (CGFloat(w) - sz.width) / 2, y: (CGFloat(h) - sz.height) / 2), withAttributes: attrs)
        }
    }

    static func textMat(_ text: String, _ w: Int, _ h: Int, size: CGFloat, fg: UInt32 = 0xFFFFFF, bg: UInt32? = nil,
                        corner: CGFloat = 0, outline: UInt32? = nil, border: UInt32? = nil, lit: Bool = false, decal: Bool = true) -> SCNMaterial {
        let key = "tm\(text)|\(w)|\(h)|\(size)|\(fg)|\(bg ?? 1)|\(corner)|\(outline ?? 1)|\(border ?? 1)"
        return imgMat(key, lit: lit, decal: decal) {
            textImage(text, w, h, size: size, fg: fg, bg: bg, corner: corner, outline: outline, border: border)
        }
    }

    static func blob(_ cg: CGContext, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ jit: CGFloat, _ seed: UInt64, _ n: Int = 9) {
        var rng = Rng(seed: seed)
        var pts: [CGPoint] = []
        for i in 0..<n {
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            let rr = r * (1 - jit + CGFloat(rng.float()) * jit * 2)
            pts.append(CGPoint(x: cx + cos(a) * rr, y: cy + sin(a) * rr))
        }
        func mid(_ i: Int, _ j: Int) -> CGPoint {
            let a = pts[i % n], b = pts[j % n]
            return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        let p = UIBezierPath()
        p.move(to: mid(0, 1))
        for i in 1...n { p.addQuadCurve(to: mid(i, i + 1), controlPoint: pts[i % n]) }
        p.close()
        p.fill()
    }

    // MARK: Pizza textures

    static func pizzaTopImage(_ kind: ItemKind) -> UIImage {
        image("pizzaTop2\(kind.rawValue)", CGSize(width: 192, height: 192), opaque: true) { cg in
            let burnt = kind == .burnt, dough = kind == .dough
            let c: CGFloat = 96
            ui(burnt ? 0x2A211C : (dough ? 0xF1DEB4 : 0xC98236)).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: 192, height: 192))
            if dough {
                ui(0xE9D3A2).setFill(); blob(cg, c, c, 78, 0.05, 5, 12)
                ui(0xF4E3BE).setFill(); blob(cg, c - 8, c - 10, 50, 0.1, 6, 10)
                ui(0xFFFFFF, 0.35).setFill()
                for i in 0..<14 { cg.fillEllipse(in: CGRect(x: 40 + CGFloat((i * 37) % 110), y: 40 + CGFloat((i * 59) % 110), width: 4, height: 3)) }
                return
            }
            if burnt {
                ui(0x15110F).setFill(); blob(cg, c, c, 76, 0.12, 9)
                ui(0x3A2D26).setFill()
                for i in 0..<7 { blob(cg, c + CGFloat(i % 3 - 1) * 34, c + CGFloat(i / 3 - 1) * 32, 11, 0.3, UInt64(20 + i), 6) }
                ui(0x5A3A26).setFill()
                for i in 0..<10 { cg.fillEllipse(in: CGRect(x: 40 + CGFloat((i * 41) % 110), y: 40 + CGFloat((i * 67) % 110), width: 6, height: 5)) }
                return
            }
            // golden crust ring with a darker baked edge
            ui(0xA8642A).setFill(); blob(cg, c, c, 92, 0.02, 2, 14)
            ui(0xDB9A4C).setFill(); blob(cg, c, c, 86, 0.03, 3, 14)
            ui(0xC0402C).setFill(); blob(cg, c, c, 76, 0.03, 4, 14)
            // melted cheese with lighter pools and browned spots
            ui(0xF2C452).setFill(); blob(cg, c, c, 70, 0.05, 5, 14)
            ui(0xFADB7A).setFill()
            for i in 0..<9 { blob(cg, c + CGFloat((i * 53) % 90) - 45, c + CGFloat((i * 31) % 90) - 45, 14, 0.25, UInt64(80 + i), 7) }
            ui(0xC88A34, 0.55).setFill()
            for i in 0..<12 { cg.fillEllipse(in: CGRect(x: 40 + CGFloat((i * 47) % 112), y: 40 + CGFloat((i * 71) % 112), width: 7, height: 5)) }
            // pepperoni: dark rim, red center, a little shine
            let spots: [(CGFloat, CGFloat)] = [(66, 70), (118, 66), (94, 102), (60, 124), (128, 120), (92, 52), (140, 92), (52, 94)]
            for (i, s) in spots.enumerated() {
                ui(0x7E1F18).setFill(); blob(cg, s.0, s.1, 13, 0.08, UInt64(40 + i), 9)
                ui(0xB8352A).setFill(); blob(cg, s.0 - 1, s.1 - 1, 10, 0.1, UInt64(60 + i), 9)
                ui(0xFFFFFF, 0.28).setFill(); cg.fillEllipse(in: CGRect(x: s.0 - 6, y: s.1 - 7, width: 5, height: 3))
            }
            // oregano flecks
            ui(0x3F6B2A).setFill()
            for i in 0..<26 { cg.fill(CGRect(x: 36 + CGFloat((i * 43) % 120), y: 36 + CGFloat((i * 89) % 120), width: 2.5, height: 1.8)) }
        }
    }

    static func pizzaMats(_ kind: ItemKind) -> [SCNMaterial] {
        let key = "pm\(kind.rawValue)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[key] { return [m, mats["\(key)t"] ?? m, m] }
        let side = SCNMaterial(); side.lightingModel = .physicallyBased
        side.diffuse.contents = ui(kind == .burnt ? 0x1E1815 : (kind == .dough ? 0xEBD7A8 : 0xD58F36))
        side.roughness.contents = NSNumber(value: 0.75)
        let top = SCNMaterial(); top.lightingModel = .physicallyBased
        top.diffuse.contents = pizzaTopImage(kind)
        top.roughness.contents = NSNumber(value: kind == .pizza ? 0.45 : 0.7)
        mats[key] = side; mats["\(key)t"] = top
        return [side, top, side]
    }

    // MARK: Geometry (cached, keyed by dimensions + material)

    static func boxGeo(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ ch: CGFloat, _ m: SCNMaterial) -> SCNGeometry {
        let key = "b\(w)/\(h)/\(l)/\(ch)/\(ObjectIdentifier(m).hashValue)"
        lock.lock(); defer { lock.unlock() }
        if let g = geos[key] { return g }
        let c = max(0, min(ch, min(w, min(h, l)) * 0.45))
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: c)
        g.chamferSegmentCount = 2
        g.materials = [m]
        geos[key] = g
        return g
    }

    static func cylGeo(_ r: CGFloat, _ h: CGFloat, _ seg: Int, _ ms: [SCNMaterial]) -> SCNGeometry {
        var key = "c\(r)/\(h)/\(seg)"
        for m in ms { key += "/\(ObjectIdentifier(m).hashValue)" }
        lock.lock(); defer { lock.unlock() }
        if let g = geos[key] { return g }
        let g = SCNCylinder(radius: r, height: h)
        g.radialSegmentCount = seg
        g.materials = ms
        geos[key] = g
        return g
    }

    static func sphGeo(_ r: CGFloat, _ seg: Int, _ m: SCNMaterial) -> SCNGeometry {
        let key = "s\(r)/\(seg)/\(ObjectIdentifier(m).hashValue)"
        lock.lock(); defer { lock.unlock() }
        if let g = geos[key] { return g }
        let g = SCNSphere(radius: r)
        g.segmentCount = seg
        g.materials = [m]
        geos[key] = g
        return g
    }

    static func coneGeo(_ rt: CGFloat, _ rb: CGFloat, _ h: CGFloat, _ seg: Int, _ m: SCNMaterial) -> SCNGeometry {
        let key = "n\(rt)/\(rb)/\(h)/\(seg)/\(ObjectIdentifier(m).hashValue)"
        lock.lock(); defer { lock.unlock() }
        if let g = geos[key] { return g }
        let g = SCNCone(topRadius: rt, bottomRadius: rb, height: h)
        g.radialSegmentCount = seg
        g.materials = [m]
        geos[key] = g
        return g
    }

    static func planeGeo(_ w: CGFloat, _ h: CGFloat, _ m: SCNMaterial) -> SCNGeometry {
        let key = "p\(w)/\(h)/\(ObjectIdentifier(m).hashValue)"
        lock.lock(); defer { lock.unlock() }
        if let g = geos[key] { return g }
        let g = SCNPlane(width: w, height: h)
        g.materials = [m]
        geos[key] = g
        return g
    }

    // MARK: Node builders (y = bottom of the shape)

    @discardableResult
    static func box(_ parent: SCNNode, _ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
                    ch: CGFloat = 0.03, ry: Float = 0, rx: Float = 0, rz: Float = 0, shadow: Bool = true) -> SCNNode {
        let n = SCNNode(geometry: boxGeo(w, h, l, ch, m))
        n.position = SCNVector3(x, y + Float(h) / 2, z)
        n.eulerAngles = SCNVector3(rx, ry, rz)
        n.castsShadow = shadow
        parent.addChildNode(n)
        return n
    }

    @discardableResult
    static func cyl(_ parent: SCNNode, _ r: CGFloat, _ h: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
                    seg: Int = 20, shadow: Bool = true) -> SCNNode {
        let n = SCNNode(geometry: cylGeo(r, h, seg, [m]))
        n.position = SCNVector3(x, y + Float(h) / 2, z)
        n.castsShadow = shadow
        parent.addChildNode(n)
        return n
    }

    @discardableResult
    static func sph(_ parent: SCNNode, _ r: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
                    sx: Float = 1, sy: Float = 1, sz: Float = 1, seg: Int = 14, shadow: Bool = true) -> SCNNode {
        let n = SCNNode(geometry: sphGeo(r, seg, m))
        n.position = SCNVector3(x, y + Float(r) * sy, z)
        n.scale = SCNVector3(sx, sy, sz)
        n.castsShadow = shadow
        parent.addChildNode(n)
        return n
    }

    @discardableResult
    static func cone(_ parent: SCNNode, _ rt: CGFloat, _ rb: CGFloat, _ h: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
                     seg: Int = 16, shadow: Bool = true) -> SCNNode {
        let n = SCNNode(geometry: coneGeo(rt, rb, h, seg, m))
        n.position = SCNVector3(x, y + Float(h) / 2, z)
        n.castsShadow = shadow
        parent.addChildNode(n)
        return n
    }

    /// Flat decal on the floor; text/art reads upright from the camera (up = screen up).
    @discardableResult
    static func decal(_ parent: SCNNode, _ w: CGFloat, _ h: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float, yaw: Float = .pi / 4) -> SCNNode {
        let n = SCNNode(geometry: planeGeo(w, h, m))
        n.position = SCNVector3(x, y, z)
        n.eulerAngles = SCNVector3(-Float.pi / 2, yaw, 0)
        n.castsShadow = false
        n.renderingOrder = 5
        parent.addChildNode(n)
        return n
    }

    /// Vertical sign/plane facing a world yaw (0 = faces +z).
    @discardableResult
    static func panel(_ parent: SCNNode, _ w: CGFloat, _ h: CGFloat, _ m: SCNMaterial, _ x: Float, _ y: Float, _ z: Float, yaw: Float = 0) -> SCNNode {
        let n = SCNNode(geometry: planeGeo(w, h, m))
        n.position = SCNVector3(x, y, z)
        n.eulerAngles = SCNVector3(0, yaw, 0)
        n.castsShadow = false
        parent.addChildNode(n)
        return n
    }

    static func billboard(_ w: CGFloat, _ h: CGFloat, _ m: SCNMaterial) -> SCNNode {
        let n = SCNNode(geometry: planeGeo(w, h, m))
        let c = SCNBillboardConstraint()
        c.freeAxes = .all
        n.constraints = [c]
        n.castsShadow = false
        n.renderingOrder = 300
        return n
    }

    static func flatten(_ n: SCNNode) -> SCNNode {
        let f = n.flattenedClone()
        f.castsShadow = n.castsShadow
        return f
    }

    static func v3(_ v: V3) -> SCNVector3 { SCNVector3(v.x, v.y, v.z) }
}

// MARK: - Items and stacks

enum ItemFactory {
    static func step(_ k: ItemKind) -> Float {
        switch k {
        case .pizza, .burnt: return 0.058
        case .dough: return 0.05
        case .box: return 0.115
        case .trash: return 0.16
        case .boba: return 0.27
        default: return 0
        }
    }

    /// One item, base at y = 0. `variant` varies rotation so stacks look hand-made.
    static func make(_ k: ItemKind, variant: Int, scale: Float = 1) -> SCNNode {
        let n = SCNNode()
        switch k {
        case .pizza, .dough, .burnt:
            let g = WK.cylGeo(0.26, 0.05, 24, WK.pizzaMats(k))
            let c = SCNNode(geometry: g); c.position = SCNVector3(0, 0.025, 0); n.addChildNode(c)
        case .box:
            let side = WT.cardboard(0xC9964F), top = WT.cardboard(0xDDB070), logo = WK.mat(0xC72F2B)
            let g = WK.boxGeo(0.5, 0.1, 0.5, 0.015, side)
            let b = SCNNode(geometry: g); b.position = SCNVector3(0, 0.05, 0); n.addChildNode(b)
            WK.box(n, 0.52, 0.02, 0.52, top, 0, 0.1, 0, ch: 0.01)
            WK.box(n, 0.3, 0.012, 0.08, logo, 0, 0.12, 0, ch: 0.004)
        case .trash:
            let g = WK.sphGeo(0.13, 5, WK.mat(variant % 2 == 0 ? 0xE9E4D6 : 0xD3C8B0))
            let c = SCNNode(geometry: g); c.position = SCNVector3(0, 0.12, 0)
            c.scale = SCNVector3(1, 0.85, 1.1); c.eulerAngles = SCNVector3(Float(variant) * 0.7, Float(variant) * 1.3, 0)
            n.addChildNode(c)
        case .trashBag:
            WK.sph(n, 0.27, WK.mat(0x23252B, shiny: true), 0, 0, 0, sy: 0.9, seg: 12)
            WK.cone(n, 0.0, 0.07, 0.14, WK.mat(0x23252B), 0, 0.46, 0, seg: 8)
        case .extinguisher:
            WK.cyl(n, 0.1, 0.42, WK.mat(0xE02B2B, shiny: true), 0, 0, 0, seg: 14)
            WK.cyl(n, 0.045, 0.1, WK.mat(0x222222), 0, 0.42, 0, seg: 10)
            WK.box(n, 0.18, 0.04, 0.05, WK.mat(0x222222), 0.06, 0.5, 0, ch: 0.01)
        case .cash:
            for i in 0..<3 {
                WK.box(n, 0.36, 0.03, 0.2, WK.mat(0x52C26A), Float(i % 2) * 0.02, Float(i) * 0.034, Float(i) * 0.015, ch: 0.006, ry: Float(i) * 0.4)
            }
        case .boba:
            // milk tea cup: tapered clear-ish cup, tea, pearls at the bottom, dome lid, fat straw
            WK.cone(n, 0.105, 0.085, 0.22, WK.mat(0xD9B38C, alpha: 0.95), 0, 0, 0, seg: 16)
            for i in 0..<5 {
                let a = Float(i) * 1.26 + Float(variant) * 0.3
                WK.sph(n, 0.026, WK.mat(0x2B1A12, shiny: true), cos(a) * 0.045, 0.03, sin(a) * 0.045, seg: 6)
            }
            WK.sph(n, 0.108, WK.mat(0xFFFFFF, alpha: 0.6, shiny: true), 0, 0.22, 0, sy: 0.45, seg: 12)
            WK.cyl(n, 0.018, 0.2, WK.mat(variant % 2 == 0 ? 0xFF5FB4 : 0x3FA7FF), 0.02, 0.24, 0, seg: 8)
        case .none: break
        }
        n.scale = SCNVector3(scale, scale, scale)
        n.eulerAngles.y = Float(variant) * 0.9
        return n
    }
}

struct StackLayout {
    var piles: [V2]
    var perPile: Int
    var scale: Float = 1
    var jitter: Float = 0.012
    var capacity: Int { piles.count * perPile }
    static func column(_ maxN: Int = 28, scale: Float = 1) -> StackLayout { StackLayout(piles: [.zero], perPile: maxN, scale: scale) }
}

/// A pile of items that only rebuilds when the kind changes; count just shows/hides pooled nodes.
final class StackVisual {
    let root = SCNNode()
    private var items: [SCNNode] = []
    private(set) var kind: ItemKind = .none
    private(set) var count = 0
    var layout: StackLayout

    init(layout: StackLayout) { self.layout = layout; root.castsShadow = true }

    func set(kind k: ItemKind, count c: Int) {
        let single = (k == .trashBag || k == .extinguisher)
        let n = max(0, min(single ? 1 : c, layout.capacity))
        if k != kind {
            for i in items { i.removeFromParentNode() }
            items.removeAll(keepingCapacity: true)
            kind = k
            count = 0
        }
        if kind == .none || n == 0 {
            if count != 0 { for i in items { i.isHidden = true }; count = 0 }
            return
        }
        if n == count && items.count >= n { return }
        let step = ItemFactory.step(kind) * layout.scale
        while items.count < n {
            let i = items.count
            let node = ItemFactory.make(kind, variant: i, scale: layout.scale)
            WT.setCategory(node, WorldRenderer.envCategory)
            let pile = min(i / max(layout.perPile, 1), layout.piles.count - 1)
            let lvl = i % max(layout.perPile, 1)
            let p = layout.piles[pile]
            let jx = Float((i * 7) % 5 - 2) * layout.jitter * 0.5
            let jz = Float((i * 11) % 5 - 2) * layout.jitter * 0.5
            if kind == .boba && layout.piles.count == 1 {
                // a drink carrier: 2 cups wide, 3 deep, then another carrier on top (cups never nest into each other)
                let layer = i / 6, k = i % 6
                let sc = layout.scale
                node.position = SCNVector3(p.x + (Float(k % 2) - 0.5) * 0.26 * sc, Float(layer) * 0.3 * sc, p.y + (Float(k / 2) - 1) * 0.26 * sc)
            } else {
                node.position = SCNVector3(p.x + jx, Float(lvl) * step, p.y + jz)
            }
            root.addChildNode(node)
            items.append(node)
        }
        for (i, node) in items.enumerated() { node.isHidden = i >= n }
        count = n
    }
}
