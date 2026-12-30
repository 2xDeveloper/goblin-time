import Foundation
import simd

enum SnapshotBuilder {
    static func build(_ w: World) -> WorldSnapshot {
        var s = WorldSnapshot()
        s.tick = w.tick
        s.time = w.time
        var g = GlobalSnap()
        g.phase = w.phase
        g.day = UInt16(clamping: w.day)
        g.clock = w.clock
        g.shiftLength = Tune.shiftLength
        g.phaseTimer = w.phaseTimer
        g.money = Int32(clamping: w.money)
        g.rent = Int32(clamping: Tune.rent(day: w.day))
        g.earnedToday = Int32(clamping: w.earnedToday)
        g.rep = w.rep
        g.goblinTime = w.goblinTime
        g.inspector = w.inspectorID
        g.upgrades = w.upgrades.map { UInt8(clamping: $0) }
        var bits: UInt16 = 0
        for u in w.unlocked { bits |= 1 << UInt16(u.rawValue) }
        g.unlocked = bits
        g.lose = w.lose
        g.customersServed = UInt16(clamping: w.servedToday)
        g.customersLost = UInt16(clamping: w.lostToday)
        g.wages = Int32(clamping: w.wagesDue)
        g.tasks = w.tasks
        s.global = g

        s.chars.reserveCapacity(w.characters.count)
        for c in w.characters where !c.dead {
            var cs = CharSnap()
            cs.id = c.id
            cs.kind = c.kind
            cs.sub = c.kind == .staff ? c.role.rawValue : c.custType.rawValue
            cs.slot = Int8(clamping: c.slot)
            cs.pos = c.pos
            cs.yaw = c.yaw
            cs.speed = c.speed
            cs.mode = c.mode
            cs.anim = c.anim
            cs.action = c.action
            cs.actionSeq = c.actionSeq
            cs.emote = c.emote
            cs.carryKind = c.carryKind
            cs.carryCount = UInt8(clamping: c.carryCount)
            cs.holding = c.holding
            cs.heldBy = c.heldBy
            cs.mood = UInt8(clamping: Int(saturate(c.patience) * 255))
            var f = c.flags
            if c.trouble { f.insert(.trouble) }
            if c.isBot { f.insert(.bot) }
            cs.flags = f
            cs.work = UInt8(clamping: Int(saturate(c.work) * 255))
            cs.seed = c.seed
            cs.order = UInt8(clamping: c.order)
            cs.got = UInt8(clamping: c.got)
            cs.extraKind = c.extraKind
            cs.extraOrder = UInt8(clamping: c.extraOrder)
            cs.extraGot = UInt8(clamping: c.extraGot)
            s.chars.append(cs)
        }

        for it in w.items where !it.dead {
            s.items.append(ItemSnap(id: it.id, kind: it.kind, pos: it.pos, yaw: it.yaw, count: UInt16(clamping: it.count)))
        }
        for st in w.stations {
            var ss = StationSnap()
            ss.unlocked = st.unlocked
            ss.stackKind = st.stackKind
            ss.count = UInt16(clamping: st.count)
            ss.cash = Int32(clamping: st.cash)
            ss.progress = UInt8(clamping: Int(saturate(st.progress) * 255))
            if !st.slots.isEmpty {
                ss.slotState = st.slots.map { $0.state }
                ss.slotProgress = st.slots.map { slot -> UInt8 in
                    let span: Float
                    switch slot.state {
                    case 1: span = max(0.1, Tune.bakeTime * (1 - Tune.ovenSpeedPerLevel * Float(w.level(.ovenSpeed))))
                    case 2: span = Tune.burnAfter
                    case 3: span = Tune.fireAfter
                    default: span = 1
                    }
                    return UInt8(clamping: Int(saturate(slot.t / span) * 255))
                }
            }
            ss.onFire = st.onFire
            ss.manned = st.manned
            s.stations.append(ss)
        }
        for t in w.tables { s.tables.append(TableSnap(unlocked: t.unlocked, dirty: t.dirty, tip: UInt16(clamping: t.tip))) }
        for m in w.messes where !m.dead {
            let fade: UInt8 = m.lifeMax > 0 ? UInt8(clamping: Int(saturate(m.life / m.lifeMax) * 255)) : 255
            s.messes.append(MessSnap(id: m.id, kind: m.kind, pos: m.pos, radius: m.radius, clean: UInt8(clamping: Int(saturate(m.clean) * 255)), fade: fade))
        }
        for c in w.cars where !c.dead {
            s.cars.append(CarSnap(id: c.id, pos: c.pos, yaw: c.yaw, color: c.color, state: c.state,
                                  mood: UInt8(clamping: Int(saturate(c.patience) * 255)), order: UInt8(clamping: c.order),
                                  got: UInt8(clamping: c.got), honk: c.honk))
        }
        for f in w.fires { s.fires.append(FireSnap(x: UInt8(clamping: f.x), z: UInt8(clamping: f.z), intensity: UInt8(clamping: Int(saturate(f.intensity) * 255)))) }
        for p in w.pads {
            // The Boba Bar's pickup counter faces the Party Room, so it only goes on sale after the Party Room.
            let gated = p.def.unlock == .bobaBar && !w.unlocked.contains(.partyRoom)
            s.pads.append(PadSnap(unlock: p.def.unlock, visible: !p.unlocked && !gated && w.day >= p.def.fromDay && w.phase != .lobby,
                                  paid: Int32(clamping: p.paid), cost: Int32(clamping: p.def.cost)))
        }
        return s
    }
}
