import Foundation
import SceneKit
import UIKit

// The west wing: Boba Bar + Party Room decor, the goofy construction walls that block the
// doorways until each expansion is bought, and the big dust + confetti pop when the walls come down.
// Floors and walls of the wing are drawn by WorldEnv; stations/tables by WorldStations/WorldTables.

enum WingArt {
    /// A rounded sign texture with centered lines (text, size, color, stroke color).
    static func sign(_ key: String, _ w: Int, _ h: Int, bg: UInt32, border: UInt32, lines: [(String, CGFloat, UInt32, UInt32)], lit: Bool = false) -> SCNMaterial {
        WK.imgMat(key, lit: lit) {
            WK.image(key + "Img", CGSize(width: w, height: h)) { cg in
                let rect = CGRect(x: 0, y: 0, width: w, height: h)
                let p = UIBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), cornerRadius: 26)
                WK.ui(bg).setFill(); p.fill()
                WK.ui(border).setStroke(); p.lineWidth = 9; p.stroke()
                var items: [(NSAttributedString, CGSize)] = []
                var total: CGFloat = 0
                for (t, s, fg, st) in lines {
                    var fs = s
                    var attrs: [NSAttributedString.Key: Any] = [:]
                    var sz = CGSize.zero
                    repeat {
                        attrs = [.font: WK.roundedFont(fs), .foregroundColor: WK.ui(fg), .strokeColor: WK.ui(st), .strokeWidth: -5]
                        sz = (t as NSString).size(withAttributes: attrs)
                        fs -= 3
                    } while sz.width > CGFloat(w) - 40 && fs > 10
                    items.append((NSAttributedString(string: t, attributes: attrs), sz))
                    total += sz.height
                }
                var y = (CGFloat(h) - total) / 2
                for (a, sz) in items {
                    a.draw(at: CGPoint(x: (CGFloat(w) - sz.width) / 2, y: y))
                    y += sz.height
                }
            }
        }
    }

    static func dotMat(_ hex: UInt32) -> SCNMaterial {
        WK.imgMat("discoDot\(hex)", lit: false, decal: true) {
            WK.image("discoDotImg\(hex)", CGSize(width: 64, height: 64)) { cg in
                let cs = CGColorSpaceCreateDeviceRGB()
                let cols = [WK.ui(hex, 0.8).cgColor, WK.ui(hex, 0).cgColor] as CFArray
                if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 1]) {
                    cg.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
                }
            }
        }
    }

    static func tapeMat() -> SCNMaterial {
        WK.imgMat("cautionTape", lit: false) {
            WK.image("cautionTapeImg", CGSize(width: 512, height: 40), opaque: true) { cg in
                WK.ui(0xFFD21A).setFill(); cg.fill(CGRect(x: 0, y: 0, width: 512, height: 40))
                WK.ui(0x1E1B22).setFill()
                var x: CGFloat = -40
                while x < 540 {
                    let p = UIBezierPath()
                    p.move(to: CGPoint(x: x, y: 40)); p.addLine(to: CGPoint(x: x + 20, y: 40))
                    p.addLine(to: CGPoint(x: x + 40, y: 0)); p.addLine(to: CGPoint(x: x + 20, y: 0)); p.close(); p.fill()
                    x += 48
                }
            }
        }
    }

    static func discoTexture() -> UIImage {
        WK.image("discoTex", CGSize(width: 128, height: 64), opaque: true) { cg in
            for r in 0..<8 {
                for c in 0..<16 {
                    let h = hash32(UInt32(r * 31 + c * 7 + 5))
                    let v = 0.62 + Double(h % 38) / 100
                    UIColor(red: v * 0.92, green: v * 0.97, blue: min(1, v * 1.05), alpha: 1).setFill()
                    cg.fill(CGRect(x: c * 8, y: r * 8, width: 7, height: 7))
                    if h % 5 == 0 { UIColor.white.setFill(); cg.fill(CGRect(x: c * 8 + 1, y: r * 8 + 1, width: 3, height: 3)) }
                }
            }
        }
    }

    static func danceFloor(_ w: Int, _ h: Int) -> SCNMaterial {
        WK.imgMat("danceFloor\(w)x\(h)", lit: false) {
            WK.image("danceFloorImg\(w)x\(h)", CGSize(width: w * 64, height: h * 64), opaque: true) { cg in
                let cols: [UInt32] = [0xFF7AC8, 0x6FE0FF, 0xFFE066, 0xA8F070, 0xC59BFF, 0xFFA060]
                for r in 0..<h {
                    for c in 0..<w {
                        let hh = hash32(UInt32(r * 13 + c * 5 + 77))
                        WK.ui(cols[Int(hh % UInt32(cols.count))]).setFill()
                        cg.fill(CGRect(x: c * 64, y: r * 64, width: 64, height: 64))
                        WK.ui(0xFFFFFF, 0.28).setFill()
                        cg.fill(CGRect(x: c * 64 + 5, y: r * 64 + 5, width: 54, height: 22))
                        WK.ui(0x3A1A5A, 0.45).setStroke(); cg.setLineWidth(4)
                        cg.stroke(CGRect(x: c * 64 + 2, y: r * 64 + 2, width: 60, height: 60))
                    }
                }
            }
        }
    }

    /// A bunch of balloons on strings.
    static func balloons(_ g: SCNNode, x: Float, z: Float, seed: Int, tall: Float = 1.0) {
        let cols: [UInt32] = [0xFF5FB4, 0x3FD0E8, 0xFFD23F, 0x8CE35A, 0xB45CFF, 0xFF6B4A]
        for k in 0..<5 {
            let h = hash32(UInt32(seed * 11 + k * 3 + 1))
            let a = Float(k) * 1.3 + Float(h % 100) / 100
            let r: Float = 0.18 + Float(h % 4) * 0.02
            let bx = x + cos(a) * 0.22, bz = z + sin(a) * 0.2
            let by = (1.15 + Float(k % 3) * 0.28) * tall
            WK.sph(g, CGFloat(r), WK.mat(cols[(k + seed) % cols.count], shiny: true), bx, by, bz, sy: 1.18, seg: 10, shadow: false)
            WK.cyl(g, 0.006, CGFloat(by), WK.mat(0xFFFFFF), (bx + x) / 2, 0, (bz + z) / 2, seg: 3, shadow: false)
        }
        WK.cyl(g, 0.12, 0.05, WK.mat(0x6E7580), x, 0, z, seg: 10)
    }

    /// Pennant bunting between two points (diamonds hanging on a string with a sag).
    static func bunting(_ g: SCNNode, from a: V3, to b: V3, count: Int, sag: Float) {
        let cols: [UInt32] = [0xFF5FB4, 0x3FD0E8, 0xFFD23F, 0x8CE35A, 0xB45CFF]
        let d = b - a
        var prev = a
        for i in 1...count {
            let t = Float(i) / Float(count)
            var p = a + d * t
            p.y -= sag * 4 * t * (1 - t)
            let seg = p - prev
            let sl = simd_length(seg)
            // thin string piece
            let mid = (p + prev) / 2
            let sn = SCNNode(geometry: WK.boxGeo(CGFloat(sl), 0.015, 0.015, 0, WK.mat(0xF5F0E6)))
            sn.position = SCNVector3(mid.x, mid.y, mid.z)
            sn.eulerAngles.y = atan2(-seg.z, seg.x)
            sn.castsShadow = false
            g.addChildNode(sn)
            if i < count {
                let fl = SCNNode(geometry: WK.boxGeo(0.2, 0.2, 0.012, 0, WK.mat(cols[i % cols.count])))
                fl.position = SCNVector3(p.x, p.y - 0.12, p.z)
                fl.eulerAngles = SCNVector3(0, atan2(-d.z, d.x), .pi / 4)
                fl.castsShadow = false
                g.addChildNode(fl)
            }
            prev = p
        }
    }

    static func cone(_ g: SCNNode, x: Float, z: Float) {
        let orange = WK.mat(0xFF7A1A), white = WK.mat(0xFFFFFF)
        WK.box(g, 0.34, 0.04, 0.34, WK.mat(0x2A2A30), x, 0, z, ch: 0.01)
        WK.cone(g, 0.03, 0.14, 0.46, orange, x, 0.04, z, seg: 12)
        WK.cyl(g, 0.098, 0.07, white, x, 0.2, z, seg: 12)
    }

    static func paintBucket(_ g: SCNNode, x: Float, z: Float, color: UInt32) {
        WK.cyl(g, 0.15, 0.28, WK.mat(0xB8BEC8, shiny: true), x, 0, z, seg: 14)
        WK.cyl(g, 0.135, 0.02, WK.mat(color), x, 0.27, z, seg: 14, shadow: false)
        WK.box(g, 0.1, 0.12, 0.012, WK.mat(color), x + 0.0, 0.1, z + 0.15, ch: 0.004, shadow: false)
    }

    static func sawhorse(_ g: SCNNode, x: Float, z: Float, ry: Float) {
        let n = SCNNode()
        n.position = SCNVector3(x, 0, z); n.eulerAngles.y = ry
        let w = WK.mat(0xC98B52), r = WK.mat(0xE63946)
        WK.box(n, 0.9, 0.1, 0.14, w, 0, 0.55, 0, ch: 0.01)
        WK.box(n, 0.9, 0.04, 0.145, r, 0, 0.6, 0, ch: 0.005, shadow: false)
        for sx in [-0.3, 0.3] as [Float] {
            WK.box(n, 0.08, 0.6, 0.08, w, sx, 0, 0.1, ch: 0.01, rx: 0.3)
            WK.box(n, 0.08, 0.6, 0.08, w, sx, 0, -0.1, ch: 0.01, rx: -0.3)
        }
        g.addChildNode(n)
    }
}

