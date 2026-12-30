import SwiftUI

@main
struct GoblinTimeApp: App {
    init() {
        AudioManager.shared.muted = DebugFlags.mute
        AudioManager.shared.start()
    }
    var body: some Scene {
        WindowGroup {
            if let mode = DebugFlags.value("-harness") {
                DevHarnessView(mode: mode).statusBarHidden(true)
            } else {
                RootView()
                    .statusBarHidden(true)
                    .preferredColorScheme(.dark)
            }
        }
    }
}
