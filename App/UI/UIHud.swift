import SwiftUI

// In-game HUD + touch controls.

struct UIGameScreen: View {
    @ObservedObject var session: GameSession
    @State private var showPause = false
    @State private var showEmotes = false
    @State private var panelH: CGFloat = 0
    @State private var showTips = false
    @State private var tipsChecked = false

    var body: some View {
        let hud = session.hud
        ZStack {
            GameSceneView().ignoresSafeArea()

            UIJoystickLayer(session: session)
                .padding(.top, 120)
                .padding(.bottom, hud.panel != .none ? panelH + 8 : 0)

            VStack(spacing: 0) {
                UITopBar(hud: hud, onPause: { showPause = true })
                UIGuideStack(hud: hud, hint: showTips ? "" : session.hint, onHelp: { withAnimation { showTips = true } })
                    .padding(.top, 6)
                Spacer()
            }
            .allowsHitTesting(true)

            if hud.phase == .prep {
                VStack(spacing: 2) {
                    Text("DAY \(hud.day)").font(UITheme.font(20)).tracking(4).foregroundColor(.white.opacity(0.8))
                    Text("DOORS OPEN IN \(max(0, Int(hud.timeLeft.rounded(.up))))")
                        .font(UITheme.font(38))
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white)
                        .minimumScaleFactor(0.6)
                }
                .shadow(color: .black.opacity(0.8), radius: 0, y: 3)
                .shadow(color: .black.opacity(0.5), radius: 8)
                .padding(.horizontal, 20)
                .allowsHitTesting(false)
                .offset(y: -90)
            }

            UIButtonCluster(session: session, hud: hud, showEmotes: $showEmotes)

            if hud.held {
                UIWiggleButton { session.input.press(.mash) }
                    .offset(y: -30)
            }

            if hud.panel != .none {
                UIUpgradePanel(session: session, hud: hud)
                    .onPreferenceChange(UIPanelHeightKey.self) { panelH = $0 }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showEmotes {
                UIEmoteWheel(onPick: { e in
                    if let e = e { session.input.press(.emote, emote: e) }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { showEmotes = false }
                })
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }

            if showTips {
                UITipCards(role: hud.role, onDone: {
                    UITips.markSeen(hud.role)
                    withAnimation(.easeOut(duration: 0.2)) { showTips = false }
                })
                .transition(.opacity)
            }

            if showPause {
                UIPauseConfirm(onLeave: { showPause = false; session.leave() }, onStay: { showPause = false })
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: hud.panel)
        .animation(.easeOut(duration: 0.18), value: showPause)
        .onDisappear { session.input.setStick(.zero) }
        .onAppear { checkTips(hud) }
        .onChange(of: hud.phase) { _ in checkTips(session.hud) }
    }

    /// First shift as a role: show the tip cards once.
    private func checkTips(_ hud: HUDState) {
        guard !tipsChecked, hud.phase == .prep || hud.phase == .shift else { return }
        tipsChecked = true
        if !UITips.seen(hud.role) { withAnimation { showTips = true } }
    }
}

// MARK: Top bar

struct UITopBar: View {
    var hud: HUDState
    var onPause: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                UIIconButton(icon: "pause.fill", size: 44, action: onPause)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("DAY \(hud.day)").font(UITheme.font(15)).foregroundColor(.white)
                        Spacer()
                        Text(timeText).font(UITheme.font(13, .heavy)).foregroundColor(.white.opacity(0.85)).monospacedDigit()
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.black.opacity(0.55))
                            Capsule().fill(UITheme.orangeGradient)
                                .frame(width: max(8, g.size.width * CGFloat(min(max(hud.shiftProgress, 0), 1))))
                        }
                    }
                    .frame(height: 9)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.5)))

                Text("$\(hud.money)")
                    .font(UITheme.font(20))
                    .foregroundColor(UITheme.green)
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .overlay(Capsule().stroke(UITheme.green.opacity(0.5), lineWidth: 1.5))
            }
            HStack(spacing: 8) {
                Text(hud.wages > 0 ? "RENT $\(hud.rent) · WAGES $\(hud.wages)" : "RENT $\(hud.rent)")
                    .font(UITheme.font(13))
                    .foregroundColor(hud.money >= hud.rent + hud.wages ? .white : UITheme.yellow)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                UIRepMeter(rep: hud.rep)
                Spacer(minLength: 0)
                if hud.phase == .lastCall { chip("LAST CALL", UITheme.redGradient) }
            }
            if hud.goblinTime || hud.inspectorHere {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if hud.goblinTime { chip("GOBLIN TIME", UITheme.greenGradient) }
                    if hud.inspectorHere { chip("INSPECTOR", UITheme.mainGradient) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var timeText: String {
        let s = max(0, Int(hud.timeLeft.rounded(.up)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    private func chip(_ t: String, _ g: LinearGradient) -> some View {
        Text(t).font(UITheme.font(11)).foregroundColor(.white)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Capsule().fill(g))
            .overlay(Capsule().stroke(Color.white.opacity(0.4), lineWidth: 1))
    }
}

struct UIRepMeter: View {
    var rep: Float
    var body: some View {
        let f = CGFloat(min(max(rep, 0), 100) / 100)
        HStack(spacing: 6) {
            Image(systemName: rep < 30 ? "heart.slash.fill" : "star.fill")
                .font(UITheme.font(13)).foregroundColor(repColor(rep))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                GeometryReader { g in
                    Capsule().fill(LinearGradient(colors: [repColor(rep).opacity(0.7), repColor(rep)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, g.size.width * f))
                }
            }
            .frame(width: 84, height: 9)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.black.opacity(0.5)))
    }
}

// MARK: Joystick

struct UIJoystickLayer: View {
    @ObservedObject var session: GameSession
    @State private var origin: CGPoint? = nil
    @State private var knob: CGSize = .zero
    @GestureState private var touching = false
    private let radius: CGFloat = 62

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let o = origin {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.12))
                        Circle().stroke(Color.white.opacity(0.4), lineWidth: 3)
                        Circle().fill(UITheme.mainGradient)
                            .frame(width: 58, height: 58)
                            .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 2))
                            .offset(knob)
                    }
                    .frame(width: radius * 2, height: radius * 2)
                    .position(x: o.x, y: o.y)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: g.size.width * 0.55, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($touching) { _, st, _ in st = true }
                    .onChanged { v in
                        let o = v.startLocation
                        if origin == nil { UIHaptic.light() }
                        origin = o
                        let dx = v.location.x - o.x
                        let dy = v.location.y - o.y
                        let len = max(0.001, hypot(dx, dy))
                        let k = min(len, radius)
                        knob = CGSize(width: dx / len * k, height: dy / len * k)
                        let m = Float(k / radius)
                        session.input.setStick(V2(Float(dx / len) * m, Float(-dy / len) * m))
                    }
                    .onEnded { _ in
                        origin = nil
                        knob = .zero
                        session.input.setStick(.zero)
                    }
            )
            // Also fires when the system cancels the touch (no onEnded then): never leave the stick stuck.
            .onChange(of: touching) { t in
                if !t { origin = nil; knob = .zero; session.input.setStick(.zero) }
            }
            .onDisappear { origin = nil; knob = .zero; session.input.setStick(.zero) }
        }
    }
}

