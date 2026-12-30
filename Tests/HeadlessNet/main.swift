import Foundation
import simd

// Net tests: a loopback host + 3 fake clients exchanging real encoded NetMessages through an in-memory network
// with random delay, reordering and drops on unreliable messages. Prints PASS/FAIL lines.
//   bash tools/headless.sh Tests/HeadlessNet

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "PASS " : "FAIL ") + name + (detail.isEmpty ? "" : "  [" + detail + "]"))
    if !ok { failures += 1 }
}
func f2(_ v: Float) -> String { String(format: "%.3f", v) }

// MARK: - Fake network

final class FakeNet {
    struct Packet { var at: Double; var order: Int; var from: String; var to: String; var data: Data }
    var queue: [Packet] = []
    var rng = Rng(seed: 99)
    var drop: Float = 0.12
    var baseDelay = 0.025
    var jitter = 0.04
    var counter = 0
    var lastReliable: [String: Double] = [:]
    var now: Double = 0
    var sent = 0, dropped = 0, delivered = 0
    var toHost: (String, Data) -> Void = { _, _ in }
    var toClient: [String: (Data) -> Void] = [:]
    var cut: Set<String> = []

    func send(from: String, to: String, _ msg: NetMessage) {
        if cut.contains(from) || cut.contains(to) { return }
        let data = msg.encode()
        sent += 1
        var at = now + baseDelay + Double(rng.float()) * jitter
        if msg.reliable {
            let k = from + ">" + to
            at = max(at, (lastReliable[k] ?? 0) + 0.0001)
            lastReliable[k] = at
        } else if rng.float() < drop {
            dropped += 1
            return
        }
        counter += 1
        queue.append(Packet(at: at, order: counter, from: from, to: to, data: data))
    }

    func deliver() {
        if queue.isEmpty { return }
        var due: [Packet] = []
        var rest: [Packet] = []
        for p in queue { if p.at <= now { due.append(p) } else { rest.append(p) } }
        queue = rest
        due.sort { $0.at != $1.at ? $0.at < $1.at : $0.order < $1.order }
        for p in due {
            delivered += 1
            if p.to == "H" { toHost(p.from, p.data) } else { toClient[p.to]?(p.data) }
        }
    }
}

final class FakeClient {
    let name: String
    let core: NetPureClient
    var stick = V2.zero
    var presses: [ButtonPress] = []
    var prevPos: [EntityID: V3] = [:]
    var maxStep: Float = 0
    var maxStepInfo = ""
    var backwardsTime = 0
    var lastSnapTime: Double = -1
    var frames = 0
    var maxOwnStep: Float = 0
    var lastOwn: V3?
    var eventsSeen = 0
    var latestSeen: WorldSnapshot?
    init(name: String, device: UInt32) { self.name = name; core = NetPureClient(device: device) }
}

let net = FakeNet()
let host = NetPureHost(device: 1000)
host.setupLocal(name: "Hosty", look: .default, preferred: .cook)
host.send = { peer, msg in net.send(from: "H", to: peer, msg) }
var notices: [String] = []
host.onNotice = { notices.append($0) }
net.toHost = { from, data in host.handle(data, from: from, now: net.now) }

var clients: [String: FakeClient] = [:]
func addClient(_ name: String, device: UInt32) -> FakeClient {
    let c = FakeClient(name: name, device: device)
    c.core.send = { msg in net.send(from: name, to: "H", msg) }
    net.toClient[name] = { data in c.core.handle(data, now: net.now) }
    clients[name] = c
    host.peerConnected(name)
    c.core.sendHello(name: name, look: .default)
    return c
}

var hostMove = V2.zero
var hostPresses: [ButtonPress] = []
var lastHostFrame: NetPureHostFrame?
var slapSeenOnHost = false
var watchSlot = -1

