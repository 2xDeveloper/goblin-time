import Foundation
import SceneKit
import UIKit

// Loose items, messes, drive-thru cars and fire cells (create / update / remove by id).

// MARK: - Items

final class ItemSet {
    let root = SCNNode()
    private final class Entry {
        let node = SCNNode()
        var stack: StackVisual?
        var kind: ItemKind = .none
        var count = -1
        var stamp = 0
    }
    private var entries: [EntityID: Entry] = [:]
    private var removeBuf: [EntityID] = []

    init() { root.name = "items" }

    func update(_ snap: WorldSnapshot, frame: Int, time: Float) {
        for it in snap.items {
            let e = entries[it.id] ?? {
                let n = Entry()
                root.addChildNode(n.node)
                entries[it.id] = n
                return n
            }()
            e.stamp = frame
            if it.kind != e.kind || Int(it.count) != e.count {
                if it.kind != e.kind || it.kind == .cash {
                    for c in e.node.childNodes { c.removeFromParentNode() }
                    e.stack = nil
                    if it.kind == .cash {
                        let layers = min(8, 1 + Int(it.count) / 10)
                        for i in 0..<layers {
                            WK.box(e.node, 0.36, 0.03, 0.2, WK.mat(0x52C26A), Float(i % 2) * 0.02, Float(i) * 0.034, Float(i) * 0.015, ch: 0.006, ry: Float(i) * 0.5)
                        }
                        WK.box(e.node, 0.07, 0.04, 0.21, WK.mat(0xF4F1E6), 0, 0, 0, ch: 0.004)
                        WT.setCategory(e.node, WorldRenderer.envCategory)
                    } else if it.kind != .none {
                        let s = StackVisual(layout: .column(14, scale: 0.9))
                        e.node.addChildNode(s.root)
                        e.stack = s
                    }
                }
                e.kind = it.kind
                e.count = Int(it.count)
                e.stack?.set(kind: it.kind, count: Int(it.count))
            }
            e.node.position = SCNVector3(it.pos.x, it.pos.y, it.pos.z)
            e.node.eulerAngles.y = it.yaw
            e.node.eulerAngles.x = it.pos.y > 0.3 ? time * 9 + Float(it.id) : 0
        }
        removeBuf.removeAll(keepingCapacity: true)
        for (id, e) in entries where e.stamp != frame { removeBuf.append(id); e.node.removeFromParentNode() }
        for id in removeBuf { entries[id] = nil }
    }
}

// MARK: - Messes

final class MessSet {
    let root = SCNNode()
    private final class Entry {
        let node = SCNNode()
        var kind: MessKind = .spill
        var stamp = 0
    }
    private var entries: [EntityID: Entry] = [:]
    private var removeBuf: [EntityID] = []
    private static var mats: [MessKind: SCNMaterial] = [:]

    init() { root.name = "messes" }