// MARK: Buttons

struct UIRoundButton: View {
    var title: String
    var icon: String? = nil
    var size: CGFloat
    var gradient: LinearGradient
    var ready: Float = 1
    var pulse = false
    var action: () -> Void
    @State private var pulseOn = false

    var body: some View {
        Button {
            UIHaptic.tap()
            action()
        } label: {
            ZStack {
                Circle().fill(gradient)
                Circle().fill(Color.black.opacity(ready < 1 ? 0.45 : 0))
                if ready < 1 {
                    Circle().trim(from: 0, to: CGFloat(max(0.02, ready)))
                        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(4)
                }
                VStack(spacing: 1) {
                    if let icon = icon, size >= 60 { Image(systemName: icon).font(UITheme.font(size * 0.28)) }
                    Text(title).font(UITheme.font(size * ((icon == nil || size < 60) ? 0.2 : 0.16)))
                        .multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.6)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 6)
            }
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 2.5))
            .shadow(color: .black.opacity(0.5), radius: 0, y: 4)
            .scaleEffect(pulse && pulseOn ? 1.12 : 1)
        }
        .buttonStyle(UIPressStyle(scale: 0.88))
        .onAppear {
            if pulse { withAnimation(.easeInOut(duration: 0.28).repeatForever(autoreverses: true)) { pulseOn = true } }
        }
    }
}

struct UIButtonCluster: View {
    @ObservedObject var session: GameSession
    var hud: HUDState
    @Binding var showEmotes: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            // positions are button centers measured from the bottom-right corner
            place(UIRoundButton(title: "SLAP", icon: "hand.raised.fill", size: 96, gradient: UITheme.redGradient, ready: hud.slapReady) {
                session.input.press(.slap)
            }, cx: -68, cy: -74, size: 96)

            place(UIRoundButton(title: grabLabel, icon: "hand.pinch.fill", size: 76, gradient: UITheme.mainGradient) {
                session.input.press(.grab)
            }, cx: -172, cy: -58, size: 76)

            place(UIRoundButton(title: abilityLabel, size: 82, gradient: UITheme.orangeGradient, ready: hud.abilityReady) {
                session.input.press(.ability)
            }, cx: -66, cy: -180, size: 82)

