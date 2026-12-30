import Foundation
import simd

// Platform-free host logic: lobby, peers, remote inputs, the fixed-step game loop and snapshot/event broadcasting.
// GameSession wires it to MultipeerConnectivity; Tests/HeadlessNet wires it to in-memory queues.

struct NetPureHostFrame {
    var snapshot: WorldSnapshot       // what the host's own screen draws (smoothed between sim ticks)
    var latest: WorldSnapshot         // newest sim state
    var events: [GameEvent]
    var results: DayResults?
    var slapCD: Float                 // local character cooldowns (seconds left)
    var abilityCD: Float
    var steps: Int
}

final class NetPureHost {
    let myDevice: UInt32
    let level: Level
    var lobby = LobbyState()
    private(set) var sim: Simulation?
    private(set) var seed: UInt32 = 0
    private(set) var lastResults: DayResults?

    /// Send one message to one peer (peer key = transport peer name).
    var send: (String, NetMessage) -> Void = { _, _ in }
    /// Human readable notices ("Sam joined").
    var onNotice: (String) -> Void = { _ in }
    var onLobbyChanged: () -> Void = {}

    private struct Remote {
        var input = PlayerInput()
        var hasInput = false
        var lastInputAt: Double = -100
        var usedSeq: UInt32 = .max
        var ePos: V3 = .zero
        var presses: [ButtonPress] = []
    }
    private var peers: [String: UInt32] = [:]       // hello'd transport peers -> device
    private var remote: [UInt32: Remote] = [:]
    private var localQueue: [ButtonPress] = []
    private var acc: Float = 0
    private var snapTimer: Float = 0
    private var pendingEvents: [GameEvent] = []
    private var prevSnap: WorldSnapshot?
    private var curSnap: WorldSnapshot?
    private var lastSentTick: UInt32 = 0
    private let stale: Double = 0.6

    // Debug / test counters.
    private(set) var pressesDelivered: [Int: Int] = [:]
    private(set) var garbageDropped = 0
    private(set) var lastInputs: [Int: PlayerFrame] = [:]   // what the last sim tick was fed (tests)

    init(device: UInt32, level: Level = .shared) {
        self.myDevice = device
        self.level = level
    }

    var peerCount: Int { peers.count }
    var humanCount: Int { lobby.humanCount }
    var started: Bool { sim != nil }
    var mySlot: Int? { lobby.slot(of: myDevice) }

    // MARK: Lobby

    func setupLocal(name: String, look: CharacterLook, preferred: Role) {
        var l = LobbyState()
        l.hostName = NetPureLobby.cleanName(name) + "'s shop"
        NetPureLobby.join(&l, device: myDevice, name: name, look: look, isHost: true, preferred: preferred)
        lobby = l
    }

    func updateMyInfo(name: String, look: CharacterLook) {
        guard let s = mySlot else { return }
        lobby.players[s].name = NetPureLobby.cleanName(name)
        lobby.players[s].look = look
        lobby.hostName = NetPureLobby.cleanName(name) + "'s shop"
        broadcastLobby()
    }

    @discardableResult
    func pickRole(device: UInt32, role: Role) -> Bool {
        guard sim == nil else { return false }
        guard NetPureLobby.pick(&lobby, device: device, role: role) != nil else { return false }
        broadcastLobby()
        return true
    }

    func broadcastLobby() {
        broadcast(.lobby(lobby))
        onLobbyChanged()
    }

    func broadcast(_ m: NetMessage) {
        for p in peers.keys { send(p, m) }
    }

    // MARK: Peers

    /// Transport says a peer connected. We wait for its hello before doing anything.
    func peerConnected(_ peer: String) {}

    func peerDisconnected(_ peer: String) { drop(peer, notice: true) }

    private func drop(_ peer: String, notice: Bool) {
        guard let dev = peers.removeValue(forKey: peer) else { return }
        remote[dev] = nil
        guard let slot = lobby.slot(of: dev) else { return }
        let name = lobby.players[slot].name
        NetPureLobby.leave(&lobby, device: dev, keepLook: sim != nil)
        if let sim = sim {
            let info = lobby.players[slot]
            sim.setBot(slot: slot, true, info: info)
        }
        if notice { onNotice("\(name) left. A bot took the job.") }
        broadcastLobby()
    }

