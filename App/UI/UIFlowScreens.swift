import SwiftUI

// Lobby, results, game over.

struct UILobbyScreen: View {
    @ObservedObject var session: GameSession

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                UIIconButton(icon: "chevron.left") { session.leave() }
                Spacer()
                VStack(spacing: 0) {
                    Text(session.isSolo ? "SOLO SHIFT" : "THE CREW").font(UITheme.font(22)).foregroundColor(.white)
                    Text("Pick your job").font(UITheme.font(12, .bold)).foregroundColor(.white.opacity(0.5))
                }
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(Role.allCases, id: \.rawValue) { role in
                        roleCard(role)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }

            if session.isHost {
                UITVModeRow().padding(.horizontal, 16)
            }
            if session.isHost {
                UIBigButton(title: "START SHIFT", icon: "bolt.fill", gradient: UITheme.mainGradient, height: 68, fontSize: 28, sound: .start) {
                    session.startShift()
                }
                .padding(.horizontal, 28)
            } else {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Waiting for the host...").font(UITheme.font(18)).foregroundColor(.white.opacity(0.8))
                }
                .frame(height: 68)
            }
            Button {
                UIHaptic.light(); AudioManager.shared.ui(.back); session.leave()
            } label: {
                Text("Leave").font(UITheme.font(16)).foregroundColor(.white.opacity(0.55)).padding(.vertical, 6).padding(.horizontal, 20)
            }
            .padding(.bottom, 8)
        }
    }

    private func roleCard(_ role: Role) -> some View {
        let slot = Int(role.rawValue)
        let players = session.lobby.players
        let info: PlayerInfo? = slot < players.count ? players[slot] : nil
        let mine = session.mySlot == slot
        let c = UITheme.roleColor(role)
        return Button {
            UIHaptic.tap()
            AudioManager.shared.ui(.tap)
            session.pickRole(role)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.opacity(0.2))
                    Image(systemName: UITheme.roleIcon(role)).font(UITheme.font(30)).foregroundColor(c)
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 3) {
                    Text(role.title.uppercased()).font(UITheme.font(20)).foregroundColor(.white)
                    Text(role.jobBlurb)
                        .font(UITheme.font(12, .semibold))
                        .foregroundColor(.white.opacity(0.55))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let p = info {
                        HStack(spacing: 5) {
                            Circle().fill(UITheme.slotColor(slot)).frame(width: 8, height: 8)
                            Text(p.isBot ? "BOT · \(p.name)" : p.name + (mine ? " (you)" : ""))
                                .font(UITheme.font(13))
                                .foregroundColor(p.isBot ? .white.opacity(0.45) : .white)
                        }
                        .padding(.top, 1)
                    }
                }
                Spacer(minLength: 0)
                if let p = info, !p.isBot {
                    UIPreviewBox(look: p.look, role: role)
                        .frame(width: 62, height: 78)
                        .allowsHitTesting(false)
                }
            }
            .padding(12)
            .frame(height: 116)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(mine ? UITheme.cardHi : UITheme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(mine ? AnyShapeStyle(UITheme.mainGradient) : AnyShapeStyle(Color.white.opacity(0.08)), lineWidth: mine ? 3.5 : 1.5)
            )
        }
        .buttonStyle(UIPressStyle(scale: 0.97))
    }
}

// MARK: Results

struct UIResultsScreen: View {
    @ObservedObject var session: GameSession
    @State private var stamp = false

    var body: some View {
        let r = session.results ?? DayResults()
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                Text("SHIFT OVER").font(UITheme.font(40)).foregroundStyle(UITheme.orangeGradient)
                Text("DAY \(r.day)").font(UITheme.font(18)).tracking(3).foregroundColor(.white.opacity(0.6))
            }
            .padding(.top, 16)

