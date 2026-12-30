import Foundation
import simd

// Messes + slipping + janitor jobs (tables, bins, dumpster, mopping), troublemakers
// (complainer rage, thieves, dine-and-dash, fights), GOBLIN TIME, the health inspector, oven fires.
//
// Files: Chaos.swift (this one: entry points, messes, slipping, staff jobs, bin, shared helpers, NPC dispatch),
// ChaosTrouble.swift (rage / steal / flee / dash / fight / ejected / panic), ChaosGoblins.swift,
// ChaosInspector.swift, ChaosFire.swift.
//
// Scratch state lives in `c.vars["chaos.*"]`, `w.dayValues["chaos.*"]` and a few station fields of the bin.

enum Chaos {
    // MARK: - Public API (called by other systems)

    static func update(_ sim: Simulation, dt: Float) {
        let w = sim.world
        ensureDay(w)
        let active = w.phase == .shift || w.phase == .lastCall
        countDown(w, dt)
        updateMesses(sim, dt, active: active)
        updateSlipping(sim)
        updateStaffJobs(sim, dt)
        updateBin(sim, dt)
        updateFire(sim, dt, active: active)
        if active { updateSchedule(sim, dt) } else { offShiftCleanup(sim) }
        updateGoblinSpawns(sim, dt)
        updateNPCs(sim, dt)
    }

    /// Clean messes within `radius` of `p` instantly (mop swing). Returns messes cleaned.
    @discardableResult
    static func cleanMesses(_ sim: Simulation, at p: V2, radius: Float, by: Character) -> Int {
        let w = sim.world
        var n = 0
        for m in w.messes where !m.dead {
            if simd_distance(m.pos, p) <= radius + m.radius * 0.5 {
                m.dead = true
                n += 1
                w.emit(.messCleaned, at: V3(xz: m.pos), a: by.id)
                if m.kind != .wet && m.kind != .foam { w.stat(by.slot) { $0.messesCleaned += 1 } }
            }
        }
        return n
    }

    /// Movement calls this when a flying (thrown/launched) character lands. `outside` = landed outside the building.
    static func landed(_ sim: Simulation, _ c: Character, outside: Bool) {
        let w = sim.world
        guard !c.dead else { return }
        switch c.kind {
        case .staff, .inspector, .manager:
            return
        case .goblin:
            guard outside else { return }   // a goblin that lands inside is knocked -> poofs in its own update
            ejectCelebration(sim, c)
            w.stat(slotOf(sim, c.launchedBy)) { $0.troubleStopped += 1 }
            w.remove(c)
        case .customer:
            if isBad(c) {
                guard outside else { return }
                ejectCelebration(sim, c)
                credit(sim, c)
                c.ai = .ejected
            } else {
                leaveAngry(sim, c)
            }
        }
    }

    // MARK: - Shared helpers

    static func pick(_ w: World, _ list: [String]) -> String { Lines.pick(list, &w.rng) }

    static func slotOf(_ sim: Simulation, _ id: EntityID) -> Int {
        guard let s = sim.world.char(id), s.kind == .staff else { return -1 }
        return s.slot
    }

    static func hitByStaff(_ sim: Simulation, _ c: Character) -> Bool {
        guard let s = sim.world.char(c.launchedBy) else { return false }
        return s.kind == .staff
    }

    static func isChaosState(_ a: AIState) -> Bool {
        switch a {
        case .rage, .steal, .flee, .dash, .fight, .ejected, .goblinRoam, .goblinSteal, .goblinFlee, .inspect, .inspectLeave, .panic:
            return true
        default:
            return false
        }
    }

    /// Is this character a troublemaker (for the "thrown out the door" rule)?
    static func isBad(_ c: Character) -> Bool {
        if c.kind == .goblin || c.trouble { return true }
        if (c.vars["chaos.bad"] ?? 0) == 1 { return true }
        switch c.ai {
        case .rage, .steal, .flee, .dash, .fight, .ejected: return true
        default: return false
        }
    }