    /// Everything arriving from a peer. Garbage is dropped.
    func handle(_ data: Data, from peer: String, now: Double) {
        guard let m = NetMessage.decode(data) else { garbageDropped += 1; return }
        handle(m, from: peer, now: now)
    }

    func handle(_ m: NetMessage, from peer: String, now: Double) {
        if case let .hello(device, name, look, version) = m {
            hello(peer: peer, device: device, name: name, look: look, version: version)
            return
        }
        guard let dev = peers[peer] else { return }   // not introduced yet
        switch m {
        case let .pickRole(r):
            pickRole(device: dev, role: r)
        case let .input(i):
            var r = remote[dev] ?? Remote()
            if !r.hasInput || Int32(bitPattern: i.seq &- r.input.seq) > 0 {
                r.input = i; r.hasInput = true; r.lastInputAt = now
                var p = r.input
                if !(p.move.x.isFinite && p.move.y.isFinite) { p.move = .zero }
                if !(p.pos.x.isFinite && p.pos.z.isFinite) { p.driving = false }
                r.input = p
            }
            remote[dev] = r
        case let .press(p):
            var r = remote[dev] ?? Remote()
            if r.presses.count < 48 { r.presses.append(p) }
            remote[dev] = r
        case let .buy(u):
            if let sim = sim, let slot = lobby.slot(of: dev) { sim.buy(slot: slot, u) }
        case .bye:
            drop(peer, notice: true)
        case let .ping(t):
            send(peer, .pong(t))
        default:
            break
        }
    }

    private func hello(peer: String, device: UInt32, name: String, look: CharacterLook, version: UInt16) {
        guard version == kProtocolVersion else {
            send(peer, .kicked(reason: "Different app version. Update the game on both phones."))
            return
        }
        guard device != 0, device != myDevice else { return }
        // Same phone reconnecting on a new transport peer: forget the old one.
        for (p, d) in peers where d == device && p != peer { peers[p] = nil }
        let existing = lobby.slot(of: device)
        guard let slot = NetPureLobby.join(&lobby, device: device, name: name, look: look) else {
            send(peer, .kicked(reason: "Shop is full (4 players)."))
            return
        }
        peers[peer] = device
        remote[device] = remote[device] ?? Remote()
        send(peer, .welcome(deviceID: device))
        if let sim = sim {
            lobby.started = true
            sim.setBot(slot: slot, false, info: lobby.players[slot])
            send(peer, .start(lobby, seed: seed))
            if let r = lastResults, sim.world.phase == .results || sim.world.phase == .gameOver { send(peer, .results(r)) }
        }
        if existing == nil { onNotice("\(lobby.players[slot].name) joined") }
        broadcastLobby()
    }

    // MARK: Game

    /// Host only: lobby -> game.
    func startShift(seed: UInt32, day: Int) {
        guard sim == nil else { return }
        self.seed = seed
        lobby.started = true
        let s = Simulation(players: lobby.players, seed: seed, level: level)
        s.start(day: day)
        sim = s
        acc = 0; snapTimer = 0; prevSnap = nil; curSnap = nil; lastSentTick = 0
        pendingEvents.removeAll()
        broadcast(.start(lobby, seed: seed))
        onLobbyChanged()
    }

    /// Run the sim ahead with nobody pressing anything (debug -skip). Stops early at the end of a day.
    func fastForward(seconds: Float) {
        guard let sim = sim else { return }
        let h = 1 / Tune.tickRate
        var t: Float = 0
        while t < seconds {
            sim.tick(dt: h, inputs: [:])
            t += h
            _ = sim.takeEvents()
            if sim.world.pendingResults != nil { break }
        }
        prevSnap = nil; curSnap = nil
    }

    func nextDay() { sim?.nextDay(); lastResults = nil }
    func restart() { sim?.restart(); lastResults = nil }
    func buyLocal(_ id: UpgradeID) { if let s = mySlot { sim?.buy(slot: s, id) } }
    func setLocalBot(_ on: Bool) { if let s = mySlot { sim?.setBot(slot: s, on) } }