/// Owns the west wing decor (Boba Bar + Party Room) and the construction walls that hide each wing until it is bought.
final class WingSet {
    let root = SCNNode()
    private final class Wing {
        let u: UnlockID
        let decor = SCNNode()
        let lights = SCNNode()          // animated lights/props: only while the wing is open
        var closed = SCNNode()
        var bursts: [V3] = []
        var state = -1                  // -1 unknown, 0 closed, 1 open
        var anim: Float = 1             // opening progress 0...1
        init(_ u: UnlockID) { self.u = u }
    }
    private var wings: [Wing] = []
    private var disco: SCNNode?
    private var dots: [SCNNode] = []
    private var bobaNeon: SCNNode?

    init() {
        root.name = "wing"
        let party = Wing(.partyRoom)
        buildParty(party)
        let boba = Wing(.bobaBar)
        buildBoba(boba)
        for w in [party, boba] {
            let c = buildClosed(w)
            w.closed = c
            root.addChildNode(w.decor)
            root.addChildNode(w.lights)
            root.addChildNode(c)
            wings.append(w)
        }
    }

    private func flattenInto(_ w: Wing, _ g: SCNNode, shadow: Bool = true) {
        let f = WK.flatten(g)
        f.castsShadow = shadow
        w.decor.addChildNode(f)
    }

