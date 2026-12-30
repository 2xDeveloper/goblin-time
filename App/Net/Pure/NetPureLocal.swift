import Foundation
import simd

// Platform-free helpers for the local player: prediction, HUD building, lobby slot logic.

// MARK: - Prediction

/// Client-side prediction of the local character. While the host says we are `.normal` we walk locally with the
/// same `Movement.walk` the host uses; otherwise we follow the interpolated server pose.
struct NetPurePredictor {
    private(set) var pos: V3 = .zero
    private(set) var yaw: Float = 0
    private(set) var predicting = false
    var snapDistance: Float = 3.5

    mutating func reset() { predicting = false }

    /// Approximate world walking speed for a staff character (matches World.moveSpeed for humans).
    static func worldSpeed(global g: GlobalSnap, char c: CharSnap) -> Float {
        var s = Tune.staffSpeed * (1 + Tune.shoeBonus(g.level(.moveSpeed)))
        if c.flags.contains(.turbo) { s *= Tune.turboMoveMul }
        if c.flags.contains(.splat) { s *= 0.8 }
        return s
    }

    /// Returns the pose to draw and whether to tell the host we are driving our own position.
    mutating func update(latest: CharSnap?, interp: CharSnap?, global: GlobalSnap, move: V2, dt: Float, level: Level) -> (pos: V3, yaw: Float, driving: Bool)? {
        guard let l = latest else { predicting = false; return nil }
        if l.mode == .normal {
            if !predicting {
                pos = l.pos; yaw = l.yaw; predicting = true
            }
            var wish = move
            let len = simd_length(wish)
            if len > 1 { wish /= len }
            let r = Movement.walk(from: pos, yaw: yaw, wish: wish, speed: Self.worldSpeed(global: global, char: l), radius: Tune.charRadius, dt: dt, level: level)
            pos = r.pos; yaw = r.yaw
            if !(pos.x.isFinite && pos.z.isFinite) || simd_distance(pos.xz, l.pos.xz) > snapDistance {
                pos = l.pos; yaw = l.yaw
            }
            return (pos, yaw, true)
        }
        predicting = false
        let src = interp ?? l
        pos = src.pos; yaw = src.yaw
        return (pos, yaw, false)
    }
}

// MARK: - HUD

enum NetPureHUD {
    static func abilityCooldown(_ role: Role) -> Float {
        switch role {
        case .cook: return Tune.turboCooldown
        case .cashier: return Tune.yellCooldown
        case .janitor: return Tune.mopCooldown
        case .security: return Tune.tackleCooldown
        }
    }

    /// `slapCD` / `abilityCD` are seconds remaining.
    static func build(snapshot s: WorldSnapshot, slot: Int, level: Level, ownPos: V3?, slapCD: Float, abilityCD: Float) -> HUDState {
        var h = HUDState()
        let g = s.global
        h.phase = g.phase
        h.day = Int(g.day)
        switch g.phase {
        case .prep: h.timeLeft = g.phaseTimer; h.shiftProgress = 0
        case .shift: h.timeLeft = max(0, g.shiftLength - g.clock); h.shiftProgress = saturate(g.clock / max(g.shiftLength, 1))
        case .lastCall: h.timeLeft = g.phaseTimer; h.shiftProgress = 1
        case .results, .gameOver: h.timeLeft = 0; h.shiftProgress = 1
        case .lobby: h.timeLeft = 0; h.shiftProgress = 0
        }
        h.money = Int(g.money); h.rent = Int(g.rent); h.earnedToday = Int(g.earnedToday)
        h.rep = g.rep
        h.goblinTime = g.goblinTime > 0
        h.inspectorHere = g.inspector != 0
        let sl = min(max(slot, 0), 3)
        let role = Role(rawValue: UInt8(sl)) ?? .cook
        h.role = role
        h.upgrades = g.upgrades.map { Int($0) }
        h.task = g.tasks[sl]
        h.carryMax = Tune.carryBase + Tune.carryPerLevel * g.level(.carryCap)
        guard let me = s.player(slot: sl) else { return h }
        h.carryKind = me.carryKind
        h.carryCount = Int(me.carryCount)
        h.held = me.heldBy != 0 || me.mode == .held
        h.knocked = me.mode == .knocked
        h.holdingSomeone = me.holding != 0
        h.hasExtinguisher = me.carryKind == .extinguisher && me.carryCount > 0
        h.canEat = me.carryKind == .pizza && me.carryCount > 0 && me.mode == .normal
        h.slapReady = saturate(1 - slapCD / Tune.slapCooldown)
        h.abilityReady = h.hasExtinguisher ? 1 : saturate(1 - abilityCD / max(abilityCooldown(role), 0.1))
        if me.mode == .normal && (g.phase == .prep || g.phase == .shift || g.phase == .lastCall) {
            let p = ownPos?.xz ?? me.pos.xz
            if simd_distance(p, level.standPos(level.hrPad)) < 1.1 { h.panel = .hr }
            else if simd_distance(p, level.standPos(level.upgradePad)) < 1.1 { h.panel = .upgrade }
        }
        return h
    }
}

// MARK: - Lobby

enum NetPureLobby {
    static func humanInfo(slot: Int, name: String, look: CharacterLook, device: UInt32, isHost: Bool) -> PlayerInfo {
        PlayerInfo(slot: UInt8(slot), name: cleanName(name), look: look, isBot: false, deviceID: device, isHost: isHost, connected: true)
    }

    static func cleanName(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "Player" }
        return String(t.prefix(20))
    }

    static func firstFreeSlot(_ l: LobbyState) -> Int? { l.players.firstIndex { $0.isBot } }

    /// Puts a human in `preferred` (if free) or the first free role. Returns the slot, or nil when full.
    /// A device that is already in the lobby keeps its slot.
    @discardableResult
    static func join(_ l: inout LobbyState, device: UInt32, name: String, look: CharacterLook, isHost: Bool = false, preferred: Role? = nil) -> Int? {
        if let s = l.slot(of: device) {
            l.players[s].name = cleanName(name); l.players[s].look = look
            return s
        }
        var slot: Int? = nil
        if let p = preferred, l.players[Int(p.rawValue)].isBot { slot = Int(p.rawValue) }
        if slot == nil { slot = firstFreeSlot(l) }
        guard let s = slot else { return nil }
        l.players[s] = humanInfo(slot: s, name: name, look: look, device: device, isHost: isHost)
        return s
    }

    /// Switch to a free role (a bot's job). Returns the new slot or nil if refused (taken by a human, unknown device).
    static func pick(_ l: inout LobbyState, device: UInt32, role: Role) -> Int? {
        guard let from = l.slot(of: device) else { return nil }
        let to = Int(role.rawValue)
        if from == to { return from }
        guard l.players[to].isBot else { return nil }
        var me = l.players[from]
        me.slot = UInt8(to)
        l.players[to] = me
        l.players[from] = PlayerInfo.bot(Role(rawValue: UInt8(from)) ?? .cook)
        return to
    }

    /// Human leaves: their slot becomes a bot again. `keepLook` keeps their face/name on the bot (mid-game).
    @discardableResult
    static func leave(_ l: inout LobbyState, device: UInt32, keepLook: Bool) -> Int? {
        guard let s = l.slot(of: device) else { return nil }
        if keepLook {
            var p = l.players[s]
            p.isBot = true; p.deviceID = 0; p.isHost = false; p.connected = false
            l.players[s] = p
        } else {
            l.players[s] = PlayerInfo.bot(Role(rawValue: UInt8(s)) ?? .cook)
        }
        return s
    }
}
