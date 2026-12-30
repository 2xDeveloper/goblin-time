import SwiftUI
import SceneKit

// Debug-only 3D scenes so the view can be built and checked without the rest of the game.
//   -harness showcase : a busy fake shop with every kind of thing in a snapshot (WorldRenderer + CharacterNode)
//   -harness lineup   : a grid of characters cycling through every mode / animation / action / flag
//   -harness sim      : the real Simulation with 4 bots, drawn by WorldRenderer
//   -harness chars    : characters only on a small stage (no WorldRenderer), same lineup
// Launch: xcrun simctl launch <udid> com.example.goblintime -harness showcase

struct DevHarnessView: View {
    let mode: String
    var body: some View {
        HarnessSceneView(mode: mode).ignoresSafeArea()
    }
}

struct HarnessSceneView: UIViewRepresentable {
    let mode: String
    func makeCoordinator() -> HarnessRunner { HarnessRunner(mode: mode) }
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        context.coordinator.attach(v)
        return v
    }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}

final class HarnessRunner: NSObject, SCNSceneRendererDelegate {
    let mode: String
    var renderer: WorldRenderer?
    var sim: Simulation?
    private var t: Float = 0
    private var last: TimeInterval = 0
    private var acc: Float = 0
    private var nextEvent: Float = 1

    init(mode: String) { self.mode = mode }

    // "chars" mode: a standalone little stage (no WorldRenderer) with CharacterNodes driven by Showcase.lineup.
    private var stageNodes: [EntityID: CharacterNode] = [:]
    private var stageScene: SCNScene?

    private func attachStage(_ v: SCNView) {
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.12, green: 0.11, blue: 0.16, alpha: 1)
        let floor = SCNNode(geometry: SCNPlane(width: 12, height: 12))
        floor.geometry?.firstMaterial?.diffuse.contents = UIColor(red: 0.96, green: 0.84, blue: 0.76, alpha: 1)
        floor.eulerAngles.x = -.pi / 2
        floor.position = SCNVector3(25.4, 0, 12.2)
        scene.rootNode.addChildNode(floor)
        let sun = SCNNode(); sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.castsShadow = true
        sun.light?.intensity = 900; sun.eulerAngles = SCNVector3(-1.0, 0.6, 0); scene.rootNode.addChildNode(sun)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light?.type = .ambient; amb.light?.intensity = 450; scene.rootNode.addChildNode(amb)
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera?.fieldOfView = 38
        let target = SCNVector3(25.4, 0.8, 12.2)
        let off = dirOf(yaw: CameraRig.yaw) * 7.5
        cam.position = SCNVector3(target.x + off.x, 8.5, target.z + off.y)
        cam.look(at: target)
        scene.rootNode.addChildNode(cam)
        v.pointOfView = cam
        v.scene = scene
        v.antialiasingMode = .multisampling4X
        stageScene = scene
        v.delegate = self
        v.isPlaying = true
        v.loops = true
    }

    private func updateStage(dt: Float) {
        guard let scene = stageScene else { return }
        let snap = Showcase.lineup(t: t)
        for c in snap.chars {
            let node: CharacterNode
            if let n = stageNodes[c.id] { node = n } else {
                let look = c.kind == .staff ? LobbyState().players[Int(max(0, c.slot)) % 4].look
                                            : CharacterLook.npc(seed: c.seed, type: CustomerType(rawValue: c.sub) ?? .normal)
                node = CharacterNode(kind: c.kind, sub: c.sub, look: look, slot: Int(c.slot))
                scene.rootNode.addChildNode(node)
                stageNodes[c.id] = node
            }
            node.apply(c, dt: dt, time: t)
        }
    }

    func attach(_ v: SCNView) {
        if mode == "chars" { attachStage(v); return }
        let r = WorldRenderer(view: v, level: .shared)
        r.localSlot = 0
        renderer = r
        v.delegate = self
        v.isPlaying = true
        v.loops = true
        v.preferredFramesPerSecond = 60
        if mode == "sim" {
            let s = Simulation(players: Role.allCases.map { PlayerInfo.bot($0) }, seed: 7)
            s.start()
            sim = s
        }
    }

    func renderer(_ r: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt: Float = last == 0 ? 1 / 60 : Float(min(0.1, time - last))
        last = time
        t += dt
        if mode == "chars" { updateStage(dt: dt); return }
        var snap: WorldSnapshot
        var events: [GameEvent] = []
        if let sim = sim {
            acc += dt
            while acc >= 1 / Tune.tickRate { sim.tick(dt: 1 / Tune.tickRate, inputs: [:]); acc -= 1 / Tune.tickRate }
            events = sim.takeEvents()
            snap = sim.makeSnapshot()
        } else if mode == "ragdoll" {
            let r = RagdollTestScene.shared.frame(t: t)   // ragdoll tuning lanes (CharacterRagdollTest.swift)
            snap = r.0; events = r.1
        } else if mode == "lineup" {
            snap = Showcase.lineup(t: t)
        } else {
            snap = Showcase.world(t: t)
            if t >= nextEvent { nextEvent = t + 0.7; events = Showcase.events(t: t, snap: snap) }
        }
        renderer?.handle(events: events, snapshot: snap)
        renderer?.update(snapshot: snap, dt: dt, ownPos: nil, ownYaw: nil)
    }
}