    // MARK: Boba Bar (x 3..14, z 3..8): pastel pink + mint

    private func buildBoba(_ w: Wing) {
        let g = SCNNode()
        let pink = WK.mat(0xFF9EC4), pinkL = WK.mat(0xFFD6E6), mint = WK.mat(0x8FE3C8), cream = WK.mat(0xFFF8F0), steel = WK.mat(0xCDD3DA, shiny: true)
        // neon BOBA sign + menu + wing name board on the walls
        let neon = WingArt.sign("bobaNeon", 512, 160, bg: 0x3B1E4F, border: 0xFF7AC8, lines: [("🧋 BOBA", 96, 0xFFC4E4, 0xFF3FA0)], lit: false)
        let neonPanel = WK.panel(g, 2.7, 0.84, neon, 7.0, 1.85, 3.06)
        neonPanel.removeFromParentNode()
        bobaNeon = neonPanel
        w.lights.addChildNode(neonPanel)
        let menu = WingArt.sign("bobaMenu", 384, 320, bg: 0xFFF3F8, border: 0xFF7AC8, lines: [("BOBA MENU", 52, 0xD6317F, 0xFFFFFF), ("Milk Tea  $\(Tune.bobaPrice)", 36, 0x5B3A4A, 0xFFFFFF), ("Taro  $\(Tune.bobaPrice)", 36, 0x5B3A4A, 0xFFFFFF),
                                                                                                   ("Matcha  $\(Tune.bobaPrice)", 36, 0x5B3A4A, 0xFFFFFF), ("Extra pearls: yes", 28, 0x7A5A6A, 0xFFFFFF)], lit: true)
        WK.panel(g, 1.8, 1.5, menu, 11.4, 1.65, 3.06)
        WK.box(g, 1.9, 1.6, 0.06, WK.mat(0xFF9EC4), 11.4, 0.85, 3.02, ch: 0.02)
        let board = WingArt.sign("bobaBarBoard", 512, 200, bg: 0xFF9EC4, border: 0xFFFFFF, lines: [("BOBA BAR", 100, 0xFFFFFF, 0xD6317F)], lit: true)
        WK.panel(g, 2.4, 0.94, board, 3.06, 1.85, 4.7, yaw: .pi / 2)
        // fairy lights along the back wall
        let lc: [UInt32] = [0xFF7AC8, 0x7FF0D0, 0xFFE066, 0xB48CFF]
        for i in 0..<26 {
            let x = 3.4 + Float(i) * 0.43
            let y = 2.25 - 0.22 * sin(Float(i) * 0.5 + 0.8) - (i % 2 == 0 ? 0 : 0.09)
            WK.sph(g, 0.05, WK.glow(lc[i % lc.count]), x, y, 3.14, seg: 6, shadow: false)
        }
        WK.box(g, 11.3, 0.012, 0.012, WK.mat(0x6B4A32), 8.95, 2.2, 3.12, ch: 0, shadow: false)
        // pink fridge in the corner
        WK.box(g, 0.95, 1.75, 0.8, WK.mat(0x9FE8D2, shiny: true), 3.75, 0, 6.5, ch: 0.06)
        WK.box(g, 0.9, 0.03, 0.02, WK.mat(0x5FBFA5), 3.75, 0.95, 6.91, ch: 0.005)
        WK.box(g, 0.06, 0.5, 0.05, WK.mat(0xFFFFFF), 4.12, 1.05, 6.92, ch: 0.01)
        WK.box(g, 0.06, 0.4, 0.05, WK.mat(0xFFFFFF), 4.12, 0.35, 6.92, ch: 0.01)
        WK.sph(g, 0.1, WK.mat(0xFFE066), 3.4, 1.55, 6.92, seg: 6)   // magnet
        // cup + lid + straw station against the back wall (x 11..13.5)
        let tx: Float = 12.5, tz: Float = 3.55
        WK.box(g, 1.7, 0.08, 0.8, pinkL, tx, 0.82, tz, ch: 0.03)
        WK.box(g, 1.62, 0.8, 0.72, pink, tx, 0.02, tz, ch: 0.04)
        WK.box(g, 1.64, 0.05, 0.74, mint, tx, 0.42, tz, ch: 0.01, shadow: false)
        for (i, cx) in ([-0.55, -0.3, -0.05] as [Float]).enumerated() {
            for k in 0..<5 { WK.cone(g, 0.1, 0.075, 0.2, WK.mat(0xFFFFFF, alpha: 0.9), tx + cx, 0.9 + Float(k) * 0.07, tz - 0.12 + Float(i) * 0.02, seg: 12, shadow: false) }
        }
        WK.cyl(g, 0.12, 0.3, WK.mat(0xFFFFFF, alpha: 0.5), tx + 0.35, 0.9, tz - 0.1, seg: 14)
        for k in 0..<12 { WK.sph(g, 0.035, WK.mat(0x2B1A12, shiny: true), tx + 0.35 + cos(Float(k) * 1.7) * 0.06, 0.93 + Float(k % 3) * 0.05, tz - 0.1 + sin(Float(k) * 2.3) * 0.06, seg: 6, shadow: false) }
        WK.box(g, 0.3, 0.14, 0.2, WK.mat(0xFF5FB4), tx + 0.65, 0.9, tz + 0.12, ch: 0.02)
        for k in 0..<5 { WK.cyl(g, 0.012, 0.3, WK.mat([0xFF5FB4, 0x3FA7FF, 0xFFE066, 0x8CE35A, 0xB45CFF][k]), tx + 0.58 + Float(k) * 0.03, 1.04, tz + 0.1, seg: 4, shadow: false) }
        // plants
        for (px, pz) in [(14.35, 3.55), (3.5, 7.55), (14.35, 7.4)] as [(Float, Float)] {
            WK.cone(g, 0.2, 0.15, 0.32, WK.mat(0xFFFFFF), px, 0, pz, seg: 10)
            WK.sph(g, 0.34, WK.mat(0x4CC27A), px, 0.28, pz, sy: 1.25, seg: 8)
            WK.sph(g, 0.2, WK.mat(0x6FDC95), px + 0.12, 0.8, pz - 0.05, seg: 8)
        }
        // pearl jar + tip jar on the pickup counter (west end) and a little bell
        WK.cyl(g, 0.13, 0.28, WK.mat(0xFFFFFF, alpha: 0.55), 3.75, 1.07, 8.45, seg: 14)
        for k in 0..<9 { WK.sph(g, 0.035, WK.mat(0x2B1A12, shiny: true), 3.75 + cos(Float(k) * 1.9) * 0.07, 1.1 + Float(k % 3) * 0.06, 8.45 + sin(Float(k) * 2.1) * 0.07, seg: 6, shadow: false) }
        WK.cyl(g, 0.1, 0.03, WK.mat(0xFFD23F, shiny: true), 10.4, 1.07, 8.4, seg: 12)
        WK.sph(g, 0.08, WK.mat(0xFFD23F, shiny: true), 10.4, 1.1, 8.4, sy: 0.8, seg: 10)
        // a stack of mint rugs by the machines
        WK.box(g, 5.8, 0.012, 0.9, WK.mat(0x7FE0C0), 6.9, 0.02, 4.6, ch: 0.0, shadow: false)
        flattenInto(w, g)
    }

