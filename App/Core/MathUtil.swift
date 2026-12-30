import Foundation
import simd

// Shared math helpers. Coordinates: x = east (right), z = south (toward the street), y = up. 1 unit = 1 meter.
// Yaw 0 faces +z. yaw = atan2(dir.x, dir.z). SceneKit: node.eulerAngles.y = yaw with models facing +z.

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

extension SIMD3 where Scalar == Float {
    var xz: SIMD2<Float> { SIMD2(x, z) }
    init(xz: SIMD2<Float>, y: Float = 0) { self.init(xz.x, y, xz.y) }
}

@inline(__always) func clampf(_ v: Float, _ a: Float, _ b: Float) -> Float { min(max(v, a), b) }
@inline(__always) func lerpf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func saturate(_ v: Float) -> Float { min(max(v, 0), 1) }

/// Shortest-path interpolation between two angles (radians).
func angleLerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    var d = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
    if d > .pi { d -= 2 * .pi }
    if d < -.pi { d += 2 * .pi }
    return a + d * t
}
/// Signed smallest difference b - a in (-pi, pi].
func angleDelta(_ a: Float, _ b: Float) -> Float { angleLerp(a, b, 1) - a }

func yawOf(_ dir: V2) -> Float { atan2(dir.x, dir.y) }
func dirOf(yaw: Float) -> V2 { V2(sin(yaw), cos(yaw)) }
func normOrZero(_ v: V2) -> V2 { let l = simd_length(v); return l > 1e-5 ? v / l : .zero }
func dist2D(_ a: V3, _ b: V3) -> Float { simd_distance(a.xz, b.xz) }
func dist2D(_ a: V2, _ b: V2) -> Float { simd_distance(a, b) }

/// Small, fast, seedable random generator (xorshift64*). Same seed -> same sequence on every device.
struct Rng {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2_685_821_657_736_338_717
    }
    /// [0, 1)
    mutating func float() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * float() }
    /// 0..<n
    mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
    mutating func chance(_ p: Float) -> Bool { float() < p }
    mutating func pick<T>(_ a: [T]) -> T { a[int(a.count)] }
    mutating func u32() -> UInt32 { UInt32(truncatingIfNeeded: next() >> 16) }
}

/// Stable hash for deriving per-entity randomness (looks, voices) from an id.
func hash32(_ x: UInt32) -> UInt32 {
    var h = x &* 0x9E37_79B1
    h ^= h >> 15
    h = h &* 0x85EB_CA6B
    h ^= h >> 13
    return h
}