    /// Frozen = lying down / held / flying or stunned by a yell. Frozen characters stand still.
    @inline(__always)
    static func frozen(_ c: Character) -> Bool {
        if c.mode != .normal || c.stunTime > 0 { c.wish = .zero; return true }
        return false
    }

    /// Credits the staff member who stopped this troublemaker (once per character).
    static func credit(_ sim: Simulation, _ c: Character) {
        if (c.vars["chaos.credited"] ?? 0) == 1 { return }
        c.vars["chaos.credited"] = 1
        sim.world.stat(slotOf(sim, c.launchedBy)) { $0.troubleStopped += 1 }
    }

    static func ejectCelebration(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        w.popup(pick(w, Lines.yeetOut), at: c.pos, style: .huge)
        w.emit(.ejected, at: c.pos, a: c.id, b: c.launchedBy)
        w.changeRep(Tune.ejectRep)
        let slot = slotOf(sim, c.launchedBy)
        w.stat(slot) { $0.yeets += 1 }
    }

    /// Innocent customer got thrown / slapped around: storms off.
    static func leaveAngry(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        releaseSpots(w, c)
        w.changeRep(-3)
        w.bubble(c, pick(w, Lines.customerSlapped), force: true)
        c.baseSpeed = Tune.customerSpeed
        c.anim = .none
        c.ai = .leaveAngry
    }

    /// Frees queue / seat reservations so the customer system doesn't wait for a troublemaker.
    static func releaseSpots(_ w: World, _ c: Character) {
        c.queueSpot = -1
        if c.table >= 0 && c.table < w.tables.count {
            for i in w.tables[c.table].seats.indices where w.tables[c.table].seats[i] == c.id {
                w.tables[c.table].seats[i] = 0
            }
        }
        c.table = -1
        c.seat = -1
    }

    /// Where to run to leave the building: the main entrance, or the Party Room street door when that is open and closer (there is no side door any more).
    static func exitTarget(_ sim: Simulation, from p: V2, allowSide: Bool) -> V2 {
        let l = sim.level
        // The Party Room's own street door, once it's open and closer.
        if l.isOpen(.partyRoom) {
            let d2 = l.center(l.entrance2[0])
            if simd_distance(p, d2) + 3 < simd_distance(p, l.center(l.entrance[0])) { return V2(d2.x + 0.5, 22.5) }
        }
        return l.exitPoint
    }

    static func nearestSpawn(_ sim: Simulation, from p: V2) -> V2 {
        var best = sim.level.customerSpawns[0]
        var bd = Float.greatestFiniteMagnitude
        for s in sim.level.customerSpawns {
            let d = simd_distance(s, p)
            if d < bd { bd = d; best = s }
        }
        return best
    }

    static func nearestVent(_ sim: Simulation, from p: V2) -> V2 {
        var best = sim.level.standPos(sim.level.vents[0])
        var bd = Float.greatestFiniteMagnitude
        for v in sim.level.vents where sim.world.stations[v].unlocked {
            let s = sim.level.standPos(v)
            let d = simd_distance(s, p)
            if d < bd { bd = d; best = s }
        }
        return best
    }

    static func nearestStand(_ sim: Simulation, _ st: StationState, from p: V2) -> V2 {
        var best = st.def.center
        var bd = Float.greatestFiniteMagnitude
        for g in st.def.stands {
            let s = sim.level.center(g)
            let d = simd_distance(s, p)
            if d < bd { bd = d; best = s }
        }
        return best
    }

    /// A random walkable spot in the kitchen and/or the dining room.
    static func randomPoint(_ sim: Simulation, kitchen: Bool, front: Bool) -> V2 {
        let w = sim.world
        for _ in 0..<30 {
            let p = V2(w.rng.range(3.4, sim.level.interiorMax.x - 0.4), w.rng.range(3.4, 19.6))
            let g = sim.level.cell(at: p)
            guard sim.level.walkable(g, rule: .anywhere), !sim.level.isLockedArea(p) else { continue }
            let z = sim.level.zone(g)
            if (z == .kitchen && kitchen) || (z == .front && front) { return p }
        }
        return sim.level.standPos(sim.level.securityPost)
    }

