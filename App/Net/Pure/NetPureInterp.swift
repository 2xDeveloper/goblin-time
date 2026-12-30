import Foundation
import simd

// Platform-free (Foundation + simd). Client-side snapshot buffer: renders a little in the past and interpolates
// positions/yaw of characters, items and cars by id. Discrete fields come from the newer snapshot.

struct NetPureInterp {
    private(set) var buffer: [WorldSnapshot] = []
    private(set) var renderTime: Double = 0
    private(set) var delay: Double = 0.1
    private var started = false
    private var lastArrival: Double = 0
    private var gapAvg: Double = 1.0 / Double(Tune.snapshotRate)
    private var jitter: Double = 0

    static let maxBuffer = 20
    static let maxExtrapolation: Double = 0.1
    static let teleportDistance: Float = 5
    static let maxSpeed: Float = 20

    var latest: WorldSnapshot? { buffer.last }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        started = false
        jitter = 0
        delay = 0.1
        gapAvg = 1.0 / Double(Tune.snapshotRate)
        renderTime = 0
    }

    /// `now` = local monotonic seconds when the snapshot arrived.
    mutating func push(_ s: WorldSnapshot, now: Double) {
        if let last = buffer.last, s.time <= last.time {
            if s.time < last.time - 2 { reset() } else { return }   // duplicate / reordered: drop. Far in the past: new game.
        }
        if let last = buffer.last {
            let hostGap = s.time - last.time
            let localGap = now - lastArrival
            gapAvg = gapAvg * 0.9 + hostGap * 0.1
            jitter = jitter * 0.9 + abs(localGap - hostGap) * 0.1
            delay = min(max(max(0.1, gapAvg * 1.5) + jitter * 2, 0.1), 0.3)
        }
        buffer.append(s)
        if buffer.count > Self.maxBuffer { buffer.removeFirst(buffer.count - Self.maxBuffer) }
        lastArrival = now
    }

    /// Move the render clock forward by `dt` and return the snapshot to draw. nil until the first snapshot arrives.
    mutating func advance(dt: Double, now: Double) -> WorldSnapshot? {
        guard let last = buffer.last else { return nil }
        let target = last.time + (now - lastArrival) - delay
        if !started {
            renderTime = max(target, buffer[0].time)
            started = true
        } else {
            let err = target - renderTime
            if abs(err) > 0.75 {
                renderTime = target
            } else {
                // Speed the clock up or down a little instead of jumping: stays smooth when snapshots bunch up.
                let rate = min(max(1 + err * 3, 0.5), 1.5)
                renderTime += dt * rate
            }
        }
        renderTime = min(renderTime, last.time + Self.maxExtrapolation)
        return Self.sample(buffer, at: renderTime)
    }

    // MARK: Sampling

    static func sample(_ buf: [WorldSnapshot], at t: Double) -> WorldSnapshot? {
        guard let first = buf.first, let last = buf.last else { return nil }
        if t <= first.time { return first }
        if t >= last.time {
            let e = Float(min(t - last.time, maxExtrapolation))
            if e <= 0 || buf.count < 2 { return last }
            return extrapolate(prev: buf[buf.count - 2], last: last, seconds: e)
        }
        var i = buf.count - 2
        while i > 0 && buf[i].time > t { i -= 1 }
        let a = buf[i], b = buf[i + 1]
        let span = b.time - a.time
        let alpha: Float = span > 1e-6 ? Float((t - a.time) / span) : 1
        return mix(a, b, saturate(alpha))
    }

    @inline(__always)
    private static func findIndex<T>(_ arr: [T], hint: Int, id: EntityID, _ key: (T) -> EntityID) -> Int? {
        if hint < arr.count && key(arr[hint]) == id { return hint }
        for j in 0..<arr.count where key(arr[j]) == id { return j }
        return nil
    }

    static func mix(_ a: WorldSnapshot, _ b: WorldSnapshot, _ t: Float) -> WorldSnapshot {
        var r = b
        r.time = a.time + (b.time - a.time) * Double(t)
        for i in 0..<r.chars.count {
            guard let j = findIndex(a.chars, hint: i, id: r.chars[i].id, { $0.id }) else { continue }
            let ca = a.chars[j]
            if simd_distance(ca.pos, r.chars[i].pos) > teleportDistance { continue }
            r.chars[i].pos = ca.pos + (r.chars[i].pos - ca.pos) * t
            r.chars[i].yaw = angleLerp(ca.yaw, r.chars[i].yaw, t)
            r.chars[i].speed = lerpf(ca.speed, r.chars[i].speed, t)
        }
        for i in 0..<r.items.count {
            guard let j = findIndex(a.items, hint: i, id: r.items[i].id, { $0.id }) else { continue }
            let ia = a.items[j]
            if simd_distance(ia.pos, r.items[i].pos) > teleportDistance { continue }
            r.items[i].pos = ia.pos + (r.items[i].pos - ia.pos) * t
            r.items[i].yaw = angleLerp(ia.yaw, r.items[i].yaw, t)
        }
        for i in 0..<r.cars.count {
            guard let j = findIndex(a.cars, hint: i, id: r.cars[i].id, { $0.id }) else { continue }
            let ca = a.cars[j]
            if simd_distance(ca.pos, r.cars[i].pos) > teleportDistance { continue }
            r.cars[i].pos = ca.pos + (r.cars[i].pos - ca.pos) * t
            r.cars[i].yaw = angleLerp(ca.yaw, r.cars[i].yaw, t)
        }
        return r
    }

    /// Past the newest snapshot: keep moving things along their last velocity for a moment (at most 0.1 s).
    static func extrapolate(prev: WorldSnapshot, last: WorldSnapshot, seconds e: Float) -> WorldSnapshot {
        let span = Float(last.time - prev.time)
        guard span > 0.001 else { return last }
        var r = last
        func push(_ p: V3, from q: V3) -> V3 {
            let d = p - q
            if simd_length(d) > teleportDistance { return p }
            var v = d / span
            let l = simd_length(v)
            if l > maxSpeed { v = v / l * maxSpeed }
            return p + v * e
        }
        for i in 0..<r.chars.count {
            guard let j = findIndex(prev.chars, hint: i, id: r.chars[i].id, { $0.id }) else { continue }
            r.chars[i].pos = push(r.chars[i].pos, from: prev.chars[j].pos)
        }
        for i in 0..<r.items.count {
            guard let j = findIndex(prev.items, hint: i, id: r.items[i].id, { $0.id }) else { continue }
            r.items[i].pos = push(r.items[i].pos, from: prev.items[j].pos)
        }
        for i in 0..<r.cars.count {
            guard let j = findIndex(prev.cars, hint: i, id: r.cars[i].id, { $0.id }) else { continue }
            r.cars[i].pos = push(r.cars[i].pos, from: prev.cars[j].pos)
        }
        r.time = last.time + Double(e)
        return r
    }
}
