import Foundation
import SceneKit
import SwiftUI
import Combine
import UIKit

// The single object the UI talks to. Runs solo / host / client, the game loop
// (on SceneKit's render thread), networking, and publishes state for SwiftUI (main thread).
//
// Threading: `lock` guards everything below the published properties. The render thread (frame), the main
// thread (UI commands, pump timer) and nothing else touch host/client/renderer. MPC callbacks only push into
// NetMPC's inbox, which `pumpLocked` drains.

struct HostInfo: Identifiable, Equatable {
    let id: String          // stable per host (peer display name + hash)
    let name: String        // shown in the join list, e.g. "Sam's shop"
    let players: Int        // humans in that lobby
}

final class GameSession: ObservableObject {
    static let shared = GameSession()

    enum Screen: Equatable { case title, customize, join, lobby, game, results, gameOver }

    @Published var screen: Screen = .title
    @Published var profile: PlayerProfile = .default
    @Published var hosts: [HostInfo] = []
    @Published var lobby = LobbyState()
    @Published var isHost = false
    @Published var isSolo = false
    @Published var mySlot = 0
    @Published var hud = HUDState.empty
    @Published var hint = ""                // plain-language "what to do now" sentence (10 Hz)
    @Published var results: DayResults?
    @Published var status: String?          // "Connecting...", "Host left", etc.
    @Published var peerCount = 0

    /// Joystick + buttons from the UI (main thread) to the game loop.
    let input = LocalInput()
    let deviceID: UInt32 = UInt32.random(in: 1...UInt32.max)

    // MARK: Private state (guarded by `lock`)

    private let lock = NSRecursiveLock()
    private var mpc: NetMPC?
    private var host: NetPureHost?
    private var client: NetPureClient?
    private var hostKey: String?
    private var connectDeadline: Double = 0
    private var foundHosts: [String: HostInfo] = [:]
    private var renderer: WorldRenderer?
    private var frameDelegate: NetRenderDelegate?
    private weak var attachedView: SCNView?
    private var lastFrameTime: TimeInterval = 0
    private var hudAccum: Float = 1
    private var lastHUD = HUDState.empty
    private var lastHint = ""
    private var lastTrack: MusicTrack = .none
    private var slot = 0
    private var seenLobbyVersion = -1
    private var shownScreen: Screen = .title
    private var shownResultsVersion = -1
    private var advertisedHumans = -1
    private var dbgGoblin = false
    private var dbgInspector = false
    private var statusToken = 0
    private var pumpTimer: Timer?
    // TV dashboard (host/solo only)
    private let tvFeed = NetTVFeed()
    private var tvSnap: WorldSnapshot?
    private var tvNextBuild: Double = 0
    private var tvAddrCheck: Double = 0
    private var tvLevelVersion = -1