func runFrames(_ n: Int, dt: Float = 1.0 / 60) {
    for _ in 0..<n {
        net.now += Double(dt)
        net.deliver()
        let hp = hostPresses; hostPresses = []
        if host.started, let f = host.step(dt: dt, now: net.now, localSlot: host.mySlot ?? 0, localMove: hostMove, localPresses: hp) {
            lastHostFrame = f
            if watchSlot >= 0, f.steps > 0, let fr = host.lastInputs[watchSlot], fr.presses.contains(where: { $0.button == .slap }) { slapSeenOnHost = true }
        }
        for c in clients.values where c.core.inGame {
            let pr = c.presses; c.presses = []
            guard let f = c.core.frame(dt: dt, now: net.now, stick: c.stick, presses: pr) else { continue }
            c.frames += 1
            c.eventsSeen += f.events.count
            c.latestSeen = f.latest
            if f.snapshot.time < c.lastSnapTime - 1e-9 { c.backwardsTime += 1 }
            c.lastSnapTime = f.snapshot.time
            for ch in f.snapshot.chars {
                if let p = c.prevPos[ch.id] { let d = simd_distance(p, ch.pos); if d > c.maxStep { c.maxStep = d; c.maxStepInfo = "char \(ch.id) slot \(ch.slot) at t=\(f2(Float(net.now))) renderT=\(f2(Float(f.snapshot.time))) latestT=\(f2(Float(f.latest.time)))" } }
                c.prevPos[ch.id] = ch.pos
            }
            if let o = f.ownPos {
                if let lo = c.lastOwn, c.core.predictor.predicting { c.maxOwnStep = max(c.maxOwnStep, simd_distance(lo, o)) }
                c.lastOwn = o
            }
        }
    }
}

// MARK: - 1. Lobby

print("== lobby ==")
let c1 = addClient("C1", device: 2001)
runFrames(30)
check("host sees hello, 2 humans", host.humanCount == 2, "humans=\(host.humanCount)")
check("c1 got first free role (cashier=1)", host.lobby.slot(of: 2001) == 1, "slot=\(String(describing: host.lobby.slot(of: 2001)))")
check("c1 lobby mirrors host", c1.core.lobby == host.lobby)
check("c1 knows its slot", c1.core.mySlot == 1)

c1.core.pickRole(.security)
runFrames(30)
check("c1 switched to security (slot 3)", host.lobby.slot(of: 2001) == 3 && host.lobby.players[1].isBot, "slot=\(String(describing: host.lobby.slot(of: 2001)))")
check("c1 mirrors the switch", c1.core.mySlot == 3 && c1.core.lobby == host.lobby)
check("old slot is a plain bot again", host.lobby.players[1].deviceID == 0 && host.lobby.players[1].slot == 1)

c1.core.pickRole(.cook)    // host's job: refused
runFrames(20)
check("pick of a human's role is refused", host.lobby.slot(of: 2001) == 3)

let c2 = addClient("C2", device: 2002)
let c3 = addClient("C3", device: 2003)
runFrames(40)
check("4 humans", host.humanCount == 4, "humans=\(host.humanCount)")
var slots = Set<Int>()
for d: UInt32 in [1000, 2001, 2002, 2003] { if let s = host.lobby.slot(of: d) { slots.insert(s) } }
check("every human has a unique slot", slots.count == 4)
check("all clients see the same lobby", c1.core.lobby == host.lobby && c2.core.lobby == host.lobby && c3.core.lobby == host.lobby)

let c4 = addClient("C4", device: 2004)
runFrames(30)
check("5th phone gets kicked (full)", c4.core.takeKick() != nil)
check("still 4 humans", host.humanCount == 4)
host.peerDisconnected("C4")   // transport would report this
host.handle(NetMessage.hello(deviceID: 2099, name: "Old", look: .default, version: 99).encode(), from: "CX", now: net.now)
runFrames(10)
check("version mismatch refused", host.lobby.slot(of: 2099) == nil)
check("the host can't take a role another human has", !host.pickRole(device: 1000, role: .security))

// MARK: - 2. Start

print("== start ==")
host.startShift(seed: 4242, day: 1)
runFrames(30)
check("host sim exists with 4 staff", host.sim?.world.staffMembers.count == 4)
check("all humans are not bots", (0..<4).allSatisfy { host.sim?.world.players[$0].isBot == false })
check("clients entered the game", [c1, c2, c3].allSatisfy { $0.core.inGame })
check("clients got the start flag", [c1, c2, c3].allSatisfy { $0.core.takeStarted() })
check("clients received snapshots", [c1, c2, c3].allSatisfy { $0.core.interp.latest != nil && $0.frames > 0 })

// MARK: - 3. Run: snapshots, interpolation, prediction, presses

