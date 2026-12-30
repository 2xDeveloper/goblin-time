import Foundation
import SceneKit
import UIKit

// The static restaurant: ground, floors, walls, counters, entrances, signs, street, cars, trees.
// Everything static is flattened into a few nodes. Surfaces are physically based with generated textures (WorldTex):
// tile/wood/terrazzo floors on seamless world-UV meshes, brick outside, wainscot + plaster inside, marble counters.
// Level-dependent unlockable stuff lives in WorldStations; the west wing's decor + the construction walls in WorldWing.

final class WorldEnv {
    let root = SCNNode()
    /// Flickers during GOBLIN TIME.
    private(set) var neonNode = SCNNode()
    private let level: Level

    static let carColors: [UInt32] = [0xD8333C, 0x2F86E0, 0xF2B632, 0x3FB868, 0xF07A1A, 0x9B5BC9, 0xEDEDED, 0x24A99C]

    /// Which finish a floor cell / the inside of a wall uses.
    enum Area: Int { case kitchen = 0, dining, room1, room2, boba, party }

    init(level: Level) {
        self.level = level
        root.name = "env"
        buildGround()
        buildFloors()
        buildWalls()
        buildCounter()
        buildEntrance()
        buildSign()
        buildPartySign()
        buildStreet()
        buildDecor()
    }

    private func add(_ g: SCNNode, flatten: Bool = true, shadow: Bool = true) {
        g.castsShadow = shadow
        if flatten {
            let f = WK.flatten(g)
            f.castsShadow = shadow
            root.addChildNode(f)
        } else {
            root.addChildNode(g)
        }
    }

    func areaOf(_ g: GridPos) -> Area {
        if g.x <= 14 && g.z <= 8 { return .boba }
        if g.x <= 14 { return .party }
        switch level.zone(g) {
        case .kitchen: return .kitchen
        case .room: return g.z < 14 ? .room1 : .room2
        default: return .dining
        }
    }

    // MARK: Materials per area

    static func lowerWall(_ a: Area, h: Float) -> SCNMaterial {
        switch a {
        case .kitchen: return WT.subway(0xE6E2DA, sy: h)
        case .dining: return WT.beadboard(0xA8352C)
        case .room1: return WT.beadboard(0x8FA7CF)
        case .room2: return WT.beadboard(0xAA95D8)
        case .boba: return WT.subway(0xBFEBDC, sy: h)
        case .party: return WT.beadboard(0xB79BEA)
        }
    }

    static func upperWall(_ a: Area, h: Float) -> SCNMaterial {
        switch a {
        case .kitchen, .dining: return WT.plaster(0xF1DCBF, sy: h)
        case .room1: return WT.plaster(0xE6EDF8, sy: h)
        case .room2: return WT.plaster(0xEFE7FB, sy: h)
        case .boba: return WT.plaster(0xFFDDE9, sy: h)
        case .party: return WT.plaster(0xEEE4FF, sy: h)
        }
    }

    static func trim(_ a: Area) -> SCNMaterial {
        switch a {
        case .kitchen, .dining: return WT.plain(0xC72F2B, rough: 0.38)
        case .room1: return WT.plain(0x3D6FB6, rough: 0.38)
        case .room2: return WT.plain(0x7A4FC2, rough: 0.38)
        case .boba: return WT.plain(0x4FC8A8, rough: 0.38)
        case .party: return WT.plain(0xEF5AA8, rough: 0.38)
        }
    }

    // MARK: Ground and roads

    private func buildGround() {
        let plane = SCNNode(geometry: WT.rectGeometry(-61, -68, 99, 92, y: 0, meters: 4, material: WT.grass(scale: 1)))
        plane.castsShadow = false
        root.addChildNode(plane)
    }

    private func flat(_ g: SCNNode, _ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, y: Float, meters: Float, _ m: SCNMaterial) {
        let n = SCNNode(geometry: WT.rectGeometry(x0, z0, x1, z1, y: y, meters: meters, material: m))
        n.castsShadow = false
        g.addChildNode(n)
    }

