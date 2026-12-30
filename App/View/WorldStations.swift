import Foundation
import SceneKit
import UIKit

// Every station model (ovens, prep table, registers, bins, rooms...) with its dynamic parts.

struct FrameCtx {
    var t: Float = 0
    var dt: Float = 0.016
    var goblin: Float = 0      // 0...1 smoothed goblin-time mix
}

/// Pile of green bills that grows with the cash waiting, with a sparkle.
final class CashPileVisual {
    let root = SCNNode()
    private var layers: [SCNNode] = []
    private let spark: SCNParticleSystem
    private var shown = -1

    init(fx: FXKit) {
        let bill = WK.mat(0x52C26A), band = WK.mat(0xF4F1E6)
        for i in 0..<14 {
            let n = SCNNode()
            WK.box(n, 0.44, 0.04, 0.22, bill, 0, 0, 0, ch: 0.008)
            WK.box(n, 0.08, 0.045, 0.225, band, 0, 0, 0, ch: 0.004)
            n.position = SCNVector3(Float(i % 3 - 1) * 0.015, Float(i) * 0.042, Float(i % 2) * 0.02)
            n.eulerAngles.y = Float(i) * 0.5
            n.isHidden = true
            root.addChildNode(n)
            layers.append(n)
        }
        spark = fx.sparkle()
        spark.birthRate = 0
        let e = SCNNode()
        e.position = SCNVector3(0, 0.3, 0)
        e.addParticleSystem(spark)
        root.addChildNode(e)
    }

    func set(cash: Int) {
        let n = cash <= 0 ? 0 : min(14, 1 + cash / 12)
        if n == shown { return }
        shown = n
        for (i, l) in layers.enumerated() { l.isHidden = i >= n }
        spark.birthRate = n > 0 ? 5 : 0
    }
}

final class StationView {
    let def: StationDef
    let index: Int
    let root = SCNNode()
    private let model = SCNNode()
    private let dyn = SCNNode()
    private let fx: FXKit
    private let cx: Float
    private let cz: Float

    private var locked = false
    // ovens
    private var slots: [SCNNode] = []
    private var lastSlot: [UInt8] = []
    private var glowMat: SCNMaterial?
    private var lastGlow = -1
    private var smoke: SCNParticleSystem?
    private var fire: SCNParticleSystem?
    // piles
    private var stack: StackVisual?
    private var cashVis: CashPileVisual?
    private var lastKey = -1
    // prep / boxer
    private var doughBall: SCNNode?
    private var bar: SCNNode?
    // register
    private var screen: SCNNode?
    private var screenOn: SCNMaterial?
    private var screenOff: SCNMaterial?
    private var lastManned = false
    // bins
    private var heap: SCNNode?
    private var overflow: SCNNode?
    private var flies: SCNNode?
    // extinguisher
    private var extNode: SCNNode?
    // glowing things
    private var padGlow: SCNMaterial?
    private var padNode: SCNNode?
    private var ventMat: SCNMaterial?

    init(def: StationDef, index: Int, fx: FXKit) {
        self.def = def
        self.index = index
        self.fx = fx
        cx = def.center.x
        cz = def.center.y
        root.name = "station\(index)"
        root.addChildNode(model)
        root.addChildNode(dyn)
        build()
        let f = WK.flatten(model)
        model.removeFromParentNode()
        root.insertChildNode(f, at: 0)
        flat = f
        buildMarker()
    }
    private var flat = SCNNode()

    // MARK: Build

    /// Where to stand: a rubber anti-fatigue mat with a small job icon (no floor text).
    private func buildMarker() {
        let icon: ArtIcon, col: UInt32
        switch def.kind {
        case .prep: icon = .dough; col = 0xF0862C
        case .oven: icon = .flame; col = 0xF0862C
        case .shelf: icon = .slice; col = 0xF0862C
        case .tray: icon = .bell; col = 0x2FB866
        case .register: icon = .cash; col = 0x2FB866
        case .boxer: icon = .box; col = 0x2FB866
        case .window: icon = .car; col = 0x2FB866
        case .kitchenBin: icon = .trash; col = 0x8A7E74
        case .bin: icon = .trash; col = 0x3B8FE0
        case .bobaMachine: icon = .cup; col = 0xEE6AA6
        case .bobaCounter: icon = .bell; col = 0xEE6AA6
        default: return
        }
        let m = WK.imgMat("standMat\(icon.rawValue)|\(col)", lit: true, decal: true) { WorldArt.stationMat(icon, accent: col) }
        for st in def.stands {
            let d = WK.decal(root, 0.82, 0.82, m, Float(st.x) + 0.5, 0.03, Float(st.z) + 0.5, yaw: 0)
            d.name = "marker"
        }
    }

    private func build() {
        switch def.kind {
        case .prep: buildPrep()
        case .oven: buildOven()
        case .shelf: buildShelf()
        case .tray: buildTray()
        case .register: buildRegister()
        case .cashPile: buildCash(onCounter: true)
        case .windowCash: buildCash(onCounter: false)
        case .boxer: buildBoxer()
        case .window: buildWindow()
        case .bin: buildBin(body: 0x6C8B7A, rim: 0x86A895, heapColor: 0xE9E4D6, sticker: "")
        case .kitchenBin: buildBin(body: 0x2E2F36, rim: 0x4A4C57, heapColor: 0x1E1815, sticker: "🔥")
        case .dumpster: buildDumpster()
        case .extinguisherMount: buildExtMount()
        case .hrPad: buildRoom(hr: true)
        case .upgradePad: buildRoom(hr: false)
        case .vent: buildVent()
        case .securityPost: buildSecurity()
        case .mopBucket: buildMop()
        case .bobaMachine: buildBobaMachine()
        case .bobaCounter: buildBobaCounter()
        }
    }

    // MARK: Boba Bar

