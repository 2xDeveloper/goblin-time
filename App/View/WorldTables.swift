import Foundation
import SceneKit
import UIKit

// Tables + chairs, $ pads, and the manager that owns all station/table/pad views.

final class TableView {
    let root = SCNNode()
    private var flat = SCNNode()
    private let messNode = SCNNode()
    private let tipNode = SCNNode()
    private var tipCoins: [SCNNode] = []
    private var locked = false
    private var lastDirty = false
    private var lastTip = -1

    init(def: TableDef, level: Level) {
        let model = SCNNode()
        let cx = def.center.x, cz = def.center.y
        let long = def.width > 1
        let party = def.unlock == .partyRoom
        let partyCols: [UInt32] = [0xFF5FB4, 0x3FD0E8, 0xFFD23F, 0x8CE35A, 0xB45CFF, 0xFF8A3C]
        let pc = partyCols[Int(hash32(UInt32(def.cell.x * 31 + def.cell.z * 7)) % UInt32(partyCols.count))]
        let clothHex: UInt32 = party ? pc : 0xCE2F2B
        let wood = WT.wood(0x6E4528, rough: 0.45)
        let iron = WT.plain(0x2A2A2E, rough: 0.45, metal: 0.6)
        let w: Float = long ? Float(def.width) - 0.12 : 1.0
        let d: Float = 0.92
        // wood top under a draped gingham cloth
        WK.box(model, CGFloat(w), 0.05, CGFloat(d), wood, cx, 0.72, cz, ch: 0.02)
        let clothTop = WT.gingham(clothHex, sx: (w + 0.1) / 0.5, sy: (d + 0.1) / 0.5)
        WK.box(model, CGFloat(w + 0.1), 0.014, CGFloat(d + 0.1), clothTop, cx, 0.765, cz, ch: 0.006)
        let skirtX = WT.gingham(clothHex, sx: (w + 0.1) / 0.5, sy: 0.4)
        let skirtZ = WT.gingham(clothHex, sx: (d + 0.1) / 0.5, sy: 0.4)
        WK.box(model, CGFloat(w + 0.1), 0.2, 0.012, skirtX, cx, 0.58, cz + (d + 0.1) / 2, ch: 0.004)
        WK.box(model, CGFloat(w + 0.1), 0.2, 0.012, skirtX, cx, 0.58, cz - (d + 0.1) / 2, ch: 0.004)
        WK.box(model, 0.012, 0.2, CGFloat(d + 0.1), skirtZ, cx + (w + 0.1) / 2, 0.58, cz, ch: 0.004)
        WK.box(model, 0.012, 0.2, CGFloat(d + 0.1), skirtZ, cx - (w + 0.1) / 2, 0.58, cz, ch: 0.004)
        // cast-iron pedestals
        let half = long ? w / 2 - 0.32 : 0
        for lx in (long ? [-half, half] : [0]) {
            WK.cyl(model, 0.06, 0.72, iron, cx + lx, 0, cz, seg: 12)
            WK.cyl(model, 0.26, 0.04, iron, cx + lx, 0, cz, seg: 18)
            WK.cyl(model, 0.14, 0.05, iron, cx + lx, 0.04, cz, seg: 14)
        }
        // condiments: napkin holder, parmesan + chili shakers
        let steel = WT.plain(0xC7CCD2, rough: 0.28, metal: 1), glass = WT.plain(0xEAF2F4, rough: 0.08, alpha: 0.55)
        WK.box(model, 0.14, 0.11, 0.07, steel, cx - 0.06, 0.78, cz, ch: 0.01)
        WK.box(model, 0.11, 0.08, 0.05, WT.plain(0xFAF7F0, rough: 0.8), cx - 0.06, 0.79, cz, ch: 0.004, shadow: false)
        for (k, fill) in [(0, 0xF1E8C8), (1, 0xC9452E)] as [(Int, UInt32)] {
            let sx = cx + 0.12 + Float(k) * 0.09
            WK.cyl(model, 0.032, 0.09, WT.plain(fill, rough: 0.8), sx, 0.775, cz + 0.02, seg: 10, shadow: false)
            WK.cyl(model, 0.036, 0.11, glass, sx, 0.775, cz + 0.02, seg: 12)
            WK.cyl(model, 0.034, 0.03, steel, sx, 0.885, cz + 0.02, seg: 10, shadow: false)
        }
        if party {
            // party hat + a little balloon on a string
            WK.cone(model, 0.0, 0.1, 0.24, WT.plain(0xFFFFFF, rough: 0.6), cx - 0.32, 0.78, cz - 0.2, seg: 12)
            WK.cone(model, 0.0, 0.065, 0.12, WT.plain(pc, rough: 0.5), cx - 0.32, 0.78, cz - 0.2, seg: 12, shadow: false)
            WK.sph(model, 0.025, WT.plain(0xFFE066, rough: 0.5), cx - 0.32, 1.02, cz - 0.2, seg: 6, shadow: false)
            WK.cyl(model, 0.005, 0.35, WT.plain(0xFFFFFF, rough: 0.5), cx + 0.4, 0.78, cz + 0.25, seg: 3, shadow: false)
            WK.sph(model, 0.15, WT.plain(partyCols[((partyCols.firstIndex(of: pc) ?? 0) + 2) % partyCols.count], rough: 0.22), cx + 0.4, 1.1, cz + 0.25, sy: 1.15, seg: 14, shadow: false)
        }
        // bistro chairs: dark wood frame, curved back, padded seat
        let frame = WT.wood(0x4A2E1C, rough: 0.4)
        let cushion = WT.plain(party ? pc : 0xB8322C, rough: 0.7)
        for s in def.seats {
            let sx = Float(s.x) + 0.5, sz = Float(s.z) + 0.5
            let chair = SCNNode()
            chair.position = SCNVector3(sx, 0, sz)
            chair.eulerAngles.y = long ? (sz < cz ? 0 : .pi) : yawOf(V2(cx - sx, cz - sz))
            WK.cyl(chair, 0.22, 0.05, frame, 0, 0.42, -0.04, seg: 18)
            WK.cyl(chair, 0.2, 0.05, cushion, 0, 0.46, -0.04, seg: 18)
            for (lx, lz) in [(-0.15, -0.18), (0.15, -0.18), (-0.15, 0.1), (0.15, 0.1)] as [(Float, Float)] {
                WK.cyl(chair, 0.022, 0.43, frame, lx, 0, lz, seg: 8)
            }
            for lx in [-0.17, 0.17] as [Float] { WK.cyl(chair, 0.022, 0.5, frame, lx, 0.46, -0.24, seg: 8) }
            WK.box(chair, 0.42, 0.1, 0.04, frame, 0, 0.86, -0.24, ch: 0.02)
            WK.box(chair, 0.34, 0.035, 0.03, frame, 0, 0.68, -0.24, ch: 0.01)
            model.addChildNode(chair)
        }
        // pendant lamp over the table: dark shade, glowing bulb, warm pool of light on the cloth
        // enamel shade (pastel in the party room) with a brass cap, short cord
        let shade = WT.plain(party ? partyCols[((partyCols.firstIndex(of: pc) ?? 0) + 1) % partyCols.count] : 0xE9DFCB, rough: 0.3)
        let brass = WT.plain(0xC9A04A, rough: 0.28, metal: 1)
        let lampY: Float = 2.2
        for lx in (long && def.width >= 3 ? [-0.75, 0.75] : [0]) as [Float] {
            WK.cyl(model, 0.007, 0.75, WT.plain(0x1A1A1A, rough: 0.6), cx + lx, lampY + 0.24, cz, seg: 4, shadow: false)
            WK.cone(model, 0.06, 0.2, 0.2, shade, cx + lx, lampY, cz, seg: 20)
            WK.cyl(model, 0.065, 0.06, brass, cx + lx, lampY + 0.19, cz, seg: 12)
            WK.sph(model, 0.065, WT.neon(0xFFE9C4, power: 3.2), cx + lx, lampY - 0.09, cz, seg: 12, shadow: false)
        }
        flat = WK.flatten(model)
        root.addChildNode(flat)
        let pool = WK.imgMat("lampPool", lit: false, decal: true) {
            WorldArt.render(CGSize(width: 64, height: 64), scale: 1) { cg in
                let cs = CGColorSpaceCreateDeviceRGB()
                if let g = CGGradient(colorsSpace: cs, colors: [WK.ui(0xFFD08A, 0.5).cgColor, WK.ui(0xFFD08A, 0).cgColor] as CFArray, locations: [0, 1]) {
                    cg.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
                }
            }
        }
        pool.blendMode = .add
        for lx in (long && def.width >= 3 ? [-0.75, 0.75] : [0]) as [Float] {
            WK.decal(root, 1.3, 1.3, pool, cx + lx, 0.783, cz, yaw: 0)
        }

        // dirty dishes
        let white = WT.plain(0xFAFAF7, rough: 0.18), crust = WT.plain(0xD9923B, rough: 0.7)
        WK.cyl(messNode, 0.17, 0.025, white, cx - 0.2, 0.779, cz - 0.15, seg: 18)
        WK.cyl(messNode, 0.17, 0.025, white, cx + 0.22, 0.779, cz + 0.2, seg: 18)
        WK.box(messNode, 0.3, 0.05, 0.1, crust, cx - 0.2, 0.804, cz - 0.15, ch: 0.02, ry: 0.5)
        WK.box(messNode, 0.12, 0.05, 0.28, crust, cx + 0.22, 0.804, cz + 0.2, ch: 0.02, ry: 0.2)
        WK.cyl(messNode, 0.06, 0.16, WT.plain(0xE63946, rough: 0.35), cx + 0.02, 0.775, cz + 0.28, seg: 12)
        WK.sph(messNode, 0.07, WT.plain(0xE9E4D6, rough: 0.9), cx + 0.3, 0.775, cz - 0.2, seg: 6)
        WK.sph(messNode, 0.06, WT.plain(0xD3C8B0, rough: 0.9), cx - 0.05, 0.775, cz + 0.02, seg: 6)
        messNode.isHidden = true
        root.addChildNode(messNode)
        // tip coins
        let gold = WT.plain(0xF2C14E, rough: 0.25, metal: 1)
        for i in 0..<4 {
            let c = SCNNode(geometry: WK.cylGeo(0.07, 0.02, 14, [gold]))
            c.position = SCNVector3(cx + 0.36, 0.785 + Float(i) * 0.022, cz - 0.3)
            c.isHidden = true
            tipNode.addChildNode(c)
            tipCoins.append(c)
        }
        root.addChildNode(tipNode)
    }

