import Foundation

/// Launch arguments for testing on the simulator (e.g. `xcrun simctl launch <udid> com.example.goblintime -autoplay -autopilot`).
enum DebugFlags {
    static let args = ProcessInfo.processInfo.arguments
    static func has(_ f: String) -> Bool { args.contains(f) }
    static func value(_ f: String) -> String? {
        guard let i = args.firstIndex(of: f), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    /// Start a solo game right away (skip menus).
    static var autoplay: Bool { has("-autoplay") }
    /// The local player is driven by the bot AI (for screenshots and soak tests).
    static var autopilot: Bool { has("-autopilot") }
    /// Start on this day (with matching unlocks/money).
    static var startDay: Int { Int(value("-day") ?? "") ?? 1 }
    /// Force GOBLIN TIME / the inspector a few seconds into the shift.
    static var goblin: Bool { has("-goblin") }
    static var inspector: Bool { has("-inspector") }
    /// Show one screen with fake data: title, customize, join, lobby, results, gameover.
    static var screen: String? { value("-screen") }
    /// Play this role in -autoplay (cook, cashier, janitor, security).
    static var role: Role {
        switch value("-role") ?? "" {
        case "cashier": return .cashier
        case "janitor": return .janitor
        case "security": return .security
        default: return .cook
        }
    }
    static var mute: Bool { has("-mute") }
    /// Seconds to fast-forward the simulation right after starting (screenshots of a busy shop).
    static var skip: Float { Float(value("-skip") ?? "") ?? 0 }
}

/// Camera rig shared by the view (where the camera sits) and input (which way "up" on the stick goes).
/// The camera sits on the +x+z side of the player, looking toward -x-z (north-west), tilted down.
enum CameraRig {
    static let yaw: Float = .pi / 4        // direction from target to camera, as a yaw
    static let pitch: Float = 50 * .pi / 180
    static let distance: Float = 28.3       // meters from the camera target
    static let fov: Float = 40              // vertical degrees (portrait: ~8.5 m of shop across the screen)
    /// Screen-space stick (x right, y up) -> world XZ move direction.
    static func stickToWorld(_ s: V2) -> V2 {
        let f = -dirOf(yaw: yaw)            // away from the camera
        let right = V2(-f.y, f.x)
        return right * s.x + f * s.y
    }
}