    private func buildBobaMachine() {
        let g = model
        let pink = WK.mat(0xFF9EC4), pinkL = WK.mat(0xFFD6E6), mint = WK.mat(0x8FE3C8), white = WK.mat(0xFFFFFF)
        let dark = WK.mat(0x3B2A3F), steel = WK.mat(0xCDD3DA, shiny: true)
        // cabinet + white top
        WK.box(g, 0.94, 0.86, 0.86, pink, cx, 0, cz, ch: 0.05)
        WK.box(g, 0.98, 0.06, 0.9, white, cx, 0.86, cz, ch: 0.02)
        WK.box(g, 0.96, 0.05, 0.88, mint, cx, 0.4, cz, ch: 0.01, shadow: false)
        WK.box(g, 0.5, 0.3, 0.02, pinkL, cx, 0.5, cz + 0.44, ch: 0.01, shadow: false)
        WK.cyl(g, 0.07, 0.02, white, cx, 0.6, cz + 0.45, seg: 12, shadow: false).eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        // two glass tea dispensers at the back: milk tea + matcha
        for (k, col) in [0xD9B38C, 0xA8D88A].enumerated() {
            let sx: Float = k == 0 ? -0.22 : 0.22
            WK.cyl(g, 0.17, 0.5, WK.mat(UInt32(col), alpha: 0.92), cx + sx, 0.92, cz - 0.2, seg: 16)
            WK.cyl(g, 0.19, 0.05, pink, cx + sx, 1.42, cz - 0.2, seg: 16)
            WK.sph(g, 0.05, white, cx + sx, 1.46, cz - 0.2, seg: 8, shadow: false)
            WK.cyl(g, 0.06, 0.06, steel, cx + sx, 0.88, cz - 0.04, seg: 8, shadow: false)
        }
        // sealer + pearl pot + straws
        WK.box(g, 0.34, 0.34, 0.26, mint, cx - 0.28, 0.92, cz + 0.22, ch: 0.05)
        WK.box(g, 0.2, 0.04, 0.02, WK.glow(0xFF5FB4), cx - 0.28, 1.1, cz + 0.36, ch: 0.005, shadow: false)
        WK.cyl(g, 0.14, 0.2, dark, cx + 0.3, 0.92, cz + 0.26, seg: 14)
        for k in 0..<9 {
            WK.sph(g, 0.034, WK.mat(0x2B1A12, shiny: true), cx + 0.3 + cos(Float(k) * 2.1) * 0.07, 1.12 + Float(k % 3) * 0.018, cz + 0.26 + sin(Float(k) * 1.7) * 0.07, seg: 6, shadow: false)
        }
        WK.cyl(g, 0.07, 0.14, white, cx + 0.02, 0.92, cz + 0.4, seg: 10)
        let strawCols: [UInt32] = [0xFF5FB4, 0x3FA7FF, 0xFFE066, 0x8CE35A]
        for k in 0..<4 { WK.cyl(g, 0.01, 0.2, WK.mat(strawCols[k]), cx - 0.01 + Float(k) * 0.025, 1.0, cz + 0.4, seg: 4, shadow: false) }
        // the cup being made (dynamic)
        let cup = ItemFactory.make(.boba, variant: 1, scale: 1.0)
        cup.position = SCNVector3(cx - 0.05, 0.92, cz + 0.02)
        cup.isHidden = true
        dyn.addChildNode(cup)
        doughBall = cup
    }

    private func buildBobaCounter() {
        let g = model
        let pink = WK.mat(0xFF9EC4), pinkL = WK.mat(0xFFD6E6), mint = WK.mat(0x8FE3C8)
        // serving tray on the counter, pickup sign on a little stand at the customer end
        WK.box(g, 1.6, 0.04, 0.7, pinkL, cx, 1.07, cz, ch: 0.015)
        WK.box(g, 1.6, 0.07, 0.04, pink, cx, 1.07, cz - 0.33, ch: 0.01)
        WK.box(g, 1.6, 0.07, 0.04, pink, cx, 1.07, cz + 0.33, ch: 0.01)
        WK.box(g, 0.04, 0.07, 0.7, pink, cx - 0.78, 1.07, cz, ch: 0.01)
        WK.box(g, 0.04, 0.07, 0.7, pink, cx + 0.78, 1.07, cz, ch: 0.01)
        for r in 0..<2 {
            for c in 0..<7 {
                WK.cyl(g, 0.085, 0.012, mint, cx + (Float(c) - 3) * 0.2, 1.11, cz + (Float(r) - 0.5) * 0.26, seg: 10, shadow: false)
            }
        }
        let sm = WK.textMat("🧋 PICKUP", 384, 128, size: 70, fg: 0xFFFFFF, bg: 0xFF5FB4, corner: 30, border: 0xFFFFFF, lit: false, decal: false)
        WK.box(g, 0.05, 0.5, 0.05, WK.mat(0xFFFFFF), cx + 1.02, 1.07, cz + 0.28, ch: 0.01)
        WK.box(g, 0.05, 0.5, 0.05, WK.mat(0xFFFFFF), cx + 1.42, 1.07, cz + 0.28, ch: 0.01)
        WK.box(g, 0.5, 0.2, 0.05, WK.mat(0xFF5FB4), cx + 1.22, 1.5, cz + 0.28, ch: 0.02)
        WK.panel(g, 0.46, 0.16, sm, cx + 1.22, 1.6, cz + 0.31)
        let spots = (0..<14).map { V2((Float($0 % 7) - 3) * 0.2, (Float($0 / 7) - 0.5) * 0.26) }
        let sv = StackVisual(layout: StackLayout(piles: spots, perPile: 1, scale: 0.85))
        sv.root.position = SCNVector3(cx, 1.1, cz)
        dyn.addChildNode(sv.root)
        stack = sv
    }

    /// Brushed stainless prep table: tube legs, under-shelf, front lip.
    private func steelTable(_ g: SCNNode, w: CGFloat, d: CGFloat, h: Float, x: Float, z: Float) {
        let top = WT.steel(sx: Float(w), sy: Float(d))
        let tube = WT.plain(0xB4BBC4, rough: 0.3, metal: 1)
        WK.box(g, w, 0.045, d, top, x, h - 0.045, z, ch: 0.012)
        WK.box(g, w, 0.07, 0.025, top, x, h - 0.1, z + Float(d) / 2 - 0.0125, ch: 0.006)
        let lx = Float(w) / 2 - 0.06, lz = Float(d) / 2 - 0.06
        for sx in [-1.0, 1.0] as [Float] {
            for sz in [-1.0, 1.0] as [Float] {
                WK.cyl(g, 0.024, CGFloat(h - 0.05), tube, x + sx * lx, 0, z + sz * lz, seg: 10)
                WK.cyl(g, 0.032, 0.03, WT.plain(0x2A2A2E, rough: 0.7), x + sx * lx, 0, z + sz * lz, seg: 10, shadow: false)
            }
        }
        WK.box(g, w - 0.08, 0.025, d - 0.08, top, x, 0.2, z, ch: 0.006)
    }

