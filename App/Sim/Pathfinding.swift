import Foundation
import simd

// Grid A* over Level cells + path following helper used by every AI.
// 8-directional A*, no diagonal corner cutting, string-pulled with a line-of-sight check wide enough for a character.
// Host only, single threaded: scratch buffers are reused between calls.

final class Pathfinder {
    let level: Level
    private let w: Int
    private let h: Int
    /// walk[rule.rawValue][z * w + x]
    private var walk: [[Bool]]

    // A* scratch (stamp trick: no clearing between searches)
    private var stamp: UInt32 = 0
    private var seen: [UInt32]
    private var closed: [UInt32]
    private var gCost: [Float]
    private var parent: [Int32]

    private struct HeapItem { var f: Float; var idx: Int32 }
    private var heap: [HeapItem] = []

    /// Half-width used by the line-of-sight smoothing (a bit smaller than the body: collision does the rest).
    private let clearRadius: Float = 0.30
    private let dtGuess: Float = 1 / Tune.tickRate

    init(level: Level) {
        self.level = level
        w = level.width; h = level.height
        let n = w * h
        seen = Array(repeating: 0, count: n)
        closed = Array(repeating: 0, count: n)
        gCost = Array(repeating: 0, count: n)
        parent = Array(repeating: -1, count: n)
        walk = Pathfinder.buildGrids(level)
        seenOpenVersion = level.openVersion
        heap.reserveCapacity(256)
    }

    /// Expansion walls open/close at runtime (Level.setUnlocked): rebuild the walk grids when they change.
    private var seenOpenVersion = -1
    private static func buildGrids(_ level: Level) -> [[Bool]] {
        let w = level.width, h = level.height
        var grids: [[Bool]] = []
        for rule in [WalkRule.anywhere, WalkRule.customer] {
            var g = [Bool](repeating: false, count: w * h)
            for z in 0..<h { for x in 0..<w { g[z * w + x] = level.walkable(GridPos(x, z), rule: rule) } }
            grids.append(g)
        }
        return grids
    }
    private func refreshIfNeeded() {
        if level.openVersion != seenOpenVersion {
            seenOpenVersion = level.openVersion
            walk = Pathfinder.buildGrids(level)
        }
    }

    // MARK: - Grid helpers

    @inline(__always) private func ok(_ x: Int, _ z: Int, _ g: [Bool]) -> Bool {
        x >= 0 && z >= 0 && x < w && z < h && g[z * w + x]
    }

    /// Is a disc (clearRadius) around p entirely on walkable cells?
    private func discFree(_ p: V2, _ g: [Bool]) -> Bool {
        let r = clearRadius
        let x0 = Int(floor(p.x - r)), x1 = Int(floor(p.x + r))
        let z0 = Int(floor(p.y - r)), z1 = Int(floor(p.y + r))
        for z in z0...z1 { for x in x0...x1 where !ok(x, z, g) { return false } }
        return true
    }

    private func lineClear(_ a: V2, _ b: V2, _ g: [Bool]) -> Bool {
        let d = b - a
        let len = simd_length(d)
        let steps = max(1, Int(len / 0.2) + 1)
        for i in 0...steps {
            let p = a + d * (Float(i) / Float(steps))
            if !discFree(p, g) { return false }
        }
        return true
    }

    // MARK: - Public API

    /// Waypoints (world XZ) from `from` to `to`, excluding the start, ending exactly at `to`
    /// (or the nearest reachable point). Empty if already there.
    func path(from: V2, to: V2, rule: WalkRule) -> [V2] {
        guard from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { return [] }
        refreshIfNeeded()
        let g = walk[Int(rule.rawValue)]
        let sp = level.nearestWalkable(from, rule: rule)
        let gp = level.nearestWalkable(to, rule: rule)
        if simd_distance(from, gp) < 0.05 { return [] }
        let sc = clampCell(level.cell(at: sp)), gc = clampCell(level.cell(at: gp))
        if sc == gc && ok(sc.x, sc.z, g) { return [gp] }
        // Straight shot?
        if ok(sc.x, sc.z, g) && ok(gc.x, gc.z, g) && lineClear(sp, gp, g) { return [gp] }

        // A*
        stamp &+= 1
        if stamp == 0 { for i in 0..<seen.count { seen[i] = 0; closed[i] = 0 }; stamp = 1 }
        heap.removeAll(keepingCapacity: true)
        let si = sc.z * w + sc.x, gi = gc.z * w + gc.x
        seen[si] = stamp; gCost[si] = 0; parent[si] = -1
        push(HeapItem(f: octile(sc.x, sc.z, gc.x, gc.z), idx: Int32(si)))
        var best = si
        var bestH = octile(sc.x, sc.z, gc.x, gc.z)
        var found = false
        while let cur = pop() {
            let ci = Int(cur.idx)
            if closed[ci] == stamp { continue }
            closed[ci] = stamp
            if ci == gi { found = true; best = ci; break }
            let cx = ci % w, cz = ci / w
            let hh = octile(cx, cz, gc.x, gc.z)
            if hh < bestH { bestH = hh; best = ci }
            for dz in -1...1 { for dx in -1...1 where dx != 0 || dz != 0 {
                let nx = cx + dx, nz = cz + dz
                guard ok(nx, nz, g) else { continue }
                if dx != 0 && dz != 0 {
                    // no corner cutting
                    if !ok(cx + dx, cz, g) || !ok(cx, cz + dz, g) { continue }
                }
                let ni = nz * w + nx
                if closed[ni] == stamp { continue }
                let ng = gCost[ci] + (dx != 0 && dz != 0 ? 1.41421356 : 1)
                if seen[ni] != stamp || ng < gCost[ni] {
                    seen[ni] = stamp; gCost[ni] = ng; parent[ni] = Int32(ci)
                    push(HeapItem(f: ng + octile(nx, nz, gc.x, gc.z), idx: Int32(ni)))
                }
            } }
        }

        // Reconstruct cell centers (start excluded)
        var cells: [Int] = []
        var i = best
        while i != si && i >= 0 { cells.append(i); i = Int(parent[i]) }
        cells.reverse()
        if cells.isEmpty { return [] }
        var pts: [V2] = [sp]
        for (k, ci) in cells.enumerated() {
            if k == cells.count - 1 && found { pts.append(gp) }
            else { pts.append(level.center(GridPos(ci % w, ci / w))) }
        }

        // String pulling
        var out: [V2] = []
        var anchor = 0
        let n = pts.count
        while anchor < n - 1 {
            var j = n - 1
            while j > anchor + 1 && !lineClear(pts[anchor], pts[j], g) { j -= 1 }
            out.append(pts[j])
            anchor = j
        }
        return out
    }