    // MARK: Party Room (x 3..14, z 9..19): balloons, streamers, disco

    private func buildParty(_ w: Wing) {
        let g = SCNNode()
        // dance floor (east side) + west wall sign
        let df = WK.decal(g, 4, 8, WingArt.danceFloor(4, 8), 13.0, 0.032, 14.0, yaw: 0)
        df.renderingOrder = 3
        let board = WingArt.sign("partyBoard", 640, 200, bg: 0x8A3DE0, border: 0xFFE066, lines: [("🎉 PARTY ROOM 🎈", 80, 0xFFFFFF, 0x4B1FA8)], lit: true)
        WK.panel(g, 3.4, 1.06, board, 3.06, 1.85, 14.6, yaw: .pi / 2)
        // bunting across the room along the pickup side
        WK.box(g, 0.14, 2.3, 0.14, WK.mat(0xB8BEC8, shiny: true), 14.55, 0, 9.35, ch: 0.02)
        WingArt.bunting(g, from: V3(3.0, 2.25, 9.35), to: V3(14.55, 2.3, 9.35), count: 22, sag: 0.35)
        // balloon bunches
        WingArt.balloons(g, x: 3.55, z: 9.7, seed: 1, tall: 1.1)
        WingArt.balloons(g, x: 3.5, z: 19.35, seed: 2, tall: 1.0)
        WingArt.balloons(g, x: 14.4, z: 18.8, seed: 3, tall: 1.05)
        WingArt.balloons(g, x: 3.5, z: 16.7, seed: 4, tall: 0.9)
        WingArt.balloons(g, x: 14.45, z: 9.9, seed: 5, tall: 0.95)
        // speakers by the west wall
        for sz in [10.9, 18.2] as [Float] {
            WK.box(g, 0.55, 1.2, 0.55, WK.mat(0x2E3140), 3.55, 0, sz, ch: 0.05)
            WK.cyl(g, 0.17, 0.05, WK.mat(0x9AA3AE, shiny: true), 3.84, 0.35, sz, seg: 14, shadow: false).eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            WK.cyl(g, 0.11, 0.05, WK.mat(0x9AA3AE, shiny: true), 3.84, 0.85, sz, seg: 12, shadow: false).eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            WK.box(g, 0.1, 0.06, 0.2, WK.glow(0xFF5FB4), 3.82, 1.05, sz, ch: 0.01, shadow: false)
        }
        // DJ booth in the south-east corner
        let bx: Float = 12.4, bz: Float = 19.1
        WK.box(g, 2.6, 0.95, 0.8, WK.mat(0x2A1E4A), bx, 0, bz, ch: 0.05)
        WK.box(g, 2.64, 0.06, 0.84, WK.mat(0x8A3DE0, shiny: true), bx, 0.95, bz, ch: 0.02)
        WK.box(g, 2.5, 0.05, 0.06, WK.glow(0xFF5FB4), bx, 0.62, bz - 0.41, ch: 0.01, shadow: false)
        WK.box(g, 2.5, 0.05, 0.06, WK.glow(0x6FE0FF), bx, 0.28, bz - 0.41, ch: 0.01, shadow: false)
        for tx in [-0.55, 0.55] as [Float] {
            WK.cyl(g, 0.3, 0.03, WK.mat(0x1B1B20), bx + tx, 1.01, bz, seg: 20)
            WK.cyl(g, 0.1, 0.035, WK.mat(0xFF5FB4), bx + tx, 1.04, bz, seg: 12, shadow: false)
        }
        WK.box(g, 0.5, 0.05, 0.3, WK.mat(0x4A4E5A), bx, 1.01, bz + 0.05, ch: 0.01)
        WK.box(g, 0.5, 0.3, 0.03, WK.glow(0x6FE0FF), bx, 1.06, bz - 0.12, ch: 0.01, rx: -0.3, shadow: false)
        for sx in [bx - 1.6, bx + 1.6] as [Float] {
            WK.box(g, 0.5, 1.3, 0.5, WK.mat(0x2E3140), sx, 0, bz, ch: 0.05)
            WK.cyl(g, 0.16, 0.05, WK.mat(0x9AA3AE, shiny: true), sx, 0.35, bz - 0.26, seg: 14, shadow: false).eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            WK.cyl(g, 0.1, 0.05, WK.mat(0x9AA3AE, shiny: true), sx, 0.9, bz - 0.26, seg: 12, shadow: false).eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        }
        // cake on a stand (east wall, between the doorways)
        let cx: Float = 14.3, cz: Float = 14.5
        WK.cyl(g, 0.34, 0.06, WK.mat(0xFFFFFF), cx, 0.78, cz, seg: 16)
        WK.cyl(g, 0.06, 0.78, WK.mat(0xD9DDE3), cx, 0, cz, seg: 8)
        WK.cyl(g, 0.3, 0.16, WK.mat(0xFFB8D9), cx, 0.84, cz, seg: 16)
        WK.cyl(g, 0.2, 0.13, WK.mat(0xFFF1F6), cx, 1.0, cz, seg: 16)
        for k in 0..<3 { WK.cyl(g, 0.012, 0.1, WK.mat(0xFFE066), cx + Float(k - 1) * 0.07, 1.13, cz, seg: 4, shadow: false); WK.sph(g, 0.02, WK.glow(0xFF9A3C), cx + Float(k - 1) * 0.07, 1.23, cz, seg: 4, shadow: false) }
        flattenInto(w, g)

        // animated: disco ball + orbiting light dots (only while open)
        let ball = SCNNode()
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = WingArt.discoTexture()
        m.emission.contents = WingArt.discoTexture()
        m.emission.intensity = 0.8
        m.metalness.contents = NSNumber(value: 1.0)
        m.roughness.contents = NSNumber(value: 0.12)
        let sph = SCNNode(geometry: SCNSphere(radius: 0.46))
        (sph.geometry as? SCNSphere)?.segmentCount = 14
        sph.geometry?.materials = [m]
        sph.castsShadow = false
        ball.addChildNode(sph)
        ball.position = SCNVector3(12.8, 2.35, 14.0)
        let string = SCNNode(geometry: WK.boxGeo(0.02, 3.2, 0.02, 0, WK.mat(0xB8BEC8)))
        string.position = SCNVector3(12.8, 2.35 + 0.46 + 1.6, 14.0)
        string.castsShadow = false
        w.lights.addChildNode(string)
        w.lights.addChildNode(ball)
        disco = ball
        let dc: [UInt32] = [0xFF5FB4, 0x6FE0FF, 0xFFE066, 0xA8F070]
        for i in 0..<8 {
            let n = SCNNode(geometry: WK.planeGeo(1.5, 1.5, WingArt.dotMat(dc[i % dc.count])))
            n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            n.position = SCNVector3(12.8, 0.045, 14.0)
            n.castsShadow = false
            n.renderingOrder = 4
            w.lights.addChildNode(n)
            dots.append(n)
        }
    }