    private func buildPrep() {
        steelTable(model, w: 0.95, d: 0.95, h: 0.9, x: cx, z: cz)
        let dough = WT.plain(0xF3E2BE, rough: 0.6)
        // wooden board, dough balls, rolling pin, sauce + cheese tubs, flour sack
        WK.box(model, 0.52, 0.03, 0.4, WT.wood(0xC9A06B, sx: 0.5, sy: 0.4, rough: 0.6), cx - 0.12, 0.9, cz + 0.08, ch: 0.01)
        WK.sph(model, 0.1, dough, cx - 0.28, 0.93, cz + 0.22, sy: 0.65, seg: 14)
        WK.sph(model, 0.09, dough, cx + 0.02, 0.93, cz + 0.2, sy: 0.65, seg: 14)
        let pin = WK.cyl(model, 0.03, 0.42, WT.wood(0xC58B50, rough: 0.5), cx - 0.12, 0.96, cz - 0.04, seg: 12)
        pin.position.y = 0.965
        pin.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        let tub = WT.plain(0xF4F4F2, rough: 0.35)
        WK.cyl(model, 0.09, 0.08, tub, cx + 0.3, 0.9, cz + 0.28, seg: 16)
        WK.cyl(model, 0.08, 0.01, WT.plain(0xC23A26, rough: 0.25), cx + 0.3, 0.975, cz + 0.28, seg: 16, shadow: false)
        WK.cyl(model, 0.09, 0.08, tub, cx + 0.3, 0.9, cz + 0.06, seg: 16)
        WK.cyl(model, 0.08, 0.01, WT.plain(0xF6DA6E, rough: 0.6), cx + 0.3, 0.975, cz + 0.06, seg: 16, shadow: false)
        WK.box(model, 0.3, 0.36, 0.22, WT.cardboard(0xEDE6D6), cx + 0.3, 0.9, cz - 0.28, ch: 0.07)
        WK.box(model, 0.18, 0.1, 0.005, WT.plain(0xC72F2B, rough: 0.6), cx + 0.3, 1.05, cz - 0.168, ch: 0.002, shadow: false)
        let ball = SCNNode(geometry: WK.sphGeo(0.17, 16, dough))
        ball.position = SCNVector3(cx - 0.05, 1.05, cz + 0.05)
        ball.isHidden = true
        dyn.addChildNode(ball)
        doughBall = ball
    }

    /// Arch outline (flat bottom, round top) centered on x, bottom at y = 0.
    private static func archPath(width w: CGFloat, straight s: CGFloat) -> UIBezierPath {
        let r = w / 2
        let p = UIBezierPath()
        p.move(to: CGPoint(x: -r, y: 0))
        p.addLine(to: CGPoint(x: r, y: 0))
        p.addLine(to: CGPoint(x: r, y: s))
        p.addArc(withCenter: CGPoint(x: 0, y: s), radius: r, startAngle: 0, endAngle: .pi, clockwise: true)
        p.close()
        p.flatness = 0.005
        return p
    }

    private var slotY: Float = 0.545

    private func buildOven() {
        let g = model
        let brick = WT.brick(sx: 1, sy: 1)
        let stone = WT.plain(0x9A9086, rough: 0.75)
        let dark = WT.plain(0x140C08, rough: 0.95)
        let flue = WT.plain(0x2E3035, rough: 0.35, metal: 0.85)
        // brick plinth with a stone slab, a firewood niche in front
        WK.box(g, 1.0, 0.48, 0.92, brick, cx, 0, cz - 0.04, ch: 0.02)
        WK.box(g, 1.06, 0.06, 0.98, stone, cx, 0.46, cz - 0.04, ch: 0.02)
        WK.box(g, 0.6, 0.26, 0.04, dark, cx, 0.1, cz + 0.41, ch: 0.01)
        let logM = WT.wood(0x7A5232, rough: 0.8)
        for k in 0..<5 {
            let l = WK.cyl(g, 0.045, 0.22, logM, cx, 0, cz + 0.36, seg: 8)
            l.position = SCNVector3(cx, 0.16 + Float(k / 3) * 0.085, cz + 0.36)
            l.position.x += Float(k % 3 - 1) * 0.095 + (k >= 3 ? 0.05 : 0)
            l.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        }
        // brick dome
        WK.sph(g, 0.5, brick, cx, 0.52 - 0.5 * 1.25, cz - 0.08, sx: 0.98, sy: 1.25, sz: 0.92, seg: 24)
        // stone arch facade around the mouth
        let facade = SCNShape(path: StationView.archPath(width: 0.68, straight: 0.14), extrusionDepth: 0.12)
        facade.chamferRadius = 0.02
        facade.materials = [stone, stone, stone]
        let fn = SCNNode(geometry: facade)
        fn.position = SCNVector3(cx, 0.52, cz + 0.36)
        g.addChildNode(fn)
        let inner = SCNShape(path: StationView.archPath(width: 0.46, straight: 0.08), extrusionDepth: 0.02)
        inner.materials = [dark]
        let inn = SCNNode(geometry: inner)
        inn.position = SCNVector3(cx, 0.52, cz + 0.42)
        g.addChildNode(inn)
        // flue + cap
        WK.cyl(g, 0.075, 0.62, flue, cx, 1.0, cz + 0.12, seg: 14)
        WK.cyl(g, 0.095, 0.05, flue, cx, 1.0, cz + 0.12, seg: 14)
        WK.cone(g, 0.02, 0.13, 0.08, flue, cx, 1.62, cz + 0.12, seg: 14)
        // stone landing ledge in front of the mouth + thermometer
        WK.box(g, 0.92, 0.05, 0.3, stone, cx, 0.49, cz + 0.55, ch: 0.015)
        let dial = WK.cyl(g, 0.055, 0.025, WT.plain(0xF4F1EA, rough: 0.3), cx + 0.25, 0.86, cz + 0.43, seg: 14, shadow: false)
        dial.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        // dynamic: the fire glow inside the mouth (HDR-bright while baking so it blooms), pizzas on the ledge
        let glow = WK.fresh(0x5A2A1A)
        glow.lightingModel = .constant
        glowMat = glow
        let mouth = SCNShape(path: StationView.archPath(width: 0.4, straight: 0.06), extrusionDepth: 0.01)
        mouth.materials = [glow]
        let gp = SCNNode(geometry: mouth)
        gp.position = SCNVector3(cx, 0.53, cz + 0.436)
        gp.castsShadow = false
        dyn.addChildNode(gp)
        for i in 0..<Tune.ovenSlots {
            let n = SCNNode()
            let x = cx - 0.33 + Float(i) * 0.22
            n.position = SCNVector3(x, slotY, cz + 0.58)
            n.isHidden = true
            dyn.addChildNode(n)
            slots.append(n)
            lastSlot.append(255)
        }
        let s = fx.smoke()
        s.birthRate = 0
        let sn = SCNNode(); sn.position = SCNVector3(cx, 1.72, cz + 0.12); sn.addParticleSystem(s); dyn.addChildNode(sn)
        smoke = s
        let f = fx.flames(size: 1.5)
        f.birthRate = 0
        let fnode = SCNNode(); fnode.position = SCNVector3(cx, 0.62, cz + 0.5); fnode.addParticleSystem(f); dyn.addChildNode(fnode)
        fire = f
    }