    static func image(_ kind: MessKind) -> UIImage {
        WK.image("mess\(kind.rawValue)", CGSize(width: 256, height: 256)) { cg in
            let seed = UInt64(kind.rawValue) &* 977 &+ 11
            switch kind {
            case .spill:
                WK.ui(0x5FB8FF, 0.88).setFill(); WK.blob(cg, 128, 128, 100, 0.25, seed)
                WK.ui(0x8DD3FF, 0.9).setFill(); WK.blob(cg, 120, 120, 62, 0.2, seed + 1)
                WK.ui(0xFFFFFF, 0.7).setFill(); cg.fillEllipse(in: CGRect(x: 88, y: 78, width: 40, height: 18))
                WK.ui(0x5FB8FF, 0.85).setFill(); cg.fillEllipse(in: CGRect(x: 214, y: 130, width: 18, height: 18)); cg.fillEllipse(in: CGRect(x: 30, y: 60, width: 14, height: 14))
            case .slime:
                WK.ui(0x3FAF2E, 0.95).setFill(); WK.blob(cg, 128, 128, 102, 0.28, seed)
                WK.ui(0x7BE84F, 0.95).setFill(); WK.blob(cg, 122, 120, 70, 0.22, seed + 2)
                WK.ui(0xD6FFB8, 0.9).setFill()
                for (x, y, r) in [(90, 90, 14), (150, 150, 10), (160, 90, 8), (100, 160, 9)] as [(CGFloat, CGFloat, CGFloat)] { cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
            case .vomit:
                WK.ui(0xB5BD3A, 0.95).setFill(); WK.blob(cg, 128, 128, 98, 0.3, seed)
                WK.ui(0xD9DC59, 0.95).setFill(); WK.blob(cg, 120, 124, 60, 0.25, seed + 3)
                let cols: [UInt32] = [0xE0A24D, 0xC9763A, 0xF2D27A, 0x8E6B2A]
                for i in 0..<9 {
                    WK.ui(cols[i % cols.count]).setFill()
                    cg.fillEllipse(in: CGRect(x: CGFloat(70 + (i * 37) % 110), y: CGFloat(70 + (i * 53) % 110), width: 16, height: 12))
                }
            case .splat:
                WK.ui(0xD63A22, 0.95).setFill(); WK.blob(cg, 128, 128, 104, 0.32, seed)
                WK.ui(0xFFC84A, 0.95).setFill(); WK.blob(cg, 124, 126, 60, 0.3, seed + 4)
                WK.ui(0xA52418).setFill()
                for i in 0..<4 { cg.fillEllipse(in: CGRect(x: CGFloat(80 + (i * 41) % 90), y: CGFloat(78 + (i * 59) % 90), width: 26, height: 26)) }
                WK.ui(0xD63A22, 0.95).setFill(); cg.fillEllipse(in: CGRect(x: 214, y: 90, width: 20, height: 20)); cg.fillEllipse(in: CGRect(x: 20, y: 160, width: 16, height: 16))
            case .foam:
                WK.ui(0xF4FBFF, 0.9).setFill(); WK.blob(cg, 128, 128, 96, 0.2, seed)
                for i in 0..<26 {
                    let r = CGFloat(10 + (i * 7) % 16)
                    let x = 40 + CGFloat((i * 53) % 176), y = 40 + CGFloat((i * 89) % 176)
                    WK.ui(0xFFFFFF).setFill(); cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    WK.ui(0xBFE4FF).setStroke(); cg.setLineWidth(3); cg.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                }
            case .trash:
                let cols: [UInt32] = [0xF1ECDD, 0xD8CFB8, 0xE63946, 0xBFB59A, 0xFFFFFF]
                for i in 0..<12 {
                    WK.ui(cols[i % cols.count]).setFill()
                    let p = UIBezierPath()
                    let cx = CGFloat(40 + (i * 61) % 176), cy = CGFloat(40 + (i * 97) % 176)
                    p.move(to: CGPoint(x: cx - 18, y: cy - 6)); p.addLine(to: CGPoint(x: cx + 6, y: cy - 18)); p.addLine(to: CGPoint(x: cx + 20, y: cy + 4)); p.addLine(to: CGPoint(x: cx - 4, y: cy + 16))
                    p.close(); p.fill()
                }
            case .wet:
                WK.ui(0xBFE8FF, 0.38).setFill(); WK.blob(cg, 128, 128, 108, 0.18, seed)
                WK.ui(0xFFFFFF, 0.55).setStroke(); cg.setLineWidth(8)
                cg.move(to: CGPoint(x: 70, y: 100)); cg.addLine(to: CGPoint(x: 170, y: 80)); cg.strokePath()
                cg.move(to: CGPoint(x: 90, y: 150)); cg.addLine(to: CGPoint(x: 190, y: 132)); cg.strokePath()
            case .poop:
                WK.ui(0x6B4A2B, 0.4).setFill(); WK.blob(cg, 128, 128, 60, 0.2, seed)
            }
        }
    }

    static func material(_ kind: MessKind) -> SCNMaterial {
        if let m = mats[kind] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = image(kind)
        m.diffuse.mipFilter = .linear
        // wet things are glossy (they mirror the sky light); dry ones matte
        m.roughness.contents = NSNumber(value: kind.slippery ? 0.08 : 0.75)
        m.metalness.contents = NSNumber(value: 0.0)
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        mats[kind] = m
        return m
    }

    private static func poop() -> SCNNode {
        let n = SCNNode()
        let m = WK.mat(0x7A4E2A, shiny: true)
        WK.sph(n, 0.2, m, 0, 0, 0, sy: 0.55, seg: 10)
        WK.sph(n, 0.15, m, 0, 0.1, 0, sy: 0.6, seg: 10)
        WK.sph(n, 0.1, m, 0, 0.19, 0, sy: 0.7, seg: 8)
        WK.cone(n, 0, 0.05, 0.12, m, 0, 0.27, 0, seg: 6)
        return n
    }

    func update(_ snap: WorldSnapshot, frame: Int) {
        for ms in snap.messes {
            let e = entries[ms.id] ?? {
                let n = Entry()
                n.kind = ms.kind
                if ms.kind == .poop {
                    n.node.addChildNode(MessSet.poop())
                    WK.decal(n.node, 1.0, 1.0, MessSet.material(.poop), 0, 0.03, 0, yaw: 0)
                } else {
                    let d = WK.decal(n.node, 1.0, 1.0, MessSet.material(ms.kind), 0, 0.034 + Float(ms.id % 9) * 0.0012, 0, yaw: Float(hash32(ms.id) % 628) / 100)
                    d.name = "decal"
                }
                WT.setCategory(n.node, WorldRenderer.envCategory)
                root.addChildNode(n.node)
                entries[ms.id] = n
                return n
            }()
            e.stamp = frame
            e.node.position = SCNVector3(ms.pos.x, 0, ms.pos.y)
            let shrink = 1 - 0.85 * Float(ms.clean) / 255
            let size = ms.radius * 2.3 * shrink
            e.node.scale = SCNVector3(size, ms.kind == .poop ? max(0.4, shrink) * 1.2 : 1, size)
            if ms.kind == .poop { e.node.scale = SCNVector3(shrink, shrink, shrink) }
            if ms.kind == .wet || ms.kind == .foam { e.node.opacity = CGFloat(Float(ms.fade) / 255) }
            else if e.node.opacity != 1 { e.node.opacity = 1 }
        }
        removeBuf.removeAll(keepingCapacity: true)
        for (id, e) in entries where e.stamp != frame { removeBuf.append(id); e.node.removeFromParentNode() }
        for id in removeBuf { entries[id] = nil }
    }
}

// MARK: - Cars

final class CarSet {
    let root = SCNNode()
    private final class Entry {
        let holder = SCNNode()
        let body: SCNNode
        var bubble: SCNNode?
        var bubbleCode = -1
        var angry: SCNNode?
        var honk: SCNNode?
        var honkT: Float = 0
        var stamp = 0
        init(color: Int) { body = WorldEnv.makeCar(color: color); holder.addChildNode(body) }
    }
    private var entries: [EntityID: Entry] = [:]
    private var removeBuf: [EntityID] = []