    private func buildStreet() {
        let g = SCNNode()
        let asphalt = WT.asphalt(sx: 1, sy: 1)
        let walk = WT.concrete(sx: 1, sy: 1)
        let curb = WT.plain(0xBDB7AE, rough: 0.85)
        let laneX = level.laneX
        // street + drive-thru lane
        flat(g, -51, 23, 89, 31.5, y: 0.012, meters: 4, asphalt)
        flat(g, laneX - 1.55, -8, laneX + 1.55, 23, y: 0.014, meters: 4, asphalt)
        // sidewalk (leaves a gap for the lane) + curbs
        flat(g, -40, 21, laneX - 1.55, 23, y: 0.03, meters: 2, walk)
        flat(g, laneX + 1.55, 21, 78, 23, y: 0.03, meters: 2, walk)
        WK.box(g, 75, 0.06, 0.16, curb, -2.5, 0, 23.0, ch: 0.02, shadow: false)
        WK.box(g, 40, 0.06, 0.16, curb, 58, 0, 23.0, ch: 0.02, shadow: false)
        // path from the party room door to the sidewalk
        flat(g, 7.9, 20.5, 10.1, 21.0, y: 0.028, meters: 2, walk)
        // street dashes
        let yellow = WT.plain(0xF2C23A, rough: 0.7), white = WT.plain(0xEDEDE8, rough: 0.7)
        var x: Float = -26
        while x < 70 {
            if x < laneX - 3 || x > laneX + 3 { WK.box(g, 1.6, 0.006, 0.16, yellow, x, 0.012, 27.2, ch: 0, shadow: false) }
            x += 3.2
        }
        // lane edges + arrows
        var z: Float = -6
        while z < 22 {
            WK.box(g, 0.1, 0.006, 1.2, white, laneX - 1.3, 0.014, z, ch: 0, shadow: false)
            WK.box(g, 0.1, 0.006, 1.2, white, laneX + 1.3, 0.014, z, ch: 0, shadow: false)
            z += 2.4
        }
        let arrowPath = UIBezierPath()
        arrowPath.move(to: CGPoint(x: -0.14, y: -0.9)); arrowPath.addLine(to: CGPoint(x: 0.14, y: -0.9))
        arrowPath.addLine(to: CGPoint(x: 0.14, y: 0.1)); arrowPath.addLine(to: CGPoint(x: 0.5, y: 0.1))
        arrowPath.addLine(to: CGPoint(x: 0, y: 0.95)); arrowPath.addLine(to: CGPoint(x: -0.5, y: 0.1))
        arrowPath.addLine(to: CGPoint(x: -0.14, y: 0.1)); arrowPath.close()
        let arrowGeo = SCNShape(path: arrowPath, extrusionDepth: 0.01)
        arrowGeo.materials = [WT.plain(0xF7DA5A, rough: 0.7)]
        for az in [1.0, 7.5, 13.5, 19.5] as [Float] {
            let a = SCNNode(geometry: arrowGeo)
            a.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            a.position = SCNVector3(laneX, 0.02, az)
            a.castsShadow = false
            g.addChildNode(a)
        }
        // street lamps along the sidewalk (warm bulbs)
        for lx in [3.0, 17.0, 46.0] as [Float] { WorldEnv.streetLamp(g, lx, 22.75) }
        add(g, shadow: false)

        // parked cars on the street
        let cars = SCNNode()
        let parked: [(Float, Int)] = [(-3.5, 1), (4.0, 0), (12.5, 3), (19.0, 5), (31.0, 4), (44.0, 6)]
        for (px, ci) in parked {
            let c = WorldEnv.makeCar(color: ci)
            c.position = SCNVector3(px, 0, 24.3)
            c.eulerAngles.y = ci % 2 == 0 ? .pi / 2 : -.pi / 2
            cars.addChildNode(c)
        }
        add(cars)
        // trees along the north, the east and the west; hedges along the sidewalk
        let trees = SCNNode()
        let spots: [(Float, Float, Float)] = [(0.8, 0.8, 1.0), (6.0, 0.6, 0.85), (12.5, 1.0, 1.1), (18.5, 0.7, 0.9), (25.0, 0.9, 1.05), (31.5, 0.7, 1.0),
                                              (40.8, 2.5, 1.1), (40.6, 9.5, 0.9), (41.0, 16.0, 1.0), (-3.5, 6, 1.2), (-3.2, 15, 1.0), (-1.2, 1.5, 0.9),
                                              (6, 33.5, 1.1), (21, 33.2, 1.0), (40, 34, 1.2)]
        for (tx, tz, s) in spots where s > 0 { WorldEnv.tree(trees, tx, tz, s) }
        for (hx, hz, hl) in [(-1.2, 12.0, 6.0), (39.6, 6.0, 5.0), (39.6, 13.0, 5.0)] as [(Float, Float, Float)] {
            WorldEnv.hedge(trees, hx, hz, hl)
        }
        add(trees)
    }

    static func tree(_ p: SCNNode, _ x: Float, _ z: Float, _ s: Float) {
        let trunk = WT.wood(0x6B4A2E, rough: 0.8)
        let leaf = WT.foliage(0x4C9E46), leaf2 = WT.foliage(0x63B654)
        WK.cyl(p, CGFloat(0.15 * s), CGFloat(1.1 * s), trunk, x, 0, z, seg: 10)
        WK.sph(p, CGFloat(0.9 * s), leaf, x, 0.75 * s, z, sy: 0.92, seg: 16)
        WK.sph(p, CGFloat(0.62 * s), leaf2, x + 0.38 * s, 1.55 * s, z - 0.22 * s, seg: 14)
        WK.sph(p, CGFloat(0.5 * s), leaf2, x - 0.42 * s, 1.38 * s, z + 0.28 * s, seg: 14)
        WK.sph(p, CGFloat(0.42 * s), leaf, x + 0.1 * s, 1.95 * s, z + 0.1 * s, seg: 12)
    }

    static func hedge(_ p: SCNNode, _ x: Float, _ z: Float, _ len: Float) {
        let leaf = WT.foliage(0x4F9F4A)
        var t: Float = -len / 2
        var k = 0
        while t <= len / 2 {
            WK.sph(p, CGFloat(0.42 + 0.06 * Float(k % 3)), leaf, x, 0, z + t, sy: 0.85, seg: 12)
            t += 0.62; k += 1
        }
    }

