import SwiftUI

// Title, customize, join.

struct UITitleScreen: View {
    @ObservedObject var session: GameSession
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            VStack(spacing: -6) {
                Text("IT'S")
                    .font(UITheme.font(24))
                    .tracking(4)
                    .foregroundColor(UITheme.pink)
                    .shadow(color: .black, radius: 0, y: 3)
                    .rotationEffect(.degrees(-3))
                    .offset(y: bounce ? -3 : 3)
                UIStrokedText(text: "GOBLIN", size: 78)
                    .rotationEffect(.degrees(-2))
                    .offset(y: bounce ? 2 : -2)
                UIStrokedText(text: "TIME", size: 96,
                              fill: LinearGradient(colors: [Color(red: 0.7, green: 1, blue: 0.4), Color(red: 0.2, green: 0.75, blue: 0.3)], startPoint: .top, endPoint: .bottom))
                    .rotationEffect(.degrees(2))
                    .offset(y: bounce ? -2 : 2)
            }
            .padding(.horizontal, 16)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: bounce)

            UIPreviewBox(look: session.profile.look)
                .frame(minHeight: 60, idealHeight: 230, maxHeight: 230)
                .allowsHitTesting(false)

            VStack(spacing: 12) {
                UIBigButton(title: "PLAY SOLO", icon: "play.fill", height: 66, fontSize: 28, sound: .start) { session.playSolo() }
                HStack(spacing: 12) {
                    UIBigButton(title: "HOST", icon: "antenna.radiowaves.left.and.right", gradient: UITheme.orangeGradient, height: 54, fontSize: 19) { session.hostGame() }
                    UIBigButton(title: "JOIN", icon: "person.2.fill", gradient: UITheme.greenGradient, height: 54, fontSize: 19) { session.browse() }
                }
                UIBigButton(title: "CUSTOMIZE", icon: "face.smiling.inverse", gradient: UITheme.grayGradient, height: 48, fontSize: 17) {
                    session.screen = .customize
                }
            }
            .padding(.horizontal, 28)

            VStack(spacing: 3) {
                Text("v1 · made for the crew")
                    .font(UITheme.font(12, .bold))
                    .foregroundColor(Color.white.opacity(0.35))
                // CC BY 4.0 requires this credit (see CREDITS.md)
                Text("Music by Kevin MacLeod (incompetech.com) · CC BY 4.0")
                    .font(UITheme.font(10, .semibold))
                    .foregroundColor(Color.white.opacity(0.28))
            }
            .padding(.top, 14)
            .padding(.bottom, 8)
        }
        .onAppear { bounce = true }
    }
}

// MARK: Customize

private struct UIFieldDef: Identifiable {
    let id: String
    let title: String
    let key: WritableKeyPath<CharacterLook, UInt8>
    let labels: [String]?     // nil = color swatches
    let palette: [RGB]?
}

private let uiFieldDefs: [UIFieldDef] = [
    UIFieldDef(id: "skin", title: "Skin", key: \.skin, labels: nil, palette: Palette.skins),
    UIFieldDef(id: "height", title: "Height", key: \.height, labels: ["Short", "Normal", "Tall"], palette: nil),
    UIFieldDef(id: "width", title: "Build", key: \.width, labels: ["Skinny", "Normal", "Wide"], palette: nil),
    UIFieldDef(id: "belly", title: "Belly", key: \.belly, labels: ["Flat", "Some", "Big"], palette: nil),
    UIFieldDef(id: "headSize", title: "Head", key: \.headSize, labels: ["Small", "Normal", "Big", "HUGE"], palette: nil),
    UIFieldDef(id: "eyes", title: "Eyes", key: \.eyes, labels: ["Googly", "Sleepy", "Angry", "Anime", "Dots", "Crazy"], palette: nil),
    UIFieldDef(id: "eyeColor", title: "Eye color", key: \.eyeColor, labels: nil, palette: Palette.eyeColors),
    UIFieldDef(id: "brows", title: "Brows", key: \.brows, labels: ["None", "Thin", "Thick", "Unibrow", "Worried"], palette: nil),
    UIFieldDef(id: "nose", title: "Nose", key: \.nose, labels: ["Button", "Big", "Long", "Pointy", "None"], palette: nil),
    UIFieldDef(id: "mouth", title: "Mouth", key: \.mouth, labels: ["Smile", "Grin", "Flat", "O", "Smirk", "Buck teeth"], palette: nil),
    UIFieldDef(id: "hair", title: "Hair", key: \.hair, labels: ["Bald", "Buzz", "Afro", "Mohawk", "Spiky", "Long", "Bun", "Curly", "Mullet", "Side part", "Bob"], palette: nil),
    UIFieldDef(id: "hairColor", title: "Hair color", key: \.hairColor, labels: nil, palette: Palette.hairColors),
    UIFieldDef(id: "facial", title: "Facial hair", key: \.facial, labels: ["None", "Mustache", "Beard", "Goatee", "Stubble"], palette: nil),
    UIFieldDef(id: "ears", title: "Ears", key: \.ears, labels: ["Normal", "Big"], palette: nil),
]

