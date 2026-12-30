import Foundation
import SceneKit
import UIKit

// One CharacterNode per CharSnap plus rings, carried stacks, bubbles and markers.

final class ActorEntry {
    let id: EntityID
    let kind: CharKind
    let slot: Int
    /// Role (staff) / customer type, and the look seed (hired workers' names come from it).
    var sub: UInt8 = 0
    var seed: UInt32 = 0
    let node: CharacterNode
    let aux = SCNNode()
    var ring: SCNNode?
    var arrow: SCNNode?
    var stack: StackVisual?
    var workRoot: SCNNode?
    var workDots: [SCNNode] = []
    var workLit = -1
    var bubble: SCNNode?
    var bubbleCode = -1
    var tag: SCNNode?
    var angry: SCNNode?
    var trouble: SCNNode?
    var stamp = 0

    init(id: EntityID, kind: CharKind, slot: Int, node: CharacterNode) {
        self.id = id; self.kind = kind; self.slot = slot; self.node = node
    }
}

final class ActorSet {
    let root = SCNNode()
    private(set) var entries: [EntityID: ActorEntry] = [:]
    private var removeBuf: [EntityID] = []
    private var ringGeos: [SCNGeometry] = []
    private var ringGeosBright: [SCNGeometry] = []
    private(set) var localPos: V3?
    private(set) var localVel: V2 = .zero
    private var lastLocal: V3?
    static let hireNames = ["Gary", "Brenda", "Chad", "Tiffany", "Duane", "Priya", "Moe", "Kevin", "Dolores", "Skip", "Wanda", "Hank",
                            "Luz", "Biff", "Gloria", "Tank", "Doug", "Mabel", "Rico", "Trish"]
    /// Entity id of each staff slot (0 = not present).
    var staffIDs: [EntityID] = [0, 0, 0, 0]

    init() {
        root.name = "actors"
        for c in Palette.playerColors {
            let h = WK.hex(c)
            let g = SCNTube(innerRadius: 0.5, outerRadius: 0.64, height: 0.025)
            g.radialSegmentCount = 28
            g.materials = [WK.glow(h, alpha: 0.75)]
            ringGeos.append(g)
            let b = SCNTube(innerRadius: 0.46, outerRadius: 0.7, height: 0.03)
            b.radialSegmentCount = 28
            b.materials = [WK.glow(h)]
            ringGeosBright.append(b)
        }
    }

    func reset() {
        for (_, e) in entries { e.node.removeFromParentNode(); e.aux.removeFromParentNode() }
        entries.removeAll()
    }

    func resetStaff() {
        for (id, e) in entries where e.kind == .staff {
            e.node.removeFromParentNode(); e.aux.removeFromParentNode()
            entries[id] = nil
        }
    }

    func position(of id: EntityID) -> V3? {
        guard let e = entries[id] else { return nil }
        let p = e.node.position
        return V3(Float(p.x), Float(p.y), Float(p.z))
    }

    func headTop(of id: EntityID) -> Float { entries[id]?.node.headTop ?? 2.0 }

    private func make(_ c: CharSnap, players: [PlayerInfo]) -> ActorEntry {
        let slot = Int(c.slot)
        let look: CharacterLook
        if c.kind == .staff && slot >= 0 && slot < players.count {
            look = players[slot].look
        } else {
            look = CharacterLook.npc(seed: c.seed == 0 ? c.id : c.seed, type: c.kind == .customer ? (CustomerType(rawValue: c.sub) ?? .normal) : .normal)
        }
        let node = CharacterNode(kind: c.kind, sub: c.sub, look: look, slot: slot)
        // One ring per staff (ActorSet's floor-anchored one below) and one shadow per character (the rig's blob):
        // drop the rig's own ring and stop the ~70 body parts from also casting real shadow-map shadows.
        node.rig.ring.removeFromParentNode()
        node.enumerateHierarchyNodes { n in n.castsShadow = false }
        root.addChildNode(node)
        let e = ActorEntry(id: c.id, kind: c.kind, slot: slot, node: node)
        e.sub = c.sub
        e.seed = c.seed
        e.aux.name = "aux"
        root.addChildNode(e.aux)
        entries[c.id] = e
        return e
    }

