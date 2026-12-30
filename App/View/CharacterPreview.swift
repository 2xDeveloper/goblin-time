import SwiftUI
import SceneKit

// Slowly turning 3D preview of a look for the Customize screen and the lobby.
struct CharacterPreview: UIViewRepresentable {
    var look: CharacterLook
    var role: Role = .cook

    func makeCoordinator() -> CharPreviewRunner { CharPreviewRunner() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        v.backgroundColor = UIColor(red: 0.1, green: 0.09, blue: 0.14, alpha: 1)
        v.antialiasingMode = .multisampling4X
        v.autoenablesDefaultLighting = false
        context.coordinator.attach(v)
        context.coordinator.set(look: look, role: role)
        return v
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.set(look: look, role: role)
    }
}

/// Owns the little scene: soft lights, a camera, and one staff CharacterNode that slowly turns and sometimes emotes.
final class CharPreviewRunner: NSObject, SCNSceneRendererDelegate {
    private let scene = SCNScene()
    private var node: CharacterNode?
    private var look: CharacterLook?
    private var role: Role?
    private var t: Float = 0
    private var last: TimeInterval = 0
    private let lock = NSLock()
    private var pending: (CharacterLook, Role)?
    private var yaw: Float = 0.5
    private var nextEmoteAt: Float = 3
    private var emoteUntil: Float = 0
    private var emote: Emote = .none
    private var seq: UInt8 = 0
    private var emoteIdx = 0

    func attach(_ v: SCNView) {
        scene.background.contents = UIColor(red: 0.1, green: 0.09, blue: 0.14, alpha: 1)
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional
        key.light?.intensity = 900; key.light?.color = UIColor(white: 1, alpha: 1)
        key.eulerAngles = SCNVector3(-0.8, 0.6, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .directional
        fill.light?.intensity = 350; fill.light?.color = UIColor(red: 0.7, green: 0.75, blue: 1, alpha: 1)
        fill.eulerAngles = SCNVector3(-0.3, -2.4, 0)
        scene.rootNode.addChildNode(fill)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light?.type = .ambient
        amb.light?.intensity = 500; amb.light?.color = UIColor(red: 1, green: 0.95, blue: 0.95, alpha: 1)
        scene.rootNode.addChildNode(amb)
        let cam = SCNNode(); cam.camera = SCNCamera()
        cam.camera?.fieldOfView = 34
        cam.camera?.zNear = 0.1
        cam.position = SCNVector3(0, 1.2, 5.6)
        cam.look(at: SCNVector3(0, 0.82, 0))
        scene.rootNode.addChildNode(cam)
        v.scene = scene
        v.pointOfView = cam
        v.delegate = self
        v.isPlaying = true
        v.loops = true
        v.preferredFramesPerSecond = 60
    }

    func set(look: CharacterLook, role: Role) {
        lock.lock(); pending = (look, role); lock.unlock()
    }

    private func rebuild(_ l: CharacterLook, _ r: Role) {
        node?.removeFromParentNode()
        let n = CharacterNode(kind: .staff, sub: r.rawValue, look: l, slot: Int(r.rawValue))
        scene.rootNode.addChildNode(n)
        node = n
        look = l; role = r
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt: Float = last == 0 ? 1 / 60 : Float(min(0.1, time - last))
        last = time
        t += dt
        lock.lock(); let p = pending; pending = nil; lock.unlock()
        if let (l, r) = p, l != look || r != role || node == nil { rebuild(l, r) }
        guard let n = node else { return }
        yaw += dt * 0.55
        var s = CharSnap()
        s.id = 1; s.kind = .staff; s.sub = role?.rawValue ?? 0; s.slot = Int8(role?.rawValue ?? 0)
        s.pos = .zero
        s.yaw = yaw
        // sway side to side so the front is mostly visible, spin a bit
        s.yaw = sin(t * 0.5) * 0.9
        if t >= nextEmoteAt && emoteUntil < t {
            let list: [Emote] = [.griddy, .laugh, .auraFarm, .flex, .sixSeven]
            emote = list[emoteIdx % list.count]; emoteIdx += 1
            emoteUntil = t + 2.6
            nextEmoteAt = emoteUntil + 3.5
        }
        if t < emoteUntil { s.anim = .dance; s.emote = emote } else { s.anim = .none }
        s.actionSeq = seq
        n.apply(s, dt: dt, time: t)
    }
}
