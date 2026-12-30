import Foundation

/// Plain color (no UIKit so the simulation can build on its own). Components 0...1.
struct RGB: Equatable, Codable {
    var r: Float, g: Float, b: Float
    init(_ r: Float, _ g: Float, _ b: Float) { self.r = r; self.g = g; self.b = b }
    init(hex: UInt32) {
        r = Float((hex >> 16) & 0xFF) / 255
        g = Float((hex >> 8) & 0xFF) / 255
        b = Float(hex & 0xFF) / 255
    }
}

/// Face and body of a character. Players pick these on the Customize screen; everyone on staff wears the same uniform.
/// NPCs get a random look from their id (CharacterLook.random). All fields are indices; counts live in `CharacterLook.counts`.
struct CharacterLook: Equatable, Codable {
    var skin: UInt8 = 2        // Palette.skins
    var height: UInt8 = 1      // 0 short, 1 normal, 2 tall
    var width: UInt8 = 1       // 0 skinny, 1 normal, 2 wide
    var belly: UInt8 = 0       // 0 flat, 1 some, 2 big
    var headSize: UInt8 = 1    // 0 small, 1 normal, 2 big, 3 HUGE
    var eyes: UInt8 = 1        // 0 googly, 1+ natural styles (the default)
    var eyeColor: UInt8 = 0    // Palette.eyeColors
    var brows: UInt8 = 1       // 0 none, 1 thin, 2 thick, 3 unibrow, 4 worried
    var nose: UInt8 = 0        // 0 button, 1 big round, 2 long, 3 pointy, 4 none
    var mouth: UInt8 = 0       // 0 smile, 1 big grin (teeth), 2 flat, 3 open "O", 4 smirk, 5 buck teeth
    var hair: UInt8 = 1        // 0 bald, 1 buzz, 2 afro, 3 mohawk, 4 spiky, 5 long, 6 bun, 7 curly top, 8 mullet, 9 side part, 10 bob (complainers)
    var hairColor: UInt8 = 0   // Palette.hairColors
    var facial: UInt8 = 0      // 0 none, 1 mustache, 2 full beard, 3 goatee, 4 stubble
    var ears: UInt8 = 0        // 0 normal, 1 big
    // NPC clothes only (staff always wear the uniform)
    var shirt: UInt8 = 0       // Palette.shirts
    var pants: UInt8 = 0       // Palette.pants

    static let `default` = CharacterLook()

    /// Number of options per field, in field order. UI and view must use these.
    static let counts: [String: Int] = [
        "skin": Palette.skins.count, "height": 3, "width": 3, "belly": 3, "headSize": 4,
        "eyes": 6, "eyeColor": Palette.eyeColors.count, "brows": 5, "nose": 5, "mouth": 6,
        "hair": 11, "hairColor": Palette.hairColors.count, "facial": 5, "ears": 2,
        "shirt": Palette.shirts.count, "pants": Palette.pants.count,
    ]

    static func random(_ rng: inout Rng) -> CharacterLook {
        var l = CharacterLook()
        l.skin = UInt8(rng.int(Palette.skins.count))
        l.height = UInt8(rng.int(3))
        l.width = UInt8(rng.int(3))
        l.belly = UInt8(rng.chance(0.35) ? rng.int(3) : 0)
        l.headSize = UInt8(rng.chance(0.15) ? 2 + rng.int(2) : rng.int(3))
        l.eyes = UInt8(rng.int(6))
        l.eyeColor = UInt8(rng.int(Palette.eyeColors.count))
        l.brows = UInt8(rng.int(5))
        l.nose = UInt8(rng.int(5))
        l.mouth = UInt8(rng.int(6))
        l.hair = UInt8(rng.int(10))  // 10 (bob) is reserved for complainers
        l.hairColor = UInt8(rng.int(Palette.hairColors.count))
        l.facial = UInt8(rng.chance(0.3) ? 1 + rng.int(4) : 0)
        l.ears = UInt8(rng.chance(0.2) ? 1 : 0)
        l.shirt = UInt8(rng.int(Palette.shirts.count))
        l.pants = UInt8(rng.int(Palette.pants.count))
        return l
    }

    /// Look for an NPC from its seed. Complainers always get the bob and a frown.
    static func npc(seed: UInt32, type: CustomerType) -> CharacterLook {
        var rng = Rng(seed: UInt64(hash32(seed)) | 1)
        var l = random(&rng)
        switch type {
        case .complainer, .driver:
            l.hair = 10; l.hairColor = 3; l.mouth = 2; l.brows = 4
        case .gymBro:
            l.width = 2; l.belly = 0; l.hair = 1; l.shirt = 9
        case .thief:
            l.shirt = 10; l.pants = 0
        default: break
        }
        return l
    }

