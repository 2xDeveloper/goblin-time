import Foundation

// Network protocol. Player slot == role raw value (0 cook, 1 cashier, 2 janitor, 3 security).
// Every phone has a random `deviceID` (UInt32) so the host can tell players apart across role switches.

let kProtocolVersion: UInt16 = 3

struct PlayerInfo: Equatable {
    var slot: UInt8                 // == role.rawValue
    var name: String
    var look: CharacterLook
    var isBot: Bool
    var deviceID: UInt32            // 0 for bots
    var isHost: Bool = false
    var connected: Bool = true

    var role: Role { Role(rawValue: slot) ?? .cook }

    static func bot(_ role: Role) -> PlayerInfo {
        let names = ["Clanky", "Botrick", "Unit 67", "Gary.exe"]
        var rng = Rng(seed: UInt64(role.rawValue) * 7919 + 13)
        var look = CharacterLook.random(&rng)
        look.hair = UInt8([1, 4, 0, 1][Int(role.rawValue)])
        return PlayerInfo(slot: role.rawValue, name: names[Int(role.rawValue)], look: look, isBot: true, deviceID: 0)
    }
}

struct LobbyState: Equatable {
    var players: [PlayerInfo] = Role.allCases.map { PlayerInfo.bot($0) }   // always 4, index = slot = role
    var hostName: String = ""
    var started = false

    func slot(of device: UInt32) -> Int? { players.firstIndex { !$0.isBot && $0.deviceID == device } }
    var humanCount: Int { players.filter { !$0.isBot }.count }
}

/// Continuous input from a client, sent ~30x/second (unreliable). `pos`/`yaw` are only used while the
/// client is driving its own character (its snapshot mode is .normal).
struct PlayerInput {
    var seq: UInt32 = 0
    var move: V2 = .zero            // world-space XZ direction, length 0...1 (already rotated by the camera)
    var pos: V3 = .zero
    var yaw: Float = 0
    var driving = false
}

struct DayResults {
    var day = 1
    var earned = 0
    var rent = 0
    var paidRent = true
    var moneyAfter = 0
    var rep: Float = 0
    var served = 0
    var lost = 0
    var lose: LoseReason = .none
    var wages = 0                   // hired staff paid tonight
    var awards: [Award] = []
    var stats: [PlayerStats] = Array(repeating: PlayerStats(), count: 4)
}

enum NetMessage {
    // client -> host
    case hello(deviceID: UInt32, name: String, look: CharacterLook, version: UInt16)
    case pickRole(Role)
    case input(PlayerInput)
    case press(ButtonPress)
    case buy(UpgradeID)
    case bye
    // host -> clients
    case welcome(deviceID: UInt32)
    case lobby(LobbyState)
    case start(LobbyState, seed: UInt32)
    case snapshot(WorldSnapshot)
    case events([GameEvent])
    case results(DayResults)
    case kicked(reason: String)
    // either way
    case ping(UInt32)
    case pong(UInt32)

    /// Should this go over the reliable channel?
    var reliable: Bool {
        switch self {
        case .input, .snapshot, .ping, .pong: return false
        default: return true
        }
    }

    func encode() -> Data {
        var w = ByteWriter(capacity: 512)
        switch self {
        case let .hello(id, name, look, v): w.u8(1); w.u32(id); w.str(name); w.raw(look.bytes); w.u16(v)
        case let .pickRole(r): w.u8(2); w.u8(r.rawValue)
        case let .input(i): w.u8(3); w.u32(i.seq); w.v2(i.move); w.v3(i.pos); w.f32(i.yaw); w.bool(i.driving)
        case let .press(p): w.u8(4); w.u8(p.button.rawValue); w.u8(p.emote.rawValue)
        case let .buy(u): w.u8(5); w.u8(u.rawValue)
        case .bye: w.u8(6)
        case let .welcome(id): w.u8(20); w.u32(id)
        case let .lobby(l): w.u8(21); Self.writeLobby(l, &w)
        case let .start(l, seed): w.u8(22); Self.writeLobby(l, &w); w.u32(seed)
        case let .snapshot(s): w.u8(23); s.encode(into: &w)
        case let .events(evs): w.u8(24); w.u16(UInt16(min(evs.count, 2000))); for e in evs.prefix(2000) { e.encode(into: &w) }
        case let .results(r): w.u8(25); Self.writeResults(r, &w)
        case let .kicked(reason): w.u8(26); w.str(reason)
        case let .ping(t): w.u8(40); w.u32(t)
        case let .pong(t): w.u8(41); w.u32(t)
        }
        return w.data
    }