print("== run 20 s with drops/delays ==")
hostMove = V2(0, 1)
c1.stick = V2(1, 0)
c2.stick = V2(0, -1)
c3.stick = V2(-0.6, 0.6)
let slotC2 = host.lobby.slot(of: 2002) ?? 1
watchSlot = slotC2
let startPos2 = host.sim?.world.staff(slot: slotC2)?.pos ?? .zero
var sentSlaps = 0
for i in 0..<20 {
    if i == 5 { c2.presses.append(ButtonPress(button: .slap)); sentSlaps += 1 }
    if i == 6 { c2.presses.append(ButtonPress(button: .grab)); sentSlaps += 1 }
    runFrames(60)
}
let tail = host.sim?.world.staff(slot: slotC2)?.pos ?? .zero
check("unreliable drops actually happened", net.dropped > 50, "sent=\(net.sent) dropped=\(net.dropped)")
for c in [c1, c2, c3] {
    check("\(c.name) rendered smoothly (max step <= 0.4 m)", c.maxStep <= 0.4, "maxStep=\(f2(c.maxStep)) frames=\(c.frames) \(c.maxStepInfo)")
    check("\(c.name) render clock never ran backwards", c.backwardsTime == 0, "backwards=\(c.backwardsTime)")
    check("\(c.name) own prediction smooth (max step <= 0.12 m)", c.maxOwnStep <= 0.12, "maxOwnStep=\(f2(c.maxOwnStep))")
    check("\(c.name) got events", c.eventsSeen > 0)
}
check("presses reached the host (reliable)", host.pressesDelivered[slotC2] == sentSlaps, "delivered=\(String(describing: host.pressesDelivered[slotC2])) sent=\(sentSlaps)")
check("a slap press was visible in the sim character", slapSeenOnHost)
let moved2 = simd_distance(startPos2.xz, tail.xz)
check("c2 walked on the host too (client-driven)", moved2 > 4, "moved=\(f2(moved2)) m in 20 s")
let hostOwn = host.sim?.world.staff(slot: 0)?.pos ?? .zero
check("host own char moved by stick", simd_distance(hostOwn.xz, host.sim?.level.roleSpawns[0] ?? .zero) > 2)
if let ch2 = host.sim?.world.staff(slot: slotC2), let pred = c2.lastOwn {
    let d = simd_distance(ch2.pos.xz, pred.xz)
    check("host copy of c2 stays near its prediction (<= 3 m while sprinting)", d <= 3, "diff=\(f2(d))")
}
// Rendered snapshot of c1 vs host truth for another player's character.
if let truth = host.sim?.world.staff(slot: slotC2)?.pos, let seen = c1.latestSeen?.player(slot: slotC2)?.pos {
    check("c1's latest snapshot of c2 is within 3 m of host truth", simd_distance(truth.xz, seen.xz) <= 3, "diff=\(f2(simd_distance(truth.xz, seen.xz)))")
}

// MARK: - 4. Disconnect + mid-game join

print("== disconnect / mid-game join ==")
net.cut.insert("C2")
host.peerDisconnected("C2")
check("dropped human is a bot in the lobby", host.lobby.players[slotC2].isBot && host.lobby.humanCount == 3)
check("sim world player is a bot", host.sim?.world.players[slotC2].isBot == true)
check("sim character is a bot", host.sim?.world.staff(slot: slotC2)?.isBot == true)
check("notice mentions the drop", notices.contains { $0.contains("left") })
c2.stick = .zero
runFrames(120)
check("game keeps running after the drop", (host.sim?.world.tick ?? 0) > 600)
check("remaining clients see the bot slot", c1.core.lobby.players[slotC2].isBot)
let c5 = addClient("C5", device: 2005)
runFrames(60)
check("mid-game join takes the bot slot", host.lobby.slot(of: 2005) == slotC2 && host.sim?.world.players[slotC2].isBot == false)
check("mid-game joiner enters the game", c5.core.inGame && c5.core.takeStarted())
runFrames(60)
check("mid-game joiner receives snapshots", c5.core.interp.latest != nil && c5.frames > 10)
check("mid-game pickRole ignored", !host.pickRole(device: 2005, role: .cook))

// MARK: - 5. Garbage