    static func streetLamp(_ g: SCNNode, _ x: Float, _ z: Float) {
        let pole = WT.plain(0x2E3238, rough: 0.4, metal: 0.7)
        WK.cyl(g, 0.07, 3.0, pole, x, 0, z, seg: 10)
        WK.cyl(g, 0.14, 0.12, pole, x, 0, z, seg: 12)
        WK.box(g, 0.08, 0.08, 0.7, pole, x, 2.95, z - 0.3, ch: 0.02)
        WK.cone(g, 0.06, 0.2, 0.18, pole, x, 2.8, z - 0.62, seg: 14)
        WK.sph(g, 0.08, WT.neon(0xFFE2A6, power: 2.6), x, 2.74, z - 0.62, seg: 10, shadow: false)
    }

    // MARK: Cars (also used by the dynamic car view). Front of the car faces +z.

    static func makeCar(color: Int) -> SCNNode {
        let n = SCNNode()
        let hex = carColors[((color % carColors.count) + carColors.count) % carColors.count]
        let body = WT.plain(hex, rough: 0.26, metal: 0.25)
        let glass = WT.plain(0x1C2B38, rough: 0.06, metal: 0.4)
        let dark = WT.plain(0x202126, rough: 0.85)
        let rim = WT.plain(0xD9DDE3, rough: 0.25, metal: 1)
        let chrome = WT.plain(0xC9CDD3, rough: 0.2, metal: 1)
        WK.box(n, 1.56, 0.52, 3.04, body, 0, 0.24, 0, ch: 0.2)
        WK.box(n, 1.38, 0.5, 1.56, glass, 0, 0.68, -0.18, ch: 0.16)
        WK.box(n, 1.42, 0.08, 1.5, body, 0, 1.15, -0.2, ch: 0.04)
        WK.box(n, 1.6, 0.16, 0.16, chrome, 0, 0.2, 1.5, ch: 0.06)
        WK.box(n, 1.6, 0.16, 0.16, dark, 0, 0.2, -1.5, ch: 0.06)
        WK.box(n, 0.32, 0.13, 0.06, WT.neon(0xFFF3C8, power: 2.0), 0.52, 0.52, 1.5, ch: 0.03)
        WK.box(n, 0.32, 0.13, 0.06, WT.neon(0xFFF3C8, power: 2.0), -0.52, 0.52, 1.5, ch: 0.03)
        WK.box(n, 0.32, 0.11, 0.06, WT.neon(0xFF3030, power: 1.4), 0.52, 0.52, -1.5, ch: 0.03)
        WK.box(n, 0.32, 0.11, 0.06, WT.neon(0xFF3030, power: 1.4), -0.52, 0.52, -1.5, ch: 0.03)
        for sx in [-1.0, 1.0] as [Float] {
            for sz in [-0.95, 0.95] as [Float] {
                let w = WK.cyl(n, 0.31, 0.24, dark, sx * 0.76, 0, sz, seg: 18)
                w.position.y = 0.31
                w.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
                let h = WK.cyl(n, 0.17, 0.26, rim, sx * 0.76, 0, sz, seg: 12)
                h.position.y = 0.31
                h.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            }
        }
        return n
    }

    // MARK: Floors

    private func buildFloors() {
        let g = SCNNode()
        var groups: [Int: [GridPos]] = [:]
        for z in 3...20 {
            for x in 3..<34 {
                let gp = GridPos(x, z)
                if level.type(gp) == .wall { continue }
                groups[areaOf(gp).rawValue, default: []].append(gp)
            }
        }
        for (k, cells) in groups {
            guard let a = Area(rawValue: k) else { continue }
            let m: SCNMaterial
            var meters: Float = 2
            switch a {
            case .kitchen: m = WT.kitchenFloor()
            case .dining: m = WT.woodFloor()
            case .room1: m = WT.carpet(0x6F86AE); meters = 1
            case .room2: m = WT.carpet(0x8571B0); meters = 1
            case .boba: m = WT.terrazzoFloor()
            case .party: m = WT.partyFloor()
            }
            if let geo = WT.floorGeometry(cells, y: 0.02, meters: meters, material: m) {
                let n = SCNNode(geometry: geo)
                n.castsShadow = false
                g.addChildNode(n)
            }
        }
        // coir doormats
        let mat = WK.imgMat("doormatWelcome", lit: true) { WorldArt.doormat("WELCOME", base: 0x8A5A32, ink: 0x3B2210) }
        WK.decal(g, 2.0, 1.0, mat, 26.0, 0.031, 19.55, yaw: 0)
        let pmat = WK.imgMat("doormatParty", lit: true) { WorldArt.doormat("PARTY!", base: 0x6A3FA8, ink: 0xFFE07A) }
        WK.decal(g, 2.0, 1.0, pmat, 9.0, 0.031, 19.55, yaw: 0)
        add(g, shadow: false)
    }

    // MARK: Walls

