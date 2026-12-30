import SwiftUI

// Upgrade room + HR office panels (compact, scrollable, never taller than ~44% of the screen).

/// Reports the panel's real height so the joystick can keep working above it.
struct UIPanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct UIUpgradePanel: View {
    @ObservedObject var session: GameSession
    var hud: HUDState

    private let tierIcons = ["👟", "👟", "🛞", "🛼", "🛼", "🚀"]
    private let gold = Color(red: 1.0, green: 0.78, blue: 0.2)

    var body: some View {
        let hr = hud.panel == .hr
        GeometryReader { g in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    HStack {
                        Text(hr ? "HR OFFICE" : "UPGRADE ROOM").font(UITheme.font(19)).foregroundColor(.white)
                        Spacer()
                        Text("$\(hud.money)").font(UITheme.font(18)).foregroundColor(UITheme.green).monospacedDigit()
                    }
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            if hr {
                                section("TRAIN BOTS")
                                ForEach([UpgradeID.botSpeed, .botCarry, .botHustle], id: \.rawValue) { id in row(id) }
                                section("HIRE (WAGES PAID EACH NIGHT)")
                                ForEach(UpgradeID.allCases.filter { $0.isHire }, id: \.rawValue) { id in row(id) }
                            } else {
                                ForEach(UpgradeID.allCases.filter { !$0.isHR }, id: \.rawValue) { id in row(id) }
                            }
                        }
                    }
                    .frame(maxHeight: g.size.height * 0.44)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(UITheme.card)
                        .shadow(color: .black.opacity(0.5), radius: 12, y: -3)
                )
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 2))
                .background(GeometryReader { p in Color.clear.preference(key: UIPanelHeightKey.self, value: p.size.height) })
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
    }

    private func section(_ t: String) -> some View {
        Text(t).font(UITheme.font(11)).tracking(1.5).foregroundColor(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2).padding(.leading, 4)
    }

    private func level(_ id: UpgradeID) -> Int {
        let i = Int(id.rawValue)
        return i < hud.upgrades.count ? hud.upgrades[i] : 0
    }

    private func buyButton(_ id: UpgradeID, maxed: Bool, afford: Bool, cost: Int, special: Bool) -> some View {
        Button {
            UIHaptic.success()
            AudioManager.shared.ui(.buy)
            session.buy(id)
        } label: {
            let on = !(maxed || !afford)
            Text(maxed ? "MAX" : (cost == 0 ? "FREE" : "$\(cost)"))
                .font(UITheme.font(16))
                .foregroundColor(on && special ? Color.black.opacity(0.85) : .white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 70, height: 40)
                .background(Capsule().fill(on ? (special ? AnyShapeStyle(LinearGradient(colors: [gold, Color(red: 1, green: 0.55, blue: 0.1)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(UITheme.greenGradient)) : AnyShapeStyle(UITheme.grayGradient)))
                .overlay(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 1.5))
                .opacity(on ? 1 : 0.6)
        }
        .buttonStyle(UIPressStyle(scale: 0.9))
        .disabled(maxed || !afford)
    }

    private func row(_ id: UpgradeID) -> some View {
        let lv = level(id)
        let top = Tune.maxLevel(id)
        let maxed = lv >= top
        let cost = Tune.upgradeCost(id, level: lv)
        let afford = hud.money >= cost
        let special = id == .hireManager
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if id == .moveSpeed {
                    Text("SHOES").font(UITheme.font(15)).foregroundColor(.white)
                    Text(maxed ? "MAXED: \(Shoes.name(lv))" : "\(Shoes.name(lv)) -> \(Shoes.name(lv + 1))")
                        .font(UITheme.font(12, .heavy)).foregroundColor(maxed ? UITheme.yellow : UITheme.orange)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 3) {
                        ForEach(0..<(top + 1), id: \.self) { i in
                            Text(tierIcons[min(i, tierIcons.count - 1)]).font(.system(size: 13))
                                .frame(width: 24, height: 20)
                                .background(Capsule().fill(i <= lv ? Color.white.opacity(0.22) : Color.white.opacity(0.06)))
                                .opacity(i <= lv ? 1 : 0.35)
                                .overlay(Capsule().stroke(i == lv ? UITheme.orange : Color.clear, lineWidth: 1.5))
                        }
                    }
                } else if id.isHire {
                    HStack(spacing: 6) {
                        Text(id.title).font(UITheme.font(15)).foregroundColor(special ? gold : .white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if special { Image(systemName: "crown.fill").font(.system(size: 12)).foregroundColor(gold) }
                    }
                    HStack(spacing: 6) {
                        Text("hired \(lv)/\(top)").font(UITheme.font(12, .heavy)).foregroundColor(special ? gold : .white.opacity(0.8))
                        Text("$\(Tune.wage(id))/day").font(UITheme.font(12, .heavy)).foregroundColor(UITheme.yellow)
                    }
                    Text(id == .hireBarista ? "needs the Boba Bar" : id.detail)
                        .font(UITheme.font(11, .semibold))
                        .foregroundColor(id == .hireBarista ? UITheme.orange : .white.opacity(0.5))
                        .lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Text(id.title).font(UITheme.font(15)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
                    Text(id.detail).font(UITheme.font(11, .semibold)).foregroundColor(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 3) {
                        ForEach(0..<top, id: \.self) { i in
                            Capsule().fill(i < lv ? AnyShapeStyle(UITheme.orangeGradient) : AnyShapeStyle(Color.white.opacity(0.15)))
                                .frame(width: 18, height: 6)
                        }
                    }
                }
            }
            Spacer(minLength: 2)
            buyButton(id, maxed: maxed, afford: afford, cost: cost, special: special)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(special ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.32, green: 0.24, blue: 0.08), UITheme.cardHi], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(UITheme.cardHi)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(special ? gold.opacity(0.8) : Color.clear, lineWidth: 1.5))
    }
}