/// Fake snapshots that exercise everything the view can draw.
enum Showcase {
    static let level = Level.shared

    static func world(t: Float) -> WorldSnapshot {
        var s = WorldSnapshot()
        s.tick = UInt32(t * 30); s.time = Double(t)
        var g = GlobalSnap()
        g.phase = .shift; g.day = 3; g.clock = t.truncatingRemainder(dividingBy: Tune.shiftLength)
        g.money = 1234; g.rent = 300; g.earnedToday = 456; g.rep = 64
        g.goblinTime = t.truncatingRemainder(dividingBy: 40) > 28 ? 10 : 0
        g.unlocked = 0xFFFF
        g.upgrades = [1, 2, 0, 1, 0, 1, 0, 0]
        s.global = g

        // Stations
        for (i, d) in level.stations.enumerated() {
            var st = StationSnap()
            switch d.kind {
            case .shelf: st.stackKind = .pizza; st.count = 6
            case .tray: st.stackKind = .pizza; st.count = 3
            case .boxer: st.stackKind = .box; st.count = 4; st.progress = UInt8(Int(t * 200) % 255)
            case .cashPile: st.cash = i % 2 == 0 ? 45 : 160
            case .windowCash: st.cash = 30
            case .bin: st.count = UInt16(Int(t / 2) % (Tune.binCap + 1))
            case .prep: st.progress = UInt8(Int(t * 300) % 255); st.manned = true
            case .oven:
                st.slotState = (0..<Tune.ovenSlots).map { UInt8((Int(t / 3) + $0 + i) % 4) }
                st.slotProgress = (0..<Tune.ovenSlots).map { _ in UInt8(Int(t * 80) % 255) }
                st.onFire = i == level.ovens[2] && t.truncatingRemainder(dividingBy: 30) > 22
            case .register: st.manned = i == level.registers[0]
            default: break
            }
            s.stations.append(st)
        }
        s.tables = level.tables.enumerated().map { i, _ in TableSnap(unlocked: true, dirty: i % 3 == 1, tip: i % 3 == 1 ? 4 : 0) }
        s.pads = level.pads.enumerated().map { i, p in PadSnap(unlock: p.unlock, visible: i % 2 == 0, paid: Int32(p.cost / 3), cost: Int32(p.cost)) }

        var id: EntityID = 100
        func add(_ c: CharSnap) { var c = c; c.id = id; id += 1; s.chars.append(c) }
        func loop(_ center: V2, _ r: Float, _ speed: Float, _ phase: Float) -> (V3, Float) {
            let a = t * speed / max(r, 0.1) + phase
            let p = center + V2(cos(a), sin(a)) * r
            return (V3(p.x, 0, p.y), yawOf(V2(-sin(a), cos(a))))
        }
        // Staff (slot 0 is "you": the camera follows it)
        let staffPaths: [(V2, Float)] = [(V2(22, 5), 2.2), (V2(25.5, 7.4), 0.01), (V2(20, 13), 2.5), (V2(26.5, 15), 2)]
        for slot in 0..<4 {
            var c = CharSnap(); c.kind = .staff; c.sub = UInt8(slot); c.slot = Int8(slot)
            let (p, y) = loop(staffPaths[slot].0, staffPaths[slot].1, 3.5, Float(slot))
            c.pos = p; c.yaw = y; c.speed = slot == 1 ? 0 : 3.5
            switch slot {
            case 0: c.carryKind = .pizza; c.carryCount = 7; c.flags = t.truncatingRemainder(dividingBy: 14) < 6 ? [.turbo] : []
            case 1: c.anim = .work; c.work = UInt8(Int(t * 120) % 255); c.yaw = .pi
            case 2: c.carryKind = .trash; c.carryCount = 3; c.anim = .mop
            default:
                let k = Int(t / 4) % 3
                if k == 1 { c.mode = .diving; c.speed = 9 }
                if k == 2 { c.emote = Emote(rawValue: UInt8(1 + Int(t / 12) % 6)) ?? .griddy; c.anim = .dance; c.speed = 0 }
            }
            c.action = [.slap, .grab, .throwItem, .yell, .mopSwing, .tackle][Int(t / 1.3) % 6]
            c.actionSeq = UInt8(Int(t / 1.3) % 256)
            add(c)
        }
        // Customers in line at register 1
        for q in 0..<5 {
            var c = CharSnap(); c.kind = .customer; c.seed = UInt32(1000 + q)
            let gp = level.queueLines[0][q]
            c.pos = V3(Float(gp.x) + 0.5, 0, Float(gp.z) + 0.5); c.yaw = .pi
            c.anim = q == 0 ? .order : .wait
            c.mood = UInt8(max(10, 250 - q * 55)); c.flags = q == 0 ? [.waiting] : (q == 4 ? [.angry] : [])
            c.order = UInt8(1 + q % 3); c.got = q == 0 ? 1 : 0
            if q == 3 { c.sub = CustomerType.gymBro.rawValue }
            add(c)
        }
        // Seated eaters
        for (ti, t0) in level.tables.prefix(4).enumerated() {
            var c = CharSnap(); c.kind = .customer; c.seed = UInt32(2000 + ti)
            let seat = t0.seats[ti % 2]
            c.pos = V3(Float(seat.x) + 0.5, 0, Float(seat.z) + 0.5)
            c.yaw = yawOf(level.center(t0.cell) - level.center(seat))
            c.anim = .eat; c.flags = [.sitting, .eating]
            if ti == 2 { c.sub = CustomerType.streamer.rawValue; c.anim = .film; c.flags = [.sitting, .filming] }
            add(c)
        }
        // Complainer raging at the counter, thief sneaking, knocked guy, held guy, flying guy, slipper
        var complainer = CharSnap(); complainer.kind = .customer; complainer.sub = CustomerType.complainer.rawValue; complainer.seed = 3001
        complainer.pos = V3(26.5, 0, 9.6); complainer.yaw = .pi; complainer.anim = .rage; complainer.flags = [.angry, .trouble]; complainer.mood = 0
        complainer.action = .slap; complainer.actionSeq = UInt8(Int(t / 1.6) % 256)
        add(complainer)
        var thief = CharSnap(); thief.kind = .customer; thief.sub = CustomerType.thief.rawValue; thief.seed = 3002
        let (tp, ty) = loop(V2(28, 12), 1.8, 2, 0.5); thief.pos = tp; thief.yaw = ty; thief.speed = 2
        thief.anim = .sneak; thief.carryKind = .pizza; thief.carryCount = 2; thief.flags = [.trouble, .sneaking]
        add(thief)
        var knocked = CharSnap(); knocked.kind = .customer; knocked.seed = 3003; knocked.pos = V3(24.5, 0, 17.5)
        knocked.mode = .knocked; knocked.flags = [.dizzy]
        add(knocked)
        let sec = s.chars[3]
        var held = CharSnap(); held.kind = .customer; held.sub = CustomerType.complainer.rawValue; held.seed = 3004
        held.pos = sec.pos + V3(0, Tune.heldHeight, 0); held.mode = .held; held.heldBy = sec.id; held.flags = [.trouble, .angry]
        add(held)
        s.chars[3].holding = held.id
        var flyer = CharSnap(); flyer.kind = .customer; flyer.seed = 3005
        let ft = t.truncatingRemainder(dividingBy: 1.6)
        flyer.pos = V3(17 + ft * 5, max(0, 7 * ft - 12 * ft * ft) + 0.3, 20.5); flyer.mode = .flying; flyer.yaw = .pi / 2
        add(flyer)
        var slipper = CharSnap(); slipper.kind = .staff; slipper.sub = Role.janitor.rawValue; slipper.slot = -1; slipper.seed = 3006
        slipper.pos = V3(19.5 + (t.truncatingRemainder(dividingBy: 2)), 0, 15.5); slipper.mode = .slipping; slipper.speed = 3
        slipper.flags = [.wet]
        add(slipper)
        // Goblins (during goblin time) and the inspector
        if g.goblinTime > 0 {
            for k in 0..<5 {
                var gob = CharSnap(); gob.kind = .goblin; gob.seed = UInt32(4000 + k)
                let (gp, gy) = loop(V2(21, 9.5), 1.5 + Float(k) * 0.5, 4.3, Float(k) * 1.3)
                gob.pos = gp; gob.yaw = gy; gob.speed = 4.3
                if k == 0 { gob.carryKind = .pizza; gob.carryCount = 1 }
                add(gob)
            }
        }
        var insp = CharSnap(); insp.kind = .inspector; insp.seed = 5000
        let (ip, iy) = loop(V2(19, 18), 1.2, 1.2, 0); insp.pos = ip; insp.yaw = iy; insp.speed = 1.2; insp.anim = .inspect
        add(insp)
        var fire = CharSnap(); fire.kind = .customer; fire.seed = 3007
        let (fp, fy) = loop(V2(28, 18), 1.0, 5, 2); fire.pos = fp; fire.yaw = fy; fire.speed = 5; fire.anim = .panic; fire.flags = [.onFire]
        add(fire)

        // Loose items
        s.items = [
            ItemSnap(id: 900, kind: .pizza, pos: V3(27.2, 0.05, 11.3), yaw: 0.4, count: 1),
            ItemSnap(id: 901, kind: .cash, pos: V3(29.2, 0.05, 12.0), yaw: 1.0, count: 25),
            ItemSnap(id: 902, kind: .trashBag, pos: V3(21.2, 0.05, 21.5), yaw: 0, count: 1),
            ItemSnap(id: 903, kind: .extinguisher, pos: V3(28.5, 0.05, 5.5), yaw: 0, count: 1),
            ItemSnap(id: 904, kind: .burnt, pos: V3(23.5, 1 + abs(sin(t * 3)) * 1.5, 9.8), yaw: t * 6, count: 1),
            ItemSnap(id: 905, kind: .box, pos: V3(31.5, 0.05, 6.5), yaw: 0.2, count: 1),
        ]
        // One mess of each kind
        let kinds: [MessKind] = [.spill, .slime, .vomit, .splat, .foam, .trash, .wet, .poop]
        for (i, k) in kinds.enumerated() {
            s.messes.append(MessSnap(id: EntityID(950 + i), kind: k, pos: V2(16.6 + Float(i % 4) * 2.2, 12.6 + Float(i / 4) * 3), radius: 0.6,
                                     clean: i == 1 ? UInt8(Int(t * 100) % 255) : 0, fade: (k == .wet || k == .foam) ? UInt8(Int(255 - (t * 40).truncatingRemainder(dividingBy: 255))) : 255))
        }
        // Drive-thru cars
        for k in 0..<3 {
            let z = level.carStops[k]
            s.cars.append(CarSnap(id: EntityID(980 + k), pos: V3(level.laneX, 0, z), yaw: .pi, color: UInt8(k * 3), state: k == 0 ? 2 : 1,
                                  mood: UInt8(250 - k * 90), order: 2, got: k == 0 ? 1 : 0, honk: k == 2 && Int(t * 2) % 5 == 0))
        }
        let movingZ = 28 - (t * 6).truncatingRemainder(dividingBy: 34)
        s.cars.append(CarSnap(id: 990, pos: V3(level.laneX, 0, movingZ), yaw: .pi, color: 5, state: 0, mood: 255, order: 1, got: 0, honk: false))
        // Fire near oven 3
        if s.stations[level.ovens[2]].onFire {
            s.fires = [FireSnap(x: 25, z: 4, intensity: 255), FireSnap(x: 26, z: 4, intensity: 160), FireSnap(x: 25, z: 5, intensity: 90)]
        }
        return s
    }