    static func face(_ c: Character, toward p: V2, dt: Float) {
        let d = p - c.pos2
        if simd_length(d) > 0.05 { c.yaw = angleLerp(c.yaw, yawOf(d), min(1, Tune.turnRate * dt)) }
    }

    // MARK: - Day schedule

    /// Chooses this day's random clock times for goblin time and the inspector (once per day).
    static func ensureDay(_ w: World) {
        let d = Float(w.day)
        if w.dayValues["chaos.day"] == d { return }
        for k in Array(w.dayValues.keys) where k.hasPrefix("chaos.") { w.dayValues[k] = nil }
        w.dayValues["chaos.day"] = d
        w.dayValues["chaos.gobAt1"] = -1
        w.dayValues["chaos.gobAt2"] = -1
        w.dayValues["chaos.inspAt"] = -1
        if w.day >= 3 {
            if w.day >= 6 {
                w.dayValues["chaos.gobAt1"] = w.rng.range(40, 80)
                w.dayValues["chaos.gobAt2"] = w.rng.range(105, 140)
            } else {
                w.dayValues["chaos.gobAt1"] = w.rng.range(40, 120)
            }
        }
        if w.day >= 4 { w.dayValues["chaos.inspAt"] = w.rng.range(30, 110) }
        w.dayValues["chaos.fightT"] = w.rng.range(40, 70)
    }

    static func updateSchedule(_ sim: Simulation, _ dt: Float) {
        let w = sim.world
        guard w.phase == .shift else { return }
        // Goblin time and the inspector never overlap: whichever is due while the other is on waits.
        for key in ["chaos.gobAt1", "chaos.gobAt2"] {
            if let t = w.dayValues[key], t >= 0, w.clock >= t, w.goblinTime <= 0 {
                if w.inspectorID != 0 { w.dayValues[key] = w.clock + 12; continue }
                w.dayValues[key] = -1
                startGoblinTime(sim)
            }
        }
        if let t = w.dayValues["chaos.inspAt"], t >= 0, w.clock >= t, w.inspectorID == 0 {
            if w.goblinTime > 0 || !w.goblins.isEmpty {
                w.dayValues["chaos.inspAt"] = w.clock + max(15, w.goblinTime + 12)
            } else if w.clock < Tune.shiftLength - 40 {
                w.dayValues["chaos.inspAt"] = -1
                spawnInspector(sim)
            } else {
                w.dayValues["chaos.inspAt"] = -1   // too late in the day: skip the visit
            }
        }
        if w.day >= 2 {
            let f = (w.dayValues["chaos.fightT"] ?? 50) - dt
            if f <= 0 {
                w.dayValues["chaos.fightT"] = startFight(sim) ? w.rng.range(40, 70) : 5
            } else {
                w.dayValues["chaos.fightT"] = f
            }
        }
    }

    /// Outside shift hours nothing from the invasion events should linger.
    static func offShiftCleanup(_ sim: Simulation) {
        let w = sim.world
        if w.goblinTime > 0 { w.goblinTime = 0 }
        w.dayValues["chaos.gobLeft"] = 0
        for c in w.characters where !c.dead && (c.kind == .goblin || c.kind == .inspector) { w.remove(c) }
        w.inspectorID = 0
    }

    // MARK: - Timers

    static func countDown(_ w: World, _ dt: Float) {
        for c in w.characters where !c.dead {
            if let s = c.vars["chaos.slipCD"], s > 0 { c.vars["chaos.slipCD"] = max(0, s - dt) }
            if c.fireTime > 0 {
                c.fireTime -= dt
                if c.fireTime <= 0 {
                    c.fireTime = 0
                    c.flags.remove(.onFire)
                    if c.kind != .staff && c.anim == .panic && c.ai != .panic { c.anim = .none }
                }
            }
        }
    }

    // MARK: - Messes & slipping