print("== garbage ==")
var grng = Rng(seed: 5)
let valid: [Data] = [
    NetMessage.hello(deviceID: 77, name: "X", look: .default, version: kProtocolVersion).encode(),
    NetMessage.input(PlayerInput(seq: 5, move: V2(1, 0), pos: V3(1, 0, 1), yaw: 1, driving: true)).encode(),
    NetMessage.lobby(host.lobby).encode(),
    NetMessage.snapshot(host.sim?.makeSnapshot() ?? WorldSnapshot()).encode(),
    NetMessage.events([GameEvent(kind: .popup, text: "hi")]).encode(),
    NetMessage.press(ButtonPress(button: .emote, emote: .griddy)).encode(),
]
for i in 0..<3000 {
    var d = Data()
    let n = grng.int(60)
    for _ in 0..<n { d.append(UInt8(truncatingIfNeeded: grng.next() >> 20)) }
    if i % 3 == 0, n > 0 { d[0] = UInt8(grng.int(45)) }
    host.handle(d, from: "C1", now: net.now)
    host.handle(d, from: "NOBODY", now: net.now)
    c1.core.handle(d, now: net.now)
}
for v in valid {
    for cut in 0..<min(v.count, 400) {
        let part = v.prefix(cut)
        host.handle(Data(part), from: "C1", now: net.now)
        c1.core.handle(Data(part), now: net.now)
    }
    var corrupt = v
    for _ in 0..<20 where !corrupt.isEmpty { corrupt[grng.int(corrupt.count)] = UInt8(truncatingIfNeeded: grng.next() >> 9) }
    host.handle(corrupt, from: "C1", now: net.now)
    c1.core.handle(corrupt, now: net.now)
}
check("garbage did not crash and was counted", host.garbageDropped > 100, "hostDropped=\(host.garbageDropped) clientDropped=\(c1.core.garbageDropped)")
check("lobby still sane after garbage", host.lobby.players.count == 4 && host.humanCount <= 4)
runFrames(60)
check("game still runs after garbage", host.sim?.world.players.count == 4 && (lastHostFrame?.snapshot.chars.count ?? 0) >= 4)
// NaN input must not poison the sim.
host.handle(NetMessage.input(PlayerInput(seq: 99999, move: V2(.nan, .infinity), pos: V3(.nan, 0, .nan), yaw: .nan, driving: true)).encode(), from: "C1", now: net.now)
runFrames(30)
let allFinite = host.sim?.world.characters.allSatisfy { $0.pos.x.isFinite && $0.pos.z.isFinite } ?? false
check("NaN input is neutralised", allFinite)

// MARK: - 6. Interpolation unit tests (synthetic stream)

print("== interpolation ==")
func synth(_ t: Double, x: Float) -> WorldSnapshot {
    var s = WorldSnapshot()
    s.time = t; s.tick = UInt32(t * 30)
    var a = CharSnap(); a.id = 1; a.kind = .staff; a.slot = 0; a.pos = V3(x, 0, 5); a.yaw = 0.5; s.chars = [a]
    var b = CharSnap(); b.id = 2; b.kind = .customer; b.pos = V3(2, 0, 2); s.chars.append(b)
    return s
}
var ip = NetPureInterp()
var jr = Rng(seed: 3)
var maxStepSyn: Float = 0, maxErr: Float = 0
var prevX: Float? = nil
var arrivals: [(Double, WorldSnapshot)] = []
for k in 0..<300 {
    let t = Double(k) / 15
    if jr.float() < 0.2 { continue }                   // 20% lost
    arrivals.append((t + 0.03 + Double(jr.float()) * 0.05, synth(t, x: Float(t) * 4)))
}
arrivals.sort { $0.0 < $1.0 }
var ai = 0
var clock: Double = 0
var shown = 0
while clock < 19 {
    clock += 1.0 / 60
    while ai < arrivals.count && arrivals[ai].0 <= clock { ip.push(arrivals[ai].1, now: arrivals[ai].0); ai += 1 }
    if let s = ip.advance(dt: 1.0 / 60, now: clock), clock > 2 {
        shown += 1
        let x = s.chars[0].pos.x
        if let p = prevX { maxStepSyn = max(maxStepSyn, abs(x - p)); if x < p - 1e-4 { check("synthetic render went backwards", false) } }
        prevX = x
        let expected = Float(clock - 0.1) * 4     // roughly one delay behind
        maxErr = max(maxErr, abs(x - expected))
    }
}
check("synthetic stream: smooth (max step <= 0.12 m at 4 m/s)", maxStepSyn <= 0.12, "maxStep=\(f2(maxStepSyn))")
check("synthetic stream: stays within 0.6 m of real time", maxErr <= 0.6, "maxErr=\(f2(maxErr)) delay=\(f2(Float(ip.delay)))")

