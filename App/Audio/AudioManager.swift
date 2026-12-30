import Foundation
import AVFoundation
import UIKit

// Music + sound effects (+ gibberish voices). Files live in App/Audio/Sounds.
// All engine work happens on one private serial queue, so every public method is safe from any thread
// (the render thread calls handle(events:...) every frame).

enum MusicTrack: UInt8 { case none = 0, menu, shift, rush, goblin, results, gameOver }
enum UISound: UInt8 { case tap = 0, back, buy, error, join, start }

final class AudioManager {
    static let shared = AudioManager()

    private let lock = NSLock()
    private var _muted = false
    var muted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _muted }
        set {
            lock.lock(); _muted = newValue; lock.unlock()
            q.async { [weak self] in self?.applyMute() }
        }
    }

    // MARK: state (touch only on q)
    let q = DispatchQueue(label: "goblin.audio", qos: .userInteractive)
    private let loadQ = DispatchQueue(label: "goblin.audio.load", qos: .utility)
    private var engine = AVAudioEngine()
    private var started = false
    private var graphBuilt = false
    private var sfxNodes: [AVAudioPlayerNode] = []
    private var sfxRate: [AVAudioUnitVarispeed] = []
    private var sfxBusyUntil: [Double] = []
    private var nextNode = 0
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var missing: Set<String> = []
    private var recent: [String: [Double]] = [:]
    private var lastVoiceAt: [EntityID: Double] = [:]
    private var voiceCounter: UInt32 = 0

    // music
    private var musicNodes: [AVAudioPlayerNode] = []
    private var musicMain = 0
    private var currentTrack: MusicTrack = .none
    private var musicToken = 0          // bumps on every track change so a slow decode can't start a stale track
    private var lastEngineTry: Double = 0
    private var fadeTimer: DispatchSourceTimer?
    private var fadeStart: Double = 0
    private var fadeFrom: [Float] = [0, 0]
    private var fadeTo: [Float] = [0, 0]
    private let fadeDur: Double = 0.8
    private let musicGain: Float = 0.62
    private let sfxCount = 20

    private static let sfxFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)
    private static let musicFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    // MARK: public API

    func start() {
        q.async { [weak self] in self?.startOnQ() }
    }

    func playMusic(_ track: MusicTrack) {
        q.async { [weak self] in self?.playMusicOnQ(track) }
    }

    /// Sounds for game events. `listener` = local player position (quieter when far away).
    func handle(events: [GameEvent], listener: V3, snapshot: WorldSnapshot) {
        if events.isEmpty { return }
        q.async { [weak self] in
            guard let self = self, self.started else { return }
            for e in events { self.handleEvent(e, listener: listener, snap: snapshot) }
        }
    }

    func ui(_ s: UISound) {
        q.async { [weak self] in
            guard let self = self else { return }
            let sfx: Sfx
            switch s {
            case .tap: sfx = .ui_tap
            case .back: sfx = .ui_back
            case .buy: sfx = .ui_buy
            case .error: sfx = .ui_error
            case .join: sfx = .ui_join
            case .start: sfx = .ui_start
            }
            self.play(sfx, vol: 0.8, varyRate: s == .tap ? 0.04 : 0.0)
        }
    }

    // MARK: setup

    private func startOnQ() {
        if started { return }
        started = true
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, mode: .default, options: [])
            try session.setActive(true)
        } catch {}
        buildGraph()
        startEngine()
        NotificationCenter.default.addObserver(self, selector: #selector(onConfigChange(_:)),
                                               name: .AVAudioEngineConfigurationChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onBecameActive(_:)),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onMediaReset(_:)),
                                               name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        preload()
        applyMute()
    }

    private func buildGraph() {
        if graphBuilt { return }
        graphBuilt = true
        guard let mono = AudioManager.sfxFormat, let stereo = AudioManager.musicFormat else { return }
        for _ in 0..<sfxCount {
            let p = AVAudioPlayerNode()
            let v = AVAudioUnitVarispeed()
            engine.attach(p)
            engine.attach(v)
            engine.connect(p, to: v, format: mono)
            engine.connect(v, to: engine.mainMixerNode, format: mono)
            sfxNodes.append(p)
            sfxRate.append(v)
            sfxBusyUntil.append(0)
        }
        for _ in 0..<2 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: stereo)
            p.volume = 0
            musicNodes.append(p)
        }
    }

    private func startEngine() {
        if engine.isRunning { return }
        // a failing engine (call in progress, route change) is retried at most ~2x per second
        let t = now()
        if t - lastEngineTry < 0.5 { return }
        lastEngineTry = t
        engine.prepare()
        do { try engine.start() } catch {}
    }

    /// Back from the background / lock screen / a phone call: bring the engine and the music back.
    @objc private func onBecameActive(_ n: Notification) {
        q.async { [weak self] in
            guard let self = self, self.started else { return }
            if self.engine.isRunning { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            self.lastEngineTry = 0
            self.startEngine()
            for i in 0..<self.sfxBusyUntil.count { self.sfxBusyUntil[i] = 0 }
            let t = self.currentTrack
            self.currentTrack = .none
            if t != .none { self.playMusicOnQ(t) }
        }
    }

    /// The audio daemon died: every node is dead, build a fresh engine.
    @objc private func onMediaReset(_ n: Notification) {
        q.async { [weak self] in
            guard let self = self, self.started else { return }
            self.fadeTimer?.cancel(); self.fadeTimer = nil
            self.engine = AVAudioEngine()
            self.sfxNodes.removeAll(); self.sfxRate.removeAll(); self.sfxBusyUntil.removeAll(); self.musicNodes.removeAll()
            self.graphBuilt = false
            try? AVAudioSession.sharedInstance().setActive(true)
            self.buildGraph()
            self.lastEngineTry = 0
            self.startEngine()
            self.applyMute()
            let t = self.currentTrack
            self.currentTrack = .none
            if t != .none { self.playMusicOnQ(t) }
        }
    }

    @objc private func onConfigChange(_ n: Notification) {
        q.async { [weak self] in
            guard let self = self else { return }
            self.lastEngineTry = 0
            self.startEngine()
            // players were stopped by the engine reset: restart music
            let t = self.currentTrack
            self.currentTrack = .none
            for i in 0..<self.sfxBusyUntil.count { self.sfxBusyUntil[i] = 0 }
            if t != .none { self.playMusicOnQ(t) }
        }
    }

    @objc private func onInterruption(_ n: Notification) {
        guard let info = n.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw), type == .ended else { return }
        q.async { [weak self] in
            guard let self = self else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            self.lastEngineTry = 0
            self.startEngine()
            let t = self.currentTrack
            self.currentTrack = .none
            if t != .none { self.playMusicOnQ(t) }
        }
    }

    private func preload() {
        loadQ.async { [weak self] in
            var names: [String] = Sfx.allCases.map { $0.file }
            for v in VoxVoice.allCases { for i in 0..<VoxVoice.syllableCount { names.append(v.file(i)) } }
            var loaded: [String: AVAudioPCMBuffer] = [:]
            var miss: Set<String> = []
            for n in names {
                if let b = AudioFiles.load(n, channels: 1) { loaded[n] = b } else { miss.insert(n) }
            }
            self?.q.async {
                guard let self = self else { return }
                for (k, v) in loaded { self.buffers[k] = v }
                self.missing.formUnion(miss)
            }
        }
    }

    private func applyMute() {
        engine.mainMixerNode.outputVolume = muted ? 0 : 1
    }

    // MARK: sfx playback (q only)

    private func allowed(_ key: String, maxPer100ms: Int) -> Bool {
        let t = now()
        var list = (recent[key] ?? []).filter { t - $0 < 0.1 }
        if list.count >= maxPer100ms { recent[key] = list; return false }
        list.append(t)
        recent[key] = list
        return true
    }

    /// Plays a loaded buffer on a pooled node. `rate` multiplies pitch+speed (1 = normal).
    private func playBuffer(_ key: String, vol: Float, rate: Float, limit: Int) {
        if muted { return }
        guard let buf = buffers[key] else { return }
        guard buf.format.channelCount == 1, buf.format.sampleRate == 44100 else { return }
        if !engine.isRunning { startEngine(); if !engine.isRunning { return } }
        if !allowed(key, maxPer100ms: limit) { return }
        let t = now()
        // pick an idle node, else the one that frees up soonest
        var idx = -1
        for k in 0..<sfxNodes.count {
            let i = (nextNode + k) % sfxNodes.count
            if sfxBusyUntil[i] <= t { idx = i; break }
        }
        if idx < 0 {
            var best = 0
            for i in 1..<sfxBusyUntil.count where sfxBusyUntil[i] < sfxBusyUntil[best] { best = i }
            idx = best
            sfxNodes[idx].stop()
        }
        nextNode = (idx + 1) % sfxNodes.count
        let r = max(0.5, min(2.0, rate))
        sfxRate[idx].rate = r
        let node = sfxNodes[idx]
        node.volume = max(0, min(1.5, vol))
        node.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        if !node.isPlaying { node.play() }
        sfxBusyUntil[idx] = t + Double(buf.frameLength) / 44100.0 / Double(r) + 0.02
    }

    /// Plays an sfx after an optional delay. `varyRate` = +/- random pitch fraction.
    func play(_ s: Sfx, vol: Float = 1, rate: Float = 1, varyRate: Float = 0.12, delay: Double = 0, limit: Int = 4) {
        let r = rate * (1 + Float.random(in: -varyRate...varyRate))
        if delay <= 0 {
            playBuffer(s.file, vol: vol, rate: r, limit: limit)
        } else {
            q.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.playBuffer(s.file, vol: vol, rate: r, limit: limit)
            }
        }
    }

    // MARK: music (q only)

    private func playMusicOnQ(_ track: MusicTrack) {
        if track == currentTrack { return }
        if !started { startOnQ() }
        guard musicNodes.count == 2 else { return }
        currentTrack = track
        musicToken &+= 1
        // silence whatever plays now; the new track fades in once it is decoded
        fadeFrom = [musicNodes[0].volume, musicNodes[1].volume]
        fadeTo = [0, 0]
        fadeStart = now()
        startFadeTimer()
        guard let f = track.file, !missing.contains(f) else { return }
        let token = musicToken
        // Music is decoded on the load queue and only the playing track stays in memory (menu alone is ~15 MB of PCM).
        loadQ.async { [weak self] in
            let buf = AudioFiles.load(f, channels: 2)
            self?.q.async {
                guard let self = self, self.musicToken == token else { return }
                guard let buf = buf else { self.missing.insert(f); return }
                self.startMusic(buf, track)
            }
        }
    }

    private func startMusic(_ buf: AVAudioPCMBuffer, _ track: MusicTrack) {
        guard musicNodes.count == 2, buf.format.channelCount == 2, buf.format.sampleRate == 44100 else { return }
        let incoming = 1 - musicMain
        if !engine.isRunning { startEngine() }
        let n = musicNodes[incoming]
        n.stop()
        n.volume = 0
        n.scheduleBuffer(buf, at: nil, options: track.loops ? .loops : [], completionHandler: nil)
        if engine.isRunning { n.play() }
        fadeFrom = [musicNodes[0].volume, musicNodes[1].volume]
        fadeTo = [0, 0]
        fadeTo[incoming] = musicGain
        musicMain = incoming
        fadeStart = now()
        startFadeTimer()
    }

    private func startFadeTimer() {
        fadeTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: .milliseconds(33))
        t.setEventHandler { [weak self] in self?.fadeStep() }
        fadeTimer = t
        t.resume()
    }

    private func fadeStep() {
        guard musicNodes.count == 2 else { fadeTimer?.cancel(); fadeTimer = nil; return }
        let p = Float(min(1, (now() - fadeStart) / fadeDur))
        for i in 0..<2 {
            musicNodes[i].volume = fadeFrom[i] + (fadeTo[i] - fadeFrom[i]) * p
        }
        if p >= 1 {
            fadeTimer?.cancel()
            fadeTimer = nil
            for i in 0..<2 where fadeTo[i] == 0 { musicNodes[i].stop() }
        }
    }

    // MARK: events (q only)

    private func volumeFor(distance d: Float) -> Float {
        if d <= 6 { return 1 }
        let k = min(1, (d - 6) / 14)
        return 1 - 0.75 * k
    }

    /// Spatial volume for an event; position falls back to the main character when the event has none.
    private func spatial(_ e: GameEvent, listener: V3, snap: WorldSnapshot) -> Float {
        var p = e.pos
        if p == .zero, e.a != 0, let c = snap.char(e.a) { p = c.pos }
        if p == .zero { return 0.8 }
        return volumeFor(distance: dist2D(p, listener))
    }

    private func handleEvent(_ e: GameEvent, listener: V3, snap: WorldSnapshot) {
        AudioEvents.handle(e, listener: listener, snap: snap, mgr: self)
    }

    // exposed to AudioEvents
    func spatialVolume(_ e: GameEvent, listener: V3, snap: WorldSnapshot) -> Float {
        spatial(e, listener: listener, snap: snap)
    }

    /// One babble line: `count` syllables from `voice`, pitch `rate`, gap seconds apart.
    func speak(voice: VoxVoice, seed: UInt32, count: Int, rate: Float, gap: Double, vol: Float, delay: Double = 0) {
        var s = seed &* 2654435761 &+ voiceCounter &* 40503
        voiceCounter &+= 1
        func nextInt() -> Int {
            s = s &* 1664525 &+ 1013904223
            return Int((s >> 12) & 0xFFFF)
        }
        var t = delay
        var prev = -1
        for i in 0..<max(1, count) {
            var syl = nextInt() % VoxVoice.syllableCount
            if syl == prev { syl = (syl + 5) % VoxVoice.syllableCount }
            prev = syl
            let wobble = 1 + (Float(nextInt() % 200) - 100) / 100 * 0.14
            let lilt: Float = (i == count - 1) ? 0.9 : 1.0
            let file = voice.file(syl)
            let rr = rate * wobble * lilt
            if t <= 0.001 {
                playBuffer(file, vol: vol, rate: rr, limit: 6)
            } else {
                q.asyncAfter(deadline: .now() + t) { [weak self] in
                    self?.playBuffer(file, vol: vol, rate: rr, limit: 6)
                }
            }
            t += gap * Double(0.85 + Float(nextInt() % 30) / 100)
        }
    }

    func canSpeak(_ id: EntityID, minGap: Double = 1.0) -> Bool {
        let t = now()
        if id != 0, let last = lastVoiceAt[id], t - last < minGap { return false }
        if id != 0 { lastVoiceAt[id] = t }
        if lastVoiceAt.count > 200 { lastVoiceAt = lastVoiceAt.filter { t - $0.value < 5 } }
        return true
    }
}