    static func updateMesses(_ sim: Simulation, _ dt: Float, active: Bool) {
        let w = sim.world
        var count = 0
        for m in w.messes where !m.dead {
            m.age += dt
            if m.kind == .wet || m.kind == .foam {
                if m.life >= 0 {
                    m.life -= dt
                    if m.life <= 0 { m.dead = true }
                }
            } else if sim.level.isInside(m.pos) {
                count += 1
            }
        }
        guard active else { return }
        if count > 2 { w.changeRep(-Tune.messRepPerSecond * Float(count - 2) * dt) }
        // random drink spills from customers walking around the dining room
        if w.messes.count < 30 {
            let p = Tune.spillChancePerCustomerSecond * dt
            for c in w.characters where !c.dead && c.kind == .customer && c.mode == .normal && c.speed > 0.6 {
                if sim.level.zone(at: c.pos2) == .front && w.rng.chance(p) {
                    w.addMess(.spill, at: c.pos2, radius: 0.55)
                }
            }
        }
    }

    static func updateSlipping(_ sim: Simulation) {
        let w = sim.world
        guard !w.messes.isEmpty else { return }
        for c in w.characters where !c.dead && c.mode == .normal && c.speed > Tune.slipSpeed {
            if c.kind == .staff && c.role == .janitor { continue }
            if c.kind == .goblin { continue }   // goblins skate on their own slime (and would otherwise get bonked for free)
            if (c.vars["chaos.slipCD"] ?? 0) > 0 { continue }
            for m in w.messes where !m.dead && m.kind.slippery {
                if simd_distance(m.pos, c.pos2) < m.radius {
                    slip(sim, c)
                    break
                }
            }
        }
    }

    static func slip(_ sim: Simulation, _ c: Character) {
        let w = sim.world
        let dir = simd_length(c.wish) > 0.05 ? normOrZero(c.wish) : c.facing
        let s = max(c.speed, 4)
        c.mode = .slipping
        c.modeTime = Tune.slipTime
        c.vel = V3(dir.x * s, 0, dir.y * s)
        c.launchedBy = 0
        c.needsRepath = true
        c.vars["chaos.slipCD"] = 2
        w.emit(.slip, at: c.pos, a: c.id)
        w.popup(pick(w, Lines.slip), at: c.pos, style: .aura)
        if c.kind == .staff { w.stat(c.slot) { $0.slips += 1 } }
        if c.kind == .customer { c.patience = max(0, c.patience - 0.2) }
    }

    // MARK: - Staff jobs: cleaning messes and tables

