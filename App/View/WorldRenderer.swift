import Foundation
import SceneKit
import SpriteKit
import UIKit
import simd

// Builds the restaurant scene, camera, lights; draws everything in a WorldSnapshot
// each frame; plays particles/popups/banners for GameEvents. Called on SceneKit's render thread.

final class WorldRenderer {
    let view: SCNView
    let scene = SCNScene()
    let level: Level
    /// Local player's slot (camera follows them; their ring is brighter).
    var localSlot = 0
    /// Names/looks for staff characters (index = slot).
    var players: [PlayerInfo] = LobbyState().players {
        didSet { if players != oldValue { actors.resetStaff() } }
    }

    private let camNode = SCNNode()
    private let sun = SCNNode()
    /// Same sun for the characters (light category 1), without shadows.
    private let sunChar = SCNNode()
    /// Environment sun intensity (physically based materials).
    static let envSun: CGFloat = 360
    /// Fill for the characters (light category 1). The environment (category 2) is filled by the image-based light.
    private let ambient = SCNNode()
    /// Extra colored fill for the environment only (dusk warmth, GOBLIN TIME purple).
    private let envFill = SCNNode()
    private var fireLights: [SCNNode] = []
    /// Light category of environment nodes: lit by the sun, fire lights and the lighting environment, not `ambient`.
    static let envCategory = 2
    private let fx = FXKit()
    private let env: WorldEnv
    private let wing = WingSet()
    private let world3D: WorldSet
    private let actors = ActorSet()
    private lazy var guide = WorldGuide(parent: scene.rootNode)
    private let items = ItemSet()
    private let messes = MessSet()
    private let cars = CarSet()
    private let fires: FireSet
    private let overlay = WorldOverlay()

    private var time: Float = 0
    private var frame = 0
    private var goblin: Float = 0
    private var dayT: Float = 0
    private var camTarget = V3(25, 0, 11)
    private var camStarted = false
    private var lookVel = V2.zero
    private var shake: Float = 0
    private var tagBuf: [OverlayTag] = []
    private var lastSnapshot = WorldSnapshot()
    // Debug camera overrides for screenshots: -camdist 40 -camat 12 11
    private let dbgDist: Float? = DebugFlags.value("-camdist").flatMap { Float($0) }
    private let dbgAt: V2? = {
        guard let a = DebugFlags.value("-camat"), let i = DebugFlags.args.firstIndex(of: "-camat"), i + 2 < DebugFlags.args.count,
              let x = Float(a), let z = Float(DebugFlags.args[i + 2]) else { return nil }
        return V2(x, z)
    }()
    // Quality fallback (only ever steps down):
    //   3 = full: HDR + filmic grade + SSAO + bloom + vignette, 2048 soft shadows, 4x MSAA
    //   2 = no SSAO            1 = no bloom/vignette, smaller shadow map, no MSAA, fewer particles
    //   0 = no post-processing, no real shadows
    private var qualityLevel = 3
    private var frameAvg: Float = 1.0 / 60
    private var slowTime: Float = 0
    private var lastColT: Float = -1, lastColG: Float = -1
    private var projectFn: ((V3) -> CGPoint?)?
    private var anchorFn: ((EntityID) -> V3?)?
    private var viewSize = CGSize(width: 390, height: 844)