    /// Steers `c` toward `target` along a cached path: sets `c.wish` (length = speedMul 0...1) and turns it.
    /// Re-plans when the target moved more than ~0.6 m, `c.needsRepath` is set, or the character is stuck.
    /// Returns true when within `arrive` meters.
    @discardableResult
    func goTo(_ c: Character, _ target: V2, rule: WalkRule, arrive: Float = 0.3, speedMul: Float = 1) -> Bool {
        guard target.x.isFinite, target.y.isFinite else { c.wish = .zero; return true }
        if c.mode != .normal { c.wish = .zero; return false }
        let pos = c.pos2
        if simd_distance(pos, target) <= arrive {
            c.wish = .zero
            return true
        }

        // Stuck detection (progress of 0.3 m in 1.5 s).
        var stuck = false
        let rx = c.vars["pf.rx"], rz = c.vars["pf.rz"]
        if let rx = rx, let rz = rz, simd_distance(pos, V2(rx, rz)) < 0.3 {
            let t = (c.vars["pf.st"] ?? 0) + dtGuess
            if t > 1.5 { stuck = true; c.vars["pf.st"] = 0; c.vars["pf.rx"] = pos.x; c.vars["pf.rz"] = pos.y }
            else { c.vars["pf.st"] = t }
        } else {
            c.vars["pf.rx"] = pos.x; c.vars["pf.rz"] = pos.y; c.vars["pf.st"] = 0
        }

        let goalMoved = simd_distance(c.pathGoal, target) > 0.6
        if c.needsRepath || stuck || goalMoved || c.pathIndex >= c.path.count {
            c.needsRepath = false
            c.path = path(from: pos, to: target, rule: rule)
            c.pathIndex = 0
            c.pathGoal = target
            c.vars["pf.rx"] = pos.x; c.vars["pf.rz"] = pos.y; c.vars["pf.st"] = 0
        }
        if c.path.isEmpty { c.wish = .zero; return simd_distance(pos, target) <= max(arrive, 0.6) }

        // Advance waypoints.
        let last = c.path.count - 1
        while c.pathIndex < last && simd_distance(pos, c.path[c.pathIndex]) < 0.35 { c.pathIndex += 1 }
        let wp = c.path[min(c.pathIndex, last)]
        let dWp = simd_distance(pos, wp)
        if c.pathIndex >= last && dWp <= max(arrive, 0.08) {
            c.wish = .zero
            return true
        }
        var slow: Float = 1
        if c.pathIndex >= last { slow = clampf(dWp / 0.9, 0.35, 1) }
        c.wish = normOrZero(wp - pos) * (clampf(speedMul, 0, 1) * slow)
        return false
    }

    // MARK: - Internals

    private func clampCell(_ g: GridPos) -> GridPos {
        GridPos(min(max(g.x, 0), w - 1), min(max(g.z, 0), h - 1))
    }

    @inline(__always) private func octile(_ ax: Int, _ az: Int, _ bx: Int, _ bz: Int) -> Float {
        let dx = Float(abs(ax - bx)), dz = Float(abs(az - bz))
        return max(dx, dz) + 0.41421356 * min(dx, dz)
    }

    private func push(_ it: HeapItem) {
        heap.append(it)
        var i = heap.count - 1
        while i > 0 {
            let p = (i - 1) / 2
            if heap[p].f <= heap[i].f { break }
            heap.swapAt(p, i); i = p
        }
    }

    private func pop() -> HeapItem? {
        guard !heap.isEmpty else { return nil }
        let top = heap[0]
        let lastItem = heap.removeLast()
        if !heap.isEmpty {
            heap[0] = lastItem
            var i = 0
            let n = heap.count
            while true {
                let l = 2 * i + 1, r = l + 1
                var m = i
                if l < n && heap[l].f < heap[m].f { m = l }
                if r < n && heap[r].f < heap[m].f { m = r }
                if m == i { break }
                heap.swapAt(m, i); i = m
            }
        }
        return top
    }
}