let ta = synth(1.0, x: 0), tb = synth(1.1, x: 40)     // 40 m jump = teleport
var tpb = NetPureInterp.mix(ta, tb, 0.5)
check("teleport: no interpolation across a big jump", abs(tpb.chars[0].pos.x - 40) < 0.001)
tpb = NetPureInterp.mix(synth(1.0, x: 0), synth(1.1, x: 0.4), 0.25)
check("mix lerps position", abs(tpb.chars[0].pos.x - 0.1) < 0.001)
var wa = synth(1, x: 0); wa.chars[0].yaw = 6.2
var wb = synth(1.1, x: 0); wb.chars[0].yaw = 0.1
check("yaw takes the short way round", abs(angleDelta(NetPureInterp.mix(wa, wb, 0.5).chars[0].yaw, 0.0)) < 0.05)
let ex = NetPureInterp.extrapolate(prev: synth(1.0, x: 0), last: synth(1.1, x: 0.4), seconds: 0.1)
check("extrapolation moves 0.4 m/0.1 s * 0.1 s", abs(ex.chars[0].pos.x - 0.8) < 0.001, "x=\(ex.chars[0].pos.x)")
var dup = NetPureInterp()
dup.push(synth(2, x: 1), now: 1); dup.push(synth(1.5, x: 0), now: 1.1); dup.push(synth(2, x: 1), now: 1.2)
check("duplicate/old snapshots are dropped", dup.buffer.count == 1)
dup.push(synth(0.2, x: 0), now: 5)
dup.push(synth(5, x: 0), now: 6); dup.push(synth(0.2, x: 0), now: 7)
check("snapshots from a new game reset the buffer", dup.buffer.count == 1 && dup.buffer[0].time == 0.2, "count=\(dup.buffer.count)")

// MARK: - 7. Prediction + HUD + lobby units

print("== prediction / hud / lobby ==")
var pr = NetPurePredictor()
var snapChar = CharSnap(); snapChar.id = 1; snapChar.kind = .staff; snapChar.slot = 0; snapChar.pos = V3(10, 0, 10)
var g = GlobalSnap()
var pose = pr.update(latest: snapChar, interp: snapChar, global: g, move: V2(1, 0), dt: 0.1, level: .shared)
check("predictor seeds from server and walks", pose != nil && abs((pose?.pos.x ?? 0) - 10.46) < 0.01 && pose?.driving == true, "x=\(pose?.pos.x ?? -1)")
g.upgrades[Int(UpgradeID.moveSpeed.rawValue)] = 5
check("speed includes upgrades", abs(NetPurePredictor.worldSpeed(global: g, char: snapChar) - Tune.staffSpeed * (1 + Tune.shoeBonus(5))) < 0.001)
snapChar.flags = [.turbo]
check("speed includes turbo", NetPurePredictor.worldSpeed(global: g, char: snapChar) > Tune.staffSpeed * (1 + Tune.shoeBonus(5)) * 1.2)
snapChar.flags = []
var knocked = snapChar; knocked.mode = .knocked; knocked.pos = V3(8, 0, 10)
pose = pr.update(latest: knocked, interp: knocked, global: g, move: V2(1, 0), dt: 0.1, level: .shared)
check("knocked: follow server, not driving", pose?.driving == false && abs((pose?.pos.x ?? 0) - 8) < 0.001)
var back = snapChar; back.pos = V3(9, 0, 10)
pose = pr.update(latest: back, interp: back, global: GlobalSnap(), move: .zero, dt: 1.0 / 60, level: .shared)
check("returns to .normal: reseeds from server pose", abs((pose?.pos.x ?? 0) - 9) < 0.001 && pose?.driving == true)
back.pos = V3(40, 0, 20)
pose = pr.update(latest: back, interp: back, global: GlobalSnap(), move: .zero, dt: 1.0 / 60, level: .shared)
check("big divergence snaps to the server", abs((pose?.pos.x ?? 0) - 40) < 0.001)

var hs = WorldSnapshot()
var me = CharSnap(); me.id = 9; me.kind = .staff; me.slot = 1; me.carryKind = .pizza; me.carryCount = 3; me.pos = Level.shared.standPos(Level.shared.hrPad).asV3
hs.chars = [me]
hs.global.phase = .shift; hs.global.clock = 60; hs.global.money = 55; hs.global.goblinTime = 4
let hud = NetPureHUD.build(snapshot: hs, slot: 1, level: .shared, ownPos: nil, slapCD: 0.2, abilityCD: 0)
check("HUD: role/carry/panel/goblin/eat", hud.role == .cashier && hud.carryCount == 3 && hud.panel == .hr && hud.goblinTime && hud.canEat && hud.money == 55)
check("HUD: time left and progress", abs(hud.timeLeft - (Tune.shiftLength - 60)) < 0.01 && abs(hud.shiftProgress - 60 / Tune.shiftLength) < 0.01)
check("HUD: slap cooldown fill", hud.slapReady > 0.4 && hud.slapReady < 0.7, "slapReady=\(f2(hud.slapReady))")
let hud2 = NetPureHUD.build(snapshot: hs, slot: 1, level: .shared, ownPos: V3(1, 0, 1), slapCD: 0, abilityCD: 5)
check("HUD: no panel far from the pads, ability cooling", hud2.panel == .none && hud2.abilityReady < 1)
hs.global.phase = .results
check("HUD: no panel on results", NetPureHUD.build(snapshot: hs, slot: 1, level: .shared, ownPos: nil, slapCD: 0, abilityCD: 0).panel == .none)