    init() { root.name = "cars" }

    func update(_ snap: WorldSnapshot, frame: Int, time: Float, dt: Float) {
        for c in snap.cars {
            let e = entries[c.id] ?? {
                let n = Entry(color: Int(c.color))
                WT.setCategory(n.holder, WorldRenderer.envCategory)
                root.addChildNode(n.holder)
                entries[c.id] = n
                return n
            }()
            e.stamp = frame
            e.holder.position = SCNVector3(c.pos.x, c.pos.y, c.pos.z)
            e.holder.eulerAngles.y = c.yaw
            let moving = c.state == 0 || c.state == 3 || c.state == 4
            e.body.position.y = moving ? abs(sin(time * 9 + Float(c.id))) * 0.05 : abs(sin(time * 3 + Float(c.id))) * 0.012
            e.body.eulerAngles.z = moving ? sin(time * 7 + Float(c.id)) * 0.02 : 0
            // order bubble
            if (c.state == 1 || c.state == 2) && c.order > 0 {
                let got = Int(c.got), order = Int(c.order)
                let key = got | order << 8
                if e.bubble == nil || e.bubbleCode != key {
                    e.bubble?.removeFromParentNode()
                    let img = WorldArt.orderBubble(got: got, order: order, bobaGot: 0, bobaOrder: 0)
                    let m = WK.imgMat("art|carOrd|\(got)|\(order)", lit: false, decal: true) { img }
                    let hh: CGFloat = 0.72
                    let n = WK.billboard(hh * img.size.width / max(1, img.size.height), hh, m)
                    n.position = SCNVector3(0, 2.4, 0)
                    e.holder.addChildNode(n)
                    e.bubble = n
                    e.bubbleCode = key
                }
                e.bubble?.isHidden = false
            } else if let b = e.bubble, !b.isHidden { b.isHidden = true }
            // angry driver
            if c.mood < 90 && c.state < 3 {
                if e.angry == nil {
                    let m = WK.imgMat("art|alert1", lit: false, decal: true) { WorldArt.alertBadge(1) }
                    let n = WK.billboard(0.6, 0.6, m)
                    n.position = SCNVector3(0.6, 2.2, 0)
                    e.holder.addChildNode(n)
                    e.angry = n
                }
                e.angry?.isHidden = false
                let s = 1 + 0.2 * abs(sin(time * 9))
                e.angry?.scale = SCNVector3(s, s, s)
            } else if let a = e.angry, !a.isHidden { a.isHidden = true }
            // HONK
            if c.honk {
                if e.honk == nil {
                    let img = WorldArt.gameText("HONK!", WorldArt.TextStyle(size: 30, top: 0xFFF6B0, bottom: 0xFFB52A, outline: 0x3A1A00), wrap: 300)
                    let m = WK.imgMat("art|honk", lit: false, decal: true) { img }
                    let n = WK.billboard(0.6 * img.size.width / max(1, img.size.height), 0.6, m)
                    n.position = SCNVector3(0, 3.1, 0)
                    e.holder.addChildNode(n)
                    e.honk = n
                }
                e.honkT = 0.5
            }
            if e.honkT > 0 {
                e.honkT -= dt
                e.honk?.isHidden = false
                let s = 1 + 0.25 * abs(sin(time * 20))
                e.honk?.scale = SCNVector3(s, s, s)
            } else if let h = e.honk, !h.isHidden { h.isHidden = true }
        }
        removeBuf.removeAll(keepingCapacity: true)
        for (id, e) in entries where e.stamp != frame { removeBuf.append(id); e.holder.removeFromParentNode() }
        for id in removeBuf { entries[id] = nil }
    }
}

// MARK: - Fire cells

final class FireSet {
    let root = SCNNode()
    private final class Entry {
        let node = SCNNode()
        let glow: SCNNode
        let ps: SCNParticleSystem
        var intensity: UInt8 = 0
        var stamp = 0
        init(ps: SCNParticleSystem, glow: SCNNode) { self.ps = ps; self.glow = glow }
    }
    private var entries: [Int: Entry] = [:]
    private var removeBuf: [Int] = []
    private let fx: FXKit
    private(set) var spots: [V3] = []