    private func buildShelf() {
        steelTable(model, w: 1.95, d: 0.92, h: 0.9, x: cx, z: cz)
        let sv = StackVisual(layout: StackLayout(piles: [V2(-0.72, 0), V2(-0.24, 0), V2(0.24, 0), V2(0.72, 0)], perPile: 6, scale: 0.8))
        sv.root.position = SCNVector3(cx, 0.9, cz)
        dyn.addChildNode(sv.root)
        stack = sv
        // spare flat boxes on the under-shelf
        let card = WT.cardboard(0xC9964F)
        for k in 0..<4 { WK.box(model, 0.5, 0.045, 0.5, card, cx - 0.55, 0.225 + Float(k) * 0.047, cz + Float(k % 2) * 0.02, ch: 0.008) }
        // heat-lamp bar over the pass: two posts, a bar, glowing lamps
        let post = WT.plain(0xB4BBC4, rough: 0.3, metal: 1)
        for sx in [-0.9, 0.9] as [Float] { WK.cyl(model, 0.022, 0.62, post, cx + sx, 0.9, cz - 0.38, seg: 8) }
        WK.box(model, 1.9, 0.06, 0.16, post, cx, 1.5, cz - 0.33, ch: 0.02)
        for sx in [-0.48, 0.48] as [Float] {
            WK.box(model, 0.5, 0.05, 0.12, WT.plain(0x2A2A2E, rough: 0.4, metal: 0.6), cx + sx, 1.46, cz - 0.3, ch: 0.02)
            WK.box(model, 0.44, 0.012, 0.08, WT.neon(0xFF7A3A, power: 1.8), cx + sx, 1.455, cz - 0.3, ch: 0.004, shadow: false)
        }
    }

    private func buildTray() {
        let steel = WT.steel(sx: 0.9, sy: 0.7), rim = WT.plain(0xA9B1BB, rough: 0.3, metal: 1)
        WK.box(model, 0.9, 0.03, 0.7, steel, cx, 1.04, cz, ch: 0.01)
        WK.box(model, 0.9, 0.05, 0.03, rim, cx, 1.04, cz - 0.335, ch: 0.01)
        WK.box(model, 0.9, 0.05, 0.03, rim, cx, 1.04, cz + 0.335, ch: 0.01)
        WK.box(model, 0.03, 0.05, 0.7, rim, cx - 0.435, 1.04, cz, ch: 0.01)
        WK.box(model, 0.03, 0.05, 0.7, rim, cx + 0.435, 1.04, cz, ch: 0.01)
        // "order up" service bell at the corner
        let gold = WT.plain(0xE2B04A, rough: 0.22, metal: 1)
        WK.cyl(model, 0.06, 0.015, WT.plain(0x2A2A2E, rough: 0.5), cx + 0.36, 1.04, cz + 0.5, seg: 14)
        WK.sph(model, 0.05, gold, cx + 0.36, 1.05, cz + 0.5, sy: 0.75, seg: 14)
        let sv = StackVisual(layout: StackLayout(piles: [V2(-0.2, 0), V2(0.2, 0)], perPile: 8, scale: 0.8))
        sv.root.position = SCNVector3(cx, 1.07, cz)
        dyn.addChildNode(sv.root)
        stack = sv
    }

    private func buildRegister() {
        let g = model
        let shell = WT.plain(0xE9E6DF, rough: 0.35), dark = WT.plain(0x2B2E36, rough: 0.4)
        // cash drawer base, keypad, receipt printer, card reader, tilted screen on a stand
        WK.box(g, 0.6, 0.14, 0.46, shell, cx, 1.04, cz + 0.02, ch: 0.03)
        WK.box(g, 0.56, 0.03, 0.02, dark, cx, 1.08, cz + 0.255, ch: 0.005, shadow: false)
        WK.box(g, 0.26, 0.04, 0.16, dark, cx - 0.12, 1.18, cz + 0.12, ch: 0.012, rx: -0.15)
        WK.box(g, 0.14, 0.09, 0.14, shell, cx + 0.2, 1.18, cz + 0.1, ch: 0.02)
        WK.box(g, 0.09, 0.005, 0.04, WT.plain(0xFFFFFF, rough: 0.9), cx + 0.2, 1.27, cz + 0.12, ch: 0.002, shadow: false)
        WK.box(g, 0.08, 0.03, 0.12, dark, cx + 0.2, 1.18, cz + 0.3, ch: 0.01, rx: -0.4)
        WK.cyl(g, 0.03, 0.14, WT.plain(0xB4BBC4, rough: 0.3, metal: 1), cx, 1.18, cz - 0.1, seg: 10)
        WK.box(g, 0.52, 0.34, 0.04, dark, cx, 1.3, cz - 0.1, ch: 0.02, rx: -0.3)
        // customer-facing screen
        let off = WK.textMat("$", 128, 96, size: 70, fg: 0x2B6F86, bg: 0x10303C, corner: 10, lit: false, decal: false)
        let on = WK.textMat("ORDER?", 128, 96, size: 40, fg: 0x0A2A12, bg: 0x7CFF8E, corner: 10, lit: false, decal: false)
        screenOff = off; screenOn = on
        let sp = SCNNode(geometry: SCNPlane(width: 0.46, height: 0.29))
        sp.geometry?.materials = [off]
        sp.position = SCNVector3(cx, 1.47, cz - 0.075)
        sp.eulerAngles = SCNVector3(-0.3, 0, 0)
        sp.castsShadow = false
        dyn.addChildNode(sp)
        screen = sp
    }

    private func buildCash(onCounter: Bool) {
        let g = model
        if onCounter {
            WK.box(g, 0.66, 0.04, 0.5, WK.mat(0x2F7F4A), cx, 1.07, cz, ch: 0.01)
            WK.box(g, 0.1, 0.05, 0.5, WK.mat(0xF2C94C, shiny: true), cx - 0.3, 1.07, cz, ch: 0.01)
        } else {
            steelTable(g, w: 0.8, d: 0.8, h: 0.7, x: cx, z: cz)
            WK.box(g, 0.66, 0.04, 0.5, WK.mat(0x2F7F4A), cx, 0.7, cz, ch: 0.01)
        }
        let c = CashPileVisual(fx: fx)
        c.root.position = SCNVector3(cx, onCounter ? 1.11 : 0.74, cz)
        dyn.addChildNode(c.root)
        cashVis = c
    }