    init() {
        if let d = UserDefaults.standard.data(forKey: "profile.v1"),
           let p = try? JSONDecoder().decode(PlayerProfile.self, from: d) {
            profile = p
        }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.pump() }
        RunLoop.main.add(t, forMode: .common)
        pumpTimer = t
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.appWillResign() }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.appDidBecomeActive() }
        if DebugFlags.autoplay && DebugFlags.screen == nil {
            beginSolo(preferred: DebugFlags.role)
            startShift()
        }
    }

    // MARK: - Profile

    private var preferredRole: Role {
        let v = UserDefaults.standard.integer(forKey: "role.last")
        return Role(rawValue: UInt8(clamping: v)) ?? .cook
    }

    func saveProfile(_ p: PlayerProfile) {
        profile = p
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: "profile.v1") }
        lock.lock(); defer { lock.unlock() }
        host?.updateMyInfo(name: p.name, look: p.look)
        if let c = client, !c.inGame, c.welcomed { c.sendHello(name: p.name, look: p.look) }
    }

    // MARK: - Commands from the UI

    /// Solo: you + 3 bots. Goes to the lobby (role pick) as host without advertising.
    func playSolo() { beginSolo(preferred: preferredRole) }

    private func beginSolo(preferred: Role) {
        lock.lock(); defer { lock.unlock() }
        resetState(status: nil, to: .lobby)
        isSolo = true; isHost = true
        host = makeHost(preferred: preferred)
        publishHostLobby()
        tvStart()
    }

    /// Host for friends nearby: advertise, lobby.
    func hostGame() {
        lock.lock(); defer { lock.unlock() }
        resetState(status: nil, to: .lobby)
        isSolo = false; isHost = true
        host = makeHost(preferred: preferredRole)
        mpc = NetMPC(profileName: profile.name)
        advertisedHumans = -1
        publishHostLobby()
        tvStart()
    }

    /// Look for nearby hosts (fills `hosts`).
    func browse() {
        lock.lock(); defer { lock.unlock() }
        resetState(status: nil, to: .join)
        let m = NetMPC(profileName: profile.name)
        mpc = m
        m.startBrowsing()
    }

    func join(_ h: HostInfo) {
        lock.lock(); defer { lock.unlock() }
        guard let m = mpc, host == nil, client == nil else { return }
        let key = h.id
        let c = NetPureClient(device: deviceID)
        c.send = { [weak self] msg in
            guard let self = self, let m = self.mpc else { return }
            let data = msg.encode()
            m.send(data, to: key, reliable: msg.reliable || data.count > 24000)
        }
        client = c
        hostKey = key
        connectDeadline = ProcessInfo.processInfo.systemUptime + 20
        seenLobbyVersion = -1
        notice("Connecting...", seconds: 0)
        if !m.invite(hostID: key) {
            client = nil; hostKey = nil
            notice("That shop went away", seconds: 4)
        }
    }

    func pickRole(_ role: Role) {
        lock.lock(); defer { lock.unlock() }
        if let h = host {
            if h.pickRole(device: deviceID, role: role) { UserDefaults.standard.set(Int(role.rawValue), forKey: "role.last") }
        } else if let c = client {
            c.pickRole(role)
        }
    }

    /// Host only: lobby -> game (day 1).
    func startShift() {
        lock.lock(); defer { lock.unlock() }
        guard let h = host, !h.started else { return }
        h.startShift(seed: UInt32.random(in: 1...UInt32.max), day: DebugFlags.startDay)
        tvFeed.reset()
        if DebugFlags.autopilot { h.setLocalBot(true) }
        if DebugFlags.skip > 0 { h.fastForward(seconds: DebugFlags.skip) }
        resetFrameState()
        shownScreen = .game
        onMain { self.results = nil; self.screen = .game }
        AudioManager.shared.ui(.start)
        setMusic(.shift)
    }

    /// Host only: results -> next day.
    func nextDay() {
        lock.lock(); defer { lock.unlock() }
        guard let h = host, h.started else { return }
        h.nextDay()
        shownScreen = .game
        onMain { self.results = nil; self.screen = .game }
    }

    /// Host only: game over -> new game with the same crew.
    func playAgain() {
        lock.lock(); defer { lock.unlock() }
        guard let h = host, h.started else { return }
        h.restart()
        tvFeed.reset()
        dbgGoblin = false; dbgInspector = false
        shownScreen = .game
        onMain { self.results = nil; self.screen = .game }
    }

    /// Leave any session and go back to the title.
    func leave() {
        lock.lock(); defer { lock.unlock() }
        if let h = host, h.peerCount > 0 { h.broadcast(.kicked(reason: "Host left")) }
        if client != nil, hostKey != nil { client?.sendBye() }
        resetState(status: nil, to: .title)
    }

    func buy(_ id: UpgradeID) {
        lock.lock(); defer { lock.unlock() }
        if let h = host { h.buyLocal(id) } else if let c = client { c.buy(id) }
    }

    // MARK: - View attach

    /// GameSceneView calls these when its SCNView appears/disappears.
    func attach(view: SCNView) {
        lock.lock(); defer { lock.unlock() }
        attachedView?.delegate = nil     // never two loops: drop the previous view's delegate first
        let r = WorldRenderer(view: view, level: .shared)
        r.localSlot = slot
        r.players = (host?.lobby ?? client?.lobby ?? lobby).players
        renderer = r
        let d = NetRenderDelegate(session: self)
        frameDelegate = d
        attachedView = view
        view.delegate = d
        view.isPlaying = true
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60
        view.antialiasingMode = .multisampling4X
        lastFrameTime = 0
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// Called by SwiftUI when a view goes away. A late call for an old view must not tear down a newer one.
    func detach(view: SCNView) {
        lock.lock()
        let isCurrent = attachedView === view
        lock.unlock()
        if isCurrent { detach() } else { view.delegate = nil }
    }

    func detach() {
        lock.lock(); defer { lock.unlock() }
        attachedView?.delegate = nil
        attachedView = nil
        frameDelegate = nil
        renderer = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Lifecycle

    private func appWillResign() {
        input.setStick(.zero)
        lock.lock(); lastFrameTime = 0; lock.unlock()
        NetTV.shared.stop()
    }

    private func appDidBecomeActive() {
        lock.lock(); lastFrameTime = 0
        if host != nil { tvStart() }
        lock.unlock()
        pump()
    }

    // MARK: - Helpers

    private func onMain(_ f: @escaping () -> Void) {
        if Thread.isMainThread { f() } else { DispatchQueue.main.async(execute: f) }
    }

    /// Short message in `status`; `seconds` 0 = stays until replaced.
    private func notice(_ s: String, seconds: Double = 3.5) {
        statusToken += 1
        let tok = statusToken
        onMain { self.status = s }
        if seconds > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                guard let self = self else { return }
                self.lock.lock(); let same = self.statusToken == tok; self.lock.unlock()
                if same { self.status = nil }
            }
        }
    }

    private func resetFrameState() {
        lastFrameTime = 0; hudAccum = 1; lastHUD = .empty; lastHint = ""
        dbgGoblin = false; dbgInspector = false
        shownResultsVersion = -1
    }

    /// Stop everything and go to `target`. Lock held.
    private func resetState(status text: String?, to target: Screen) {
        mpc?.stop(after: 0.25)
        mpc = nil; host = nil; client = nil; hostKey = nil
        NetTV.shared.stop()
        tvSnap = nil; tvFeed.reset(); tvLevelVersion = -1
        foundHosts = [:]
        seenLobbyVersion = -1; advertisedHumans = -1; slot = 0
        resetFrameState()
        shownScreen = target
        statusToken += 1
        onMain {
            self.isHost = false; self.isSolo = false; self.peerCount = 0
            self.hosts = []; self.lobby = LobbyState(); self.mySlot = 0
            self.results = nil; self.hud = .empty; self.hint = ""
            self.status = nil
            self.screen = target
        }
        if let t = text { notice(t, seconds: 5) }
        setMusic(.menu)
    }

    private func setMusic(_ t: MusicTrack) {
        if t == lastTrack { return }
        lastTrack = t
        AudioManager.shared.playMusic(t)
    }

    private func makeHost(preferred: Role) -> NetPureHost {
        let h = NetPureHost(device: deviceID)
        h.setupLocal(name: profile.name, look: profile.look, preferred: preferred)
        h.send = { [weak self] peer, msg in
            guard let self = self, let m = self.mpc else { return }
            let data = msg.encode()
            m.send(data, to: peer, reliable: msg.reliable || data.count > 24000)
        }
        h.onNotice = { [weak self] s in self?.notice(s) }
        h.onLobbyChanged = { [weak self] in self?.publishHostLobby() }
        return h
    }

    private func publishHostLobby() {
        guard let h = host else { return }
        let l = h.lobby
        let s = h.mySlot ?? 0
        slot = s
        renderer?.players = l.players
        let pc = h.peerCount
        onMain { self.lobby = l; self.mySlot = s; self.peerCount = pc }
        if let m = mpc, h.humanCount != advertisedHumans {
            advertisedHumans = h.humanCount
            m.startAdvertising(info: ["n": l.hostName, "p": String(h.humanCount), "v": String(kProtocolVersion)])
        }
    }

    // MARK: - Pump (inbox, screen changes)

    private func pump() {
        lock.lock(); defer { lock.unlock() }
        pumpLocked()
    }

    private func pumpLocked() {
        let now = ProcessInfo.processInfo.systemUptime
        if let m = mpc {
            for ev in m.drain() { process(ev, now: now) }
        }
        if let c = client {
            if !c.welcomed && connectDeadline > 0 && now > connectDeadline { clientFailed("Couldn't connect") }
            else { clientPostPump(c) }
        }
        evaluateScreenLocked()
        tvTick(now: now)
    }

    // MARK: - TV dashboard

    private func tvStart() {
        tvNextBuild = 0; tvLevelVersion = -1
        NetTV.shared.start()
    }

    /// Builds the dashboard JSON at most ~4x/second (host/solo only). Called from the pump and the game loop; lock held.
    private func tvTick(now: Double) {
        guard let h = host, now >= tvNextBuild else { return }
        tvNextBuild = now + 0.25
        let tv = NetTV.shared
        if now >= tvAddrCheck { tvAddrCheck = now + 4; tv.refreshAddress() }
        let lv = Level.shared
        let ver = lv.openVersion
        if ver != tvLevelVersion {
            tvLevelVersion = ver
            tv.setLevel(NetTVState.levelJSON(lv))
        }
        let sim = h.started ? h.sim : nil
        let snap = sim == nil ? nil : tvSnap
        if let sn = snap { tvFeed.noteTasks(sn.global, lobby: h.lobby, now: now) }
        let json = NetTVState.build(lobby: h.lobby, sim: sim, snap: snap, results: h.lastResults, feed: tvFeed,
                                    ip: tv.currentIP, port: tv.currentPort, levelVersion: ver, shop: h.lobby.hostName, now: now)
        tv.setState(json)
    }

    private func process(_ ev: NetMPCEvent, now: Double) {
        switch ev {
        case let .data(peer, data):
            if let h = host { h.handle(data, from: peer, now: now) }
            else if let c = client, peer == hostKey { c.handle(data, now: now) }
        case let .connected(peer):
            if let c = client, peer == hostKey { c.sendHello(name: profile.name, look: profile.look) }
            else { host?.peerConnected(peer) }
        case let .disconnected(peer):
            if let h = host { h.peerDisconnected(peer) }
            else if client != nil, peer == hostKey { clientLostHost() }
        case let .hostFound(id, name, players, _):
            foundHosts[id] = HostInfo(id: id, name: name, players: players)
            publishHosts()
        case let .hostLost(id):
            foundHosts[id] = nil
            publishHosts()
        }
    }

    private func publishHosts() {
        let list = foundHosts.values.sorted { $0.name < $1.name }
        onMain { self.hosts = list }
    }

    private func clientPostPump(_ c: NetPureClient) {
        if c.lobbyVersion != seenLobbyVersion, let s = c.mySlot {
            seenLobbyVersion = c.lobbyVersion
            let l = c.lobby
            slot = s
            renderer?.players = l.players
            let pc = max(0, l.humanCount - 1)
            let toLobby = shownScreen == .join
            if toLobby { shownScreen = .lobby; statusToken += 1; connectDeadline = 0 }
            onMain {
                self.lobby = l; self.mySlot = s; self.peerCount = pc; self.isHost = false; self.isSolo = false
                if toLobby { self.status = nil; self.screen = .lobby }
            }
            if toLobby { AudioManager.shared.ui(.join) }
        }
        if let reason = c.takeKick() {
            resetState(status: reason, to: .title)
            return
        }
        if c.takeStarted() {
            resetFrameState()
            shownScreen = .game
            onMain { self.results = nil; self.screen = .game }
            AudioManager.shared.ui(.start)
        }
    }

    private func clientLostHost() {
        if let c = client, c.welcomed {
            resetState(status: "Host left", to: .title)
        } else {
            clientFailed("Couldn't connect")
        }
    }

    private func clientFailed(_ msg: String) {
        client = nil; hostKey = nil; connectDeadline = 0
        notice(msg, seconds: 4)
    }

    /// Which screen the game phase calls for. Works with or without a view attached.
    private func evaluateScreenLocked() {
        var phase: GamePhase? = nil
        var res: DayResults? = nil
        var resVersion = 0
        var goblin = false
        var clock: Float = 0
        if let h = host, let sim = h.sim {
            phase = sim.world.phase; res = h.lastResults; resVersion = res == nil ? 0 : sim.world.day + 1000
            goblin = sim.world.goblinTime > 0; clock = sim.world.clock
        } else if let c = client, c.inGame, let l = c.interp.latest {
            phase = c.effectivePhase ?? l.global.phase; res = c.results; resVersion = c.resultsVersion
            goblin = l.global.goblinTime > 0; clock = l.global.clock
        }
        guard let ph = phase else { return }
        var target: Screen = .game
        if ph == .results && res != nil { target = .results }
        if ph == .gameOver && res != nil { target = .gameOver }
        if target != shownScreen || (target != .game && resVersion != shownResultsVersion) {
            shownScreen = target
            shownResultsVersion = resVersion
            let r = target == .game ? nil : res
            onMain { self.results = r; self.screen = target }
        }
        switch ph {
        case .results: setMusic(.results)
        case .gameOver: setMusic(.gameOver)
        case .lobby: setMusic(.menu)
        case .prep, .shift, .lastCall:
            if goblin { setMusic(.goblin) }
            else if ph == .lastCall || (ph == .shift && Tune.shiftLength - clock <= 30) { setMusic(.rush) }
            else { setMusic(.shift) }
        }
    }

    // MARK: - Game loop (SceneKit render thread)

    func frame(time t: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        pumpLocked()
        guard let wr = renderer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var dt: Float = lastFrameTime == 0 ? 1.0 / 60 : Float(t - lastFrameTime)
        lastFrameTime = t
        if !dt.isFinite || dt <= 0 { dt = 1.0 / 60 }
        dt = min(dt, 0.1)

        let snap: WorldSnapshot
        let latest: WorldSnapshot
        var ownPos: V3? = nil
        var ownYaw: Float? = nil
        var events: [GameEvent] = []
        var slapCD: Float = 0
        var abilityCD: Float = 0

        if let h = host, h.started {
            let inp = input.drain()
            guard let f = h.step(dt: dt, now: now, localSlot: slot, localMove: CameraRig.stickToWorld(inp.stick), localPresses: inp.presses) else { return }
            snap = f.snapshot; latest = f.latest; events = f.events
            slapCD = f.slapCD; abilityCD = f.abilityCD
            debugHooks(h, latest)
            tvSnap = latest
            if let sim = h.sim { tvFeed.note(events: events, world: sim.world, lobby: h.lobby, now: now) }
        } else if let c = client, c.inGame {
            let inp = input.drain()
            guard let f = c.frame(dt: dt, now: now, stick: inp.stick, presses: inp.presses) else { return }
            snap = f.snapshot; latest = f.latest; events = f.events
            ownPos = f.ownPos; ownYaw = f.ownYaw
            slapCD = f.slapCD; abilityCD = f.abilityCD
        } else {
            return
        }

        wr.localSlot = slot
        wr.handle(events: events, snapshot: snap)
        wr.update(snapshot: snap, dt: dt, ownPos: ownPos, ownYaw: ownYaw)
        let listener = ownPos ?? snap.player(slot: slot)?.pos ?? V3.zero
        AudioManager.shared.handle(events: events, listener: listener, snapshot: snap)

        hudAccum += dt
        if hudAccum >= 0.1 {
            hudAccum = 0
            let hs = NetPureHUD.build(snapshot: latest, slot: slot, level: .shared, ownPos: ownPos, slapCD: slapCD, abilityCD: abilityCD)
            if hs != lastHUD {
                lastHUD = hs
                onMain { self.hud = hs }
            }
            let tip = GuideLogic.instruction(latest, slot: slot, ownPos: ownPos?.xz, level: .shared)
            if tip != lastHint {
                lastHint = tip
                onMain { self.hint = tip }
            }
        }
        evaluateScreenLocked()
    }

    private func debugHooks(_ h: NetPureHost, _ latest: WorldSnapshot) {
        guard let sim = h.sim, latest.global.phase == .shift else { return }
        if DebugFlags.goblin && !dbgGoblin && latest.global.clock >= 5 { dbgGoblin = true; Chaos.startGoblinTime(sim) }
        if DebugFlags.inspector && !dbgInspector && latest.global.clock >= 3 { dbgInspector = true; Chaos.spawnInspector(sim) }
    }
}
