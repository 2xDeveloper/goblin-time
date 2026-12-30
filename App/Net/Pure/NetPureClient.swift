import Foundation
import simd

// Platform-free client logic: lobby mirror, snapshot buffer + interpolation, own-character prediction,
// 30 Hz input sending, local cooldown estimates.

struct NetPureClientFrame {
    var snapshot: WorldSnapshot       // interpolated, what to draw
    var latest: WorldSnapshot         // newest received
    var ownPos: V3?
    var ownYaw: Float?
    var events: [GameEvent]
    var slapCD: Float
    var abilityCD: Float
}

final class NetPureClient {
    let device: UInt32
    let level: Level
    private(set) var lobby = LobbyState()
    private(set) var lobbyVersion = 0
    private(set) var welcomed = false
    private(set) var seed: UInt32 = 0
    private(set) var results: DayResults?
    private(set) var resultsVersion = 0
    /// Set when the host's results message arrives before (or without) a snapshot in the results phase
    /// (snapshots are unreliable and the host's loop stops once its results screen is up).
    private var resultsHint: GamePhase?
    private(set) var kickReason: String?
    private var startFlag = false
    private var lastPhase: GamePhase = .lobby
    private(set) var inGame = false
    private(set) var interp = NetPureInterp()
    private(set) var predictor = NetPurePredictor()
    private var pendingEvents: [GameEvent] = []
    private var inputSeq: UInt32 = 0
    private var inputTimer: Float = 0
    private var slapCD: Float = 0
    private var abilityCD: Float = 0
    private(set) var garbageDropped = 0
    private(set) var lastInput = PlayerInput()

    /// Send to the host.
    var send: (NetMessage) -> Void = { _ in }

    init(device: UInt32, level: Level = .shared) {
        self.device = device
        self.level = level
    }

    var mySlot: Int? { lobby.slot(of: device) }

    /// The phase to show: the newest snapshot's, unless the results message says the day already ended.
    var effectivePhase: GamePhase? {
        guard let p = interp.latest?.global.phase else { return nil }
        if let h = resultsHint, p != .results && p != .gameOver && p != .prep { return h }
        return p
    }

    func sendHello(name: String, look: CharacterLook) {
        send(.hello(deviceID: device, name: NetPureLobby.cleanName(name), look: look, version: kProtocolVersion))
    }

    func sendBye() { send(.bye) }
    func pickRole(_ r: Role) { send(.pickRole(r)) }
    func buy(_ id: UpgradeID) { send(.buy(id)) }

    /// true once after the host started the game (or we joined mid-game).
    func takeStarted() -> Bool { defer { startFlag = false }; return startFlag }
    func takeKick() -> String? { defer { kickReason = nil }; return kickReason }

    func handle(_ data: Data, now: Double) {
        guard let m = NetMessage.decode(data) else { garbageDropped += 1; return }
        handle(m, now: now)
    }

    func handle(_ m: NetMessage, now: Double) {
        switch m {
        case .welcome:
            welcomed = true
        case let .lobby(l):
            lobby = l; lobbyVersion += 1
        case let .start(l, s):
            lobby = l; lobbyVersion += 1
            seed = s
            interp.reset(); predictor.reset(); pendingEvents.removeAll()
            results = nil; resultsVersion += 1; lastPhase = .lobby; resultsHint = nil
            inGame = true; startFlag = true
        case let .snapshot(s):
            guard inGame else { return }
            let ph = s.global.phase
            if ((lastPhase == .results || lastPhase == .gameOver) && (ph == .prep || ph == .shift || ph == .lastCall))
                || (ph == .prep && results != nil) {
                results = nil; resultsVersion += 1   // a new day started
                resultsHint = nil
            }
            if ph == .results || ph == .gameOver || ph == .prep { resultsHint = nil }
            lastPhase = ph
            interp.push(s, now: now)
        case let .events(e):
            guard inGame else { return }
            pendingEvents.append(contentsOf: e)
            if pendingEvents.count > 4000 { pendingEvents.removeFirst(pendingEvents.count - 4000) }
        case let .results(r):
            results = r; resultsVersion += 1
            resultsHint = r.lose != .none ? .gameOver : .results
        case let .kicked(reason):
            kickReason = reason
        case let .ping(t):
            send(.pong(t))
        default:
            break
        }
    }

    /// One render frame. Sends presses immediately and input at 30 Hz. nil until the first snapshot arrives.
    func frame(dt: Float, now: Double, stick: V2, presses: [ButtonPress]) -> NetPureClientFrame? {
        slapCD = max(0, slapCD - dt); abilityCD = max(0, abilityCD - dt)
        let slot = min(max(mySlot ?? 0, 0), 3)
        let role = Role(rawValue: UInt8(slot)) ?? .cook
        for p in presses {
            send(.press(p))
            switch p.button {
            case .slap: slapCD = Tune.slapCooldown
            case .ability:
                if let me = interp.latest?.player(slot: slot), me.carryKind == .extinguisher { break }
                abilityCD = NetPureHUD.abilityCooldown(role)
            default: break
            }
        }
        guard let snap = interp.advance(dt: Double(dt), now: now), let latest = interp.latest else { return nil }
        let move = CameraRig.stickToWorld(stick)
        let pose = predictor.update(latest: latest.player(slot: slot), interp: snap.player(slot: slot), global: latest.global, move: move, dt: dt, level: level)

        inputTimer += dt
        if inputTimer >= 1 / 30 {
            inputTimer = 0
            inputSeq &+= 1
            var inp = PlayerInput(seq: inputSeq)
            inp.move = move
            if let p = pose { inp.pos = p.pos; inp.yaw = p.yaw; inp.driving = p.driving }
            lastInput = inp
            send(.input(inp))
        }

        let ev = pendingEvents
        pendingEvents.removeAll(keepingCapacity: true)
        return NetPureClientFrame(snapshot: snap, latest: latest, ownPos: pose?.pos, ownYaw: pose?.yaw, events: ev, slapCD: slapCD, abilityCD: abilityCD)
    }
}