    private func buildBoxer() {
        let g = model
        let steel = WT.steel(sx: 0.92, sy: 1.2), orange = WT.plain(0xE8892F, rough: 0.4), dark = WT.plain(0x23262B, rough: 0.5)
        WK.box(g, 0.92, 1.2, 0.5, steel, cx, 0, cz - 0.24, ch: 0.03)
        WK.box(g, 0.96, 0.1, 0.54, orange, cx, 1.2, cz - 0.24, ch: 0.03)
        // stack of flat boxes on top, waiting to be folded
        let card = WT.cardboard(0xC9964F)
        for k in 0..<5 { WK.box(g, 0.5, 0.04, 0.5, card, cx + Float(k % 2) * 0.02, 1.3 + Float(k) * 0.042, cz - 0.24, ch: 0.008) }
        WK.box(g, 0.55, 0.18, 0.06, dark, cx, 0.78, cz + 0.03, ch: 0.02)
        WK.box(g, 0.7, 0.12, 0.05, WT.plain(0x1E3A2A, rough: 0.4), cx, 0.98, cz + 0.02, ch: 0.01)
        WK.box(g, 0.9, 0.5, 0.42, steel, cx, 0, cz + 0.28, ch: 0.03)
        WK.box(g, 0.86, 0.04, 0.38, WT.plain(0x8D96A1, rough: 0.35, metal: 0.8), cx, 0.5, cz + 0.28, ch: 0.01)
        let b = SCNNode(geometry: WK.boxGeo(0.68, 0.08, 0.03, 0.005, WK.mat(0x52C26A)))
        b.position = SCNVector3(cx, 1.04, cz + 0.045)
        b.isHidden = true
        dyn.addChildNode(b)
        bar = b
        let sv = StackVisual(layout: StackLayout(piles: [V2(-0.2, 0), V2(0.2, 0)], perPile: 6, scale: 0.6))
        sv.root.position = SCNVector3(cx, 0.54, cz + 0.28)
        dyn.addChildNode(sv.root)
        stack = sv
    }

    private func buildWindow() {
        let g = model
        let red = WT.plain(0xC72F2B, rough: 0.38), cream = WT.plain(0xF6EBDA, rough: 0.6)
        // frame in the east wall (the cell is a low wall already) with a glass slider
        WK.box(g, 0.14, 1.15, 0.12, red, cx, 0.8, cz - 0.46, ch: 0.02)
        WK.box(g, 0.14, 1.15, 0.12, red, cx, 0.8, cz + 0.46, ch: 0.02)
        WK.box(g, 0.14, 0.14, 1.04, red, cx, 1.95, cz, ch: 0.02)
        WK.box(g, 0.04, 0.95, 0.42, WT.glass(), cx + 0.02, 0.92, cz - 0.2, ch: 0.004, shadow: false)
        WK.box(g, 0.7, 0.05, 1.0, WT.steel(sx: 0.7, sy: 1), cx + 0.5, 0.88, cz, ch: 0.015)
        // backlit DRIVE THRU lightbox
        let sign = WK.textMat("DRIVE THRU", 400, 110, size: 60, fg: 0xFFF3E0, bg: 0xC72F2B, corner: 18, border: 0xFFF3E0, lit: false, decal: false)
        sign.emission.contents = sign.diffuse.contents
        sign.emission.intensity = 0.35
        WK.box(g, 0.1, 0.48, 1.58, WT.plain(0x2B2A30, rough: 0.4), cx, 2.04, cz, ch: 0.02)
        WK.panel(g, 1.5, 0.42, sign, cx + 0.055, 2.28, cz, yaw: .pi / 2)
        // striped awning
        for k in 0..<5 {
            let c = k % 2 == 0 ? red : cream
            WK.box(g, 0.5, 0.04, 0.22, c, cx + 0.3, 1.88, cz - 0.44 + Float(k) * 0.22, ch: 0.01, rz: -0.25)
        }
        // order speaker post out in the lane edge
        let pz = cz - 1.2
        WK.cyl(g, 0.05, 1.25, WT.plain(0x5E6670, rough: 0.35, metal: 0.8), cx + 1.0, 0, pz, seg: 10)
        WK.box(g, 0.34, 0.5, 0.2, WT.plain(0x2E3140, rough: 0.4), cx + 1.0, 1.0, pz, ch: 0.04)
        WK.box(g, 0.22, 0.22, 0.02, WT.plain(0x9FA6B2, rough: 0.5, metal: 0.5), cx + 0.88, 1.28, pz, ch: 0.01)
        let menu = WK.textMat("ORDER HERE", 200, 100, size: 40, fg: 0x222222, bg: 0xFFD257, corner: 12, lit: false, decal: false)
        WK.panel(g, 0.3, 0.15, menu, cx + 0.88, 1.06, pz, yaw: -.pi / 2)
        let sv = StackVisual(layout: .column(6, scale: 0.6))
        sv.root.position = SCNVector3(cx + 0.5, 0.93, cz)
        dyn.addChildNode(sv.root)
        stack = sv
    }

    private func buildBin(body: UInt32, rim: UInt32, heapColor: UInt32, sticker: String) {
        let g = model
        let shell = sticker.isEmpty ? WT.steel(sx: 2.1, sy: 0.72, hex: 0xB9C0C8, rough: 0.4) : WT.plain(body, rough: 0.45)
        WK.cyl(g, 0.34, 0.72, shell, cx, 0, cz, seg: 24)
        WK.cyl(g, 0.37, 0.06, WT.plain(rim, rough: 0.4), cx, 0.7, cz, seg: 24)
        WK.cyl(g, 0.31, 0.02, WT.plain(0x16161A, rough: 0.5), cx, 0.755, cz, seg: 20, shadow: false)
        WK.cyl(g, 0.355, 0.04, WT.plain(0x2A2A2E, rough: 0.7), cx, 0, cz, seg: 24)
        // job sticker: drawn icon on a round label
        let icon: ArtIcon = sticker.isEmpty ? .trash : .flame
        let col: UInt32 = sticker.isEmpty ? 0x2F7FD0 : 0xC23A22
        let m = WK.imgMat("binSticker\(icon.rawValue)", lit: true, decal: true) {
            WorldArt.render(CGSize(width: 96, height: 96), scale: 1.5) { _ in
                WK.ui(col).setFill(); UIBezierPath(ovalIn: CGRect(x: 4, y: 4, width: 88, height: 88)).fill()
                UIColor.white.setStroke(); let p = UIBezierPath(ovalIn: CGRect(x: 8, y: 8, width: 80, height: 80)); p.lineWidth = 4; p.stroke()
                WorldArt.drawIcon(icon, in: CGRect(x: 24, y: 22, width: 48, height: 48), color: .white, detail: WK.ui(col, 0.6))
            }
        }
        WK.panel(g, 0.26, 0.26, m, cx, 0.4, cz + 0.348)
        let h = SCNNode(geometry: WK.sphGeo(0.28, 8, WK.mat(heapColor)))
        h.position = SCNVector3(cx, 0.72, cz)
        h.scale = SCNVector3(1, 0.5, 1)
        h.isHidden = true
        dyn.addChildNode(h)
        heap = h
        let o = SCNNode()
        o.isHidden = true
        for i in 0..<6 {
            let a = Float(i) * 1.05
            let b = SCNNode(geometry: WK.sphGeo(0.11, 5, WK.mat(i % 2 == 0 ? 0xE9E4D6 : 0xCFC3A8)))
            b.position = SCNVector3(cx + cos(a) * 0.5, 0.1, cz + sin(a) * 0.5)
            b.eulerAngles = SCNVector3(a, a * 2, 0)
            o.addChildNode(b)
        }
        dyn.addChildNode(o)
        overflow = o
        let f = SCNNode()
        f.position = SCNVector3(cx, 1.15, cz)
        for i in 0..<3 {
            let fl = SCNNode(geometry: WK.sphGeo(0.03, 4, WK.mat(0x111111)))
            fl.position = SCNVector3(0.3 + Float(i) * 0.05, Float(i) * 0.08, 0)
            f.addChildNode(fl)
        }
        f.isHidden = true
        dyn.addChildNode(f)
        flies = f
    }