    static func updateStaffJobs(_ sim: Simulation, _ dt: Float) {
        let w = sim.world
        let level = sim.level
        var tablesWorked = 0
        for c in w.characters where !c.dead && c.kind == .staff {
            let janitor = c.role == .janitor
            var ring: Float = -1            // work ring value this tick (-1 = no job)
            var mopping = false
            let free = c.mode == .normal && c.stunTime <= 0 && c.holding == 0

            // Mess under the feet
            // The janitor mops on the move at a careful walk and from a little further away (a thumb is not precise).
            if free && c.speed < (janitor ? 2.4 : 1.5) {
                var best: Mess? = nil
                var bd = Float.greatestFiniteMagnitude
                for m in w.messes where !m.dead && m.kind != .wet && m.kind != .foam {
                    let d = simd_distance(m.pos, c.pos2)
                    let reach = janitor ? max(m.radius + 0.35, 0.85) : max(m.radius, 0.5)
                    if d < reach && d < bd { best = m; bd = d }
                }
                if let m = best {
                    m.clean += dt / (janitor ? Tune.mopCleanTime : Tune.staffCleanTime) * w.workSpeed(c)
                    ring = min(1, m.clean)
                    mopping = janitor
                    if m.clean >= 1 {
                        m.dead = true
                        w.emit(.messCleaned, at: V3(xz: m.pos), a: c.id)
                        w.stat(c.slot) { $0.messesCleaned += 1 }
                        if janitor { w.addMess(.wet, at: m.pos, radius: 0.7) }
                        ring = -1
                    }
                }
            }

            // Dirty table: stand at a seat
            if ring < 0 && free {
                let cap = w.carryCapacity(c)
                if !c.isCarrying || (c.carryKind == .trash && c.carryCount < cap) {
                    for ti in w.tables.indices where w.tables[ti].unlocked && w.tables[ti].dirty && ti < level.tables.count {
                        let near = level.tables[ti].seats.contains { simd_distance(level.center($0), c.pos2) <= 0.8 }
                        guard near else { continue }
                        tablesWorked |= (1 << ti)
                        w.tables[ti].cleanProgress += dt / Tune.tableCleanTime * w.workSpeed(c)
                        ring = min(1, w.tables[ti].cleanProgress)
                        if w.tables[ti].cleanProgress >= 1 {
                            let tip = w.tables[ti].tip
                            w.tables[ti].dirty = false
                            w.tables[ti].tip = 0
                            w.tables[ti].cleanProgress = 0
                            c.setCarry(.trash, (c.carryKind == .trash ? c.carryCount : 0) + 1)
                            if tip > 0 { w.addMoney(tip, at: c.pos, by: c.slot) }
                            w.emit(.tableCleaned, at: V3(xz: level.tables[ti].center), a: c.id)
                            w.stat(c.slot) { $0.tablesCleaned += 1 }
                            ring = -1
                        }
                        break
                    }
                }
            }

            // Animation / ring bookkeeping (only undo what we set)
            if ring >= 0 {
                c.work = ring
                c.vars["chaos.ring"] = 1
                if mopping { c.anim = .mop; c.vars["chaos.mop"] = 1 } else if c.anim == .none { c.anim = .work }
            }
            if ring < 0 {
                if (c.vars["chaos.ring"] ?? 0) == 1 { c.vars["chaos.ring"] = 0; c.work = 0 }
                if (c.vars["chaos.mop"] ?? 0) == 1 { c.vars["chaos.mop"] = 0; if c.anim == .mop { c.anim = .none } }
            } else if !mopping, (c.vars["chaos.mop"] ?? 0) == 1 {
                c.vars["chaos.mop"] = 0
            }
        }
        // Nobody on a table: progress is lost
        for ti in w.tables.indices where (tablesWorked & (1 << ti)) == 0 && w.tables[ti].cleanProgress > 0 {
            w.tables[ti].cleanProgress = 0
        }
    }

    // MARK: - Bin and dumpster

    static func updateBin(_ sim: Simulation, _ dt: Float) {
        let w = sim.world
        let level = sim.level
        let bi = level.bin
        let st = w.stations[bi]
        let binPos = st.def.center
        for c in w.characters where !c.dead && c.kind == .staff && c.mode == .normal && c.holding == 0 {
            if c.carryKind == .trash && c.carryCount > 0 && w.isAt(c, bi) && st.count >= Tune.binCap {
                // Full bin and hands full of trash: bag the lot (the leftovers go in the bag too).
                c.setCarry(.trashBag, 1)
                st.count = 0
                st.stackKind = .none
            } else if c.carryKind == .trash && c.carryCount > 0 && w.isAt(c, bi) {
                var t = (c.vars["chaos.xfer"] ?? 0) - dt
                if t <= 0 && st.count < Tune.binCap {
                    c.setCarry(.trash, c.carryCount - 1)
                    st.count += 1
                    st.stackKind = .trash
                    t = Tune.transferInterval
                    w.emit(.trashDump, at: V3(xz: binPos), a: c.id)
                }
                c.vars["chaos.xfer"] = max(t, 0)
            } else if !c.isCarrying && st.count >= Tune.binCap && w.isAt(c, bi) {
                c.setCarry(.trashBag, 1)
                st.count = 0
                st.stackKind = .none
            }
            if c.carryKind == .trashBag && w.isAt(c, level.dumpster) {
                c.setCarry(.none, 0)
                w.emit(.trashDump, at: V3(xz: level.stations[level.dumpster].center), a: c.id)
                w.changeRep(1)
                w.popup("taking out the trash", at: c.pos, style: .good)
            }
        }
        if st.count >= Tune.binCap {
            if (w.dayValues["chaos.binFull"] ?? 0) == 0 {
                w.dayValues["chaos.binFull"] = 1
                w.emit(.binFull, at: V3(xz: binPos))
                w.popup("BIN FULL", at: V3(xz: binPos), style: .bad)
            }
            st.timer += dt
            if st.timer >= 20 {
                st.progress -= dt
                if st.progress <= 0 {
                    st.progress = 10
                    let a = w.rng.range(0, 2 * Float.pi)
                    let p = level.nearestWalkable(binPos + V2(sin(a), cos(a)) * w.rng.range(0.8, 1.6))
                    w.addMess(.trash, at: p, radius: 0.6)
                }
            }
        } else {
            st.timer = 0
            st.progress = 0
            w.dayValues["chaos.binFull"] = 0
        }
    }

