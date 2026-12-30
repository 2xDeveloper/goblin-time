import Foundation
import AVFoundation

// Sound catalogue: every sound file the game can play.

/// Sound effects. Raw value = file name (without extension) in App/Audio/Sounds, e.g. sfx_slap.m4a
enum Sfx: String, CaseIterable {
    case slap, bonk, pan, slidewhistle, slidewhistleup, whoosh, yeet, ooh, thud, slip, trombone, squish
    case coin, chaching, ding, alarmchirp, alarm, siren, boom, pop, squeak, honk, fanfare, stinger
    case emote, boing, scratch, cackle, burp, scream, grab, pickup, drop, mop, yell, turbo, spray
    case tackle, fire, door, dash, fight, ejected, bin, goblinwin
    case ui_tap, ui_back, ui_buy, ui_error, ui_join, ui_start
    case hire, bobadone, expansion, skate

    var file: String { "sfx_" + rawValue }
}

/// Gibberish voices. Each has 12 short syllables (vox_<voice>_<n>.m4a).
enum VoxVoice: String, CaseIterable {
    case normal, complainer, gym, goblin, inspector, manager
    static let syllableCount = 12
    func file(_ n: Int) -> String { "vox_\(rawValue)_\(n % VoxVoice.syllableCount)" }
}

extension MusicTrack {
    var file: String? {
        switch self {
        case .none: return nil
        case .menu: return "mus_menu"
        case .shift: return "mus_shift"
        case .rush: return "mus_rush"
        case .goblin: return "mus_goblin"
        case .results: return "mus_results"
        case .gameOver: return "mus_gameover"
        }
    }
    /// Jingles play once; the rest loop.
    var loops: Bool { self != .results && self != .gameOver }
}

enum AudioFiles {
    static let sampleRate: Double = 44100

    /// Finds `<name>.m4a` in the main bundle (also looks inside a Sounds folder reference). nil = missing.
    static func url(_ name: String) -> URL? {
        if let u = Bundle.main.url(forResource: name, withExtension: "m4a") { return u }
        if let u = Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "Sounds") { return u }
        if let u = Bundle.main.url(forResource: name, withExtension: "m4a", subdirectory: "Audio/Sounds") { return u }
        return nil
    }

    /// Decodes a whole file into a PCM buffer. Returns nil when missing/unreadable (never throws).
    static func load(_ name: String, channels: AVAudioChannelCount) -> AVAudioPCMBuffer? {
        guard let u = url(name) else { return nil }
        do {
            let f = try AVAudioFile(forReading: u)
            let fmt = f.processingFormat
            guard fmt.channelCount == channels, abs(fmt.sampleRate - sampleRate) < 1, f.length > 0, f.length < 20_000_000,
                  let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length)) else { return nil }
            try f.read(into: buf)
            return buf.frameLength > 0 ? buf : nil
        } catch {
            return nil
        }
    }
}