    private func buildDumpster() {
        let g = model
        let green = WT.plain(0x2E7A4C, rough: 0.5, metal: 0.35), lid = WT.plain(0x1D4F33, rough: 0.55)
        WK.box(g, 1.95, 1.0, 0.9, green, cx, 0.18, cz, ch: 0.04)
        WK.box(g, 2.02, 0.08, 0.96, WT.plain(0x245F3C, rough: 0.5, metal: 0.35), cx, 1.12, cz, ch: 0.02)
        WK.box(g, 2.0, 0.06, 0.45, lid, cx, 1.18, cz + 0.2, ch: 0.02, rx: -0.15)
        WK.box(g, 2.0, 0.06, 0.45, lid, cx, 1.18, cz - 0.25, ch: 0.02, rx: 0.5)
        WK.box(g, 1.9, 0.12, 0.04, WT.plain(0xF2C23A, rough: 0.6), cx, 0.5, cz + 0.46, ch: 0.01)
        for sx in [-0.8, 0.8] as [Float] {
            WK.box(g, 0.08, 0.6, 0.04, WT.plain(0x245F3C, rough: 0.5, metal: 0.35), cx + sx, 0.3, cz + 0.46, ch: 0.01)
            WK.cyl(g, 0.12, 0.1, WT.plain(0x222222, rough: 0.8), cx + sx, 0, cz + 0.3, seg: 14)
        }
        WK.sph(g, 0.24, WT.plain(0x23252B, rough: 0.25), cx - 0.4, 1.12, cz - 0.1, sx: 1.2, sy: 0.7, seg: 12)
    }

    private func buildExtMount() {
        let g = model
        WK.box(g, 0.55, 0.85, 0.05, WT.plain(0xF6EBDA, rough: 0.5), cx, 0.6, 3.04, ch: 0.01)
        WK.box(g, 0.6, 0.1, 0.07, WT.plain(0xC72F2B, rough: 0.4), cx, 1.5, 3.05, ch: 0.01)
        let m = WK.imgMat("fireSign", lit: true) {
            WorldArt.render(CGSize(width: 96, height: 96), scale: 1.5) { _ in
                WK.ui(0xC72F2B).setFill(); UIBezierPath(roundedRect: CGRect(x: 2, y: 2, width: 92, height: 92), cornerRadius: 10).fill()
                WorldArt.drawIcon(.flame, in: CGRect(x: 22, y: 10, width: 52, height: 52), color: .white, detail: WK.ui(0xC72F2B, 0.6))
                let a: [NSAttributedString.Key: Any] = [.font: WK.roundedFont(17, .black), .foregroundColor: UIColor.white]
                let s = "FIRE" as NSString
                let sz = s.size(withAttributes: a)
                s.draw(at: CGPoint(x: 48 - sz.width / 2, y: 64), withAttributes: a)
            }
        }
        WK.panel(g, 0.34, 0.34, m, cx, 1.9, 3.03)
        let e = ItemFactory.make(.extinguisher, variant: 0, scale: 1.25)
        e.position = SCNVector3(cx, 0.72, 3.2)
        dyn.addChildNode(e)
        extNode = e
    }

    private func buildVent() {
        let g = dyn
        let base = WK.fresh(0x20241F)
        ventMat = base
        let b = SCNNode(geometry: WK.boxGeo(0.92, 0.03, 0.92, 0.01, base))
        b.position = SCNVector3(cx, 0.04, cz)
        b.castsShadow = false
        g.addChildNode(b)
        for i in 0..<6 {
            WK.box(model, 0.9, 0.035, 0.06, WK.mat(0x8A9099), cx, 0.05, cz - 0.38 + Float(i) * 0.152, ch: 0.01, shadow: false)
        }
        WK.box(model, 1.0, 0.05, 0.05, WK.mat(0x5A6068), cx, 0.03, cz - 0.48, ch: 0.01, shadow: false)
        WK.box(model, 1.0, 0.05, 0.05, WK.mat(0x5A6068), cx, 0.03, cz + 0.48, ch: 0.01, shadow: false)
        WK.box(model, 0.05, 0.05, 1.0, WK.mat(0x5A6068), cx - 0.48, 0.03, cz, ch: 0.01, shadow: false)
        WK.box(model, 0.05, 0.05, 1.0, WK.mat(0x5A6068), cx + 0.48, 0.03, cz, ch: 0.01, shadow: false)
    }

    private func buildSecurity() {
        let g = model
        let navy = WT.plain(0x22355E, rough: 0.45), gold = WT.plain(0xE2B04A, rough: 0.25, metal: 1)
        let px = cx + 0.1, pz = cz + 1.0
        // podium with a badge + SECURITY plaque, coffee, walkie-talkie and a donut
        WK.box(g, 0.8, 0.95, 0.5, navy, px, 0, pz, ch: 0.04)
        WK.box(g, 0.9, 0.06, 0.6, WT.wood(0x5A3A22, sx: 0.9, sy: 0.6, rough: 0.4), px, 0.95, pz, ch: 0.02)
        let badge = WK.cyl(g, 0.1, 0.03, gold, px, 0.62, pz + 0.26, seg: 16)
        badge.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        let plaque = WK.textMat("SECURITY", 256, 72, size: 46, fg: 0xFFD257, bg: 0x22355E, corner: 10, border: 0xFFD257, lit: true, decal: false)
        WK.panel(g, 0.6, 0.17, plaque, px, 0.32, pz + 0.255)
        WK.cyl(g, 0.045, 0.11, WT.plain(0xF4F1EA, rough: 0.35), px - 0.25, 1.01, pz - 0.05, seg: 12)
        WK.cyl(g, 0.04, 0.01, WT.plain(0x3A2414, rough: 0.2), px - 0.25, 1.115, pz - 0.05, seg: 12, shadow: false)
        WK.box(g, 0.06, 0.14, 0.04, WT.plain(0x1E1E22, rough: 0.5), px + 0.28, 1.01, pz - 0.12, ch: 0.01)
        let donut = SCNNode(geometry: SCNTorus(ringRadius: 0.07, pipeRadius: 0.035))
        donut.geometry?.materials = [WT.plain(0xF28DB8, rough: 0.5)]
        donut.position = SCNVector3(px + 0.12, 1.03, pz + 0.08)
        g.addChildNode(donut)
    }