            VStack(spacing: 8) {
                row("Earned today", "$\(r.earned)", UITheme.green)
                HStack {
                    Text("Rent").font(UITheme.font(17)).foregroundColor(.white.opacity(0.8))
                    Spacer()
                    Text("-$\(r.rent)").font(UITheme.font(20)).foregroundColor(UITheme.red)
                    Text(r.paidRent ? "PAID" : "UNPAID")
                        .font(UITheme.font(14))
                        .foregroundColor(r.paidRent ? UITheme.green : UITheme.red)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(r.paidRent ? UITheme.green : UITheme.red, lineWidth: 3))
                        .rotationEffect(.degrees(-8))
                        .scaleEffect(stamp ? 1 : 2.4)
                        .opacity(stamp ? 1 : 0)
                }
                if r.wages > 0 {
                    HStack {
                        Text("Wages paid").font(UITheme.font(17)).foregroundColor(.white.opacity(0.8))
                        Spacer()
                        Text("-$\(r.wages)").font(UITheme.font(20)).foregroundColor(UITheme.red)
                    }
                }
                Divider().background(Color.white.opacity(0.15))
                row("Money", "$\(r.moneyAfter)", UITheme.yellow)
                HStack(spacing: 10) {
                    mini("REP", "\(Int(r.rep.rounded()))", "star.fill", repColor(r.rep))
                    mini("SERVED", "\(r.served)", "checkmark.circle.fill", UITheme.green)
                    mini("LOST", "\(r.lost)", "xmark.circle.fill", UITheme.red)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(UITheme.card))
            .padding(.horizontal, 16)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(Array(r.awards.enumerated()), id: \.offset) { _, a in awardCard(a) }
                }
                .padding(.horizontal, 16)
            }

            if session.isHost {
                UIBigButton(title: "NEXT SHIFT", icon: "arrow.right", height: 64, fontSize: 26, sound: .start) { session.nextDay() }
                    .padding(.horizontal, 28)
            } else {
                Text("Waiting for the host...").font(UITheme.font(17)).foregroundColor(.white.opacity(0.7)).frame(height: 64)
            }
            Button {
                UIHaptic.light(); AudioManager.shared.ui(.back); session.leave()
            } label: {
                Text("Leave").font(UITheme.font(16)).foregroundColor(.white.opacity(0.55)).padding(.vertical, 6).padding(.horizontal, 20)
            }
            .padding(.bottom, 8)
        }
        .onAppear {
            stamp = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45).delay(0.5)) { stamp = true }
        }
    }

    private func row(_ t: String, _ v: String, _ c: Color) -> some View {
        HStack {
            Text(t).font(UITheme.font(17)).foregroundColor(.white.opacity(0.8))
            Spacer()
            Text(v).font(UITheme.font(24)).foregroundColor(c)
        }
    }
    private func mini(_ t: String, _ v: String, _ icon: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).foregroundColor(c).font(UITheme.font(16))
            Text(v).font(UITheme.font(22)).foregroundColor(.white)
            Text(t).font(UITheme.font(10, .heavy)).tracking(1).foregroundColor(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(UITheme.cardHi))
    }
    func awardCard(_ a: Award) -> some View {
        UIAwardCard(award: a, name: awardName(a, session))
    }
}

func awardName(_ a: Award, _ session: GameSession) -> String {
    let ps = session.lobby.players
    return (a.slot >= 0 && a.slot < ps.count) ? ps[a.slot].name : "Somebody"
}

func repColor(_ rep: Float) -> Color {
    if rep >= 60 { return UITheme.green }
    if rep >= 30 { return UITheme.yellow }
    return UITheme.red
}

struct UIAwardCard: View {
    var award: Award
    var name: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trophy.fill").font(UITheme.font(24)).foregroundStyle(UITheme.orangeGradient)
            VStack(alignment: .leading, spacing: 2) {
                Text(award.title).font(UITheme.font(16)).foregroundColor(.white)
                Text("\(name) · \(award.detail)").font(UITheme.font(13, .semibold)).foregroundColor(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(UITheme.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.07), lineWidth: 1.5))
    }
}

// MARK: Game over

struct UIGameOverScreen: View {
    @ObservedObject var session: GameSession
    @State private var shake = false

    var body: some View {
        let r = session.results ?? DayResults()
        let rep = r.lose == .rep
        VStack(spacing: 14) {
            Spacer(minLength: 24)
            Text(rep ? "THE SHOP GOT\nSHUT DOWN 💀" : "EVICTED 😭")
                .font(UITheme.font(44))
                .multilineTextAlignment(.center)
                .foregroundStyle(UITheme.redGradient)
                .shadow(color: .black, radius: 0, y: 4)
                .rotationEffect(.degrees(shake ? -2 : 2))
                .animation(.easeInOut(duration: 0.12).repeatForever(autoreverses: true), value: shake)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 16)
            Text(rep ? "Health inspectors and angry reviews won." : "The landlord does not accept pizza.")
                .font(UITheme.font(14, .semibold)).foregroundColor(.white.opacity(0.55))
            Text("You made it to DAY \(r.day)")
                .font(UITheme.font(24)).foregroundColor(UITheme.yellow)
                .padding(.vertical, 4)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(Array(r.awards.enumerated()), id: \.offset) { _, a in
                        UIAwardCard(award: a, name: awardName(a, session))
                    }
                }
                .padding(.horizontal, 16)
            }

            VStack(spacing: 10) {
                if session.isHost {
                    UIBigButton(title: "PLAY AGAIN", icon: "arrow.counterclockwise", height: 64, fontSize: 26, sound: .start) { session.playAgain() }
                } else {
                    Text("Waiting for the host...").font(UITheme.font(17)).foregroundColor(.white.opacity(0.7)).frame(height: 64)
                }
                UIBigButton(title: "MAIN MENU", icon: "house.fill", gradient: UITheme.grayGradient, height: 48, fontSize: 17) { session.leave() }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 8)
        }
        .onAppear { shake = true }
    }
}