    static func events(t: Float, snap: WorldSnapshot) -> [GameEvent] {
        let k = Int(t / 0.7)
        guard let c = snap.chars.isEmpty ? nil : snap.chars[k % snap.chars.count] else { return [] }
        let list: [GameEvent] = [
            GameEvent(kind: .popup, pos: c.pos + V3(0, 2.2, 0), value: Int32(PopupStyle.aura.rawValue), text: "-500 AURA"),
            GameEvent(kind: .slap, pos: c.pos, a: c.id),
            GameEvent(kind: .popup, pos: c.pos + V3(0, 2.2, 0), value: Int32(PopupStyle.money.rawValue), text: "+$24"),
            GameEvent(kind: .bubble, pos: c.pos, a: c.id, text: Lines.complainer[k % Lines.complainer.count]),
            GameEvent(kind: .yeet, pos: c.pos, a: c.id),
            GameEvent(kind: .cashCollect, pos: c.pos, value: 12),
            GameEvent(kind: .bonk, pos: c.pos, a: c.id),
            GameEvent(kind: .splat, pos: c.pos, a: c.id),
            GameEvent(kind: .popup, pos: c.pos + V3(0, 2.2, 0), value: Int32(PopupStyle.huge.rawValue), text: "LET HIM COOK 🔥"),
            GameEvent(kind: .messCleaned, pos: c.pos),
            GameEvent(kind: .banner, value: 25, text: k % 2 == 0 ? "IT'S GOBLIN TIME" : "DAY 3 · goblin activity reported"),
            GameEvent(kind: .unlock, pos: c.pos),
        ]
        return [list[k % list.count]]
    }

