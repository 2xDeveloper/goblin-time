import SwiftUI

// "What do I do?" layer: instruction banner (big, then a small chip), task card, role tip cards.

enum UITips {
    struct Card { var icon: String; var title: String; var body: String }

    static func key(_ r: Role) -> String { "tips.seen.v1.\(r.rawValue)" }
    static func seen(_ r: Role) -> Bool { UserDefaults.standard.bool(forKey: key(r)) }
    static func markSeen(_ r: Role) { UserDefaults.standard.set(true, forKey: key(r)) }

    static func cards(_ r: Role) -> [Card] {
        let move = Card(icon: "hand.point.up.left.fill", title: "WALK",
                        body: "The left side of the screen is your joystick. Push a little to walk, all the way to run.")
        let fight = Card(icon: "hand.raised.fill", title: "SLAP + GRAB",
                         body: "SLAP knocks anyone down. GRAB lifts a person (or throws what you carry). Friendly fire is on!")
        let ability: Card
        let job: Card
        switch r {
        case .cook:
            ability = Card(icon: "flame.fill", title: "LET HIM COOK", body: "Your big orange button: 6 seconds of turbo cooking and running.")
            job = Card(icon: "takeoutbag.and.cup.and.straw.fill", title: "YOU ARE THE COOK",
                       body: "Stand at the DOUGH table, carry dough to an OVEN, grab pizzas when they are ready and drop them on the SHELF or PICKUP counter. Don't let them burn!")
        case .cashier:
            ability = Card(icon: "megaphone.fill", title: "MA'AM.", body: "Your big orange button: a yell that calms angry customers nearby.")
            job = Card(icon: "dollarsign.circle.fill", title: "YOU ARE THE CASHIER",
                       body: "Stand at a REGISTER to take orders, carry pizzas from the SHELF to the PICKUP counter, and collect the cash piles.")
        case .janitor:
            ability = Card(icon: "wind", title: "MOP SWING", body: "Your big orange button: smacks everyone in front of you and cleans messes instantly.")
            job = Card(icon: "bubbles.and.sparkles.fill", title: "YOU ARE THE JANITOR",
                       body: "Stand on spills to mop them, clean dirty tables, and when the trash can is full carry the bag to the DUMPSTER outside.")
        case .security:
            ability = Card(icon: "figure.run", title: "TACKLE", body: "Your big orange button: dive forward and knock down whoever you hit.")
            job = Card(icon: "shield.lefthalf.filled", title: "YOU ARE SECURITY",
                       body: "Troublemakers get a red !. Run at them, TACKLE or SLAP, then GRAB them and THROW them out the front door. Patrol the dining room between fights.")
        }
        return [move, fight, ability, job]
    }
}

// MARK: Instruction + task, stacked under the top bar

struct UIGuideStack: View {
    var hud: HUDState
    var hint: String
    var onHelp: () -> Void
    @State private var big = false

    var body: some View {
        let active = hud.phase == .prep || hud.phase == .shift || hud.phase == .lastCall
        VStack(alignment: .trailing, spacing: 6) {
            if active {
                HStack(spacing: 8) {
                    if !hint.isEmpty && !big {
                        Text(hint)
                            .font(UITheme.font(12, .heavy))
                            .foregroundColor(.white.opacity(0.92))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(Color.black.opacity(0.5)))
                            .overlay(Capsule().stroke(UITheme.roleColor(hud.role).opacity(0.7), lineWidth: 1.2))
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                    Spacer(minLength: 0)
                    Button(action: onHelp) {
                        Text("?").font(UITheme.font(17))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1.5))
                    }
                    .buttonStyle(UIPressStyle(scale: 0.88))
                }
                if !hint.isEmpty && big {
                    HStack(spacing: 10) {
                        Image(systemName: UITheme.roleIcon(hud.role))
                            .font(UITheme.font(22)).foregroundColor(UITheme.roleColor(hud.role))
                        Text(hint)
                            .font(UITheme.font(19))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3).minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.62)))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(UITheme.roleColor(hud.role).opacity(0.85), lineWidth: 2))
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                    .allowsHitTesting(false)
                }
                if hud.task.kind != .none || hud.task.done {
                    UITaskCard(task: hud.task, role: hud.role)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(.horizontal, 12)
        .animation(.easeInOut(duration: 0.3), value: big)
        .animation(.easeInOut(duration: 0.3), value: hint.isEmpty)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: hud.task.kind)
        .task(id: hint) {
            guard !hint.isEmpty else { big = false; return }
            big = true
            try? await Task.sleep(nanoseconds: 4_200_000_000)
            if !Task.isCancelled { big = false }
        }
    }
}