    private func buildMop() {
        let g = model
        let yellow = WT.plain(0xF6C631, rough: 0.3)
        WK.cone(g, 0.26, 0.2, 0.46, yellow, cx, 0, cz, seg: 20)
        WK.cyl(g, 0.24, 0.02, WT.plain(0x7FB2CC, rough: 0.05, alpha: 0.85), cx, 0.43, cz, seg: 20, shadow: false)
        WK.box(g, 0.34, 0.14, 0.14, WT.plain(0x8D96A1, rough: 0.35, metal: 0.7), cx, 0.46, cz - 0.24, ch: 0.02)
        for sx in [-1.0, 1.0] as [Float] { WK.cyl(g, 0.05, 0.06, WT.plain(0x2A2A2E, rough: 0.7), cx + sx * 0.18, 0, cz + 0.14, seg: 10) }
        let stick = WK.cyl(g, 0.022, 1.45, WT.wood(0xC58B50, rough: 0.5), cx - 0.18, 0, cz - 0.3, seg: 8)
        stick.position.y = 0.72
        stick.eulerAngles = SCNVector3(0.0, 0, 0.28)
        let head = WK.sph(g, 0.14, WT.plain(0xEDE8DE, rough: 0.95), cx + 0.01, 0.0, cz - 0.3, sy: 0.7, seg: 10)
        head.position.y = 0.12
        // wet floor A-frame
        let wm = WK.textMat("WET FLOOR ⚠️", 200, 280, size: 36, fg: 0x222222, bg: 0xFFD23F, corner: 12, border: 0x222222, lit: true, decal: false)
        let a = WK.panel(g, 0.3, 0.45, wm, cx + 0.3, 0.24, cz + 0.28, yaw: 0)
        a.eulerAngles = SCNVector3(-0.25, 0.3, 0)
        WK.box(g, 0.32, 0.46, 0.02, yellow, cx + 0.3, 0.0, cz + 0.255, ch: 0.005, ry: 0.3, rx: 0.25, shadow: false).position.y = 0.23
    }

    private func buildRoom(hr: Bool) {
        let g = model
        guard let st = def.stands.first else { return }
        let px = Float(st.x) + 0.5, pz = Float(st.z) + 0.5
        let accent: UInt32 = hr ? 0x3FA7FF : 0xB45CFF
        // glowing pad
        let glow = WK.fresh(accent)
        glow.lightingModel = .constant
        glow.transparency = 0.8
        padGlow = glow
        let pad = SCNNode(geometry: WK.cylGeo(0.85, 0.03, 36, [glow]))
        pad.position = SCNVector3(px, 0.045, pz)
        pad.castsShadow = false
        dyn.addChildNode(pad)
        padNode = pad
        let icon: ArtIcon = hr ? .clipboard : .up
        let lm = WK.imgMat("roomPad\(icon.rawValue)", lit: false, decal: true) { WorldArt.roomPad(icon, accent: accent) }
        WK.decal(dyn, 1.6, 1.6, lm, px, 0.075, pz)
        // desk against the north partition
        let dz = hr ? 9.65 : 15.65
        let dx = px
        let wood = WT.wood(0xA8743F, sx: 2.2, sy: 0.8, rough: 0.45), woodDark = WT.wood(0x7E5230, rough: 0.5)
        WK.box(g, 2.2, 0.08, 0.8, wood, dx, 0.7, Float(dz), ch: 0.025)
        for sx in [-1.0, 1.0] as [Float] { WK.box(g, 0.08, 0.7, 0.7, woodDark, dx + sx * 1.05, 0, Float(dz), ch: 0.01) }
        // monitor (glowing screen toward the camera side)
        WK.box(g, 0.1, 0.18, 0.1, WK.mat(0x2E3140), dx - 0.3, 0.78, Float(dz) - 0.1, ch: 0.02)
        WK.box(g, 0.78, 0.5, 0.06, WK.mat(0x2E3140), dx - 0.3, 0.9, Float(dz) - 0.1, ch: 0.03)
        let sm = WK.textMat(hr ? "HR 📋" : "⚡ LVL UP", 256, 160, size: 60, fg: 0xFFFFFF, bg: hr ? 0x1B5FA8 : 0x6A2BB0, corner: 10, lit: false, decal: false)
        let scr = WK.panel(g, 0.7, 0.42, sm, dx - 0.3, 1.15, Float(dz) - 0.065)
        scr.castsShadow = false
        WK.box(g, 0.5, 0.03, 0.18, WK.mat(0xDDE0E6), dx - 0.3, 0.78, Float(dz) + 0.15, ch: 0.01)
        WK.box(g, 0.3, 0.12, 0.3, WK.mat(0xFFFFFF), dx + 0.6, 0.78, Float(dz) + 0.05, ch: 0.04)   // paper pile
        WK.cyl(g, 0.07, 0.13, WK.mat(0xE63946), dx + 0.85, 0.78, Float(dz) - 0.15, seg: 10)      // coffee
        // chair facing the desk
        let cz2 = Float(dz) + 0.85
        WK.cyl(g, 0.22, 0.07, WK.mat(0x2E3140), dx, 0.42, cz2, seg: 14)
        WK.cyl(g, 0.04, 0.4, WK.mat(0x6E7580), dx, 0, cz2, seg: 6)
        WK.box(g, 0.42, 0.5, 0.07, WK.mat(0x2E3140), dx, 0.5, cz2 + 0.2, ch: 0.03)
        // cabinet + plant + poster
        let side: Float = hr ? 12.6 : 18.6
        WK.box(g, 0.55, 1.2, 0.5, WK.mat(0x9AA3AE, shiny: true), dx + 1.05, 0, side, ch: 0.04)
        WK.box(g, 0.5, 0.03, 0.02, WK.mat(0x6E7580), dx + 1.05, 0.9, side - 0.26, ch: 0.005)
        WK.cone(g, 0.2, 0.15, 0.3, WK.mat(0xC4673C), dx - 1.05, 0, side, seg: 10)
        WK.sph(g, 0.3, WK.mat(0x4CB85A), dx - 1.05, 0.25, side, sy: 1.1, seg: 8)
        let pm = WK.textMat(hr ? "HANG IN THERE 🐱" : "GET GOOD 💪", 256, 320, size: 40, fg: 0x222222, bg: hr ? 0xFFE9A8 : 0xFFB3E6, corner: 12, border: 0x222222, lit: true, decal: false)
        WK.box(g, 0.9, 1.3, 0.04, WK.mat(0x6B4A32), dx - 0.6, 0, side + 0.25, ch: 0.01, ry: 0.0)
        WK.panel(g, 0.8, 1.0, pm, dx - 0.6, 0.82, side + 0.275)
        if !hr {
            // dumbbell for the gym-bro room
            WK.sph(g, 0.14, WK.mat(0x333333), dx + 0.5, 0.0, 18.8, seg: 8)
            WK.sph(g, 0.14, WK.mat(0x333333), dx + 0.95, 0.0, 18.8, seg: 8)
            WK.cyl(g, 0.03, 0.45, WK.mat(0xBBBBBB, shiny: true), dx + 0.72, 0.12, 18.8, seg: 6).eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        }
    }