var lob = LobbyState()
check("lobby: first free is slot 0", NetPureLobby.join(&lob, device: 1, name: "A", look: .default) == 0)
check("lobby: preferred role honoured", NetPureLobby.join(&lob, device: 2, name: "B", look: .default, preferred: .security) == 3)
check("lobby: preferred taken -> first free", NetPureLobby.join(&lob, device: 3, name: "C", look: .default, preferred: .security) == 1)
check("lobby: rejoin keeps slot", NetPureLobby.join(&lob, device: 3, name: "C2", look: .default) == 1)
NetPureLobby.join(&lob, device: 4, name: "D", look: .default)
check("lobby: full -> nil", NetPureLobby.join(&lob, device: 5, name: "E", look: .default) == nil)
NetPureLobby.leave(&lob, device: 4, keepLook: false)
check("lobby: leave frees a bot slot", lob.humanCount == 3 && lob.players[2].isBot)
check("lobby: pick onto a bot works", NetPureLobby.pick(&lob, device: 1, role: .janitor) == 2 && lob.players[0].isBot)
check("lobby: unknown device cannot pick", NetPureLobby.pick(&lob, device: 77, role: .cook) == nil)
check("lobby: empty name falls back", NetPureLobby.cleanName("   ") == "Player" && NetPureLobby.cleanName(String(repeating: "x", count: 50)).count == 20)

// MARK: - 8. Host loop limits, solo, fast-forward

print("== host loop ==")
let solo = NetPureHost(device: 5)
solo.setupLocal(name: "Solo", look: .default, preferred: .security)
check("solo: host in preferred role", solo.mySlot == 3)
check("solo: no step before start", solo.step(dt: 0.016, now: 0, localSlot: 3, localMove: .zero, localPresses: []) == nil)
solo.startShift(seed: 1, day: 1)
let t0 = solo.sim?.world.tick ?? 0
_ = solo.step(dt: 5.0, now: 1, localSlot: 3, localMove: .zero, localPresses: [])
let ticksRun = (solo.sim?.world.tick ?? 0) - t0
check("a huge frame runs at most 4 ticks", ticksRun <= 4 && ticksRun >= 1, "ticks=\(ticksRun)")
var soloEv = 0
for i in 0..<600 { if let f = solo.step(dt: 1.0 / 60, now: Double(i) / 60, localSlot: 3, localMove: V2(1, 0), localPresses: []) { soloEv += f.events.count } }
check("solo runs 10 s with no peers", (solo.sim?.world.tick ?? 0) >= t0 + 290)
solo.setLocalBot(true)
check("autopilot flag makes local slot a bot", solo.sim?.world.staff(slot: 3)?.isBot == true)
let ff = NetPureHost(device: 6)
ff.setupLocal(name: "FF", look: .default, preferred: .cook)
ff.startShift(seed: 2, day: 1)
ff.fastForward(seconds: 5)
check("fast-forward advances the sim ~5 s", (ff.sim?.world.tick ?? 0) >= 140)
let smooth = NetPureHost(device: 7)
smooth.setupLocal(name: "S", look: .default, preferred: .cook)
smooth.startShift(seed: 3, day: 1)
var lastX: Float? = nil; var hostMaxStep: Float = 0
for i in 0..<240 {
    if let f = smooth.step(dt: 1.0 / 60, now: Double(i) / 60, localSlot: 0, localMove: V2(1, 0), localPresses: []), let p = f.snapshot.player(slot: 0) {
        if let l = lastX, i > 3 { hostMaxStep = max(hostMaxStep, abs(p.pos.x - l)) }
        lastX = p.pos.x
    }
}
check("host's own view is smooth at 60 fps over a 30 Hz sim", hostMaxStep <= 0.1, "maxStep=\(f2(hostMaxStep))")

extension V2 { var asV3: V3 { V3(x, 0, y) } }

print("HEADLESSNET DONE failures=\(failures)")
if failures > 0 { exit(1) }