    private func buildWalls() {
        let g = SCNNode()
        let brickLow = WT.brick(sy: 0.8), brickTallLow = WT.brick(sy: 1.25), brickTallHigh = WT.brick(sy: 1.15)
        let cap = WT.wood(0x7A4B2A, rough: 0.42)
        let base = WT.plain(0x3B2A21, rough: 0.5)
        var geoCache: [String: SCNGeometry] = [:]
        func box(_ h: CGFloat, _ mats: [SCNMaterial]) -> SCNGeometry {
            var key = "\(h)"
            for m in mats { key += "/\(ObjectIdentifier(m).hashValue)" }
            if let gg = geoCache[key] { return gg }
            let b = SCNBox(width: 1, height: h, length: 1, chamferRadius: 0)
            b.materials = mats
            geoCache[key] = b
            return b
        }
        func put(_ geo: SCNGeometry, _ x: Float, _ y: Float, _ z: Float) {
            let n = SCNNode(geometry: geo)
            n.position = SCNVector3(x, y, z)
            g.addChildNode(n)
        }
        for z in 0..<level.height {
            for x in 0..<level.width where level.type(GridPos(x, z)) == .wall {
                let fx = Float(x) + 0.5, fz = Float(z) + 0.5
                let tall = z == 2 || x == 2
                let own = areaOf(GridPos(x, z))
                // each side shows brick outside, or the finish of the room it faces inside
                func face(_ dx: Int, _ dz: Int, upper: Bool) -> SCNMaterial {
                    let nb = GridPos(x + dx, z + dz)
                    let t = level.type(nb)
                    if !level.inBounds(nb) || t == .outside || t == .lane {
                        return tall ? (upper ? brickTallHigh : brickTallLow) : brickLow
                    }
                    let a = t == .wall ? own : areaOf(nb)
                    return upper ? WorldEnv.upperWall(a, h: 1.15) : WorldEnv.lowerWall(a, h: tall ? 1.25 : 0.8)
                }
                WK.box(g, 1.025, 0.09, 1.025, base, fx, 0, fz, ch: 0.008)
                // SCNBox material order: front (+z), right (+x), back (-z), left (-x), top, bottom
                if tall {
                    let lower = [face(0, 1, upper: false), face(1, 0, upper: false), face(0, -1, upper: false), face(-1, 0, upper: false), cap, cap]
                    let upper = [face(0, 1, upper: true), face(1, 0, upper: true), face(0, -1, upper: true), face(-1, 0, upper: true), cap, cap]
                    put(box(1.25, lower), fx, 0.625, fz)
                    put(box(1.15, upper), fx, 1.25 + 0.575, fz)
                    let inner = z == 2 ? areaOf(GridPos(x, 3)) : areaOf(GridPos(3, z))
                    WK.box(g, 1.03, 0.07, 1.03, WorldEnv.trim(inner), fx, 1.2, fz, ch: 0.012)
                    WK.box(g, 1.05, 0.06, 1.05, cap, fx, 1.27, fz, ch: 0.012)
                    WK.box(g, 1.07, 0.1, 1.07, cap, fx, 2.38, fz, ch: 0.02)
                } else {
                    let lower = [face(0, 1, upper: false), face(1, 0, upper: false), face(0, -1, upper: false), face(-1, 0, upper: false), cap, cap]
                    put(box(0.8, lower), fx, 0.4, fz)
                    WK.box(g, 1.07, 0.075, 1.07, cap, fx, 0.8, fz, ch: 0.02)
                }
            }
        }
        add(g)
    }

    /// A shop counter along z = 8.5: painted beadboard front, dark kick plate, brass stripe, polished stone top.
    private func counterBar(_ g: SCNNode, cx: Float, width w: CGFloat, front: SCNMaterial, top: SCNMaterial, accent: SCNMaterial) {
        WK.box(g, w, 0.86, 0.96, front, cx, 0.1, 8.5, ch: 0.02)
        WK.box(g, w + 0.02, 0.12, 0.98, WT.plain(0x2B2A30, rough: 0.5), cx, 0, 8.5, ch: 0.01)
        WK.box(g, w + 0.03, 0.045, 0.99, accent, cx, 0.66, 8.5, ch: 0.01)
        WK.box(g, w + 0.16, 0.08, 1.14, top, cx, 0.96, 8.5, ch: 0.03)
    }

    private func buildCounter() {
        let g = SCNNode()
        let brass = WT.plain(0xD9A441, rough: 0.28, metal: 1)
        counterBar(g, cx: 24, width: 12, front: WT.beadboard(0xB0372E, sx: 12, sy: 1), top: WT.marble(sx: 6.08, sy: 0.57), accent: brass)
        counterBar(g, cx: 7.5, width: 9, front: WT.beadboard(0xF29DBE, sx: 9, sy: 1), top: WT.marble(sx: 4.58, sy: 0.57, hex: 0xE6D8DC),
                   accent: WT.plain(0x5FD3B4, rough: 0.35))
        add(g)
    }

    // MARK: Entrances and signs

    private func door(_ g: SCNNode, at cx: Float, z: Float = 20.5, accent: UInt32) {
        let frame = WT.plain(0x2E2B2E, rough: 0.35, metal: 0.7)
        let paint = WT.plain(accent, rough: 0.4)
        let glass = WT.glass()
        let brass = WT.plain(0xD9A441, rough: 0.3, metal: 1)
        // jambs + header
        WK.box(g, 0.16, 2.3, 0.3, paint, cx - 1.06, 0, z, ch: 0.03)
        WK.box(g, 0.16, 2.3, 0.3, paint, cx + 1.06, 0, z, ch: 0.03)
        WK.box(g, 2.3, 0.16, 0.32, paint, cx, 2.22, z, ch: 0.03)
        WK.box(g, 2.0, 0.04, 0.34, frame, cx, 2.2, z, ch: 0.01)
        // two glass doors swung open into the shop
        for side in [-1.0, 1.0] as [Float] {
            let leaf = SCNNode()
            leaf.position = SCNVector3(cx + side * 0.94, 0, z)
            leaf.eulerAngles.y = side < 0 ? 1.05 : -1.05
            let dx = -side * 0.46
            WK.box(leaf, 0.92, 2.05, 0.05, frame, dx, 0.04, 0, ch: 0.012)
            WK.box(leaf, 0.78, 1.82, 0.06, glass, dx, 0.16, 0, ch: 0.004, shadow: false)
            WK.box(leaf, 0.06, 0.5, 0.09, brass, -side * 0.84, 0.85, 0, ch: 0.02, shadow: false)
            g.addChildNode(leaf)
        }
    }

