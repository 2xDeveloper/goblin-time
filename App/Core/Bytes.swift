import Foundation

/// Little-endian binary writer for network messages.
struct ByteWriter {
    private(set) var bytes: [UInt8] = []
    init(capacity: Int = 256) { bytes.reserveCapacity(capacity) }

    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func i8(_ v: Int8) { bytes.append(UInt8(bitPattern: v)) }
    mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }
    mutating func u16(_ v: UInt16) { bytes.append(UInt8(v & 0xFF)); bytes.append(UInt8(v >> 8)) }
    mutating func u32(_ v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
    mutating func f32(_ v: Float) { u32(v.bitPattern) }
    mutating func f64(_ v: Double) { let b = v.bitPattern; for s in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8((b >> UInt64(s)) & 0xFF)) } }
    mutating func v2(_ v: V2) { f32(v.x); f32(v.y) }
    mutating func v3(_ v: V3) { f32(v.x); f32(v.y); f32(v.z) }
    /// Angle in radians packed to 16 bits.
    mutating func angle(_ a: Float) {
        var x = a.truncatingRemainder(dividingBy: 2 * .pi); if x < 0 { x += 2 * .pi }
        u16(UInt16(clampf(x / (2 * .pi) * 65535, 0, 65535)))
    }
    /// Short string (<= 255 UTF-8 bytes, longer is cut).
    mutating func str(_ s: String) {
        var u = Array(s.utf8); if u.count > 255 { u = Array(u.prefix(255)) }
        u8(UInt8(u.count)); bytes.append(contentsOf: u)
    }
    mutating func raw(_ b: [UInt8]) { u16(UInt16(min(b.count, 65535))); bytes.append(contentsOf: b.prefix(65535)) }
    var data: Data { Data(bytes) }
}

/// Reader that never crashes: reading past the end returns zeros and sets `ok = false`.
struct ByteReader {
    private let b: [UInt8]
    private(set) var i = 0
    private(set) var ok = true
    init(_ data: Data) { b = [UInt8](data) }
    init(bytes: [UInt8]) { b = bytes }
    var remaining: Int { b.count - i }

    mutating func u8() -> UInt8 { guard i < b.count else { ok = false; return 0 }; defer { i += 1 }; return b[i] }
    mutating func i8() -> Int8 { Int8(bitPattern: u8()) }
    mutating func bool() -> Bool { u8() != 0 }
    mutating func u16() -> UInt16 { let lo = UInt16(u8()); let hi = UInt16(u8()); return lo | (hi << 8) }
    mutating func u32() -> UInt32 { var v: UInt32 = 0; for s in stride(from: 0, to: 32, by: 8) { v |= UInt32(u8()) << UInt32(s) }; return v }
    mutating func i32() -> Int32 { Int32(bitPattern: u32()) }
    mutating func f32() -> Float { let f = Float(bitPattern: u32()); return f.isFinite ? f : 0 }
    mutating func f64() -> Double { var v: UInt64 = 0; for s in stride(from: 0, to: 64, by: 8) { v |= UInt64(u8()) << UInt64(s) }; let d = Double(bitPattern: v); return d.isFinite ? d : 0 }
    mutating func v2() -> V2 { V2(f32(), f32()) }
    mutating func v3() -> V3 { V3(f32(), f32(), f32()) }
    mutating func angle() -> Float { Float(u16()) / 65535 * 2 * .pi }
    mutating func str() -> String {
        let n = Int(u8()); guard n <= remaining else { ok = false; return "" }
        defer { i += n }
        return String(decoding: b[i..<(i + n)], as: UTF8.self)
    }
    mutating func raw() -> [UInt8] {
        let n = Int(u16()); guard n <= remaining else { ok = false; return [] }
        defer { i += n }
        return Array(b[i..<(i + n)])
    }
    /// Count prefix with a sanity cap so a corrupt packet can't allocate huge arrays.
    mutating func count(max m: Int) -> Int { let n = Int(u16()); if n > m { ok = false; return 0 }; return n }
}
