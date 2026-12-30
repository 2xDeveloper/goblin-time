import Foundation
import simd

// Tiny test rig: a Simulation with the 4 staff at their spawn spots, a recorder for events, and PASS/FAIL printing.

var chaosPassed = 0
var chaosFailed = 0

func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if ok { chaosPassed += 1 } else { chaosFailed += 1 }
    print((ok ? "PASS " : "FAIL ") + name + (detail.isEmpty ? "" : "  [\(detail)]"))
}

func near(_ a: Float, _ b: Float, _ tol: Float) -> Bool { abs(a - b) <= tol }

let tickDT: Float = 1 / Tune.tickRate

final class Rig {
    let sim: Simulation
    var counts: [EventKind: Int] = [:]
    var popups: [String] = []
    var bubbles: [String] = []
    var banners: [String] = []

    init(day: Int = 3, seed: UInt32 = 11) {
        let players = Role.allCases.map { PlayerInfo.bot($0) }
        sim = Simulation(players: players, seed: seed)
        sim.start(day: day)
        sim.world.phase = .shift
        sim.world.clock = 0
        sim.world.day = day
        for c in sim.world.characters where c.kind == .staff { c.isBot = false }   // bots work 20% slower; keep test math simple
    }

    var w: World { sim.world }
    var level: Level { sim.level }

    func staff(_ r: Role) -> Character {
        guard let c = w.staff(slot: Int(r.rawValue)) else { fatalError("missing staff \(r)") }
        return c
    }

    func count(_ k: EventKind) -> Int { counts[k] ?? 0 }

    func step() {
        sim.tick(dt: tickDT, inputs: [:])
        for e in sim.takeEvents() {
            counts[e.kind, default: 0] += 1
            if e.kind == .popup { popups.append(e.text) }
            if e.kind == .bubble { bubbles.append(e.text) }
            if e.kind == .banner { banners.append(e.text) }
        }
    }

    func run(_ seconds: Float, each: (() -> Void)? = nil) {
        let n = Int((seconds / tickDT).rounded())
        for _ in 0..<n { each?(); step() }
    }

    /// Runs until `cond` is true (checked every tick) or `max` seconds pass. Returns whether it became true.
    @discardableResult
    func run(until cond: () -> Bool, max: Float, each: (() -> Void)? = nil) -> Bool {
        let n = Int((max / tickDT).rounded())
        for _ in 0..<n {
            if cond() { return true }
            each?()
            step()
        }
        return cond()
    }

    @discardableResult
    func customer(_ type: CustomerType, _ ai: AIState, at p: V2) -> Character {
        let c = w.spawn(.customer, at: p)
        c.custType = type
        c.ai = ai
        return c
    }

    func gone(_ c: Character) -> Bool { w.char(c.id) == nil }
}
