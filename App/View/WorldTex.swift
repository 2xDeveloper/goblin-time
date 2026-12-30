import Foundation
import SceneKit
import UIKit
import simd

// Procedural PBR surfaces made once in code and cached: floor tiles, wood planks, brick,
// plaster, beadboard, subway tile, marble, brushed steel, asphalt, concrete, grass, carpet, terrazzo, fabric, foliage.
// Each surface gets an albedo, a normal map made from its height and (where it matters) a roughness map.
// Also builds the image-based lighting environment and floor meshes with world-space UVs (seamless tiling).

typealias C3 = SIMD3<Float>

/// One generated surface: albedo + optional normal / roughness maps (same size, tileable).
struct WTex {
    var albedo: UIImage
    var normal: UIImage?
    var rough: UIImage?
}

enum WT {
    private static let lock = NSRecursiveLock()
    private static var mats: [String: SCNMaterial] = [:]
    private static var texs: [String: WTex] = [:]
    private static var fields: [Int: [Float]] = [:]

    // MARK: Small math

    static func c3(_ hex: UInt32) -> C3 { C3(Float((hex >> 16) & 0xFF) / 255, Float((hex >> 8) & 0xFF) / 255, Float(hex & 0xFF) / 255) }
    @inline(__always) static func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / max(b - a, 1e-5), 0), 1)
        return t * t * (3 - 2 * t)
    }
    @inline(__always) static func hash(_ x: Int, _ y: Int, _ s: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: (x &* 73856093) ^ (y &* 19349663) ^ (s &* 83492791))
        h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12; h = h &* 0x297A_2D39; h ^= h >> 15
        return Float(h & 0xFFFFFF) / 16_777_215
    }

    /// Shared tileable fractal value noise (n x n, normalized to 0...1). Cached per size.
    static func field(_ n: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        if let f = fields[n] { return f }
        let f = makeNoise(n, cells: max(2, n / 64), octaves: 6, seed: n)
        fields[n] = f
        return f
    }

    private static func makeNoise(_ n: Int, cells: Int, octaves: Int, seed: Int) -> [Float] {
        var out = [Float](repeating: 0, count: n * n)
        var amp: Float = 1, c = cells
        out.withUnsafeMutableBufferPointer { o in
            for oct in 0..<octaves {
                let s = seed &* 7919 &+ oct &* 104_729
                var lat = [Float](repeating: 0, count: c * c)
                for j in 0..<c { for i in 0..<c { lat[j * c + i] = hash(i, j, s) } }
                lat.withUnsafeBufferPointer { L in
                    let step = Float(c) / Float(n)
                    for y in 0..<n {
                        let gy = Float(y) * step
                        let y0 = Int(gy)
                        var ty = gy - Float(y0); ty = ty * ty * (3 - 2 * ty)
                        let r0 = (y0 % c) * c, r1 = ((y0 + 1) % c) * c
                        let row = y * n
                        for x in 0..<n {
                            let gx = Float(x) * step
                            let x0 = Int(gx)
                            var tx = gx - Float(x0); tx = tx * tx * (3 - 2 * tx)
                            let a0 = x0 % c, a1 = (x0 + 1) % c
                            let top = L[r0 + a0] + (L[r0 + a1] - L[r0 + a0]) * tx
                            let bot = L[r1 + a0] + (L[r1 + a1] - L[r1 + a0]) * tx
                            o[row + x] += (top + (bot - top) * ty) * amp
                        }
                    }
                }
                amp *= 0.55; c *= 2
                if c > n { break }
            }
            var lo: Float = .greatestFiniteMagnitude, hi: Float = -.greatestFiniteMagnitude
            for i in 0..<o.count { lo = min(lo, o[i]); hi = max(hi, o[i]) }
            let inv = 1 / max(hi - lo, 1e-5)
            for i in 0..<o.count { o[i] = (o[i] - lo) * inv }
        }
        return out
    }

    // MARK: Canvas -> images

    /// Float working buffers for one square texture.
    final class Canvas {
        let n: Int
        var rgb: [C3]
        var height: [Float]
        var rough: [Float]
        init(_ n: Int) {
            self.n = n
            rgb = [C3](repeating: C3(0.5, 0.5, 0.5), count: n * n)
            height = [Float](repeating: 0.5, count: n * n)
            rough = [Float](repeating: 0.6, count: n * n)
        }
    }

    static func makeImage(_ px: [UInt8], _ w: Int, _ h: Int, linear: Bool) -> UIImage {
        let cs: CGColorSpace = linear ? (CGColorSpace(name: CGColorSpace.linearSRGB) ?? CGColorSpaceCreateDeviceRGB())
                                      : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: cs,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov,
                                decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: img)
    }

    /// Albedo + normal map (from height, `bump` = strength) + optional roughness map.
    @inline(__always) private static func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v * 255 + 0.5))) }

    static func finish(_ c: Canvas, bump: Float, roughMap: Bool) -> WTex {
        let n = c.n
        let cnt = n * n
        var a = [UInt8](repeating: 255, count: cnt * 4)
        let rgb = c.rgb, hgt = c.height, rgh = c.rough
        a.withUnsafeMutableBufferPointer { A in
            rgb.withUnsafeBufferPointer { R in
                for i in 0..<cnt {
                    let v = R[i]
                    A[i * 4] = byte(v.x); A[i * 4 + 1] = byte(v.y); A[i * 4 + 2] = byte(v.z)
                }
            }
        }
        var t = WTex(albedo: makeImage(a, n, n, linear: false))
        if bump > 0 {
            var p = [UInt8](repeating: 255, count: cnt * 4)
            p.withUnsafeMutableBufferPointer { P in
                hgt.withUnsafeBufferPointer { H in
                    for y in 0..<n {
                        let yu = ((y - 1 + n) % n) * n, yd = ((y + 1) % n) * n, row = y * n
                        for x in 0..<n {
                            let xl = (x - 1 + n) % n, xr = (x + 1) % n
                            let dx = (H[row + xr] - H[row + xl]) * bump
                            let dy = (H[yd + x] - H[yu + x]) * bump
                            let inv = 1 / (dx * dx + dy * dy + 1).squareRoot()
                            let i = (row + x) * 4
                            P[i] = byte(-dx * inv * 0.5 + 0.5)
                            P[i + 1] = byte(dy * inv * 0.5 + 0.5)
                            P[i + 2] = byte(inv * 0.5 + 0.5)
                        }
                    }
                }
            }
            t.normal = makeImage(p, n, n, linear: true)
        }
        if roughMap {
            var r = [UInt8](repeating: 255, count: cnt * 4)
            r.withUnsafeMutableBufferPointer { P in
                rgh.withUnsafeBufferPointer { G in
                    for i in 0..<cnt { let v = byte(G[i]); P[i * 4] = v; P[i * 4 + 1] = v; P[i * 4 + 2] = v }
                }
            }
            t.rough = makeImage(r, n, n, linear: true)
        }
        return t
    }

    // MARK: Generators

    struct Tiles {
        var cols = 8, rows = 8
        var bond: Float = 0                 // row offset (0.5 = running bond)
        var grout: Float = 2.5              // px
        var bevel: Float = 2.5              // px
        var colors: [C3] = [C3(0.9, 0.9, 0.9)]
        var checker = false
        var jitter: Float = 0.05            // per-tile brightness variation
        var grain: Float = 0.06             // fine noise
        var grime: Float = 0.1              // darker near the grout
        var groutColor = C3(0.55, 0.55, 0.55)
        var roughTile: Float = 0.35, roughGrout: Float = 0.9
        var seed = 1
        var noiseScale = 3                  // fine noise frequency multiplier
    }

    /// Runs `body` with raw pointers into a fresh canvas' buffers and the shared noise field (fast even in debug builds).
    static func paint(_ n: Int, _ body: (UnsafeMutablePointer<C3>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafePointer<Float>) -> Void) -> Canvas {
        let c = Canvas(n)
        let nf = field(n)
        var rgb = c.rgb, hgt = c.height, rgh = c.rough
        rgb.withUnsafeMutableBufferPointer { R in
            hgt.withUnsafeMutableBufferPointer { H in
                rgh.withUnsafeMutableBufferPointer { G in
                    nf.withUnsafeBufferPointer { N in
                        if let r = R.baseAddress, let h = H.baseAddress, let g = G.baseAddress, let f = N.baseAddress { body(r, h, g, f) }
                    }
                }
            }
        }
        c.rgb = rgb; c.height = hgt; c.rough = rgh
        return c
    }

    static func tiles(_ n: Int, _ t: Tiles) -> Canvas {
        let tw = Float(n) / Float(t.cols), th = Float(n) / Float(t.rows)
        let g = t.grout * 0.5
        let m = t.noiseScale
        // per-tile color + brightness, computed once
        var tileCol = [C3](repeating: .zero, count: t.cols * t.rows)
        for j in 0..<t.rows {
            for i in 0..<t.cols {
                let base: C3 = t.checker ? t.colors[(i + j) % t.colors.count]
                                         : t.colors[Int(hash(i, j, t.seed) * Float(t.colors.count)) % t.colors.count]
                tileCol[j * t.cols + i] = base * (1 + t.jitter * (hash(i, j, t.seed + 1) * 2 - 1))
            }
        }
        return paint(n) { rgb, hgt, rgh, nf in
            for y in 0..<n {
                let fy = Float(y) + 0.5
                let j = min(t.rows - 1, Int(fy / th))
                let lv = fy - Float(j) * th
                let off = (j % 2 == 1) ? t.bond * tw : 0
                let nRow = ((y * m + 17) % n) * n, lRow = ((y + 101) % n) * n
                for x in 0..<n {
                    var fx = Float(x) + 0.5 + off
                    if fx >= Float(n) { fx -= Float(n) }
                    let i = min(t.cols - 1, Int(fx / tw))
                    let lu = fx - Float(i) * tw
                    let d = min(min(lu, tw - lu), min(lv, th - lv))
                    let k = y * n + x
                    let nz = nf[nRow + (x * m + 29) % n]
                    let low = nf[lRow + (x + 57) % n]
                    if d < g {
                        rgb[k] = t.groutColor * (0.86 + 0.28 * nz)
                        hgt[k] = 0
                        rgh[k] = t.roughGrout
                    } else {
                        let e = sstep(g, g + t.bevel, d)
                        let grime = 1 - t.grime * (1 - sstep(g, g + 7, d)) - t.grime * 0.5 * (low - 0.5)
                        rgb[k] = tileCol[j * t.cols + i] * (1 + t.grain * (nz - 0.5) * 2) * grime
                        hgt[k] = 0.3 + 0.7 * e + 0.04 * (nz - 0.5)
                        rgh[k] = t.roughTile + 0.1 * (nz - 0.5) + 0.12 * (1 - e)
                    }
                }
            }
        }
    }

    struct Planks {
        var count = 8                       // planks across the texture (they run along y)
        var minLen: Float = 0.3, maxLen: Float = 0.75   // plank lengths, fraction of the texture
        var seam: Float = 1.6
        var colors: [C3] = [C3(0.72, 0.5, 0.3)]
        var jitter: Float = 0.1
        var grain: Float = 0.3
        var rough: Float = 0.5
        var seed = 3
        var joints = true
        var bevel: Float = 2.5
    }

    static func planks(_ n: Int, _ p: Planks) -> Canvas {
        let pw = Float(n) / Float(p.count)
        // butt joints per plank: a start offset + random lengths that wrap around (tileable)
        var cuts: [[Float]] = []
        for k in 0..<p.count {
            var list: [Float] = []
            if p.joints {
                var y = hash(k, 7, p.seed) * Float(n)
                var used: Float = 0
                while used < Float(n) {
                    list.append(y.truncatingRemainder(dividingBy: Float(n)))
                    let l = (p.minLen + (p.maxLen - p.minLen) * hash(k, list.count, p.seed + 2)) * Float(n)
                    y += l; used += l
                    if Float(n) - used < p.minLen * Float(n) * 0.6 { break }
                }
            }
            cuts.append(list.sorted())
        }
        // per (plank, segment) color, computed once (segments per plank stay small)
        var segCol: [[C3]] = []
        for k in 0..<p.count {
            var row: [C3] = []
            for s in 0..<max(1, cuts[k].count) {
                let base = p.colors[Int(hash(k, s, p.seed) * Float(p.colors.count)) % p.colors.count]
                row.append(base * (1 + p.jitter * (hash(k, s, p.seed + 5) * 2 - 1)))
            }
            segCol.append(row)
        }
        return paint(n) { rgb, hgt, rgh, nf in
            for y in 0..<n {
                let fy = Float(y) + 0.5
                for x in 0..<n {
                    let fx = Float(x) + 0.5
                    let k = min(p.count - 1, Int(fx / pw))
                    let lu = fx - Float(k) * pw
                    // segment along the plank
                    var seg = 0
                    var dj: Float = 1e6
                    let cl = cuts[k]
                    if !cl.isEmpty {
                        var idx = cl.count - 1
                        for ci in 0..<cl.count where cl[ci] <= fy { idx = ci }
                        seg = idx
                        for cv in cl { let dd = abs(fy - cv); dj = min(dj, min(dd, Float(n) - dd)) }
                    }
                    let ds = min(lu, pw - lu)
                    let d = min(ds, dj)
                    let i = y * n + x
                    // grain: noise stretched along the plank + fine streaks
                    let gy = (y / 7 + seg * 37 + k * 11) % n
                    let gx = (x * 5 + k * 53) % n
                    let gr = nf[gy * n + gx]
                    let fine = nf[((y * 2 + k * 31) % n) * n + (x * 9 + seg * 13) % n]
                    let streak = 1 - p.grain * (0.55 * gr + 0.45 * fine - 0.5)
                    let e = sstep(p.seam * 0.5, p.seam * 0.5 + p.bevel, d)
                    rgb[i] = segCol[k][seg] * streak * (0.55 + 0.45 * e)
                    hgt[i] = 0.25 + 0.75 * e + 0.05 * (gr - 0.5)
                    rgh[i] = p.rough + 0.12 * (fine - 0.5) + 0.25 * (1 - e)
                }
            }
        }
    }

    /// Noise-based surface: two-color low-frequency mottling + fine grain + speckles.
    struct Surface {
        var base = C3(0.5, 0.5, 0.5), alt = C3(0.45, 0.45, 0.45)
        var mixScale = 1                    // low-frequency multiplier
        var grain: Float = 0.1
        var speckRate: Float = 0, speck = C3(1, 1, 1), speckAmt: Float = 0.5
        var rough: Float = 0.8, roughVar: Float = 0.1
        var seed = 5
        var heightFine: Float = 0.6
        var fineScale = 4
    }

    static func surface(_ n: Int, _ s: Surface) -> Canvas {
        let o = s.seed &* 37
        return paint(n) { rgb, hgt, rgh, nf in
            for y in 0..<n {
                let lRow = ((y * s.mixScale + o) % n) * n, fRow = ((y * s.fineScale + o * 7) % n) * n
                for x in 0..<n {
                    let i = y * n + x
                    let low = nf[lRow + (x * s.mixScale + o * 3) % n]
                    let fine = nf[fRow + (x * s.fineScale + o * 5) % n]
                    var col = s.base + (s.alt - s.base) * sstep(0.3, 0.7, low)
                    col *= 1 + s.grain * (fine - 0.5) * 2
                    var h = fine * s.heightFine
                    if s.speckRate > 0 {
                        let hv = hash(x, y, s.seed)
                        if hv > 1 - s.speckRate {
                            col += (s.speck - col) * s.speckAmt * (0.6 + 0.4 * hash(y, x, s.seed + 3))
                            h += 0.3
                        }
                    }
                    rgb[i] = col
                    hgt[i] = h
                    rgh[i] = s.rough + s.roughVar * (fine - 0.5) * 2
                }
            }
        }
    }

    // MARK: Material builder

    static func texture(_ key: String, _ make: () -> WTex) -> WTex {
        lock.lock(); defer { lock.unlock() }
        if let t = texs[key] { return t }
        let t = make()
        texs[key] = t
        return t
    }

    /// Shared PBR material over a generated surface. `scale` = texture repeats across the UV range (0...1).
    static func material(_ key: String, metal: CGFloat = 0, rough: CGFloat = 0.6, scale: (Float, Float) = (1, 1),
                         bump: CGFloat = 1, tint: UIColor? = nil, make: () -> WTex) -> SCNMaterial {
        let k = "\(key)|\(scale.0)|\(scale.1)|\(metal)|\(rough)|\(bump)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let t = texture(key, make)
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let tr = SCNMatrix4MakeScale(scale.0, scale.1, 1)
        func setup(_ p: SCNMaterialProperty, _ contents: Any) {
            p.contents = contents
            p.wrapS = .repeat; p.wrapT = .repeat
            p.minificationFilter = .linear; p.magnificationFilter = .linear; p.mipFilter = .linear
            p.maxAnisotropy = 4
            p.contentsTransform = tr
        }
        setup(m.diffuse, t.albedo)
        if let nm = t.normal { setup(m.normal, nm); m.normal.intensity = bump }
        if let r = t.rough { setup(m.roughness, r) } else { m.roughness.contents = NSNumber(value: Double(rough)) }
        m.metalness.contents = NSNumber(value: Double(metal))
        if let tint = tint { m.multiply.contents = tint }
        mats[k] = m
        return m
    }

    // MARK: Surfaces (each texture covers the size noted; `scale` repeats it)

    /// Kitchen: light warm-grey 25 cm quarry tiles, dark grout. 512 px = 2 m.
    static func kitchenFloor() -> SCNMaterial {
        material("kitchenTile", rough: 0.4, bump: 1) {
            var t = Tiles()
            t.cols = 6; t.rows = 6; t.grout = 3; t.bevel = 3.5
            t.colors = [c3(0xD8D4CD), c3(0xCFCBC4), c3(0xDDD9D2), c3(0xC9C5BE)]
            t.jitter = 0.03; t.grain = 0.05; t.grime = 0.08; t.groutColor = c3(0xA19B93)
            t.roughTile = 0.32; t.roughGrout = 0.92; t.seed = 11
            return finish(tiles(512, t), bump: 5, roughMap: true)
        }
    }

    /// Dining room: warm honey-oak planks, 8 across 2 m (512 px).
    static func woodFloor() -> SCNMaterial {
        material("woodFloor", rough: 0.5, bump: 1) {
            var p = Planks()
            p.count = 8; p.minLen = 0.28; p.maxLen = 0.62; p.seam = 2.2; p.bevel = 3
            p.colors = [c3(0xC48A52), c3(0xB97E48), c3(0xCF9A5E), c3(0xB0743F), c3(0xC99158)]
            p.jitter = 0.07; p.grain = 0.38; p.rough = 0.42; p.seed = 21
            return finish(planks(512, p), bump: 4, roughMap: true)
        }
    }

    /// Party room: lilac and cream 50 cm tiles (512 px = 2 m).
    static func partyFloor() -> SCNMaterial {
        material("partyTile", rough: 0.4, bump: 1) {
            var t = Tiles()
            t.cols = 4; t.rows = 4; t.checker = true; t.grout = 3; t.bevel = 4
            t.colors = [c3(0xC9B5EC), c3(0xE6DEEE)]
            t.jitter = 0.02; t.grain = 0.05; t.grime = 0.06; t.groutColor = c3(0xA99BC4)
            t.roughTile = 0.28; t.roughGrout = 0.85; t.seed = 31
            return finish(tiles(512, t), bump: 4, roughMap: true)
        }
    }

    /// Boba bar: pastel terrazzo in 1 m slabs (512 px = 2 m).
    static func terrazzoFloor() -> SCNMaterial {
        material("terrazzo", rough: 0.3, bump: 1) {
            var t = Tiles()
            t.cols = 2; t.rows = 2; t.grout = 2; t.bevel = 2
            t.colors = [c3(0xEBD5DB), c3(0xE7D0D6)]
            t.jitter = 0.015; t.grain = 0.04; t.grime = 0.03; t.groutColor = c3(0xD9C2C8)
            t.roughTile = 0.22; t.roughGrout = 0.7; t.seed = 41
            let c = tiles(512, t)
            // chips
            let chipCols: [C3] = [c3(0x8FDCC4), c3(0xF2A0BC), c3(0xFFFFFF), c3(0xC9BFC6), c3(0xF7C8A6), c3(0x6CC7B0)]
            let n = c.n
            for q in 0..<900 {
                let cx = Int(hash(q, 1, 77) * Float(n)), cy = Int(hash(q, 2, 77) * Float(n))
                let r = 1.2 + hash(q, 3, 77) * 3.6
                let col = chipCols[Int(hash(q, 4, 77) * Float(chipCols.count)) % chipCols.count]
                let ri = Int(r) + 1
                for dy in -ri...ri {
                    for dx in -ri...ri {
                        let dd = Float(dx * dx) * (0.7 + hash(q, 5, 77) * 0.6) + Float(dy * dy)
                        if dd > r * r { continue }
                        let x = (cx + dx + n) % n, y = (cy + dy + n) % n
                        let i = y * n + x
                        if c.height[i] < 0.2 { continue }      // not over the grout
                        c.rgb[i] = col * (0.92 + 0.08 * hash(x, y, 3))
                    }
                }
            }
            return finish(c, bump: 3, roughMap: true)
        }
    }

    /// Office carpet (HR / Upgrade rooms). 256 px = 1 m.
    static func carpet(_ hex: UInt32) -> SCNMaterial {
        material("carpet\(hex)", rough: 0.95, bump: 0.6) {
            var s = Surface()
            let b = c3(hex)
            s.base = b; s.alt = b * 0.9; s.mixScale = 2; s.grain = 0.16; s.fineScale = 8
            s.rough = 0.95; s.roughVar = 0.03; s.seed = Int(hex % 97) + 3; s.heightFine = 1
            return finish(surface(256, s), bump: 3, roughMap: false)
        }
    }

    /// Lawn: mottled greens with blade speckles. 512 px = 4 m.
    static func grass(scale: Float) -> SCNMaterial {
        material("grass", rough: 0.92, scale: (scale, scale), bump: 0.8) {
            var s = Surface()
            s.base = c3(0x8CC860); s.alt = c3(0x76B652); s.mixScale = 2; s.grain = 0.12; s.fineScale = 6
            s.speckRate = 0.08; s.speck = c3(0xA9DA78); s.speckAmt = 0.6
            s.rough = 0.92; s.roughVar = 0.04; s.seed = 51; s.heightFine = 0.8
            return finish(surface(256, s), bump: 3, roughMap: false)
        }
    }

    /// Street asphalt with aggregate speckles. 512 px = 4 m.
    static func asphalt(sx: Float, sy: Float) -> SCNMaterial {
        material("asphalt", rough: 0.85, scale: (sx, sy), bump: 0.7) {
            var s = Surface()
            s.base = c3(0x55585E); s.alt = c3(0x4A4C52); s.mixScale = 2; s.grain = 0.14; s.fineScale = 7
            s.speckRate = 0.07; s.speck = c3(0x8A8C90); s.speckAmt = 0.5
            s.rough = 0.86; s.roughVar = 0.06; s.seed = 61; s.heightFine = 0.7
            return finish(surface(256, s), bump: 3, roughMap: false)
        }
    }

    /// Sidewalk concrete in 1 m slabs. 512 px = 2 m.
    static func concrete(sx: Float, sy: Float) -> SCNMaterial {
        material("concrete", rough: 0.85, scale: (sx, sy), bump: 1) {
            var t = Tiles()
            t.cols = 2; t.rows = 2; t.grout = 2; t.bevel = 2
            t.colors = [c3(0xD3CEC5), c3(0xCCC7BE)]
            t.jitter = 0.03; t.grain = 0.12; t.grime = 0.08; t.groutColor = c3(0x8F8A82)
            t.roughTile = 0.85; t.roughGrout = 0.95; t.seed = 71; t.noiseScale = 5
            return finish(tiles(256, t), bump: 3, roughMap: false)
        }
    }

    /// Red brick (exterior walls, ovens). 256 px = 1 m.
    static func brick(sx: Float = 1, sy: Float = 1, hex: UInt32 = 0) -> SCNMaterial {
        let key = hex == 0 ? "brick" : "brick\(hex)"
        return material(key, rough: 0.85, scale: (sx, sy), bump: 1) {
            var t = Tiles()
            t.cols = 4; t.rows = 14; t.bond = 0.5; t.grout = 3; t.bevel = 2.5
            if hex == 0 {
                t.colors = [c3(0xA9452F), c3(0x9A3D2A), c3(0xB4513A), c3(0x8E3826), c3(0xA04A33), c3(0xB85B3F)]
            } else {
                let b = c3(hex)
                t.colors = [b, b * 0.94, b * 1.04, b * 0.9]
            }
            t.jitter = 0.08; t.grain = 0.14; t.grime = 0.12; t.groutColor = c3(0xCFC6B8)
            t.roughTile = 0.85; t.roughGrout = 0.95; t.seed = 81; t.noiseScale = 4
            return finish(tiles(256, t), bump: 5, roughMap: false)
        }
    }

    /// Painted plaster (subtle trowel noise). 256 px = 1 m.
    static func plaster(_ hex: UInt32, sx: Float = 1, sy: Float = 1) -> SCNMaterial {
        material("plaster\(hex)", rough: 0.85, scale: (sx, sy), bump: 0.5) {
            var s = Surface()
            let b = c3(hex)
            s.base = b; s.alt = b * 0.965; s.mixScale = 1; s.grain = 0.035; s.fineScale = 3
            s.rough = 0.85; s.roughVar = 0.04; s.seed = Int(hex % 89) + 7; s.heightFine = 1
            return finish(surface(256, s), bump: 2.5, roughMap: false)
        }
    }

    /// Painted beadboard wainscot: vertical boards with grooves. 256 px = 1 m wide.
    static func beadboard(_ hex: UInt32, sx: Float = 1, sy: Float = 1) -> SCNMaterial {
        material("bead\(hex)", rough: 0.55, scale: (sx, sy), bump: 1) {
            var t = Tiles()
            let b = c3(hex)
            t.cols = 8; t.rows = 1; t.grout = 2.5; t.bevel = 3.5
            t.colors = [b, b * 0.985]
            t.jitter = 0.015; t.grain = 0.035; t.grime = 0.08; t.groutColor = b * 0.62
            t.roughTile = 0.5; t.roughGrout = 0.7; t.seed = Int(hex % 83) + 9; t.noiseScale = 2
            return finish(tiles(256, t), bump: 5, roughMap: false)
        }
    }

    /// Glossy subway tile (running bond). 256 px = 1 m.
    static func subway(_ hex: UInt32, sx: Float = 1, sy: Float = 1) -> SCNMaterial {
        material("subway\(hex)", rough: 0.2, scale: (sx, sy), bump: 1) {
            var t = Tiles()
            let b = c3(hex)
            t.cols = 7; t.rows = 14; t.bond = 0.5; t.grout = 2.2; t.bevel = 3
            t.colors = [b, b * 0.985, b * 1.01]
            t.jitter = 0.02; t.grain = 0.025; t.grime = 0.05; t.groutColor = b * 0.72
            t.roughTile = 0.16; t.roughGrout = 0.8; t.seed = Int(hex % 79) + 13
            return finish(tiles(256, t), bump: 4, roughMap: true)
        }
    }

    /// Polished white marble with soft grey veins. 512 px = 2 m.
    static func marble(sx: Float = 1, sy: Float = 1, hex: UInt32 = 0xDAD5CE) -> SCNMaterial {
        material("marble\(hex)", rough: 0.24, scale: (sx, sy), bump: 0) {
            let n = 512
            let b = c3(hex)
            let c = paint(n) { rgb, _, rgh, nf in
                for y in 0..<n {
                    for x in 0..<n {
                        let i = y * n + x
                        let a = nf[((y + 13) % n) * n + (x + 211) % n]
                        let a2 = nf[((y * 2 + 91) % n) * n + (x * 2 + 7) % n]
                        let v1 = 1 - sstep(0.0, 0.028, abs(a - 0.5))
                        let v2 = 1 - sstep(0.0, 0.016, abs(a2 - 0.46))
                        let cloud = nf[((y / 2 + 300) % n) * n + (x / 2 + 40) % n]
                        var col = b * (0.965 + 0.05 * cloud)
                        col -= C3(0.2, 0.19, 0.17) * v1 * 0.75 + C3(0.12, 0.12, 0.11) * v2 * 0.5
                        rgb[i] = col
                        rgh[i] = 0.24
                    }
                }
            }
            return finish(c, bump: 0, roughMap: false)
        }
    }

    /// Furniture wood (one board, grain along U). 256 px = 1 m.
    static func wood(_ hex: UInt32, sx: Float = 1, sy: Float = 1, rough: CGFloat = 0.55) -> SCNMaterial {
        material("wood\(hex)", rough: rough, scale: (sx, sy), bump: 0.6) {
            var p = Planks()
            let b = c3(hex)
            p.count = 3; p.joints = false; p.seam = 0.6; p.bevel = 1
            p.colors = [b, b * 0.95, b * 1.04]
            p.jitter = 0.04; p.grain = 0.42; p.rough = Float(rough); p.seed = Int(hex % 71) + 17
            let c = planks(256, p)
            // planks() runs grain along y: transpose so the grain runs along U (box length)
            let srcRGB = c.rgb, srcH = c.height
            let r = paint(256) { rgb, hgt, _, _ in
                for y in 0..<256 { for x in 0..<256 { rgb[y * 256 + x] = srcRGB[x * 256 + y]; hgt[y * 256 + x] = srcH[x * 256 + y] } }
            }
            return finish(r, bump: 2, roughMap: false)
        }
    }

    /// Brushed stainless steel (metal). 256 px = 1 m, brushed along U.
    static func steel(sx: Float = 1, sy: Float = 1, hex: UInt32 = 0xC9CED4, rough: CGFloat = 0.36) -> SCNMaterial {
        material("steel\(hex)|\(rough)", metal: 1, rough: rough, scale: (sx, sy), bump: 0) {
            let n = 256
            let b = c3(hex)
            let rr = Float(rough)
            let c = paint(n) { rgb, _, rgh, nf in
                for y in 0..<n {
                    let row = hash(y, 3, 91)
                    for x in 0..<n {
                        let i = y * n + x
                        let s = nf[((y * 6) % n) * n + (x / 6) % n]
                        let v = 0.94 + 0.05 * (row - 0.5) + 0.06 * (s - 0.5) + 0.02 * (hash(x, y, 92) - 0.5)
                        rgb[i] = b * v
                        rgh[i] = rr + 0.12 * (s - 0.5)
                    }
                }
            }
            return finish(c, bump: 0, roughMap: true)
        }
    }

    /// Gingham tablecloth with a fabric weave. 128 px = 0.5 m.
    static func gingham(_ hex: UInt32, sx: Float = 1, sy: Float = 1) -> SCNMaterial {
        material("gingham\(hex)", rough: 0.9, scale: (sx, sy), bump: 0.5) {
            let n = 128
            let b = c3(hex), w = C3(0.97, 0.96, 0.94)
            let c = paint(n) { rgb, hgt, _, _ in
                for y in 0..<n {
                    for x in 0..<n {
                        let i = y * n + x
                        let sxp = (x / 16) % 2 == 0, syp = (y / 16) % 2 == 0
                        let k: Float = (sxp && syp) ? 1 : ((sxp || syp) ? 0.55 : 0)
                        let weave: Float = (x + y) % 2 == 0 ? 1.0 : 0.94
                        rgb[i] = (w + (b - w) * k) * weave * (0.97 + 0.06 * hash(x, y, 5))
                        hgt[i] = weave == 1 ? 0.6 : 0.4
                    }
                }
            }
            return finish(c, bump: 1.5, roughMap: false)
        }
    }

    /// Leafy foliage for trees, hedges and potted plants. 256 px.
    static func foliage(_ hex: UInt32) -> SCNMaterial {
        material("leaf\(hex)", rough: 0.75, bump: 1) {
            var s = Surface()
            let b = c3(hex)
            s.base = b; s.alt = b * 0.72; s.mixScale = 4; s.grain = 0.22; s.fineScale = 10
            s.speckRate = 0.05; s.speck = b * 1.25; s.speckAmt = 0.6
            s.rough = 0.72; s.roughVar = 0.1; s.seed = Int(hex % 61) + 23; s.heightFine = 1
            return finish(surface(256, s), bump: 6, roughMap: false)
        }
    }

    /// Cardboard (pizza boxes). 128 px.
    static func cardboard(_ hex: UInt32) -> SCNMaterial {
        material("card\(hex)", rough: 0.9, bump: 0.4) {
            var s = Surface()
            let b = c3(hex)
            s.base = b; s.alt = b * 0.93; s.mixScale = 2; s.grain = 0.08; s.fineScale = 6
            s.rough = 0.9; s.roughVar = 0.03; s.seed = 99; s.heightFine = 0.5
            return finish(surface(128, s), bump: 2, roughMap: false)
        }
    }

    // MARK: Plain PBR helpers (no texture)

    static func plain(_ hex: UInt32, rough: CGFloat, metal: CGFloat = 0, emit: UInt32 = 0, emitPower: CGFloat = 1, alpha: CGFloat = 1) -> SCNMaterial {
        let k = "plain\(hex)|\(rough)|\(metal)|\(emit)|\(emitPower)|\(alpha)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = WK.ui(hex)
        m.roughness.contents = NSNumber(value: Double(rough))
        m.metalness.contents = NSNumber(value: Double(metal))
        if emit != 0 { m.emission.contents = WK.ui(emit); m.emission.intensity = emitPower }
        if alpha < 1 { m.transparency = alpha; m.writesToDepthBuffer = false; m.blendMode = .alpha }
        mats[k] = m
        return m
    }

    /// Glass: dark, glossy, see-through, with reflections from the environment.
    static func glass(_ hex: UInt32 = 0xBFE4F2, alpha: CGFloat = 0.32) -> SCNMaterial {
        let k = "glass\(hex)|\(alpha)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = WK.ui(hex)
        m.roughness.contents = NSNumber(value: 0.05)
        m.metalness.contents = NSNumber(value: 0.0)
        m.transparency = alpha
        m.transparencyMode = .dualLayer
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        mats[k] = m
        return m
    }

    /// Unlit glowing material that is brighter than white in HDR (blooms): neon, bulbs, oven fire.
    static func neon(_ hex: UInt32, power: CGFloat = 2.2) -> SCNMaterial {
        let k = "neon\(hex)|\(power)"
        lock.lock(); defer { lock.unlock() }
        if let m = mats[k] { return m }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.emission.contents = WK.ui(hex)
        m.emission.intensity = power
        mats[k] = m
        return m
    }

    // MARK: Image-based lighting environment

    /// Equirectangular 256 x 128 environment: warm bright sky dome with a few soft "softbox" glows, warm ground.
    static func environment() -> UIImage {
        let key = "env"
        lock.lock(); defer { lock.unlock() }
        if let t = texs[key] { return t.albedo }
        let w = 256, h = 128
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let zenith = C3(0.80, 0.87, 0.97), horizon = C3(0.99, 0.94, 0.86)
        let groundNear = C3(0.62, 0.55, 0.47), groundFar = C3(0.36, 0.31, 0.27)
        let boxes: [C3] = [simd_normalize(C3(0.5, 0.95, 0.35)), simd_normalize(C3(-0.6, 0.8, 0.5)), simd_normalize(C3(0.1, 0.75, -0.8)),
                           simd_normalize(C3(-0.7, 0.5, -0.4))]
        for y in 0..<h {
            let el = (0.5 - (Float(y) + 0.5) / Float(h)) * .pi
            for x in 0..<w {
                let az = (Float(x) + 0.5) / Float(w) * 2 * .pi
                let d = C3(cos(el) * sin(az), sin(el), cos(el) * cos(az))
                var col: C3
                if el >= 0 {
                    let t = pow(sin(el), 0.65)
                    col = horizon + (zenith - horizon) * t
                    for b in boxes {
                        let k = sstep(0.93, 0.99, simd_dot(d, b))
                        col += (C3(1, 0.97, 0.9) - col) * k * 0.9
                    }
                } else {
                    let t = pow(-sin(el), 0.5)
                    col = groundNear + (groundFar - groundNear) * t
                }
                // soften the horizon line
                let hb = 1 - sstep(0, 0.08, abs(el))
                if hb > 0 { col += ((horizon + groundNear) * 0.5 - col) * hb * 0.5 }
                let i = (y * w + x) * 4
                px[i] = UInt8(max(0, min(255, col.x * 255)))
                px[i + 1] = UInt8(max(0, min(255, col.y * 255)))
                px[i + 2] = UInt8(max(0, min(255, col.z * 255)))
            }
        }
        let img = makeImage(px, w, h, linear: false)
        texs[key] = WTex(albedo: img)
        return img
    }

    // MARK: Floor meshes

    /// One mesh covering these grid cells (1 m squares at height y) with world-space UVs (`meters` per texture repeat),
    /// so the texture runs seamlessly across cells. One draw call per material.
    static func floorGeometry(_ cells: [GridPos], y: Float, meters: Float, material: SCNMaterial) -> SCNGeometry? {
        if cells.isEmpty { return nil }
        var pos: [Float] = [], nor: [Float] = [], uv: [Float] = [], tan: [Float] = []
        var idx: [UInt32] = []
        pos.reserveCapacity(cells.count * 12); nor.reserveCapacity(cells.count * 12)
        uv.reserveCapacity(cells.count * 8); tan.reserveCapacity(cells.count * 16); idx.reserveCapacity(cells.count * 6)
        let inv = 1 / meters
        for c in cells {
            let x0 = Float(c.x), x1 = x0 + 1, z0 = Float(c.z), z1 = z0 + 1
            let b = UInt32(pos.count / 3)
            for (x, z) in [(x0, z0), (x0, z1), (x1, z1), (x1, z0)] {
                pos += [x, y, z]; nor += [0, 1, 0]; uv += [x * inv, z * inv]; tan += [1, 0, 0, 1]
            }
            idx += [b, b + 1, b + 2, b, b + 2, b + 3]
        }
        func src(_ a: [Float], _ s: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            let d = a.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: d, semantic: s, vectorCount: a.count / comps, usesFloatComponents: true,
                                     componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
        }
        let el = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        let g = SCNGeometry(sources: [src(pos, .vertex, 3), src(nor, .normal, 3), src(uv, .texcoord, 2), src(tan, .tangent, 4)], elements: [el])
        g.materials = [material]
        return g
    }

    /// A flat rectangle (x0...x1, z0...z1) at height y with world-space UVs.
    static func rectGeometry(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, y: Float, meters: Float, material: SCNMaterial) -> SCNGeometry {
        let inv = 1 / meters
        let pos: [Float] = [x0, y, z0, x0, y, z1, x1, y, z1, x1, y, z0]
        let nor: [Float] = [0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0]
        let uv: [Float] = [x0 * inv, z0 * inv, x0 * inv, z1 * inv, x1 * inv, z1 * inv, x1 * inv, z0 * inv]
        let tan: [Float] = [1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1]
        func src(_ a: [Float], _ s: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            let d = a.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: d, semantic: s, vectorCount: a.count / comps, usesFloatComponents: true,
                                     componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
        }
        let el = SCNGeometryElement(indices: [UInt32(0), 1, 2, 0, 2, 3], primitiveType: .triangles)
        let g = SCNGeometry(sources: [src(pos, .vertex, 3), src(nor, .normal, 3), src(uv, .texcoord, 2), src(tan, .tangent, 4)], elements: [el])
        g.materials = [material]
        return g
    }

    /// Sets a light-category bit on a node tree (environment = 2: lit by the sun + image light, not the character fill).
    static func setCategory(_ n: SCNNode, _ bits: Int) {
        n.categoryBitMask = bits
        for c in n.childNodes { setCategory(c, bits) }
    }
}