struct UITaskCard: View {
    var task: TaskSnap
    var role: Role

    var body: some View {
        let target = max(1, Int(task.target))
        let frac = CGFloat(min(Float(task.progress) / Float(target), 1))
        let secs = Int(task.timeLeft.rounded(.up))
        ZStack {
            if task.done {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(UITheme.font(22))
                    Text("TASK DONE  +$\(task.reward)").font(UITheme.font(20))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(UITheme.greenGradient))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.8), lineWidth: 2))
                .shadow(color: UITheme.green.opacity(0.6), radius: 10)
                .scaleEffect(1.04)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(UITheme.font(18)).foregroundColor(UITheme.roleColor(role))
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.kind.text(target))
                            .font(UITheme.font(13, .heavy)).foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        HStack(spacing: 6) {
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.18))
                                GeometryReader { g in
                                    Capsule().fill(UITheme.greenGradient).frame(width: max(6, g.size.width * frac))
                                }
                            }
                            .frame(height: 7)
                            Text("\(task.progress)/\(target)").font(UITheme.font(11)).foregroundColor(.white.opacity(0.85)).monospacedDigit()
                        }
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("$\(task.reward)").font(UITheme.font(15)).foregroundColor(UITheme.green)
                        if task.timeLeft > 0 {
                            Text("\(secs)s").font(UITheme.font(11, .heavy))
                                .foregroundColor(secs <= 10 ? UITheme.yellow : .white.opacity(0.7)).monospacedDigit()
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.55)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1.2))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: task.done)
    }

    private var icon: String {
        switch task.kind {
        case .bakePizzas: return "flame.fill"
        case .deliverPizzas: return "takeoutbag.and.cup.and.straw.fill"
        case .collectCash: return "dollarsign.circle.fill"
        case .cleanUp: return "bubbles.and.sparkles.fill"
        case .stopTrouble: return "shield.lefthalf.filled"
        case .bonkGoblins: return "ladybug.fill"
        case .patrol: return "figure.walk"
        case .yeet: return "arrow.up.forward.circle.fill"
        case .makeBoba: return "cup.and.saucer.fill"
        case .none: return "star.fill"
        }
    }
}

// MARK: Tip cards (first shift for each role, and the "?" button)

struct UITipCards: View {
    var role: Role
    var onDone: () -> Void
    @State private var index = 0

    var body: some View {
        let cards = UITips.cards(role)
        let c = cards[min(index, cards.count - 1)]
        VStack {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: c.icon).font(UITheme.font(26)).foregroundColor(UITheme.roleColor(role))
                    Text(c.title).font(UITheme.font(22)).foregroundColor(.white)
                    Spacer(minLength: 0)
                    Text("\(index + 1)/\(cards.count)").font(UITheme.font(12, .heavy)).foregroundColor(.white.opacity(0.6))
                }
                Text(c.body)
                    .font(UITheme.font(16, .bold)).foregroundColor(.white.opacity(0.95))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(index == cards.count - 1 ? "TAP TO START" : "TAP FOR NEXT")
                    .font(UITheme.font(11)).tracking(1.5).foregroundColor(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(UITheme.card.opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(UITheme.roleColor(role).opacity(0.9), lineWidth: 2.5))
            .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            .padding(.horizontal, 18)
            .id(index)
            .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
            .onTapGesture { advance(cards.count) }
            Spacer()
        }
        .padding(.top, 150)
        .task(id: index) {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled { advance(cards.count) }
        }
    }

    private func advance(_ n: Int) {
        if index + 1 >= n { onDone() } else {
            withAnimation(.easeInOut(duration: 0.25)) { index += 1 }
        }
    }
}