            place(UIRoundButton(title: "EMOTE", icon: "face.smiling.fill", size: 54, gradient: UITheme.grayGradient) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { showEmotes = true }
            }, cx: -166, cy: -146, size: 54)

            if hud.canEat {
                place(UIRoundButton(title: "EAT", icon: "fork.knife", size: 54, gradient: UITheme.greenGradient) {
                    session.input.press(.eat)
                }, cx: -170, cy: -208, size: 54)
            }
            if hud.carryCount > 0 {
                place(UIRoundButton(title: "DROP", size: 46, gradient: UITheme.grayGradient) {
                    session.input.press(.drop)
                }, cx: -236, cy: -100, size: 46)
            }
            if hud.carryCount > 0 || hud.hasExtinguisher {
                carryReadout
                    .offset(x: -14, y: -250)
                    .allowsHitTesting(false)
            }
        }
        .padding(.bottom, 14)
    }

    private func place<V: View>(_ v: V, cx: CGFloat, cy: CGFloat, size: CGFloat) -> some View {
        v.offset(x: cx + size / 2, y: cy + size / 2)
    }

    private var grabLabel: String {
        hud.holdingSomeone ? (hud.carryCount > 0 ? "THROW" : "YEET") : (hud.carryCount > 0 ? "THROW" : "GRAB")
    }
    private var abilityLabel: String {
        hud.hasExtinguisher ? "SPRAY" : hud.role.abilityName
    }
    private var carryReadout: some View {
        let icon: String
        switch hud.carryKind {
        case .dough: icon = "🍞"
        case .pizza: icon = "🍕"
        case .burnt: icon = "🔥"
        case .box: icon = "📦"
        case .trash: icon = "🗑️"
        case .trashBag: icon = "🛍️"
        case .cash: icon = "💵"
        case .extinguisher: icon = "🧯"
        case .boba: icon = "🧋"
        case .none: icon = hud.hasExtinguisher ? "🧯" : "✋"
        }
        let full = hud.carryCount >= hud.carryMax
        return Text(hud.hasExtinguisher && hud.carryCount == 0 ? "🧯" : "\(icon) \(hud.carryCount)/\(hud.carryMax)")
            .font(UITheme.font(17))
            .foregroundColor(full ? UITheme.yellow : .white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Color.black.opacity(0.6)))
            .overlay(Capsule().stroke(full ? UITheme.yellow : Color.white.opacity(0.25), lineWidth: 1.5))
    }
}

struct UIWiggleButton: View {
    var action: () -> Void
    @State private var on = false
    var body: some View {
        Button {
            UIHaptic.heavy()
            action()
        } label: {
            Text("WIGGLE!")
                .font(UITheme.font(44))
                .foregroundColor(.white)
                .padding(.horizontal, 34).padding(.vertical, 22)
                .background(Capsule().fill(UITheme.redGradient))
                .overlay(Capsule().stroke(Color.white, lineWidth: 4))
                .shadow(color: .black.opacity(0.5), radius: 0, y: 6)
                .scaleEffect(on ? 1.1 : 0.94)
                .rotationEffect(.degrees(on ? 3 : -3))
        }
        .buttonStyle(UIPressStyle(scale: 0.85))
        .onAppear { withAnimation(.easeInOut(duration: 0.22).repeatForever(autoreverses: true)) { on = true } }
    }
}

// MARK: Emote wheel

struct UIEmoteWheel: View {
    var onPick: (Emote?) -> Void
    var body: some View {
        let emotes = Emote.allCases.filter { $0 != .none }
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { onPick(nil) }
            ZStack {
                ForEach(Array(emotes.enumerated()), id: \.offset) { i, e in
                    let a = Double(i) / Double(emotes.count) * 2 * .pi - .pi / 2
                    Button {
                        UIHaptic.tap()
                        AudioManager.shared.ui(.tap)
                        onPick(e)
                    } label: {
                        Text(e.label)
                            .font(UITheme.font(15))
                            .multilineTextAlignment(.center)
                            .foregroundColor(.white)
                            .frame(width: 84, height: 84)
                            .background(Circle().fill(UITheme.mainGradient))
                            .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 2.5))
                            .shadow(color: .black.opacity(0.5), radius: 0, y: 4)
                    }
                    .buttonStyle(UIPressStyle(scale: 0.88))
                    .offset(x: CGFloat(cos(a)) * 112, y: CGFloat(sin(a)) * 112)
                }
                Text("EMOTE").font(UITheme.font(20)).foregroundColor(.white.opacity(0.6))
            }
        }
    }
}

// MARK: Pause

struct UIPauseConfirm: View {
    var onLeave: () -> Void
    var onStay: () -> Void
    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { onStay() }
            VStack(spacing: 14) {
                Text("LEAVE THE SHIFT?").font(UITheme.font(24)).foregroundColor(.white)
                Text("Your crew keeps working (badly) without you.")
                    .font(UITheme.font(13, .semibold)).foregroundColor(.white.opacity(0.6)).multilineTextAlignment(.center)
                if GameSession.shared.isHost { UITVModeRow() }
                UIBigButton(title: "KEEP PLAYING", gradient: UITheme.greenGradient, height: 54, fontSize: 19) { onStay() }
                UIBigButton(title: "LEAVE", gradient: UITheme.redGradient, height: 48, fontSize: 17, sound: .back) { onLeave() }
            }
            .padding(22)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(UITheme.card))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 2))
            .padding(.horizontal, 34)
        }
    }
}

