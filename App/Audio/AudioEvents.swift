import Foundation

// Maps every EventKind to sounds. Always called on AudioManager.q.

enum AudioEvents {
    static func chance(_ p: Float) -> Bool { Float.random(in: 0..<1) < p }

    static func handle(_ e: GameEvent, listener: V3, snap: WorldSnapshot, mgr m: AudioManager) {
        let sp = m.spatialVolume(e, listener: listener, snap: snap)
        switch e.kind {
        case .popup:
            break
        case .banner:
            m.play(.stinger, vol: 0.7, varyRate: 0.03)
        case .bubble:
            speak(e, snap, mgr: m, mood: 0, vol: sp * 0.8, textLen: e.text.count)
        case .voice:
            speak(e, snap, mgr: m, mood: Int(e.value), vol: sp, textLen: 0)

        // combat
        case .slap:
            if e.b == 0 {
                m.play(.whoosh, vol: 0.35 * sp, rate: 1.4)
            } else {
                m.play(.slap, vol: sp)
                if chance(0.18) { m.play(.squeak, vol: 0.5 * sp, delay: 0.05) }
            }
        case .bonk:
            m.play(.bonk, vol: sp)
            if chance(0.35) { m.play(.slidewhistle, vol: 0.6 * sp, delay: 0.08, limit: 1) }
        case .knock:
            m.play(.bonk, vol: 0.85 * sp)
            if chance(0.3) { m.play(.slidewhistle, vol: 0.55 * sp, delay: 0.1, limit: 1) }
            else if chance(0.2) { m.play(.pan, vol: 0.5 * sp, delay: 0.05, limit: 1) }
        case .grab:
            m.play(.grab, vol: sp)
        case .yeet:
            m.play(.yeet, vol: sp)
            m.play(.ooh, vol: 0.55 * sp, delay: 0.25, limit: 1)
        case .tackle:
            m.play(.tackle, vol: sp)
        case .tackleHit:
            m.play(.bonk, vol: sp)
            m.play(.thud, vol: 0.7 * sp, delay: 0.04)
        case .mopSwing:
            m.play(.mop, vol: sp)
        case .yell:
            m.play(.yell, vol: sp)
        case .turbo:
            m.play(.turbo, vol: sp)
        case .spray:
            m.play(.spray, vol: 0.7 * sp, limit: 2)
        case .splat:
            m.play(.squish, vol: sp)
        case .land:
            m.play(.thud, vol: 0.7 * sp)
        case .slip:
            m.play(.slip, vol: sp)
            if chance(0.3) { m.play(.trombone, vol: 0.6 * sp, delay: 0.35, limit: 1) }

        // kitchen
        case .pickup:
            m.play(.pickup, vol: 0.55 * sp, limit: 3)
        case .drop:
            m.play(.drop, vol: 0.55 * sp, limit: 3)
        case .cashCollect:
            m.play(.coin, vol: 0.7 * sp, varyRate: 0.15, limit: 2)
        case .sale:
            m.play(.chaching, vol: 0.9 * sp, limit: 2)
        case .prepDone:
            m.play(.pop, vol: 0.5 * sp, limit: 2)
        case .ovenIn:
            m.play(.door, vol: 0.4 * sp, rate: 0.6)
        case .ovenDone:
            m.play(.ding, vol: sp)
        case .ovenBurnt:
            m.play(.alarmchirp, vol: sp)
        case .fireStart:
            m.play(.fire, vol: sp)
            m.play(.alarm, vol: 0.7 * sp, delay: 0.15, limit: 1)
        case .fireOut:
            m.play(.spray, vol: 0.6 * sp, limit: 2)
        case .fireTouch:
            m.play(.squeak, vol: 0.8 * sp, rate: 1.2, limit: 2)
            m.play(.pop, vol: 0.5 * sp, limit: 2)
        case .trashDump:
            m.play(.bin, vol: sp, limit: 2)
        case .binFull:
            m.play(.ui_error, vol: 0.6 * sp, limit: 1)
        case .messMade:
            m.play(.squish, vol: 0.45 * sp, rate: 1.2, limit: 2)
        case .messCleaned:
            m.play(.mop, vol: 0.5 * sp, rate: 1.1, limit: 2)
        case .tableCleaned:
            m.play(.mop, vol: 0.55 * sp, limit: 2)
            m.play(.coin, vol: 0.4 * sp, delay: 0.25, limit: 1)

        // customers + cars
        case .customerHappy:
            m.play(.emote, vol: 0.4 * sp, limit: 2)
        case .customerAngry:
            m.play(.yell, vol: 0.35 * sp, rate: 1.3, limit: 2)
        case .customerLeave:
            m.play(.door, vol: 0.5 * sp, limit: 2)
            if e.value == 1 { m.play(.thud, vol: 0.5 * sp, delay: 0.12, limit: 2) }
        case .complainerRage:
            m.play(.scratch, vol: sp, limit: 2)
            speak(e, snap, mgr: m, mood: 2, vol: sp, textLen: 0, delay: 0.2, force: true)
        case .thiefSteal:
            m.play(.squeak, vol: 0.7 * sp, rate: 1.3)
            m.play(.whoosh, vol: 0.5 * sp, delay: 0.1)
        case .thiefCaught:
            m.play(.bonk, vol: sp)
            m.play(.stinger, vol: 0.6 * sp, delay: 0.1, limit: 1)
        case .dash:
            m.play(.dash, vol: sp, limit: 2)
        case .fightStart:
            m.play(.fight, vol: sp, limit: 2)
        case .fightEnd:
            m.play(.slidewhistleup, vol: 0.5 * sp, limit: 1)
        case .ejected:
            m.play(.ejected, vol: sp)
        case .carArrive:
            m.play(.honk, vol: 0.5 * sp, rate: 1.1, limit: 1)
        case .carHonk:
            m.play(.honk, vol: sp, limit: 2)
        case .carHit:
            m.play(.thud, vol: sp)
            m.play(.honk, vol: 0.8 * sp, delay: 0.1, limit: 1)
        case .carLeave:
            m.play(.whoosh, vol: 0.4 * sp, rate: 0.8, limit: 1)

        // goblins + inspector
        case .goblinTimeStart:
            m.play(.siren, vol: 0.9)
            m.play(.boom, vol: 1.0, varyRate: 0, delay: 0.05, limit: 1)
            m.play(.cackle, vol: 0.8, delay: 0.9, limit: 1)
        case .goblinTimeEnd:
            m.play(.goblinwin, vol: 0.8, limit: 1)
        case .goblinSpawn:
            m.play(.pop, vol: 0.7 * sp, limit: 3)
            m.play(.squeak, vol: 0.5 * sp, rate: 1.2, delay: 0.05, limit: 3)
        case .goblinBonk:
            m.play(.pop, vol: 0.8 * sp, limit: 3)
            m.play(.squeak, vol: 0.7 * sp, rate: 1.3, delay: 0.03, limit: 3)
        case .goblinCackle:
            m.play(.cackle, vol: sp, limit: 2)
        case .inspectorArrive:
            m.play(.stinger, vol: 0.8, rate: 0.6, varyRate: 0.02, limit: 1)
            m.play(.boom, vol: 0.5, varyRate: 0.05, delay: 0.3, limit: 1)
        case .inspectorVerdict:
            m.play(.ding, vol: 0.8, limit: 1)
        case .inspectorPass:
            m.play(.fanfare, vol: 0.9, limit: 1)
        case .inspectorFail:
            m.play(.trombone, vol: 0.9, limit: 1)
            m.play(.boom, vol: 0.7, varyRate: 0, delay: 0.1, limit: 1)

        // economy / flow
        case .unlock:
            m.play(.fanfare, vol: 0.9, limit: 1)
            m.play(.chaching, vol: 0.6, delay: 0.1, limit: 1)
        case .upgrade:
            m.play(.fanfare, vol: 0.8, rate: 1.1, limit: 1)
        case .dayStart:
            m.play(.ui_start, vol: 0.8, limit: 1)
        case .doorsOpen:
            m.play(.door, vol: 0.8, limit: 1)
            m.play(.ding, vol: 0.5, delay: 0.1, limit: 1)
        case .lastCall:
            m.play(.alarm, vol: 0.5, limit: 1)
        case .dayEnd:
            m.play(.door, vol: 0.7, rate: 0.8, limit: 1)
        case .gameOver:
            m.play(.scratch, vol: 0.9, limit: 1)
            m.play(.trombone, vol: 0.9, delay: 0.4, limit: 1)
        case .rentPaid:
            m.play(.chaching, vol: 0.8, rate: 0.7, limit: 1)
        case .coins:
            m.play(.coin, vol: 0.6, varyRate: 0.18, limit: 2)

        // fun stuff
        case .emote:
            m.play(.emote, vol: sp, limit: 3)
            if e.value == Int32(Emote.flop.rawValue) { m.play(.boing, vol: 0.5 * sp, delay: 0.1, limit: 2) }
        case .eat:
            m.play(.squish, vol: 0.3 * sp, rate: 1.7, limit: 2)
        case .burp:
            m.play(.burp, vol: sp, limit: 2)
        case .escape:
            m.play(.boing, vol: 0.8 * sp, limit: 2)
            m.play(.whoosh, vol: 0.4 * sp, limit: 2)
        case .scream:
            m.play(.scream, vol: sp, limit: 2)
        case .viral:
            m.play(.fanfare, vol: 0.8, limit: 1)
            m.play(.ooh, vol: 0.6, delay: 0.2, limit: 1)
        case .hire:
            m.play(.hire, vol: 0.75, varyRate: 0.03, limit: 1)
        case .managerYell:
            // bossy: clipped, falling, loud; "angry" delivery (mood 2) with the manager voice
            speak(e, snap, mgr: m, mood: 2, vol: sp, textLen: 0)
        case .bobaDone:
            m.play(.bobadone, vol: sp * 0.7, varyRate: 0.08, limit: 2)
        case .expansion:
            m.play(.expansion, vol: 1.0, varyRate: 0, limit: 1)
        case .skate:
            m.play(.skate, vol: sp * 0.7, varyRate: 0.08, limit: 2)
        }
    }