    // MARK: - NPC dispatch

    /// Detects the tick a character first went down (knocked / flying / held). Slips don't count as hits.
    static func trackDown(_ c: Character) -> Bool {
        if c.mode == .normal {
            if (c.vars["chaos.down"] ?? 0) != 0 {
                c.vars["chaos.down"] = 0
                c.needsRepath = true
            }
            return false
        }
        if (c.vars["chaos.down"] ?? 0) == 0 {
            c.vars["chaos.down"] = c.mode == .slipping ? 2 : 1
            c.needsRepath = true
            return c.mode != .slipping
        }
        return false
    }

    /// A yell sets stunTime; if nobody else counts it down we do (detected by "value did not change since last tick").
    static func tickStun(_ c: Character, _ dt: Float) {
        guard c.stunTime > 0 else { c.vars["chaos.stun"] = nil; return }
        if let last = c.vars["chaos.stun"], c.stunTime == last {
            c.stunTime = max(0, c.stunTime - dt)
        }
        c.vars["chaos.stun"] = c.stunTime
    }

    static func updateNPCs(_ sim: Simulation, _ dt: Float) {
        let w = sim.world
        for c in w.characters where !c.dead && c.kind != .staff {
            let hit = trackDown(c)
            tickStun(c, dt)
            if c.kind == .goblin && !isChaosState(c.ai) { c.ai = .goblinRoam }
            if isChaosState(c.ai) {
                let st = Float(c.ai.rawValue)
                if c.vars["chaos.st"] != st {
                    c.vars["chaos.st"] = st
                    c.aiTimer = 0
                    enterState(sim, c)
                }
                c.aiTimer += dt
                switch c.ai {
                case .rage: rageUpdate(sim, c, dt, hit: hit)
                case .steal: stealUpdate(sim, c, dt)
                case .flee: fleeUpdate(sim, c, dt, hit: hit)
                case .dash: dashUpdate(sim, c, dt, hit: hit)
                case .fight: fightUpdate(sim, c, dt, hit: hit)
                case .ejected: ejectedUpdate(sim, c, dt)
                case .panic: panicUpdate(sim, c, dt)
                case .goblinRoam, .goblinSteal, .goblinFlee: goblinUpdate(sim, c, dt)
                case .inspect, .inspectLeave: inspectorUpdate(sim, c, dt, hit: hit)
                default: break
                }
            } else if c.vars["chaos.st"] != nil {
                c.vars["chaos.st"] = nil
            }
            if c.fireTime > 0 && c.mode == .normal && !c.dead { burningRun(w, c, dt) }
        }
    }

    /// NPCs that are on fire run around randomly (overrides whatever they were doing).
    static func burningRun(_ w: World, _ c: Character, _ dt: Float) {
        var t = (c.vars["chaos.burnT"] ?? 0) - dt
        if t <= 0 {
            let a = w.rng.range(0, 2 * Float.pi)
            c.vars["chaos.burnX"] = sin(a)
            c.vars["chaos.burnZ"] = cos(a)
            t = w.rng.range(0.3, 0.6)
        }
        c.vars["chaos.burnT"] = t
        c.wish = V2(c.vars["chaos.burnX"] ?? 0, c.vars["chaos.burnZ"] ?? 0)
        c.anim = .panic
    }
}