    private func buildEntrance() {
        let g = SCNNode()
        door(g, at: 26.0, accent: 0xB0372E)
        door(g, at: 9.0, accent: 0x7A3FD0)
        // OPEN neon over the main door
        let openMat = WK.imgMat("openNeon", lit: false) {
            WorldArt.render(CGSize(width: 160, height: 64), scale: 2) { cg in
                let r = CGRect(x: 3, y: 3, width: 154, height: 58)
                WK.ui(0x1A1418).setFill(); UIBezierPath(roundedRect: r, cornerRadius: 12).fill()
                WK.ui(0xFF4D6D).setStroke(); let p = UIBezierPath(roundedRect: r.insetBy(dx: 5, dy: 5), cornerRadius: 9); p.lineWidth = 3; p.stroke()
                let a: [NSAttributedString.Key: Any] = [.font: WK.roundedFont(34, .black), .foregroundColor: WK.ui(0xFFE36E)]
                let s = "OPEN" as NSString
                let sz = s.size(withAttributes: a)
                s.draw(at: CGPoint(x: 80 - sz.width / 2, y: 32 - sz.height / 2), withAttributes: a)
            }
        }
        openMat.emission.contents = openMat.diffuse.contents
        openMat.emission.intensity = 0.9
        WK.panel(g, 0.8, 0.32, openMat, 26.0, 2.5, 20.68)
        add(g, flatten: false)
    }

    /// Extruded 3D text centered on its node, facing +z, `height` meters tall.
    static func text3D(_ s: String, height: Float, depth: Float, face: SCNMaterial, side: SCNMaterial) -> SCNNode {
        let t = SCNText(string: s, extrusionDepth: CGFloat(depth / height * 12))
        t.font = WK.roundedFont(12, .black)
        t.flatness = 0.08
        t.chamferRadius = 0.35
        t.materials = [face, face, side, face, face]
        let n = SCNNode(geometry: t)
        let (mn, mx) = t.boundingBox
        let k = height / max(0.001, Float(mx.y - mn.y))
        n.scale = SCNVector3(k, k, k)
        n.position = SCNVector3(-(mn.x + mx.x) / 2 * k, -(mn.y + mx.y) / 2 * k, -(mn.z + mx.z) / 2 * k)
        let holder = SCNNode()
        holder.addChildNode(n)
        return holder
    }