    // MARK: Construction walls (closed state)

    private func plywood(_ g: SCNNode, cx: Float, cz: Float, alongZ: Bool, len: Float, bursts: inout [V3]) {
        let ply = WK.mat(0xD9B27C), plyDark = WK.mat(0xB68A55), nail = WK.mat(0x6E7580), brace = WK.mat(0xC98B52)
        let h: Float = 1.75, t: Float = 0.16
        bursts.append(V3(cx, 1.0, cz))
        if alongZ {
            WK.box(g, CGFloat(t), CGFloat(h), CGFloat(len), ply, cx, 0, cz, ch: 0.02)
            for k in 0..<3 { WK.box(g, CGFloat(t + 0.02), CGFloat(h - 0.04), 0.025, plyDark, cx, 0.02, cz - len / 2 + len * Float(k + 1) / 4, ch: 0.004, shadow: false) }
            // diagonal 2x4 brace on the camera side
            let dl = sqrt(len * len + h * h) - 0.2
            let ang = atan2(h - 0.3, len - 0.2)
            WK.box(g, 0.08, 0.16, CGFloat(dl), brace, cx + t / 2 + 0.04, 0.8, cz, ch: 0.01, rx: -ang)
            for k in 0..<4 { WK.sph(g, 0.035, nail, cx + t / 2 + 0.01, 0.2 + Float(k) * 0.45, cz - len / 2 + 0.2 + Float(k % 2) * (len - 0.4), seg: 5, shadow: false) }
        } else {
            WK.box(g, CGFloat(len), CGFloat(h), CGFloat(t), ply, cx, 0, cz, ch: 0.02)
            for k in 0..<3 { WK.box(g, 0.025, CGFloat(h - 0.04), CGFloat(t + 0.02), plyDark, cx - len / 2 + len * Float(k + 1) / 4, 0.02, cz, ch: 0.004, shadow: false) }
            let dl = sqrt(len * len + h * h) - 0.2
            let ang = atan2(h - 0.3, len - 0.2)
            WK.box(g, CGFloat(dl), 0.16, 0.08, brace, cx, 0.8, cz + t / 2 + 0.04, ch: 0.01, rz: ang)
            for k in 0..<4 { WK.sph(g, 0.035, nail, cx - len / 2 + 0.2 + Float(k % 2) * (len - 0.4), 0.2 + Float(k) * 0.45, cz + t / 2 + 0.01, seg: 5, shadow: false) }
        }
    }

