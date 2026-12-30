import SwiftUI
import SceneKit

// The 3D game view for SwiftUI. Creates the SCNView and hands it to GameSession.
struct GameSceneView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        v.backgroundColor = .black
        GameSession.shared.attach(view: v)
        return v
    }
    func updateUIView(_ uiView: SCNView, context: Context) {}
    static func dismantleUIView(_ uiView: SCNView, coordinator: ()) { GameSession.shared.detach(view: uiView) }
}

/// SCNView.delegate is weak, so GameSession keeps this alive. Forwards the render-thread tick to the session.
final class NetRenderDelegate: NSObject, SCNSceneRendererDelegate {
    private weak var session: GameSession?
    init(session: GameSession) { self.session = session }
    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        session?.frame(time: time)
    }
}