    func update(_ snap: WorldSnapshot, dt: Float, time: Float, frame: Int, ownPos: V3?, ownYaw: Float?, localSlot: Int, players: [PlayerInfo]) {
        localPos = nil
        let shoes = snap.global.level(.moveSpeed)
        for i in 0..<staffIDs.count { staffIDs[i] = 0 }
        for c in snap.chars {
            let e = entries[c.id] ?? make(c, players: players)
            e.stamp = frame
            let isLocal = c.kind == .staff && Int(c.slot) == localSlot
            if c.kind == .staff && c.slot >= 0 && Int(c.slot) < staffIDs.count { staffIDs[Int(c.slot)] = c.id }
            var pos = c.pos
            var yaw = c.yaw
            if isLocal {
                if let p = ownPos, c.mode == .normal { pos = p }
                if let y = ownYaw, c.mode == .normal { yaw = y }
                localPos = pos
            }
            let hidden = c.flags.contains(.hidden)
            e.node.isHidden = hidden
            e.aux.isHidden = hidden
            if hidden { continue }
            e.node.position = SCNVector3(pos.x, pos.y, pos.z)
            e.node.eulerAngles.y = yaw
            if c.kind == .staff && e.node.shoeLevel != shoes { e.node.shoeLevel = shoes }
            if isLocal {
                // apply() places the node from the snapshot it's given: hand it the predicted pose so the
                // local player isn't drawn at the lagging server position on client phones.
                var mine = c
                mine.pos = pos
                mine.yaw = yaw
                e.node.apply(mine, dt: dt, time: time)
            } else {
                e.node.apply(c, dt: dt, time: time)
            }
            e.aux.position = SCNVector3(pos.x, pos.y, pos.z)
            updateRing(e, c, isLocal, pos, time)
            updateStack(e, c, time)
            updateMarkers(e, c, time)
        }
        if let lp = localPos {
            if let l = lastLocal, dt > 0 { localVel = V2(lp.x - l.x, lp.z - l.z) / dt }
            lastLocal = lp
        }
        removeBuf.removeAll(keepingCapacity: true)
        for (id, e) in entries where e.stamp != frame { removeBuf.append(id); e.node.removeFromParentNode(); e.aux.removeFromParentNode() }
        for id in removeBuf { entries[id] = nil }
    }

    // MARK: Rings and arrow

    private func updateRing(_ e: ActorEntry, _ c: CharSnap, _ isLocal: Bool, _ pos: V3, _ time: Float) {
        guard c.kind == .staff, c.slot >= 0, Int(c.slot) < ringGeos.count else { return }
        let ring: SCNNode
        if let r = e.ring { ring = r } else {
            ring = SCNNode(geometry: isLocal ? ringGeosBright[Int(c.slot)] : ringGeos[Int(c.slot)])
            ring.castsShadow = false
            e.aux.addChildNode(ring)
            e.ring = ring
        }
        ring.position = SCNVector3(0, 0.04 - pos.y, 0)
        if isLocal {
            let k = 1 + 0.08 * sin(time * 5)
            ring.scale = SCNVector3(k, 1, k)
            let arrow: SCNNode
            if let a = e.arrow { arrow = a } else {
                arrow = SCNNode()
                let col = WK.glow(WK.hex(Palette.playerColors[Int(c.slot)]))
                let cone = SCNNode(geometry: WK.coneGeo(0.0, 0.2, 0.34, 8, col))
                cone.eulerAngles.x = .pi
                cone.castsShadow = false
                arrow.addChildNode(cone)
                arrow.renderingOrder = 250
                e.aux.addChildNode(arrow)
                e.arrow = arrow
            }
            arrow.position = SCNVector3(0, e.node.headTop + 1.75 + 0.08 * sin(time * 6), 0)   // above the name tag
            arrow.isHidden = c.mode != .normal || c.work > 0      // the work ring takes that spot
        }
    }

    // MARK: Carried stacks

    private func updateStack(_ e: ActorEntry, _ c: CharSnap, _ time: Float) {
        if c.carryKind == .none || c.carryCount == 0 {
            if let s = e.stack, s.count > 0 { s.set(kind: .none, count: 0) }
            return
        }
        let s: StackVisual
        if let st = e.stack { s = st } else {
            s = StackVisual(layout: .column(30, scale: 0.85))
            e.node.carryAnchor.addChildNode(s.root)
            e.stack = s
        }
        s.set(kind: c.carryKind, count: Int(c.carryCount))
        let moving: Float = c.speed > 0.5 ? 1 : 0.35
        let amp = min(0.14, 0.025 + 0.01 * Float(c.carryCount)) * moving
        s.root.eulerAngles = SCNVector3(sin(time * 7.3 + Float(c.id)) * amp * 0.6, 0, sin(time * 5.9 + Float(c.id) * 1.7) * amp)
    }