    init(fx: FXKit) { self.fx = fx; root.name = "fires" }

    func update(_ snap: WorldSnapshot, frame: Int, time: Float) {
        spots.removeAll(keepingCapacity: true)
        for f in snap.fires {
            let key = Int(f.x) * 1000 + Int(f.z)
            if entries[key] == nil && entries.count >= 10 {      // cap live fire emitters (old phones)
                spots.append(V3(Float(f.x) + 0.5, 1.0, Float(f.z) + 0.5))
                continue
            }
            let e = entries[key] ?? {
                let ps = fx.flames(size: 1.0)
                let g = SCNNode(geometry: WK.cylGeo(0.48, 0.02, 20, [WK.glow(0xFF7A1F, alpha: 0.55)]))
                g.position = SCNVector3(0, 0.04, 0)
                g.castsShadow = false
                let n = Entry(ps: ps, glow: g)
                n.node.position = SCNVector3(Float(f.x) + 0.5, 0.1, Float(f.z) + 0.5)
                n.node.addChildNode(g)
                let pn = SCNNode(); pn.position = SCNVector3(0, 0.15, 0); pn.addParticleSystem(ps)
                n.node.addChildNode(pn)
                root.addChildNode(n.node)
                entries[key] = n
                return n
            }()
            e.stamp = frame
            if abs(Int(e.intensity) - Int(f.intensity)) > 8 || e.intensity == 0 {
                e.intensity = f.intensity
                e.ps.birthRate = 25 + CGFloat(f.intensity) / 255 * 70
            }
            let k = 0.85 + 0.15 * sin(time * 17 + Float(key))
            e.glow.scale = SCNVector3(k, 1, k)
            spots.append(V3(Float(f.x) + 0.5, 1.0, Float(f.z) + 0.5))
        }
        removeBuf.removeAll(keepingCapacity: true)
        for (k, e) in entries where e.stamp != frame { removeBuf.append(k); e.node.removeFromParentNode() }
        for k in removeBuf { entries[k] = nil }
    }
}