    // MARK: gibberish

    /// Chooses the voice + base pitch for a character from its kind and seed.
    static func voiceFor(_ c: CharSnap?, mood: Int) -> (VoxVoice, Float) {
        guard let c = c else { return (mood == 3 ? .goblin : .normal, 1.0) }
        let seedVar = Float(c.seed % 1000) / 1000
        switch c.kind {
        case .goblin:
            return (.goblin, 0.9 + seedVar * 0.35)
        case .inspector:
            return (.inspector, 1.0)
        case .manager:
            return (.manager, 0.95 + seedVar * 0.1)
        case .staff:
            switch c.sub {
            case Role.security.rawValue: return (.gym, 1.0 + seedVar * 0.1)
            case Role.cashier.rawValue: return (.normal, 1.15)
            case Role.janitor.rawValue: return (.normal, 0.85)
            default: return (.normal, 1.0)
            }
        case .customer:
            if c.sub == CustomerType.complainer.rawValue { return (.complainer, 0.9 + seedVar * 0.2) }
            if c.seed % 7 == 0 { return (.gym, 0.95 + seedVar * 0.2) }
            return (.normal, 0.78 + seedVar * 0.55)
        }
    }

    static func speak(_ e: GameEvent, _ snap: WorldSnapshot, mgr m: AudioManager, mood: Int, vol: Float,
                      textLen: Int, delay: Double = 0, force: Bool = false) {
        if e.a == 0 && !force { return }
        if !m.canSpeak(e.a, minGap: force ? 0.3 : 1.1) { return }
        let c = snap.char(e.a)
        var (voice, rate) = voiceFor(c, mood: mood)
        if mood == 3 && voice != .goblin { voice = .goblin }
        var gap = 0.105
        var v = vol
        switch mood {
        case 1: rate *= 0.95; gap = 0.1
        case 2: rate *= 0.86; gap = 0.075; v *= 1.15
        default: break
        }
        let count = textLen > 0 ? max(3, min(10, textLen / 3)) : Int.random(in: 3...6)
        let seed = (c?.seed ?? 77) &+ UInt32(truncatingIfNeeded: e.a) &* 31
        m.speak(voice: voice, seed: seed, count: mood == 2 ? count + 2 : count, rate: rate, gap: gap, vol: v, delay: delay)
    }
}
