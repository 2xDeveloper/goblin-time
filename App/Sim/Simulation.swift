import Foundation
import simd

/// One player's input for one host tick.
struct PlayerFrame {
    var move: V2 = .zero          // world-space direction, length 0...1
    var presses: [ButtonPress] = []
    var clientPos: V3? = nil      // remote player driving their own character (only honored in .normal mode)
    var clientYaw: Float = 0
}

/// Runs the whole game on the host (or in solo). Fixed step: call `tick(dt:)` with dt = 1/Tune.tickRate.
/// Systems are stateless enums that read/write `sim.world`. Order matters; see `tick`.
final class Simulation {
    let level: Level
    let world: World
    let paths: Pathfinder

    init(players: [PlayerInfo], seed: UInt32, level: Level = .shared) {
        self.level = level
        self.world = World(level: level, players: players, seed: seed)
        self.paths = Pathfinder(level: level)
    }

    /// Starts the game on `day` (normally 1; higher for testing: unlocks and money to match). Spawns the staff, prep countdown.
    func start(day: Int = 1) { Economy.beginGame(self, day: day) }

    func tick(dt: Float, inputs: [Int: PlayerFrame]) {
        let w = world
        w.time += Double(dt)
        w.tick &+= 1

        // 1. Who controls each staff member this tick.
        for c in w.characters where c.kind == .staff && !c.dead {
            c.presses.removeAll(keepingCapacity: true)
            c.clientDriven = false
            if c.isBot {
                Bots.drive(self, c, dt: dt)
            } else if let f = inputs[c.slot] {
                apply(f, to: c)
            } else {
                c.wish = .zero
            }
        }
        for c in w.characters where c.kind == .manager && !c.dead { Bots.driveManager(self, c, dt: dt) }

        // Expansion walls follow the unlocks (cheap when nothing changed).
        level.setUnlocked(w.unlocked)

        // 2. Systems.
        Economy.update(self, dt: dt)     // day clock, phases, rent/rep, $ pads
        Customers.update(self, dt: dt)   // spawning + normal customer flow
        Cars.update(self, dt: dt)        // drive-thru
        Chaos.update(self, dt: dt)       // messes, janitor jobs, troublemakers, goblins, inspector, fire
        Kitchen.update(self, dt: dt)     // stations and staff auto-interactions
        Combat.update(self, dt: dt)      // button presses: slap, grab/throw, abilities, emotes, eating
        Tasks.update(self, dt: dt)       // personal goals per player (+$ rewards)
        Movement.update(self, dt: dt)    // walking, physics modes, collisions, loose items

        // 3. Bookkeeping.
        for c in w.characters where !c.dead {
            c.bubbleCD = max(0, c.bubbleCD - dt)
            let moved = simd_distance(c.pos.xz, c.lastPos.xz)
            c.speed = moved / max(dt, 1e-4)
            if c.kind == .staff, c.slot >= 0, moved < 2 { w.stats[c.slot].distance += moved }
            c.lastPos = c.pos
        }
        w.compact()
    }

    private func apply(_ f: PlayerFrame, to c: Character) {
        var m = f.move
        let l = simd_length(m)
        if l > 1 { m /= l }
        c.wish = m
        c.presses.append(contentsOf: f.presses)
        if let p = f.clientPos, c.mode == .normal, p.x.isFinite, p.z.isFinite {
            // Trust the owner's position while they're walking normally (it's a party game, not ranked).
            let jump = simd_distance(p.xz, c.pos.xz)
            if jump < 4 {
                c.pos = V3(p.x, 0, p.z)
                c.yaw = f.clientYaw
                c.clientDriven = true
            }
        }
    }

    // MARK: Host commands

    func nextDay() { Economy.nextDay(self) }
    func restart() { Economy.restart(self) }
    @discardableResult func buy(slot: Int, _ id: UpgradeID) -> Bool { Economy.buy(self, slot: slot, id) }

    /// A human left or joined mid-game: their character keeps working as a bot (or goes back to the human).
    func setBot(slot: Int, _ isBot: Bool, info: PlayerInfo? = nil) {
        if let info = info, slot < world.players.count { world.players[slot] = info }
        if slot < world.players.count { world.players[slot].isBot = isBot }
        if let c = world.staff(slot: slot) {
            c.isBot = isBot
            if isBot { c.flags.insert(.bot) } else { c.flags.remove(.bot) }
        }
    }

    func makeSnapshot() -> WorldSnapshot { SnapshotBuilder.build(world) }
    func takeEvents() -> [GameEvent] { defer { world.events.removeAll(keepingCapacity: true) }; return world.events }
    func takeResults() -> DayResults? { defer { world.pendingResults = nil }; return world.pendingResults }
}