struct UICustomizeScreen: View {
    @ObservedObject var session: GameSession
    @State private var name: String = ""
    @State private var look = CharacterLook()
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                UIIconButton(icon: "chevron.left") { session.screen = .title }
                Spacer()
                Text("YOUR GUY").font(UITheme.font(22)).foregroundColor(.white)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            UIPreviewBox(look: look)
                .frame(height: 200)
                .allowsHitTesting(false)

            TextField("", text: $name, prompt: Text("Your name").foregroundColor(.white.opacity(0.3)))
                .font(UITheme.font(22))
                .multilineTextAlignment(.center)
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(UITheme.card))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1.5))
                .padding(.horizontal, 60)
                .onChange(of: name) { v in if v.count > 14 { name = String(v.prefix(14)) } }
                .submitLabel(.done)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(uiFieldDefs) { f in fieldRow(f) }
                    Text("Everyone wears the shop uniform. Fashion is not a thing here.")
                        .font(UITheme.font(12, .semibold))
                        .foregroundColor(.white.opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)

            HStack(spacing: 12) {
                UIBigButton(title: "RANDOMIZE", icon: "dice.fill", gradient: UITheme.orangeGradient, height: 54, fontSize: 17) {
                    var rng = Rng(seed: UInt64.random(in: 1...UInt64.max))
                    var l = CharacterLook.random(&rng)
                    l.hair = UInt8(rng.int(11))
                    l.shirt = look.shirt; l.pants = look.pants
                    look = l
                }
                UIBigButton(title: "SAVE", icon: "checkmark", gradient: UITheme.greenGradient, height: 54, fontSize: 20, sound: .join) {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    session.saveProfile(PlayerProfile(name: n.isEmpty ? "Worker" : n, look: look))
                    session.screen = .title
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .onAppear {
            if !loaded {
                name = session.profile.name
                look = session.profile.look
                loaded = true
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ f: UIFieldDef) -> some View {
        let count = CharacterLook.counts[f.id] ?? 1
        VStack(alignment: .leading, spacing: 6) {
            UISectionLabel(text: f.title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<count, id: \.self) { i in
                        if let pal = f.palette, i < pal.count {
                            UISwatch(color: pal[i].color, selected: Int(look[keyPath: f.key]) == i) {
                                look[keyPath: f.key] = UInt8(i)
                            }
                        } else {
                            UIChip(text: (f.labels != nil && i < f.labels!.count) ? f.labels![i] : "\(i + 1)",
                                   selected: Int(look[keyPath: f.key]) == i) {
                                look[keyPath: f.key] = UInt8(i)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

// MARK: Join

struct UIJoinScreen: View {
    @ObservedObject var session: GameSession
    @State private var spin = false

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                UIIconButton(icon: "chevron.left") { session.leave() }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer(minLength: 10)

            ZStack {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 10).frame(width: 90, height: 90)
                Circle().trim(from: 0, to: 0.28)
                    .stroke(UITheme.mainGradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .frame(width: 90, height: 90)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 1.0).repeatForever(autoreverses: false), value: spin)
                Text("🍕").font(.system(size: 34))
            }
            Text("Looking for shops nearby...")
                .font(UITheme.font(22))
                .foregroundColor(.white)

            if session.hosts.isEmpty {
                Text("Tell your friend to tap HOST.\nSame Wi-Fi or Bluetooth, nothing else.")
                    .font(UITheme.font(14, .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(session.hosts) { h in
                            Button {
                                if session.status == "Connecting..." { return }   // no double invite
                                UIHaptic.tap()
                                AudioManager.shared.ui(.join)
                                session.join(h)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(h.name).font(UITheme.font(20)).foregroundColor(.white)
                                        Text("\(h.players)/4 players").font(UITheme.font(13, .bold)).foregroundColor(.white.opacity(0.55))
                                    }
                                    Spacer()
                                    Text("JOIN")
                                        .font(UITheme.font(15))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 16).padding(.vertical, 9)
                                        .background(Capsule().fill(UITheme.greenGradient))
                                }
                                .padding(16)
                                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(UITheme.card))
                                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 1.5))
                            }
                            .buttonStyle(UIPressStyle(scale: 0.97))
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .frame(maxHeight: 360)
            }
            Spacer()
        }
        .onAppear { spin = true }
    }
}