    var bytes: [UInt8] { [skin, height, width, belly, headSize, eyes, eyeColor, brows, nose, mouth, hair, hairColor, facial, ears, shirt, pants] }
    init() {}
    init(bytes b: [UInt8]) {
        func at(_ i: Int) -> UInt8 { i < b.count ? b[i] : 0 }
        skin = at(0); height = at(1); width = at(2); belly = at(3); headSize = at(4); eyes = at(5); eyeColor = at(6)
        brows = at(7); nose = at(8); mouth = at(9); hair = at(10); hairColor = at(11); facial = at(12); ears = at(13)
        shirt = at(14); pants = at(15)
        clampToCounts()
    }
    mutating func clampToCounts() {
        func c(_ v: inout UInt8, _ key: String) { let n = CharacterLook.counts[key] ?? 1; if Int(v) >= n { v = UInt8(n - 1) } }
        c(&skin, "skin"); c(&height, "height"); c(&width, "width"); c(&belly, "belly"); c(&headSize, "headSize")
        c(&eyes, "eyes"); c(&eyeColor, "eyeColor"); c(&brows, "brows"); c(&nose, "nose"); c(&mouth, "mouth")
        c(&hair, "hair"); c(&hairColor, "hairColor"); c(&facial, "facial"); c(&ears, "ears"); c(&shirt, "shirt"); c(&pants, "pants")
    }
}

/// Colors shared by the 3D view and the UI. Warm, bright, toy-like.
enum Palette {
    static let skins: [RGB] = [
        RGB(hex: 0xFFE0C4), RGB(hex: 0xF5C9A0), RGB(hex: 0xE3A97E), RGB(hex: 0xC68863),
        RGB(hex: 0x9C6644), RGB(hex: 0x7A4A2E), RGB(hex: 0x553220), RGB(hex: 0x9BE36B), // last one: alien green
    ]
    static let hairColors: [RGB] = [
        RGB(hex: 0x2B1D14), RGB(hex: 0x5A3A22), RGB(hex: 0x9A6B3F), RGB(hex: 0xF2D27A),
        RGB(hex: 0xE8E8E8), RGB(hex: 0xD9482B), RGB(hex: 0x3F7CFF), RGB(hex: 0xFF5FB4),
    ]
    static let eyeColors: [RGB] = [
        RGB(hex: 0x111111), RGB(hex: 0x3B6FB6), RGB(hex: 0x3E8E4B), RGB(hex: 0x7A4A1E),
        RGB(hex: 0x8A2BE2), RGB(hex: 0xC0392B),
    ]
    static let shirts: [RGB] = [
        RGB(hex: 0x4E8FF2), RGB(hex: 0x6CCB5F), RGB(hex: 0xF2C94C), RGB(hex: 0xF2994A),
        RGB(hex: 0xBB6BD9), RGB(hex: 0x56CCF2), RGB(hex: 0xEB5757), RGB(hex: 0xF7F7F7),
        RGB(hex: 0x333333), RGB(hex: 0x9B51E0), RGB(hex: 0x1E1E24),  // 10 = thief hoodie black
    ]
    static let pants: [RGB] = [
        RGB(hex: 0x2D3047), RGB(hex: 0x3D5A80), RGB(hex: 0x6B4F3A), RGB(hex: 0x8D99AE), RGB(hex: 0x1B1B1B),
    ]
    /// Staff uniform (same for everyone): red shirt, white collar/apron trim, dark pants.
    static let uniformShirt = RGB(hex: 0xE63946)
    static let uniformPants = RGB(hex: 0x22223B)
    /// Ring + name tag color per player slot.
    static let playerColors: [RGB] = [RGB(hex: 0x3FA7FF), RGB(hex: 0xFF4FA3), RGB(hex: 0x4BE37A), RGB(hex: 0xFFC93C)]
    static let goblinSkin = RGB(hex: 0x6DBE45)
    static let inspectorSuit = RGB(hex: 0x4A4E69)

    // UI gradient for the controls: purple -> pink
    static let uiPurple = RGB(hex: 0x7B2FF7)
    static let uiPink = RGB(hex: 0xF107A3)
    static let uiOrange = RGB(hex: 0xFF8A00)
}