    /// Caution tape strip; `facing` = +x (alongZ) or +z. Tilted in its own plane.
    private func tape(_ g: SCNNode, cx: Float, y: Float, cz: Float, alongZ: Bool, len: Float, tilt: Float) {
        let p = SCNNode(geometry: WK.planeGeo(CGFloat(len + 0.5), 0.2, WingArt.tapeMat()))
        p.position = SCNVector3(cx + (alongZ ? 0.115 : 0), y, cz + (alongZ ? 0 : 0.115))
        p.eulerAngles = SCNVector3(0, alongZ ? Float.pi / 2 : 0, tilt)
        p.castsShadow = false
        g.addChildNode(p)
    }

    private func buildClosed(_ w: Wing) -> SCNNode {
        let g = SCNNode()
        var bursts: [V3] = []
        let post = WK.mat(0x6B4A32)
        switch w.u {
        case .partyRoom:
            plywood(g, cx: 15.5, cz: 12.0, alongZ: true, len: 2.0, bursts: &bursts)
            plywood(g, cx: 15.5, cz: 17.0, alongZ: true, len: 2.0, bursts: &bursts)
            plywood(g, cx: 9.0, cz: 20.5, alongZ: false, len: 2.0, bursts: &bursts)
            tape(g, cx: 15.5, y: 1.15, cz: 12.0, alongZ: true, len: 2.0, tilt: 0.35)
            tape(g, cx: 15.5, y: 0.8, cz: 12.0, alongZ: true, len: 2.0, tilt: -0.35)
            tape(g, cx: 15.5, y: 1.15, cz: 17.0, alongZ: true, len: 2.0, tilt: -0.35)
            tape(g, cx: 15.5, y: 0.8, cz: 17.0, alongZ: true, len: 2.0, tilt: 0.35)
            tape(g, cx: 9.0, y: 1.15, cz: 20.5, alongZ: false, len: 2.0, tilt: 0.35)
            tape(g, cx: 9.0, y: 0.8, cz: 20.5, alongZ: false, len: 2.0, tilt: -0.35)
            // big sign between the two doorways
            let m = WingArt.sign("comingParty", 768, 280, bg: 0xFFC21A, border: 0x1E1B22,
                                 lines: [("🚧 COMING SOON 🚧", 62, 0x1E1B22, 0xFFE9A0), ("PARTY ROOM · $\(Tune.partyRoomCost)", 76, 0x7A1FD0, 0xFFFFFF)])
            WK.box(g, 0.1, 1.55, 0.12, post, 15.5, 0.85, 13.3, ch: 0.01)
            WK.box(g, 0.1, 1.55, 0.12, post, 15.5, 0.85, 15.7, ch: 0.01)
            WK.box(g, 0.1, 1.2, 3.4, WK.mat(0x2A2430), 15.55, 1.45, 14.5, ch: 0.04)
            WK.panel(g, 3.25, 1.05, m, 15.62, 2.05, 14.5, yaw: .pi / 2)
            // small plaque on the street door
            let pm = WingArt.sign("comingDoor", 384, 160, bg: 0xFFC21A, border: 0x1E1B22, lines: [("COMING SOON", 56, 0x1E1B22, 0xFFE9A0), ("🎉 PARTY ROOM", 40, 0x7A1FD0, 0xFFFFFF)])
            WK.panel(g, 1.2, 0.5, pm, 9.0, 1.45, 20.68)
            // props
            WingArt.cone(g, x: 15.85, z: 10.3)
            WingArt.cone(g, x: 15.85, z: 13.6)
            WingArt.cone(g, x: 15.85, z: 15.4)
            WingArt.cone(g, x: 15.85, z: 18.5)
            WingArt.cone(g, x: 7.4, z: 19.35)
            WingArt.cone(g, x: 10.7, z: 19.35)
            WingArt.paintBucket(g, x: 14.9, z: 19.4, color: 0xB45CFF)
            WingArt.paintBucket(g, x: 15.05, z: 19.7, color: 0xFF5FB4)
            WingArt.sawhorse(g, x: 15.95, z: 9.5, ry: 1.2)
            // dusty shade over the floor
            let shade = SCNNode(geometry: WK.planeGeo(12, 11, WK.glow(0x1E1030, alpha: 0.38)))
            shade.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            shade.position = SCNVector3(9, 0.05, 14.5)
            shade.castsShadow = false
            shade.renderingOrder = 6
            g.addChildNode(shade)
        case .bobaBar:
            plywood(g, cx: 15.5, cz: 6.0, alongZ: true, len: 2.0, bursts: &bursts)
            tape(g, cx: 15.5, y: 1.15, cz: 6.0, alongZ: true, len: 2.0, tilt: 0.35)
            tape(g, cx: 15.5, y: 0.8, cz: 6.0, alongZ: true, len: 2.0, tilt: -0.35)
            let m = WingArt.sign("comingBoba", 768, 280, bg: 0xFFC21A, border: 0x1E1B22,
                                 lines: [("🚧 COMING SOON 🚧", 62, 0x1E1B22, 0xFFE9A0), ("BOBA BAR · $\(Tune.bobaBarCost)", 76, 0xD6317F, 0xFFFFFF)])
            WK.box(g, 0.1, 1.3, 0.12, post, 15.5, 0.8, 4.6, ch: 0.01)
            WK.box(g, 0.1, 1.3, 0.12, post, 15.5, 0.8, 7.4, ch: 0.01)
            WK.box(g, 0.1, 1.2, 3.4, WK.mat(0x2A2430), 15.55, 1.35, 6.0, ch: 0.04)
            WK.panel(g, 3.25, 1.05, m, 15.62, 1.95, 6.0, yaw: .pi / 2)
            WingArt.cone(g, x: 15.85, z: 4.1)
            WingArt.cone(g, x: 15.85, z: 7.9)
            WingArt.paintBucket(g, x: 15.9, z: 3.5, color: 0xFF9EC4)
            WingArt.paintBucket(g, x: 15.95, z: 3.8, color: 0x7FE0C0)
            WingArt.sawhorse(g, x: 16.1, z: 8.6, ry: 0.3)
            let shade = SCNNode(geometry: WK.planeGeo(12, 6, WK.glow(0x1E1030, alpha: 0.38)))
            shade.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            shade.position = SCNVector3(9, 0.05, 6.0)
            shade.castsShadow = false
            shade.renderingOrder = 6
            g.addChildNode(shade)
        default: break
        }
        w.bursts = bursts
        let f = WK.flatten(g)
        f.castsShadow = true
        return f
    }