    private func buildInputs(now: Double, localSlot: Int, localMove: V2, drainLocal: Bool) -> [Int: PlayerFrame] {
        var inputs: [Int: PlayerFrame] = [:]
        var lf = PlayerFrame()
        lf.move = localMove
        if drainLocal && !localQueue.isEmpty { lf.presses = localQueue; localQueue.removeAll(keepingCapacity: true) }
        inputs[localSlot] = lf
        for (dev, r0) in remote {
            guard let slot = lobby.slot(of: dev), slot != localSlot else { continue }
            var r = r0
            var f = PlayerFrame()
            let fresh = r.hasInput && now - r.lastInputAt < stale
            if fresh {
                f.move = r.input.move
                if r.input.driving {
                    // The client's reported position arrives with random delay. Dead-reckon along its stick every tick and
                    // pull gently toward each new report, so the character doesn't jitter with the network.
                    if r.usedSeq == .max {
                        r.usedSeq = r.input.seq; r.ePos = r.input.pos
                    } else {
                        if let sim = sim, let c = sim.world.staff(slot: slot) {
                            let m = r.input.move
                            // Start from where the sim actually left the character (wall-collided), not from the
                            // old estimate: otherwise pushing into a wall piles the estimate up inside it and the
                            // collision shoves the character out the far side.
                            let base = c.mode == .normal ? V3(c.pos.x, 0, c.pos.z) : r.ePos
                            r.ePos = base + V3(m.x, 0, m.y) * sim.world.moveSpeed(c) * (1 / Tune.tickRate)
                        }
                        if r.input.seq != r.usedSeq {
                            r.usedSeq = r.input.seq
                            let err = r.input.pos - r.ePos
                            if simd_length(err.xz) > 1.5 { r.ePos = r.input.pos } else { r.ePos += V3(err.x, 0, err.z) * 0.35 }
                        }
                    }
                    f.clientPos = r.ePos; f.clientYaw = r.input.yaw
                } else {
                    r.usedSeq = .max      // not driving (knocked, held...): reseed from the report when they walk again
                }
            } else {
                r.usedSeq = .max
            }
            if !r.presses.isEmpty {
                f.presses = r.presses
                pressesDelivered[slot, default: 0] += r.presses.count
                r.presses.removeAll(keepingCapacity: true)
            }
            remote[dev] = r
            inputs[slot] = f
        }
        return inputs
    }

    /// One render frame: fixed-step sim ticks, snapshot/event broadcast, results. nil when no game is running.
    func step(dt: Float, now: Double, localSlot: Int, localMove: V2, localPresses: [ButtonPress]) -> NetPureHostFrame? {
        guard let sim = sim else { return nil }
        if !localPresses.isEmpty {
            localQueue.append(contentsOf: localPresses)
            if localQueue.count > 64 { localQueue.removeFirst(localQueue.count - 64) }
        }
        let h = 1 / Tune.tickRate
        acc = min(acc + max(dt, 0), h * 4)
        var steps = 0
        while acc >= h && steps < 4 {
            acc -= h
            steps += 1
            let inputs = buildInputs(now: now, localSlot: localSlot, localMove: localMove, drainLocal: steps == 1)
            lastInputs = inputs
            sim.tick(dt: h, inputs: inputs)
        }
        if steps > 0 || curSnap == nil {
            let s = sim.makeSnapshot()
            prevSnap = curSnap ?? s
            curSnap = s
        }
        guard let cur = curSnap else { return nil }

        let events = sim.takeEvents()
        if !peers.isEmpty && !events.isEmpty {
            pendingEvents.append(contentsOf: events)
            if pendingEvents.count > 3000 { pendingEvents.removeFirst(pendingEvents.count - 3000) }
        }
        let results = sim.takeResults()
        if let r = results {
            lastResults = r
            broadcast(.results(r))
        }

        snapTimer += dt
        // The day just ended: the host's loop stops when its results screen shows, so push the final state out now.
        if results != nil { snapTimer = 1 }
        if snapTimer >= 1 / Tune.snapshotRate {
            snapTimer = 0
            if !peers.isEmpty {
                if !pendingEvents.isEmpty { broadcast(.events(pendingEvents)); pendingEvents.removeAll(keepingCapacity: true) }
                if cur.tick != lastSentTick { broadcast(.snapshot(cur)); lastSentTick = cur.tick }
            }
        }

        var view = cur
        if let p = prevSnap, p.tick != cur.tick {
            view = NetPureInterp.mix(p, cur, saturate(acc / h))
        }
        let me = sim.world.staff(slot: localSlot)
        return NetPureHostFrame(snapshot: view, latest: cur, events: events, results: results,
                                slapCD: me?.slapCD ?? 0, abilityCD: me?.abilityCD ?? 0, steps: steps)
    }
}