    init(view: SCNView, level: Level) {
        self.view = view
        self.level = level
        env = WorldEnv(level: level)
        world3D = WorldSet(level: level, fx: fx)
        fires = FireSet(fx: fx)

        let root = scene.rootNode
        root.addChildNode(env.root)
        root.addChildNode(wing.root)
        root.addChildNode(world3D.root)
        root.addChildNode(messes.root)
        root.addChildNode(items.root)
        root.addChildNode(cars.root)
        root.addChildNode(fires.root)
        root.addChildNode(actors.root)
        root.addChildNode(fx.root)

        // camera (post-processing is set per quality tier in applyQuality)
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(CameraRig.fov)
        cam.zNear = 6
        cam.zFar = 90
        camNode.camera = cam
        camNode.eulerAngles = SCNVector3(-CameraRig.pitch, CameraRig.yaw, 0)
        root.addChildNode(camNode)

        // lights: warm sun with soft shadows + image-based light for the (physically based) environment;
        // the characters (Blinn materials, which ignore the lighting environment and take much less from a light of the
        // same intensity) get their own sun and an ambient fill, so both look right side by side
        let sl = SCNLight()
        sl.type = .directional
        sl.intensity = WorldRenderer.envSun
        sl.categoryBitMask = WorldRenderer.envCategory
        sl.color = UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
        sl.castsShadow = true
        sl.shadowMode = .deferred
        sl.shadowRadius = 4.5
        sl.shadowSampleCount = 12
        sl.shadowColor = UIColor(red: 0.08, green: 0.04, blue: 0.1, alpha: 0.44)
        sl.shadowMapSize = CGSize(width: 2048, height: 2048)
        sl.automaticallyAdjustsShadowProjection = false
        sl.orthographicScale = 20
        sl.zNear = 1
        sl.zFar = 70
        sl.shadowBias = 0.02
        sun.light = sl
        root.addChildNode(sun)
        let cl = SCNLight()
        cl.type = .directional
        cl.intensity = 950
        cl.categoryBitMask = 1
        cl.color = sl.color
        sunChar.light = cl
        sun.addChildNode(sunChar)          // same direction as the sun

        let al = SCNLight()
        al.type = .ambient
        al.intensity = 520
        al.color = UIColor(red: 0.9, green: 0.86, blue: 0.84, alpha: 1)
        al.categoryBitMask = 1
        ambient.light = al
        root.addChildNode(ambient)

        let ef = SCNLight()
        ef.type = .ambient
        ef.intensity = 0
        ef.color = UIColor(red: 0.55, green: 0.35, blue: 0.9, alpha: 1)
        ef.categoryBitMask = WorldRenderer.envCategory
        envFill.light = ef
        root.addChildNode(envFill)

        scene.lightingEnvironment.contents = WT.environment()
        scene.lightingEnvironment.intensity = 1.0

        for _ in 0..<3 {
            let n = SCNNode()
            let l = SCNLight()
            l.type = .omni
            l.color = UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1)
            l.intensity = 0
            l.attenuationStartDistance = 0.5
            l.attenuationEndDistance = 7
            n.light = l
            root.addChildNode(n)
            fireLights.append(n)
        }

        scene.background.contents = UIColor(red: 0.62, green: 0.84, blue: 0.96, alpha: 1)
        view.scene = scene
        view.pointOfView = camNode
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.backgroundColor = UIColor(red: 0.62, green: 0.84, blue: 0.96, alpha: 1)
        view.overlaySKScene = overlay.scene

        projectFn = { [unowned self] p in
            let r = self.view.projectPoint(SCNVector3(p.x, p.y, p.z))
            if r.z > 1 || r.z < 0 { return nil }
            return CGPoint(x: CGFloat(r.x), y: CGFloat(r.y))
        }
        anchorFn = { [unowned self] id in
            guard let p = self.actors.position(of: id) else { return nil }
            return V3(p.x, p.y + self.actors.headTop(of: id) + 0.35, p.z)
        }
        tagBuf.reserveCapacity(16)
        viewSize = view.bounds.size

        // environment nodes: sun + image light only (the character fill would double their ambient)
        for n in [env.root, wing.root, world3D.root, messes.root, items.root, cars.root, fires.root, fx.root] { WT.setCategory(n, WorldRenderer.envCategory) }

        // build item materials/textures now, not on the render thread mid-shift
        for k in [ItemKind.dough, .pizza, .burnt] { _ = WK.pizzaMats(k) }
        _ = ItemFactory.make(.box, variant: 0)
        _ = ItemFactory.make(.boba, variant: 0)