    /// Grid of characters around (12, 12) cycling through everything a character can show.
    static func lineup(t: Float) -> WorldSnapshot {
        var s = WorldSnapshot()
        s.global.phase = .shift
        s.stations = level.stations.map { _ in StationSnap() }
        s.tables = level.tables.map { _ in TableSnap() }
        let modes: [PhysMode] = [.normal, .normal, .normal, .knocked, .held, .flying, .slipping, .diving]
        let anims: [Anim] = [.none, .work, .sit, .eat, .rage, .sneak, .panic, .film, .fight, .cheer, .cry, .dance, .inspect, .mop, .wait, .order]
        let actions: [ActionKind] = [.slap, .grab, .throwChar, .throwItem, .tackle, .mopSwing, .yell, .turbo, .spray, .eat, .escape, .bite, .flex]
        let flagSets: [CharFlags] = [[], [.onFire], [.angry], [.splat], [.dizzy], [.turbo], [.wet], [.crying], [.trouble], [.filming]]
        let step = Int(t / 2.5)
        var id: EntityID = 1
        for i in 0..<16 {
            var c = CharSnap()
            c.id = id; id += 1
            let col = i % 4, row = i / 4
            let base = V2(23.3 + Float(col) * 1.4, 9.8 + Float(row) * 1.6)
            switch i {
            case 0...3: c.kind = .staff; c.sub = UInt8(i); c.slot = Int8(i)
            case 13: c.kind = .goblin
            case 14: c.kind = .inspector
            default: c.kind = .customer; c.sub = UInt8(i % CustomerType.allCases.count)
            }
            c.seed = UInt32(77 + i * 13)
            c.mode = i < 8 ? modes[(step + i) % modes.count] : .normal
            c.anim = anims[(step + i) % anims.count]
            if c.anim == .dance { c.emote = Emote(rawValue: UInt8(1 + (step + i) % 6)) ?? .griddy }
            if c.anim == .sit { c.flags.insert(.sitting) }
            c.flags.formUnion(flagSets[(step + i * 3) % flagSets.count])
            c.speed = (step + i) % 3 == 0 ? 3.5 : 0
            c.yaw = Float(step % 8) * .pi / 4
            c.pos = V3(base.x, 0, base.y)
            if c.mode == .held { c.pos.y = Tune.heldHeight }
            if c.mode == .flying { c.pos.y = 0.5 + abs(sin(t * 2)) * 1.5 }
            if (step + i) % 4 == 1 { c.carryKind = [.pizza, .box, .trash, .dough][i % 4]; c.carryCount = UInt8(1 + i % 6) }
            c.action = actions[(Int(t / 1.1) + i) % actions.count]
            c.actionSeq = UInt8(Int(t / 1.1) % 256)
            c.mood = UInt8(Int(t * 40 + Float(i) * 30) % 255)
            c.work = (step + i) % 5 == 0 ? UInt8(Int(t * 150) % 255) : 0
            s.chars.append(c)
        }
        return s
    }
}