    static func decode(_ data: Data) -> NetMessage? {
        var r = ByteReader(data)
        let tag = r.u8()
        let m: NetMessage?
        switch tag {
        case 1: m = .hello(deviceID: r.u32(), name: r.str(), look: CharacterLook(bytes: r.raw()), version: r.u16())
        case 2: m = Role(rawValue: r.u8()).map { .pickRole($0) }
        case 3: m = .input(PlayerInput(seq: r.u32(), move: r.v2(), pos: r.v3(), yaw: r.f32(), driving: r.bool()))
        case 4: m = .press(ButtonPress(button: ButtonKind(rawValue: r.u8()) ?? .slap, emote: Emote(rawValue: r.u8()) ?? .none))
        case 5: m = UpgradeID(rawValue: r.u8()).map { .buy($0) }
        case 6: m = .bye
        case 20: m = .welcome(deviceID: r.u32())
        case 21: m = .lobby(readLobby(&r))
        case 22: let l = readLobby(&r); m = .start(l, seed: r.u32())
        case 23: m = WorldSnapshot.decode(from: &r).map { .snapshot($0) }
        case 24:
            let n = r.count(max: 2000); var evs: [GameEvent] = []; evs.reserveCapacity(n)
            for _ in 0..<n { evs.append(GameEvent.decode(from: &r)) }
            m = .events(evs)
        case 25: m = .results(readResults(&r))
        case 26: m = .kicked(reason: r.str())
        case 40: m = .ping(r.u32())
        case 41: m = .pong(r.u32())
        default: m = nil
        }
        return r.ok ? m : nil
    }

    private static func writeLobby(_ l: LobbyState, _ w: inout ByteWriter) {
        w.str(l.hostName); w.bool(l.started); w.u8(UInt8(l.players.count))
        for p in l.players { w.u8(p.slot); w.str(p.name); w.raw(p.look.bytes); w.bool(p.isBot); w.u32(p.deviceID); w.bool(p.isHost); w.bool(p.connected) }
    }
    private static func readLobby(_ r: inout ByteReader) -> LobbyState {
        var l = LobbyState(); l.hostName = r.str(); l.started = r.bool()
        let n = min(Int(r.u8()), 8); var ps: [PlayerInfo] = []
        for _ in 0..<n {
            ps.append(PlayerInfo(slot: r.u8(), name: r.str(), look: CharacterLook(bytes: r.raw()), isBot: r.bool(), deviceID: r.u32(), isHost: r.bool(), connected: r.bool()))
        }
        if ps.count == 4 { l.players = ps }
        return l
    }
    private static func writeResults(_ d: DayResults, _ w: inout ByteWriter) {
        w.u16(UInt16(d.day)); w.i32(Int32(d.earned)); w.i32(Int32(d.rent)); w.bool(d.paidRent); w.i32(Int32(d.moneyAfter)); w.f32(d.rep)
        w.u16(UInt16(d.served)); w.u16(UInt16(d.lost)); w.u8(d.lose.rawValue); w.i32(Int32(d.wages))
        w.u8(UInt8(min(d.awards.count, 32))); for a in d.awards.prefix(32) { w.u8(UInt8(a.slot)); w.str(a.title); w.str(a.detail) }
        w.u8(UInt8(d.stats.count))
        for s in d.stats {
            for v in [s.pizzasMade, s.pizzasDelivered, s.cashCollected, s.slaps, s.teamSlaps, s.timesKnocked, s.slips, s.yeets,
                      s.troubleStopped, s.goblinsBonked, s.messesCleaned, s.tablesCleaned, s.pizzasEaten, s.emotes, s.burnt, s.customersSlapped] { w.i32(v) }
            w.f32(s.distance)
        }
    }
    private static func readResults(_ r: inout ByteReader) -> DayResults {
        var d = DayResults()
        d.day = Int(r.u16()); d.earned = Int(r.i32()); d.rent = Int(r.i32()); d.paidRent = r.bool(); d.moneyAfter = Int(r.i32()); d.rep = r.f32()
        d.served = Int(r.u16()); d.lost = Int(r.u16()); d.lose = LoseReason(rawValue: r.u8()) ?? .none; d.wages = Int(r.i32())
        let na = Int(r.u8()); for _ in 0..<na { d.awards.append(Award(slot: Int(r.u8()), title: r.str(), detail: r.str())) }
        let ns = min(Int(r.u8()), 8); var stats: [PlayerStats] = []
        for _ in 0..<ns {
            var s = PlayerStats()
            s.pizzasMade = r.i32(); s.pizzasDelivered = r.i32(); s.cashCollected = r.i32(); s.slaps = r.i32(); s.teamSlaps = r.i32()
            s.timesKnocked = r.i32(); s.slips = r.i32(); s.yeets = r.i32(); s.troubleStopped = r.i32(); s.goblinsBonked = r.i32()
            s.messesCleaned = r.i32(); s.tablesCleaned = r.i32(); s.pizzasEaten = r.i32(); s.emotes = r.i32(); s.burnt = r.i32()
            s.customersSlapped = r.i32(); s.distance = r.f32()
            stats.append(s)
        }
        if !stats.isEmpty { d.stats = stats }
        return d
    }
}

/// Thread-safe box the UI writes (main thread) and the game loop reads (render thread).
final class LocalInput {
    private let lock = NSLock()
    private var _stick = V2.zero
    private var _presses: [ButtonPress] = []

    /// Screen-space stick: x right, y up, length 0...1.
    func setStick(_ v: V2) { lock.lock(); _stick = v; lock.unlock() }
    func press(_ b: ButtonKind, emote: Emote = .none) { lock.lock(); _presses.append(ButtonPress(button: b, emote: emote)); lock.unlock() }
    /// Returns the current stick and all presses since the last call.
    func drain() -> (stick: V2, presses: [ButtonPress]) {
        lock.lock(); defer { lock.unlock() }
        let p = _presses; _presses.removeAll(keepingCapacity: true)
        return (_stick, p)
    }
    var stick: V2 { lock.lock(); defer { lock.unlock() }; return _stick }
}