    // MARK: Update

    private func ease(_ t: Float) -> Float { 1 - (1 - t) * (1 - t) * (1 - t) }

    func update(_ s: WorldSnapshot, time: Float, dt: Float, fx: FXKit) {
        for w in wings {
            let open = s.global.isUnlocked(w.u)
            if w.state == -1 {
                w.state = open ? 1 : 0
                w.anim = open ? 1 : 0
                w.closed.isHidden = open
                w.lights.isHidden = !open
            } else if open && w.state == 0 {
                w.state = 1
                w.anim = 0.0001
                w.closed.isHidden = false
                w.lights.isHidden = false
                for p in w.bursts {
                    fx.burst(.bigDust, at: p)
                    fx.burst(.confetti, at: V3(p.x, p.y + 0.4, p.z))
                }
            } else if !open && w.state == 1 {
                // new game: walls are back
                w.state = 0
                w.anim = 0
                w.closed.isHidden = false
                w.closed.opacity = 1
                w.closed.scale = SCNVector3(1, 1, 1)
                w.lights.isHidden = true
            }
            if w.state == 1 && w.anim < 1 {
                w.anim = min(1, w.anim + dt / 0.75)
                let e = ease(w.anim)
                w.closed.opacity = CGFloat(1 - e)
                if w.anim >= 1 { w.closed.isHidden = true }
            }
            let target: Float = w.state == 1 ? 0.45 + 0.55 * ease(w.anim) : 0.45
            let o = CGFloat(target)
            if abs(w.decor.opacity - o) > 0.004 { w.decor.opacity = o }
        }
        if let d = disco, !d.isHidden {
            d.eulerAngles.y = time * 0.9
            d.position.y = 2.35 + 0.04 * sin(time * 2)
            for (i, n) in dots.enumerated() {
                let a = time * 0.55 + Float(i) * 0.785
                let rx: Float = 1.5 + 0.35 * sin(time * 0.7 + Float(i))
                let rz: Float = 3.6 + 0.4 * sin(time * 0.5 + Float(i) * 1.3)
                n.position = SCNVector3(12.8 + cos(a) * rx, 0.045, 14.0 + sin(a * 1.1) * rz)
                n.opacity = CGFloat(0.55 + 0.45 * sin(time * 3 + Float(i) * 1.7))
            }
        }
        if let n = bobaNeon, !n.isHidden { n.opacity = CGFloat(0.9 + 0.1 * sin(time * 2.4)) }
    }
}