    // MARK: Update

    func update(_ s: StationSnap, _ ctx: FrameCtx) {
        let nowLocked = !s.unlocked
        if nowLocked != locked {
            locked = nowLocked
            root.opacity = locked ? 0.35 : 1
            flat.castsShadow = !locked
        }
        switch def.kind {
        case .prep:
            if let d = doughBall {
                let show = s.manned || s.progress > 0
                d.isHidden = !show
                if show {
                    let p = Float(s.progress) / 255
                    let k = 0.55 + p * 0.55
                    d.scale = SCNVector3(k, k * 0.75, k)
                    d.position.y = 1.0 + 0.1 * k + abs(sin(ctx.t * 14)) * 0.03 * (s.manned ? 1 : 0)
                }
            }
        case .oven: updateOven(s, ctx)
        case .shelf, .tray:
            let key = Int(s.stackKind.rawValue) * 1000 + Int(s.count)
            if key != lastKey { lastKey = key; stack?.set(kind: s.stackKind == .none ? .pizza : s.stackKind, count: Int(s.count)) }
        case .bobaMachine:
            if let c = doughBall {
                let show = s.manned || s.progress > 0
                c.isHidden = !show
                if show {
                    let p = Float(s.progress) / 255
                    c.position.y = 0.92 + abs(sin(ctx.t * 16)) * 0.025 * (s.manned ? 1 : 0)
                    c.eulerAngles.z = sin(ctx.t * 22) * 0.12 * (s.manned ? 1 : 0)
                    let k = 0.8 + 0.2 * p
                    c.scale = SCNVector3(k, k, k)
                }
            }
        case .bobaCounter:
            let key = Int(s.count)
            if key != lastKey { lastKey = key; stack?.set(kind: .boba, count: Int(s.count)) }
        case .boxer:
            let key = Int(s.count) * 300 + Int(s.progress)
            if key != lastKey {
                lastKey = key
                stack?.set(kind: .box, count: Int(s.count))
                bar?.isHidden = s.progress == 0
                bar?.scale = SCNVector3(max(0.02, Float(s.progress) / 255), 1, 1)
                bar?.position.x = cx - 0.34 * (1 - max(0.02, Float(s.progress) / 255))
            }
        case .window:
            let key = Int(s.stackKind.rawValue) * 1000 + Int(s.count)
            if key != lastKey { lastKey = key; stack?.set(kind: .box, count: s.stackKind == .box || s.stackKind == .pizza ? Int(s.count) : 0) }
        case .cashPile, .windowCash:
            cashVis?.set(cash: Int(s.cash))
        case .register:
            if s.manned != lastManned || lastKey < 0 {
                lastKey = 1
                lastManned = s.manned
                screen?.geometry?.materials = [(s.manned ? screenOn : screenOff) ?? WK.mat(0x222222)]
            }
        case .bin, .kitchenBin:
            updateBin(s, ctx)
        case .extinguisherMount:
            extNode?.isHidden = s.count == 0
            extNode?.position.y = 0.72 + sin(ctx.t * 2) * 0.0
        case .hrPad, .upgradePad:
            if let g = padGlow {
                let p = 0.75 + 0.25 * sin(ctx.t * 3.2)
                g.transparency = CGFloat(p) * 0.85
            }
            if let n = padNode {
                let k = 1 + 0.03 * sin(ctx.t * 3.2)
                n.scale = SCNVector3(k, 1, k)
            }
        case .vent:
            if let v = ventMat {
                let g = ctx.goblin
                if g < 0.004 {
                    if lastGlow != 0 { lastGlow = 0; v.diffuse.contents = UIColor(red: 0.12, green: 0.28, blue: 0.12, alpha: 1); v.emission.contents = UIColor.black }
                    break
                }
                lastGlow = 1
                let c = 0.13 + g * (0.35 + 0.15 * sin(ctx.t * 6 + Float(index)))
                v.diffuse.contents = UIColor(red: CGFloat(0.12 + 0.1 * g), green: CGFloat(c + 0.15), blue: CGFloat(0.12), alpha: 1)
                v.emission.contents = UIColor(red: 0, green: CGFloat(g * 0.5), blue: 0, alpha: 1)
            }
        default: break
        }
    }

    private func updateOven(_ s: StationSnap, _ ctx: FrameCtx) {
        var burnt = 0, baking = 0
        for i in 0..<slots.count {
            let st: UInt8 = i < s.slotState.count ? s.slotState[i] : 0
            if st == 3 { burnt += 1 }
            if st == 1 { baking += 1 }
            if st != lastSlot[i] {
                lastSlot[i] = st
                let n = slots[i]
                switch st {
                case 1: n.geometry = WK.cylGeo(0.1, 0.035, 16, WK.pizzaMats(.dough)); n.isHidden = false
                case 2: n.geometry = WK.cylGeo(0.1, 0.035, 16, WK.pizzaMats(.pizza)); n.isHidden = false
                case 3: n.geometry = WK.cylGeo(0.1, 0.035, 16, WK.pizzaMats(.burnt)); n.isHidden = false
                default: n.isHidden = true
                }
            }
            if st == 2 && i < slots.count { slots[i].position.y = slotY + 0.02 + 0.01 * sin(ctx.t * 6 + Float(i)) }
        }
        let gk = s.onFire ? 3 : (burnt > 0 ? 2 : (baking > 0 ? 1 : 0))
        if gk != lastGlow {
            lastGlow = gk
            // ember glow when idle; HDR-bright fire (blooms) while baking / burning
            let cols: [UInt32] = [0x7A3218, 0xFF9A3C, 0xC8561F, 0xFFD25A]
            let power: [CGFloat] = [0.15, 1.3, 0.8, 2.2]
            glowMat?.diffuse.contents = WK.ui(cols[gk])
            glowMat?.emission.contents = WK.ui(cols[gk])
            glowMat?.emission.intensity = power[gk]
        }
        smoke?.birthRate = CGFloat(burnt) * 14
        fire?.birthRate = s.onFire ? 140 : 0
    }

    private func updateBin(_ s: StationSnap, _ ctx: FrameCtx) {
        let isTrash = def.kind == .bin
        let cap = isTrash ? Tune.binCap : 8
        let c = Int(s.count)
        if c != lastKey {
            lastKey = c
            let f = min(1, Float(c) / Float(max(cap, 1)))
            heap?.isHidden = c == 0
            let k = 0.55 + f * 0.65
            heap?.scale = SCNVector3(k, 0.5 + f * 0.7, k)
            heap?.position.y = 0.72 + f * 0.05
            let full = isTrash && c >= Tune.binCap
            overflow?.isHidden = !full
            flies?.isHidden = !full
        }
        if flies?.isHidden == false { flies?.eulerAngles.y = ctx.t * 4 }
    }
}