    private func buildSign() {
        let g = SCNNode()
        let red = WT.plain(0xC8262E, rough: 0.32), cream = WT.plain(0xE6D6BE, rough: 0.6), steel = WT.plain(0x2C2F35, rough: 0.35, metal: 0.8)
        let sx: Float = 26.0, sz: Float = 22.4
        WK.box(g, 0.2, 1.6, 0.2, steel, sx - 2.9, 0, sz, ch: 0.04)
        WK.box(g, 0.2, 1.6, 0.2, steel, sx + 2.9, 0, sz, ch: 0.04)
        // board with a cream frame
        WK.box(g, 6.0, 1.15, 0.26, red, sx, 1.5, sz, ch: 0.08)
        WK.box(g, 6.06, 0.08, 0.3, cream, sx, 1.47, sz, ch: 0.03)
        WK.box(g, 6.06, 0.08, 0.3, cream, sx, 2.6, sz, ch: 0.03)
        WK.box(g, 0.08, 1.2, 0.3, cream, sx - 3.0, 1.47, sz, ch: 0.03)
        WK.box(g, 0.08, 1.2, 0.3, cream, sx + 3.0, 1.47, sz, ch: 0.03)
        // raised channel letters (glow a little at dusk)
        let face = WT.plain(0xFFF3DE, rough: 0.35, emit: 0xFFD9A0, emitPower: 0.35)
        let letters = WorldEnv.text3D("PIZZA SHOP", height: 0.62, depth: 0.12, face: face, side: WT.plain(0x7A1218, rough: 0.5))
        letters.position = SCNVector3(sx - 0.25, 2.07, sz + 0.2)
        root.addChildNode(letters)
        // marquee bulbs along the top and bottom of the board
        let bulb = WT.neon(0xFFE2A0, power: 2.0)
        var bx: Float = -2.7
        while bx <= 2.71 {
            WK.sph(g, 0.04, bulb, sx + bx, 2.53, sz + 0.15, seg: 8, shadow: false)
            WK.sph(g, 0.04, bulb, sx + bx, 1.54, sz + 0.15, seg: 8, shadow: false)
            bx += 0.54
        }
        // big pizza on top
        let pizza = SCNNode(geometry: WK.cylGeo(0.62, 0.14, 32, WK.pizzaMats(.pizza)))
        pizza.position = SCNVector3(sx + 2.25, 2.25, sz + 0.25)
        pizza.eulerAngles = SCNVector3(Float.pi / 2, 0, -0.25)
        g.addChildNode(pizza)
        // goblin head peeking over the top-right corner
        let gob = WT.plain(0x6DBE45, rough: 0.5)
        WK.sph(g, 0.34, gob, sx - 2.75, 2.45, sz, sy: 1.05, seg: 16)
        WK.cone(g, 0.0, 0.1, 0.32, gob, sx - 3.12, 2.75, sz, seg: 8).eulerAngles = SCNVector3(0, 0, 1.2)
        WK.cone(g, 0.0, 0.1, 0.32, gob, sx - 2.38, 2.75, sz, seg: 8).eulerAngles = SCNVector3(0, 0, -1.2)
        WK.sph(g, 0.09, WT.plain(0xFFFFFF, rough: 0.3), sx - 2.87, 2.95, sz + 0.27, seg: 10)
        WK.sph(g, 0.09, WT.plain(0xFFFFFF, rough: 0.3), sx - 2.63, 2.95, sz + 0.27, seg: 10)
        WK.sph(g, 0.04, WT.plain(0x111111, rough: 0.3), sx - 2.85, 2.99, sz + 0.35, seg: 8)
        WK.sph(g, 0.04, WT.plain(0x111111, rough: 0.3), sx - 2.61, 2.99, sz + 0.35, seg: 8)
        // GOBLIN TIME neon under the board
        WK.box(g, 3.3, 0.55, 0.12, WT.plain(0x1F1A22, rough: 0.5), sx, 0.85, sz, ch: 0.05)
        let neonMat = WK.imgMat("goblinNeon2", lit: false) {
            WorldArt.render(CGSize(width: 512, height: 96), scale: 1) { cg in
                WK.ui(0x0E2412).setFill(); cg.fill(CGRect(x: 0, y: 0, width: 512, height: 96))
                let s = "GOBLIN TIME" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: WK.roundedFont(62, .black), .foregroundColor: WK.ui(0xA6FF84), .strokeColor: WK.ui(0x2BD04A), .strokeWidth: -4]
                let tsz = s.size(withAttributes: attrs)
                cg.setShadow(offset: .zero, blur: 14, color: WK.ui(0x5CFF4A).cgColor)
                s.draw(at: CGPoint(x: (512 - tsz.width) / 2, y: (96 - tsz.height) / 2), withAttributes: attrs)
            }
        }
        neonMat.emission.contents = neonMat.diffuse.contents
        neonMat.emission.intensity = 1.2
        let neon = WK.panel(g, 3.1, 0.5, neonMat, sx, 1.12, sz + 0.065)
        neonNode = neon
        // keep neon un-flattened so it can flicker
        neon.removeFromParentNode()
        add(g)
        root.addChildNode(neon)
    }

    /// The Party Room's own street sign: purple board on posts with 3D letters and balloons, above its door.
    private func buildPartySign() {
        let g = SCNNode()
        let sx: Float = 9.0, sz: Float = 20.5
        let post = WT.plain(0x2C2F35, rough: 0.35, metal: 0.8), purple = WT.plain(0x7C34D6, rough: 0.32), gold = WT.plain(0xF5C84C, rough: 0.3, metal: 1)
        WK.box(g, 0.14, 1.3, 0.14, post, sx - 1.9, 0.85, sz, ch: 0.03)
        WK.box(g, 0.14, 1.3, 0.14, post, sx + 1.9, 0.85, sz, ch: 0.03)
        WK.box(g, 4.3, 1.0, 0.22, purple, sx, 1.85, sz, ch: 0.08)
        WK.box(g, 4.36, 0.06, 0.26, gold, sx, 1.83, sz, ch: 0.02)
        WK.box(g, 4.36, 0.06, 0.26, gold, sx, 2.83, sz, ch: 0.02)
        let letters = WorldEnv.text3D("PARTY ROOM", height: 0.42, depth: 0.1, face: WT.plain(0xFFFFFF, rough: 0.35, emit: 0xFFD6F5, emitPower: 0.3),
                                      side: WT.plain(0xD93C94, rough: 0.45))
        letters.position = SCNVector3(sx, 2.35, sz + 0.18)
        root.addChildNode(letters)
        let bulb = WT.neon(0xFFD6F5, power: 2.0)
        var bx: Float = -1.95
        while bx <= 1.96 { WK.sph(g, 0.035, bulb, sx + bx, 1.93, sz + 0.13, seg: 8, shadow: false); bx += 0.56 }
        // balloon bunches on the posts
        let cols: [UInt32] = [0xFF5FB4, 0x3FD0E8, 0xFFD23F, 0x8CE35A, 0xB45CFF]
        for (i, px) in [sx - 1.9, sx + 1.9].enumerated() {
            for k in 0..<4 {
                let a = Float(k) * 1.6 + Float(i)
                WK.sph(g, 0.24, WT.plain(cols[(k + i * 2) % cols.count], rough: 0.22), px + cos(a) * 0.28, 2.55 + Float(k % 2) * 0.35, sz + sin(a) * 0.2, sy: 1.15, seg: 14)
            }
            WK.cyl(g, 0.012, 0.6, WT.plain(0xFFFFFF, rough: 0.5), px, 2.0, sz, seg: 4, shadow: false)
        }
        add(g)
    }

    // MARK: Interior decor (back wall art, windows, plants)

    /// A framed picture on the back wall (faces +z). `frame`: wood or black.
    private func framed(_ g: SCNNode, _ w: CGFloat, _ h: CGFloat, _ art: SCNMaterial, _ x: Float, _ y: Float, z: Float = 3.0, frame: SCNMaterial) {
        WK.box(g, w + 0.12, h + 0.12, 0.05, frame, x, y - Float(h) / 2 - 0.06, z + 0.025, ch: 0.015)
        WK.panel(g, w, h, art, x, y, z + 0.056)
    }

    /// A window in the back wall: frame + mullions + bright daylight behind the glass.
    private func window(_ g: SCNNode, x: Float, y: Float, w: CGFloat, h: CGFloat, z: Float = 3.0) {
        let white = WT.plain(0xF4F1EA, rough: 0.4)
        let view = WK.imgMat("windowView", lit: false) {
            WorldArt.render(CGSize(width: 128, height: 128), scale: 2) { cg in
                WorldArt.vGradient(cg, CGRect(x: 0, y: 0, width: 128, height: 128), WK.ui(0x9ED3F2), WK.ui(0xE4F3FA))
                WK.ui(0xFFFFFF, 0.85).setFill()
                UIBezierPath(ovalIn: CGRect(x: 14, y: 30, width: 46, height: 16)).fill()
                UIBezierPath(ovalIn: CGRect(x: 34, y: 24, width: 34, height: 18)).fill()
                WK.ui(0x6DB55A).setFill()
                UIBezierPath(ovalIn: CGRect(x: 60, y: 78, width: 90, height: 70)).fill()
                WK.ui(0x5AA04A).setFill()
                UIBezierPath(ovalIn: CGRect(x: -20, y: 92, width: 80, height: 60)).fill()
                // reflection streak
                WK.ui(0xFFFFFF, 0.3).setFill()
                let p = UIBezierPath(); p.move(to: CGPoint(x: 70, y: 0)); p.addLine(to: CGPoint(x: 96, y: 0)); p.addLine(to: CGPoint(x: 40, y: 128)); p.addLine(to: CGPoint(x: 14, y: 128)); p.close(); p.fill()
            }
        }
        WK.panel(g, w, h, view, x, y, z + 0.02)
        let t: CGFloat = 0.07
        WK.box(g, w + t * 2, t, 0.1, white, x, y - Float(h) / 2 - Float(t), z + 0.05, ch: 0.01)
        WK.box(g, w + t * 2 + 0.08, 0.05, 0.16, white, x, y - Float(h) / 2 - Float(t) - 0.04, z + 0.08, ch: 0.01)
        WK.box(g, w + t * 2, t, 0.1, white, x, y + Float(h) / 2, z + 0.05, ch: 0.01)
        WK.box(g, t, h, 0.1, white, x - Float(w) / 2 - Float(t) / 2, y - Float(h) / 2, z + 0.05, ch: 0.01)
        WK.box(g, t, h, 0.1, white, x + Float(w) / 2 + Float(t) / 2, y - Float(h) / 2, z + 0.05, ch: 0.01)
        WK.box(g, 0.035, h, 0.06, white, x, y - Float(h) / 2, z + 0.05, ch: 0.005)
        WK.box(g, w, 0.035, 0.06, white, x, y - 0.0175, z + 0.05, ch: 0.005)
    }

    /// Potted plant: ceramic pot + layered leaf balls. `y` = where the pot stands.
    static func plant(_ g: SCNNode, _ x: Float, _ y: Float, _ z: Float, scale s: Float = 1, pot: UInt32 = 0xF2EEE6) {
        let potM = WT.plain(pot, rough: 0.35)
        WK.cone(g, CGFloat(0.2 * s), CGFloat(0.15 * s), CGFloat(0.3 * s), potM, x, y, z, seg: 16)
        WK.cyl(g, CGFloat(0.21 * s), CGFloat(0.04 * s), potM, x, y + 0.28 * s, z, seg: 16)
        WK.cyl(g, CGFloat(0.18 * s), CGFloat(0.02 * s), WT.plain(0x4A3426, rough: 0.95), x, y + 0.3 * s, z, seg: 12, shadow: false)
        let a = WT.foliage(0x4FA654), b = WT.foliage(0x6CC264)
        WK.sph(g, CGFloat(0.26 * s), a, x, y + 0.26 * s, z, sy: 1.1, seg: 14)
        WK.sph(g, CGFloat(0.2 * s), b, x + 0.13 * s, y + 0.52 * s, z - 0.06 * s, seg: 12)
        WK.sph(g, CGFloat(0.17 * s), b, x - 0.14 * s, y + 0.48 * s, z + 0.08 * s, seg: 12)
        WK.sph(g, CGFloat(0.14 * s), a, x + 0.02 * s, y + 0.74 * s, z + 0.02 * s, seg: 10)
    }

    private func buildDecor() {
        let g = SCNNode()
        let wood = WT.wood(0x6B4429, rough: 0.5), black = WT.plain(0x222026, rough: 0.4)
        // chalkboard menu above the ovens
        let menu = WK.imgMat("chalkMenu", lit: true) { WorldArt.chalkMenu() }
        framed(g, 2.5, 1.05, menu, 23.6, 1.88, frame: wood)
        // clock
        let clock = WK.imgMat("clockFace", lit: true) { WorldArt.clockFace() }
        let face = SCNNode(geometry: WK.cylGeo(0.3, 0.05, 32, [WT.plain(0xC72F2B, rough: 0.35), clock, WT.plain(0xC72F2B, rough: 0.35)]))
        face.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
        face.position = SCNVector3(19.75, 1.95, 3.04)
        g.addChildNode(face)
        // employee of the month, health grade, hand-washing sign
        let eotm = WK.imgMat("eotmArt", lit: true) { WorldArt.employeeOfMonth() }
        framed(g, 0.9, 1.0, eotm, 27.6, 1.82, frame: WT.plain(0xC9A24A, rough: 0.3, metal: 1))
        let cert = WK.imgMat("healthArt", lit: true) { WorldArt.certificate() }
        framed(g, 0.8, 0.6, cert, 31.0, 1.82, frame: black)
        let wash = WK.textMat("WASH YOUR HANDS (we don't)", 400, 120, size: 34, fg: 0xFFFFFF, bg: 0xC72F2B, corner: 14, lit: true, decal: false)
        framed(g, 1.15, 0.34, wash, 18.25, 2.08, frame: black)
        // wall shelf with jars + cans over the prep table
        WK.box(g, 1.3, 0.04, 0.24, wood, 18.3, 1.5, 3.12, ch: 0.01)
        for bx in [17.75, 18.85] as [Float] { WK.box(g, 0.04, 0.16, 0.2, black, bx, 1.34, 3.1, ch: 0.01) }
        let jarCols: [UInt32] = [0xC9452E, 0xF2D27A, 0x6FA34A, 0xE8E1CF, 0xC9452E]
        for (k, jx) in ([17.8, 18.05, 18.3, 18.55, 18.8] as [Float]).enumerated() {
            let tallJar = k % 2 == 0
            WK.cyl(g, 0.065, tallJar ? 0.2 : 0.14, WT.plain(jarCols[k], rough: 0.5), jx, 1.54, 3.13, seg: 12)
            WK.cyl(g, 0.068, 0.03, WT.plain(tallJar ? 0x2A2A2E : 0xC7CCD2, rough: 0.3, metal: tallJar ? 0 : 1), jx, tallJar ? 1.74 : 1.68, 3.13, seg: 12, shadow: false)
        }
        // windows in the back wall
        window(g, x: 16.75, y: 1.82, w: 0.82, h: 0.86)
        window(g, x: 33.2, y: 1.82, w: 0.82, h: 0.86)
        // planters on the front wall (main shop + the wing front)
        let fl: [UInt32] = [0xFF5FB4, 0xFFD23F, 0xFFFFFF, 0xFF8A3C]
        for (i, px) in ([4.5, 6.3, 11.8, 13.4, 18.4, 20.4, 22.4, 29.6, 31.6] as [Float]).enumerated() {
            WK.box(g, 0.86, 0.26, 0.38, WT.plain(0xB65E3A, rough: 0.8), px, 0.875, 20.5, ch: 0.04)
            WK.box(g, 0.76, 0.03, 0.28, WT.plain(0x4A3426, rough: 0.95), px, 1.12, 20.5, ch: 0.01, shadow: false)
            WK.sph(g, 0.2, WT.foliage(0x58AE52), px - 0.18, 1.06, 20.5, sx: 1.2, sy: 0.7, seg: 10)
            WK.sph(g, 0.18, WT.foliage(0x4C9E46), px + 0.2, 1.06, 20.5, sx: 1.2, sy: 0.75, seg: 10)
            for k in 0..<3 {
                let fx = px - 0.24 + Float(k) * 0.24
                WK.sph(g, 0.065, WT.plain(fl[(i + k) % fl.count], rough: 0.5), fx, 1.26 + Float(k % 2) * 0.04, 20.45 + Float(k % 2) * 0.08, seg: 8, shadow: false)
            }
        }
        // potted plants on the partition caps
        for (px, pz) in [(15.5, 9.5), (15.5, 14.5), (15.5, 19.5), (30.5, 13.5), (30.5, 15.5)] as [(Float, Float)] {
            WorldEnv.plant(g, px, 0.875, pz, scale: 0.8)
        }
        // HR / Upgrade signs on posts on the wall cap right next to each room door (facing the street side)
        for (z, txt, col) in [(10.62, "HR", 0x3D6FB6), (16.62, "UPGRADES", 0x7A4FC2)] as [(Float, String, UInt32)] {
            let m = WK.textMat(txt, 256, 96, size: 54, fg: 0xFFFFFF, bg: col, corner: 18, border: 0xFFFFFF, lit: true, decal: false)
            WK.box(g, 0.06, 0.72, 0.06, black, 30.5, 0.875, z, ch: 0.01)
            WK.box(g, 0.72, 0.32, 0.05, WT.plain(col, rough: 0.4), 30.5, 1.55, z, ch: 0.02)
            WK.panel(g, 0.66, 0.25, m, 30.5, 1.71, z + 0.03)
        }
        add(g)
    }
}