        applyQuality()
        let info = ProcessInfo.processInfo
        var start = WorldRenderer.deviceTier()
        if info.physicalMemory < 2_600_000_000 { start = min(start, 1) }
        if info.isLowPowerModeEnabled { start = min(start, 2) }
        if info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { start = min(start, 1) }
        if let q = DebugFlags.value("-quality").flatMap({ Int($0) }) { start = max(0, min(3, q)) }
        setQuality(start)
    }

    /// Starting tier from the chip: A13+ (iPhone 11 and newer) full, A12 (XR/XS) without SSAO, older phones lower.
    private static func deviceTier() -> Int {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw -> String in
            let b = raw.bindMemory(to: CChar.self)
            return b.baseAddress.map { String(cString: $0) } ?? ""
        }
        guard machine.hasPrefix("iPhone"), let comma = machine.firstIndex(of: ",") else { return 3 }   // simulator, iPad...
        let major = Int(machine[machine.index(machine.startIndex, offsetBy: 6)..<comma]) ?? 99
        if major >= 12 { return 3 }
        if major == 11 { return 2 }
        return 1
    }

    private func setQuality(_ q: Int) {
        if q >= qualityLevel { return }
        qualityLevel = q
        applyQuality()
    }

    /// Camera post-processing, shadows and particles for the current tier.
    private func applyQuality() {
        let q = qualityLevel
        if let c = camNode.camera {
            c.wantsHDR = q >= 1
            c.wantsExposureAdaptation = false
            c.exposureOffset = 0.2
            c.averageGray = 0.18
            c.whitePoint = 2.0
            c.minimumExposure = -3
            c.maximumExposure = 3
            c.saturation = q >= 1 ? 1.16 : 1
            c.contrast = q >= 1 ? 0.1 : 0
            // bloom only catches the HDR-bright things (neon, bulbs, oven fire)
            c.bloomIntensity = q >= 2 ? 0.75 : 0
            c.bloomThreshold = 1.45
            c.bloomBlurRadius = 10
            c.bloomIterationCount = 3
            c.bloomIterationSpread = 0.7
            c.vignettingPower = q >= 2 ? 0.55 : 0
            c.vignettingIntensity = 0.45
            // contact shadows / depth at 1 m scale
            c.screenSpaceAmbientOcclusionIntensity = q >= 3 ? 1.25 : 0
            c.screenSpaceAmbientOcclusionRadius = 0.5
            c.screenSpaceAmbientOcclusionBias = 0.04
            c.screenSpaceAmbientOcclusionDepthThreshold = 0.3
            c.screenSpaceAmbientOcclusionNormalThreshold = 0.35
        }
        if let l = sun.light {
            l.castsShadow = q >= 1
            l.shadowMapSize = q >= 2 ? CGSize(width: 2048, height: 2048) : CGSize(width: 1024, height: 1024)
            l.shadowSampleCount = q >= 3 ? 12 : (q >= 2 ? 8 : 3)
            l.shadowRadius = q >= 2 ? 4.5 : 2.5
        }
        // without real shadows the image light alone looks flat: let the sun do more of the work
        scene.lightingEnvironment.intensity = q >= 1 ? 0.85 : 0.75
        fx.quality = q >= 2 ? 1 : (q >= 1 ? 0.5 : 0.35)
        applyAntialiasing()
    }

    /// GameSession sets 4X MSAA after we are built; the view is main-thread only.
    private func applyAntialiasing() {
        guard qualityLevel < 2 else { return }
        let v = view
        DispatchQueue.main.async { v.antialiasingMode = .none }
    }

    /// Cheap adaptive quality: sustained slow frames or a hot phone step the quality down (never back up).
    /// The first steps (SSAO, bloom) go early, at < ~45 fps; the shadow step only below ~34 fps.
    private func adaptQuality(_ rawDt: Float) {
        if frame == 3 { applyAntialiasing() }
        if frame < 90 { return }          // ignore shader-compile hitches at start
        frameAvg += (min(rawDt, 0.1) - frameAvg) * 0.05
        if qualityLevel > 0 {
            let limit: Float = qualityLevel >= 3 ? 0.0215 : (qualityLevel == 2 ? 0.025 : 0.029)
            slowTime = frameAvg > limit ? slowTime + rawDt : max(0, slowTime - rawDt)
            if slowTime > 2.5 { slowTime = 0; frameAvg = 1.0 / 60; setQuality(qualityLevel - 1) }
        }
        if frame % 240 == 0 {
            let th = ProcessInfo.processInfo.thermalState
            if th == .critical { setQuality(0) } else if th == .serious { setQuality(1) } else if th == .fair { setQuality(2) }
        }
    }

    /// Draw this frame. `ownPos`/`ownYaw`: the local player's predicted pose (use instead of the snapshot's when given).
    func update(snapshot: WorldSnapshot, dt rawDt: Float, ownPos: V3?, ownYaw: Float?) {
        let dt = min(max(rawDt, 0.0001), 0.1)
        time += dt
        frame += 1
        adaptQuality(rawDt)
        lastSnapshot = snapshot
        let g = snapshot.global
        // Every phone mirrors the unlocked expansions into the shared level (walls/pathing); idempotent and cheap.
        level.setUnlocked(g.unlocked)
        goblin += ((g.goblinTime > 0 ? 1 : 0) - goblin) * (1 - exp(-3 * dt))
        let ctx = FrameCtx(t: time, dt: dt, goblin: goblin)
        RagBudget.shared.setFocus(actors.localPos ?? camTarget)   // Ragdoll hook: nearest ragdolls win

        world3D.update(snapshot, ctx)
        wing.update(snapshot, time: time, dt: dt, fx: fx)
        actors.update(snapshot, dt: dt, time: time, frame: frame, ownPos: ownPos, ownYaw: ownYaw, localSlot: localSlot, players: players)
        let me = snapshot.player(slot: localSlot)
        guide.update(snapshot, me: me, myPos: ownPos ?? me?.pos, level: level, time: time, dt: dt)
        items.update(snapshot, frame: frame, time: time)
        messes.update(snapshot, frame: frame)
        cars.update(snapshot, frame: frame, time: time, dt: dt)
        fires.update(snapshot, frame: frame, time: time)

        updateCamera(dt)
        updateLighting(snapshot, dt)
        updateFireLights(snapshot)
        env.neonNode.opacity = goblin > 0.1 ? CGFloat(0.55 + 0.45 * abs(sin(time * 17) * sin(time * 5.3))) : CGFloat(0.88 + 0.12 * sin(time * 3))
        if frame % 120 == 2 { tagForeignNodes() }
        updateOverlay(dt)
    }

    /// Safety net: anything another part of the app hangs on the scene root (e.g. the job guide) is world geometry:
    /// give it the environment light category so physically based materials there aren't lit twice.
    private func tagForeignNodes() {
        for n in scene.rootNode.childNodes {
            if n === actors.root || n === camNode || n.light != nil || n === env.root || n === world3D.root || n === wing.root { continue }
            if n === messes.root || n === items.root || n === cars.root || n === fires.root || n === fx.root { continue }
            if n.categoryBitMask != WorldRenderer.envCategory || n.childNodes.contains(where: { $0.categoryBitMask != WorldRenderer.envCategory }) {
                WT.setCategory(n, WorldRenderer.envCategory)
            }
        }
    }

    // MARK: Camera

    private func updateCamera(_ dt: Float) {
        var desired = camTarget
        if let lp = actors.localPos {
            let v = actors.localVel
            lookVel += (v - lookVel) * (1 - exp(-5 * dt))
            var off = lookVel * 0.3
            let l = simd_length(off)
            if l > 1.5 { off = off / l * 1.5 }
            desired = V3(lp.x + off.x, 0, lp.z + off.y)
        }
        // wide enough to keep the west wing, the drive-thru lane and the street (thrown-out players) in view
        desired.x = clampf(desired.x, 3.5, Float(level.width) - 2.5)
        desired.z = clampf(desired.z, 3.5, 22.5)
        if let at = dbgAt { desired = V3(at.x, 0, at.y) }
        if !camStarted {
            if actors.localPos == nil && dbgAt == nil && frame < 120 { return positionCamera() }   // wait for our character: no pan from the middle
            camStarted = true
            camTarget = desired
        } else {
            let k = 1 - exp(-7 * dt)
            camTarget += (desired - camTarget) * k
        }
        positionCamera(dt)
    }

    private func positionCamera(_ dt: Float = 0.016) {
        shake *= exp(-7 * dt)
        if shake < 0.002 { shake = 0 }
        let sx = sin(time * 61) * shake, sy = sin(time * 47 + 1) * shake, sz = cos(time * 53) * shake
        let dir = dirOf(yaw: CameraRig.yaw)
        let dist = dbgDist ?? CameraRig.distance
        let horiz = dist * cos(CameraRig.pitch)
        let height = dist * sin(CameraRig.pitch)
        camNode.position = SCNVector3(camTarget.x + dir.x * horiz + sx, height + sy, camTarget.z + dir.y * horiz + sz)
    }

    // MARK: Light

    private static func mix(_ a: (Float, Float, Float), _ b: (Float, Float, Float), _ t: Float) -> UIColor {
        UIColor(red: CGFloat(lerpf(a.0, b.0, t)), green: CGFloat(lerpf(a.1, b.1, t)), blue: CGFloat(lerpf(a.2, b.2, t)), alpha: 1)
    }

    private func updateLighting(_ s: WorldSnapshot, _ dt: Float) {
        let g = s.global
        var target: Float
        switch g.phase {
        case .shift: target = clampf(g.clock / max(g.shiftLength, 1), 0, 1) * 0.9
        case .lastCall: target = 0.95
        case .results, .gameOver: target = 1
        default: target = 0
        }
        target = min(target, 1)
        dayT += (target - dayT) * (1 - exp(-2 * dt))
        let t = dayT
        let gm = goblin
        let flick = 0.5 + 0.5 * sin(time * 23) * sin(time * 7.3)

        // sun direction: from the south-west, lower toward sunset (never so low that walls black out the floor)
        let elev = lerpf(58, 32, t) * .pi / 180
        let az = V2(-0.62, 0.78)
        let azn = normOrZero(az)
        let sd = V3(cos(elev) * azn.x, sin(elev), cos(elev) * azn.y)
        sun.position = SCNVector3(camTarget.x + sd.x * 30, camTarget.y + sd.y * 30, camTarget.z + sd.z * 30)
        sun.eulerAngles = SCNVector3(-elev, atan2(azn.x, azn.y), 0)
        // colors only change slowly: skip re-creating UIColors / background contents unless they moved
        let recolor = abs(t - lastColT) > 0.004 || abs(gm - lastColG) > 0.004
        if recolor { lastColT = t; lastColG = gm }
        if let l = sun.light {
            let noon: (Float, Float, Float) = (1.0, 0.95, 0.86), dusk: (Float, Float, Float) = (1.0, 0.66, 0.4), gob: (Float, Float, Float) = (0.55, 1.0, 0.42)
            let base = (lerpf(noon.0, dusk.0, t), lerpf(noon.1, dusk.1, t), lerpf(noon.2, dusk.2, t))
            if recolor { let c = WorldRenderer.mix(base, gob, gm * 0.8); l.color = c; sunChar.light?.color = c }
            let k = lerpf(1, 0.9, t) * (1 - gm * 0.3 * flick)
            l.intensity = WorldRenderer.envSun * CGFloat(k)
            sunChar.light?.intensity = CGFloat(950 * k)
        }
        if let l = ambient.light {
            let noon: (Float, Float, Float) = (0.9, 0.86, 0.84), dusk: (Float, Float, Float) = (0.84, 0.66, 0.7), gob: (Float, Float, Float) = (0.52, 0.34, 0.85)
            let base = (lerpf(noon.0, dusk.0, t), lerpf(noon.1, dusk.1, t), lerpf(noon.2, dusk.2, t))
            if recolor { l.color = WorldRenderer.mix(base, gob, gm) }
            l.intensity = CGFloat(lerpf(520, 480, t) * (1 - gm * 0.1 * flick))
        }
        if let l = envFill.light {
            // dusk: a rosy bounce; GOBLIN TIME: a purple wash over the shop
            let dusk: (Float, Float, Float) = (1.0, 0.55, 0.45), gob: (Float, Float, Float) = (0.5, 0.3, 0.95)
            if recolor { l.color = WorldRenderer.mix(dusk, gob, gm) }
            l.intensity = CGFloat(t * 45 + gm * (170 + 40 * flick))
        }
        if recolor { scene.lightingEnvironment.intensity = CGFloat((qualityLevel >= 1 ? 0.85 : 0.75) * lerpf(1, 0.88, t) * (1 - 0.45 * gm)) }
        let skyNoon: (Float, Float, Float) = (0.62, 0.84, 0.96), skyDusk: (Float, Float, Float) = (0.98, 0.62, 0.44), skyGob: (Float, Float, Float) = (0.22, 0.12, 0.34)
        let sky = (lerpf(skyNoon.0, skyDusk.0, t), lerpf(skyNoon.1, skyDusk.1, t), lerpf(skyNoon.2, skyDusk.2, t))
        if recolor { scene.background.contents = WorldRenderer.mix(sky, skyGob, gm) }
    }

    private func updateFireLights(_ s: WorldSnapshot) {
        var n = 0
        for p in fires.spots where n < fireLights.count {
            fireLights[n].position = SCNVector3(p.x, p.y, p.z)
            n += 1
        }
        if n < fireLights.count {
            for oi in level.ovens where n < fireLights.count && oi < s.stations.count && s.stations[oi].onFire {
                let c = level.stations[oi].center
                fireLights[n].position = SCNVector3(c.x, 1.1, c.y + 0.8)
                n += 1
            }
        }
        for i in 0..<fireLights.count {
            if let l = fireLights[i].light {
                l.intensity = i < n ? CGFloat(520 + 220 * sin(time * 19 + Float(i) * 2) + 120 * sin(time * 37)) : 0
            }
        }
    }

    // MARK: Overlay

    /// Name tags for every worker (players, bots in player slots, hired staff, the manager). Customers get none.
    private func updateOverlay(_ dt: Float) {
        tagBuf.removeAll(keepingCapacity: true)
        let me = actors.localPos ?? camTarget
        for slot in 0..<min(players.count, actors.staffIDs.count) {
            let id = actors.staffIDs[slot]
            guard id != 0, let e = actors.entries[id], !e.node.isHidden else { continue }
            let p = e.node.simdPosition
            let col = slot < Palette.playerColors.count ? WK.hex(Palette.playerColors[slot]) : 0xFFFFFF
            tagBuf.append(OverlayTag(key: Int(id), name: players[slot].name, sub: nil, color: col, icon: WorldArt.roleIcon(slot), kind: .player,
                                     anchor: V3(p.x, p.y + e.node.headTop + 0.42, p.z), local: slot == localSlot, dist: dist2D(p, me)))
        }
        for (id, e) in actors.entries where e.kind == .manager || (e.kind == .staff && e.slot < 0) {
            if e.node.isHidden { continue }
            let p = e.node.simdPosition
            let anchor = V3(p.x, p.y + e.node.headTop + 0.42, p.z)
            if e.kind == .manager {
                tagBuf.append(OverlayTag(key: Int(id), name: "MANAGER", sub: nil, color: 0xFFC93C, icon: .tie, kind: .manager,
                                         anchor: anchor, local: false, dist: dist2D(p, me)))
            } else {
                let role = Int(min(e.sub, 3))
                let nm = ActorSet.hireNames[Int(hash32(e.seed == 0 ? id : e.seed) % UInt32(ActorSet.hireNames.count))]
                tagBuf.append(OverlayTag(key: Int(id), name: nm, sub: "TRAINEE", color: WK.hex(Palette.playerColors[role]), icon: WorldArt.roleIcon(role),
                                         kind: .hire, anchor: anchor, local: false, dist: dist2D(p, me)))
            }
        }
        guard let pf = projectFn, let af = anchorFn else { return }
        overlay.update(dt: dt, viewSize: view.bounds.size, project: pf, anchor: af, tags: tagBuf)
    }

    // MARK: Events

    private func where_(_ e: GameEvent) -> V3 {
        if e.pos != .zero { return e.pos }
        if e.a != 0, let p = actors.position(of: e.a) { return p }
        return actors.localPos ?? .zero
    }

    private func near(_ p: V3, _ r: Float) -> Bool {
        guard let lp = actors.localPos else { return true }
        return dist2D(lp, p) < r
    }

    private func addShake(_ amt: Float, at p: V3, radius: Float = 8) {
        if near(p, radius) { shake = max(shake, amt) }
    }

    /// One-shot effects for events (particles, popups, banners, screen shake). Sounds are AudioManager's job.
    func handle(events: [GameEvent], snapshot: WorldSnapshot) {
        for e in events {
            CharPhysHits.react(e, actors: actors, snapshot: snapshot)   // Ragdoll hook: hit reactions
            let p = where_(e)
            let chest = V3(p.x, p.y + 1.1, p.z)
            let low = V3(p.x, max(p.y, 0) + 0.12, p.z)
            switch e.kind {
            case .popup:
                overlay.popup(text: e.text, style: PopupStyle(rawValue: UInt8(clamping: Int(e.value))) ?? .normal, at: e.pos)
            case .banner:
                overlay.banner(text: e.text, seconds: Float(e.value) / 10)
            case .bubble:
                overlay.bubble(id: e.a, text: e.text)
            case .knock:
                fx.burst(.stars, at: V3(p.x, p.y + 1.5, p.z)); fx.burst(.dust, at: low)
                addShake(0.22, at: p)
            case .slap, .bonk, .tackleHit:
                fx.burst(.stars, at: chest); fx.burst(.dust, at: chest)
            case .yeet:
                var q = p
                if e.b != 0, let bp = actors.position(of: e.b) { q = bp }
                fx.burst(.speed, at: V3(q.x, q.y + 1.0, q.z))
                addShake(0.2, at: q)
            case .tackle:
                fx.burst(.speed, at: chest)
            case .land:
                fx.burst(.dust, at: low)
            case .slip:
                fx.burst(.splash, at: low)
            case .splat:
                fx.burst(.splat, at: V3(p.x, p.y + 1.4, p.z))
            case .goblinBonk:
                fx.burst(.poof, at: chest)
            case .goblinSpawn:
                fx.burst(.poof, at: low)
            case .cashCollect:
                let target = e.a != 0 ? (actors.position(of: e.a) ?? actors.localPos ?? p) : (actors.localPos ?? p)
                fx.flyBill(from: p, to: target, now: time)
            case .coins:
                if let lp = actors.localPos { fx.flyBill(from: lp + V3(0, 0.8, 0), to: e.pos == .zero ? lp : e.pos, now: time) }
            case .unlock, .upgrade, .viral:
                fx.burst(.confetti, at: V3(p.x, p.y + 1.2, p.z))
            case .fireStart:
                fx.burst(.flames, at: V3(p.x, p.y + 0.5, p.z))
                addShake(0.3, at: p, radius: 14)
            case .messCleaned, .tableCleaned, .ovenDone:
                fx.burst(.sparkle, at: V3(p.x, p.y + 0.4, p.z))
            case .ejected:
                fx.burst(.bigDust, at: low)
            case .carHit:
                fx.burst(.stars, at: V3(p.x, p.y + 1.2, p.z))
                addShake(0.3, at: p, radius: 20)
            case .mopSwing:
                fx.burst(.dust, at: chest)
            case .goblinTimeStart:
                shake = max(shake, 0.5)
            case .fireOut, .spray:
                fx.burst(.poof, at: chest)
            case .expansion:
                // the walls themselves pop in WingSet (state change); the event brings the big rumble
                shake = max(shake, 0.6)
            case .hire:
                fx.burst(.confetti, at: chest); fx.burst(.poof, at: low)
            case .managerYell:
                fx.burst(.speed, at: chest); fx.burst(.dust, at: low)
                addShake(0.12, at: p, radius: 9)
            case .bobaDone:
                fx.burst(.pearls, at: V3(p.x, max(p.y, 1.0) + 0.7, p.z)); fx.burst(.sparkle, at: V3(p.x, max(p.y, 1.0) + 0.9, p.z))
            case .skate:
                fx.burst(.sparkle, at: V3(p.x, p.y + 0.3, p.z)); fx.burst(.speed, at: low)
            default:
                break
            }
        }
    }
}