    // MARK: Markers over the head

    /// Camera-facing art billboard (meters tall `hh`, width from the image aspect).
    private func artBillboard(_ key: String, hh: CGFloat, _ make: () -> UIImage) -> SCNNode {
        let img = WorldArt.cached(key, make)
        let m = WK.imgMat("art|" + key, lit: false, decal: true) { img }
        let aspect = img.size.height > 0 ? img.size.width / img.size.height : 1
        return WK.billboard(hh * aspect, hh, m)
    }

    private func updateMarkers(_ e: ActorEntry, _ c: CharSnap, _ time: Float) {
        // every worker has a 2D name tag over the head (WorldOverlay): keep 3D markers above it
        var y = e.node.headTop + (c.kind == .staff || c.kind == .manager ? 1.85 : 0.3)
        // work ring
        if c.work > 0 {
            let root: SCNNode
            if let r = e.workRoot { root = r } else {
                root = SCNNode()
                let c2 = SCNBillboardConstraint(); c2.freeAxes = .all
                root.constraints = [c2]
                for i in 0..<16 {
                    let a = Float(i) / 16 * 2 * .pi
                    let d = SCNNode(geometry: WK.sphGeo(0.055, 6, WK.glow(0x1E3A2A, alpha: 0.7)))
                    d.position = SCNVector3(sin(a) * 0.42, cos(a) * 0.42, 0)
                    d.castsShadow = false
                    d.renderingOrder = 280
                    root.addChildNode(d)
                    e.workDots.append(d)
                }
                e.aux.addChildNode(root)
                e.workRoot = root
            }
            root.isHidden = false
            root.position = SCNVector3(0, y + 0.45, 0)
            let lit = Int((Float(c.work) / 255) * 16 + 0.5)
            if lit != e.workLit {
                e.workLit = lit
                for (i, d) in e.workDots.enumerated() {
                    d.geometry = WK.sphGeo(0.055, 6, i < lit ? WK.glow(0x6DFF9A) : WK.glow(0x1E3A2A, alpha: 0.7))
                }
            }
            y += 1.0
        } else if let r = e.workRoot, !r.isHidden { r.isHidden = true; e.workLit = -1 }

        // order bubble
        if c.flags.contains(.waiting) && c.order > 0 {
            let got = Int(c.got), order = Int(c.order), bg = Int(c.extraGot), bo = Int(c.extraOrder)
            let key = got | order << 8 | bg << 16 | bo << 24
            if e.bubble == nil || e.bubbleCode != key {
                e.bubble?.removeFromParentNode()
                let n = artBillboard("ord|\(got)|\(order)|\(bg)|\(bo)", hh: 0.62) { WorldArt.orderBubble(got: got, order: order, bobaGot: bg, bobaOrder: bo) }
                e.aux.addChildNode(n)
                e.bubble = n
                e.bubbleCode = key
            }
            e.bubble?.isHidden = false
            e.bubble?.position = SCNVector3(0, y + 0.3 + 0.03 * sin(time * 4 + Float(c.id)), 0)
            y += 0.7
        } else if let b = e.bubble, !b.isHidden { b.isHidden = true }

        // angry steam
        if c.flags.contains(.angry) && c.kind != .staff {
            if e.angry == nil {
                let n = artBillboard("alert1", hh: 0.5) { WorldArt.alertBadge(1) }
                e.aux.addChildNode(n)
                e.angry = n
            }
            e.angry?.isHidden = false
            let s = 1 + 0.18 * abs(sin(time * 9 + Float(c.id)))
            e.angry?.scale = SCNVector3(s, s, s)
            e.angry?.position = SCNVector3(0, y + 0.25, 0)
            y += 0.55
        } else if let a = e.angry, !a.isHidden { a.isHidden = true }

        // troublemaker "!"
        if c.flags.contains(.trouble) {
            if e.trouble == nil {
                let n = artBillboard("alert0", hh: 0.5) { WorldArt.alertBadge(0) }
                e.aux.addChildNode(n)
                e.trouble = n
            }
            e.trouble?.isHidden = false
            e.trouble?.position = SCNVector3(0, y + 0.25 + 0.07 * abs(sin(time * 7 + Float(c.id))), 0)
        } else if let t = e.trouble, !t.isHidden { t.isHidden = true }
    }
}

private extension SCNNode {
    func enumerateHierarchyNodes(_ f: (SCNNode) -> Void) {
        f(self)
        for c in childNodes { c.enumerateHierarchyNodes(f) }
    }
}
