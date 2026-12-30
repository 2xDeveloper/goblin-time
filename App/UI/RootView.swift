import SwiftUI

// Switches between screens.

struct RootView: View {
    @ObservedObject var session = GameSession.shared

    var body: some View {
        ZStack {
            UITheme.bg.ignoresSafeArea()
            screenView
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)), removal: .opacity))
                .id(session.screen)

            if let s = session.status, !s.isEmpty {
                VStack {
                    UIToast(text: s)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.screen)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: session.status)
        .onAppear { UIDebugScreens.applyIfRequested(session) }
    }

    @ViewBuilder
    private var screenView: some View {
        switch session.screen {
        case .title: UITitleScreen(session: session)
        case .customize: UICustomizeScreen(session: session)
        case .join: UIJoinScreen(session: session)
        case .lobby: UILobbyScreen(session: session)
        case .game: UIGameScreen(session: session)
        case .results: UIResultsScreen(session: session)
        case .gameOver: UIGameOverScreen(session: session)
        }
    }
}

/// `-screen <name>` launch arg: fill the session with fake data and jump to that screen (for screenshots).
enum UIDebugScreens {
    static func applyIfRequested(_ s: GameSession) {
        guard let name = DebugFlags.screen else { return }
        var lobby = LobbyState()
        var me = PlayerInfo(slot: 0, name: "Alex", look: CharacterLook(), isBot: false, deviceID: s.deviceID, isHost: true)
        me.look.hair = 3; me.look.eyes = 5
        lobby.players[0] = me
        var friend = PlayerInfo(slot: 3, name: "Sam", look: CharacterLook(), isBot: false, deviceID: 77)
        friend.look.hair = 5; friend.look.headSize = 3
        lobby.players[3] = friend
        lobby.hostName = "Alex"
        s.lobby = lobby
        s.mySlot = 0
        s.isHost = true
        s.profile = PlayerProfile(name: "Alex", look: me.look)

        var r = DayResults()
        r.day = 4; r.earned = 612; r.rent = 190; r.paidRent = true; r.moneyAfter = 462; r.rep = 64; r.wages = 80; r.served = 41; r.lost = 5
        r.awards = [
            Award(slot: 0, title: "MOST AURA LOST", detail: "Fell over 14 times"),
            Award(slot: 3, title: "WORST BOUNCER", detail: "Yeeted 2 customers and 1 coworker"),
            Award(slot: 1, title: "CASHIER OF THE DAY", detail: "$318 collected"),
        ]

        switch name {
        case "title": s.screen = .title
        case "customize": s.screen = .customize
        case "join":
            s.hosts = [HostInfo(id: "a", name: "Sam's shop", players: 2), HostInfo(id: "b", name: "Riley's shop", players: 1)]
            s.screen = .join
        case "lobby": s.screen = .lobby
        case "game":
            var h = HUDState()
            h.phase = DebugFlags.has("-prep") ? .prep : .shift
            h.day = 4; h.timeLeft = DebugFlags.has("-prep") ? 5 : 97; h.shiftProgress = 0.46
            h.money = 482; h.rent = 190; h.rep = 62; h.goblinTime = true; h.inspectorHere = true
            h.role = Role(rawValue: DebugFlags.role.rawValue) ?? .cook
            h.carryKind = .pizza; h.carryCount = 4; h.carryMax = 7
            h.abilityReady = 0.6; h.canEat = true; h.held = DebugFlags.has("-held")
            h.holdingSomeone = DebugFlags.has("-yeet")
            h.panel = DebugFlags.has("-panel") ? .upgrade : .none
            h.wages = 80
            h.upgrades = [1, 0, 2, 0, 5, 0, 0, 0, 1, 0, 1, 0, 0, 0]
            s.hud = h
            s.screen = .game
        case "panelup", "panelhr":
            var h = HUDState()
            h.phase = .prep; h.day = 4; h.timeLeft = 20; h.money = 500; h.rent = 190; h.wages = 80; h.rep = 62
            h.panel = name == "panelhr" ? .hr : .upgrade
            h.upgrades = [3, 1, 2, 0, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0]
            s.hud = h
            s.screen = .game
        case "results": s.results = r; s.screen = .results
        case "gameover":
            r.lose = .rent; r.paidRent = false
            s.results = r; s.screen = .gameOver
        default: break
        }
    }
}