    func update(_ s: TableSnap, _ ctx: FrameCtx) {
        let nl = !s.unlocked
        if nl != locked { locked = nl; root.opacity = nl ? 0.35 : 1; flat.castsShadow = !nl }
        if s.dirty != lastDirty { lastDirty = s.dirty; messNode.isHidden = !s.dirty }
        let tip = Int(s.tip)
        if tip != lastTip {
            lastTip = tip
            let n = tip <= 0 ? 0 : min(4, 1 + tip / 2)
            for (i, c) in tipCoins.enumerated() { c.isHidden = i >= n }
        }
    }
}

/// A "$120" floor square that fills as players pay it. Expansion pads are bigger, with the name of what they unlock.
final class PadView {
    let root = SCNNode()
    private let fill: SCNNode
    private let bx: Float
    private let bz: Float
    private let half: Float
    private var lastFrac: Float = -1
    private var visible = true

    init(def: PadDef) {
        let big = def.unlock == .partyRoom || def.unlock == .bobaBar
        let size: CGFloat = big ? 1.7 : 0.96
        half = Float(size) * 0.48
        let title = def.unlock == .partyRoom ? "🎉 PARTY ROOM" : (def.unlock == .bobaBar ? "🧋 BOBA BAR" : "")
        let accent: UInt32 = def.unlock == .partyRoom ? 0xC59BFF : (def.unlock == .bobaBar ? 0xFF9EC4 : 0x6DFF9A)
        let m = WK.imgMat("pad\(def.cost)\(title)", lit: false, decal: true) {
            WK.image("padImg\(def.cost)\(title)", CGSize(width: 256, height: 256)) { _ in
                let p = UIBezierPath(roundedRect: CGRect(x: 8, y: 8, width: 240, height: 240), cornerRadius: 36)
                WK.ui(0x113322, 0.55).setFill(); p.fill()
                WK.ui(accent).setStroke(); p.lineWidth = 10; p.stroke()
                let s = "$\(def.cost)"
                var fs: CGFloat = big ? 100 : 96
                var font = WK.roundedFont(fs)
                var sz = (s as NSString).size(withAttributes: [.font: font])
                while sz.width > 210 && fs > 20 { fs -= 4; font = WK.roundedFont(fs); sz = (s as NSString).size(withAttributes: [.font: font]) }
                let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: WK.ui(0xFFFFFF), .strokeColor: WK.ui(0x0B5A2B), .strokeWidth: -6]
                let dy: CGFloat = title.isEmpty ? 0 : 22
                (s as NSString).draw(at: CGPoint(x: (256 - sz.width) / 2, y: (256 - sz.height) / 2 + dy), withAttributes: a)
                if !title.isEmpty {
                    var tf: CGFloat = 34
                    var tfont = WK.roundedFont(tf)
                    var tsz = (title as NSString).size(withAttributes: [.font: tfont])
                    while tsz.width > 220 && tf > 14 { tf -= 2; tfont = WK.roundedFont(tf); tsz = (title as NSString).size(withAttributes: [.font: tfont]) }
                    (title as NSString).draw(at: CGPoint(x: (256 - tsz.width) / 2, y: 30), withAttributes: [.font: tfont, .foregroundColor: WK.ui(0xFFFFFF)])
                }
            }
        }
        let fm = WK.glow(def.unlock == .bobaBar ? 0xFF7AC8 : (def.unlock == .partyRoom ? 0xB07CFF : 0x3CFF7A), alpha: 0.45)
        let fillGeo = SCNPlane(width: size - 0.04, height: size - 0.04)
        fillGeo.materials = [fm]
        fill = SCNNode(geometry: fillGeo)
        fill.castsShadow = false
        fill.renderingOrder = 4
        fill.eulerAngles = SCNVector3(-Float.pi / 2, Float.pi / 4, 0)
        let x = Float(def.cell.x) + 0.5, z = Float(def.cell.z) + 0.5
        bx = x; bz = z
        fill.position = SCNVector3(x, 0.034, z)
        root.addChildNode(fill)
        WK.decal(root, size, size, m, x, 0.036, z)
    }

    func update(_ p: PadSnap, _ ctx: FrameCtx) {
        if p.visible != visible { visible = p.visible; root.isHidden = !p.visible }
        if !p.visible { return }
        let f = p.cost > 0 ? saturate(Float(p.paid) / Float(p.cost)) : 0
        if abs(f - lastFrac) > 0.002 {
            lastFrac = f
            let k = max(0.001, f)
            fill.isHidden = f <= 0.001
            // plane space: the fill grows along the screen's vertical axis; scale in local y, shift by the origin offset
            fill.scale = SCNVector3(1, k, 1)
            let off = (-half + half * k)
            let up = V2(-1, -1) / 1.41421356      // screen-up on the floor
            fill.position.x = bx + up.x * off
            fill.position.z = bz + up.y * off
        }
    }
}

/// Owns every station, table and pad view and feeds them the snapshot.
final class WorldSet {
    let root = SCNNode()
    private(set) var stations: [StationView] = []
    private var tables: [TableView] = []
    private var pads: [PadView] = []
    private let level: Level

    init(level: Level, fx: FXKit) {
        self.level = level
        for (i, d) in level.stations.enumerated() {
            let v = StationView(def: d, index: i, fx: fx)
            root.addChildNode(v.root)
            stations.append(v)
        }
        for t in level.tables {
            let v = TableView(def: t, level: level)
            root.addChildNode(v.root)
            tables.append(v)
        }
        for p in level.pads {
            let v = PadView(def: p)
            root.addChildNode(v.root)
            pads.append(v)
        }
    }

    func update(_ snap: WorldSnapshot, _ ctx: FrameCtx) {
        let n = min(stations.count, snap.stations.count)
        for i in 0..<n { stations[i].update(snap.stations[i], ctx) }
        let nt = min(tables.count, snap.tables.count)
        for i in 0..<nt { tables[i].update(snap.tables[i], ctx) }
        let np = min(pads.count, snap.pads.count)
        for i in 0..<np { pads[i].update(snap.pads[i], ctx) }
    }
}
