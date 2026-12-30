import Foundation

// Headless soak test: 4 bots run the shop for N days with no graphics. Prints a summary per day.
//   bash tools/headless.sh Tests/HeadlessSoak      -> 3 days
//   bash tools/headless.sh Tests/HeadlessSoak 6    -> 6 days
let args = CommandLine.arguments
let days = args.count >= 2 ? Int(args[1]) ?? 3 : 3

let players = Role.allCases.map { PlayerInfo.bot($0) }
let sim = Simulation(players: players, seed: 1234)
sim.start()
let dt: Float = 1 / Tune.tickRate
var t: Float = 0
var dayCount = 0
var maxChars = 0, maxItems = 0, maxMess = 0
var nanFound = false
var eventsTotal = 0
var eventCounts: [EventKind: Int] = [:]
let wallStart = Date()
while dayCount < days && t < 3600 {
    sim.tick(dt: dt, inputs: [:])
    t += dt
    for e in sim.takeEvents() { eventsTotal += 1; eventCounts[e.kind, default: 0] += 1 }
    let w = sim.world
    maxChars = max(maxChars, w.characters.count); maxItems = max(maxItems, w.items.count); maxMess = max(maxMess, w.messes.count)
    for c in w.characters where !(c.pos.x.isFinite && c.pos.z.isFinite && c.pos.y.isFinite) { nanFound = true }
    if let r = sim.takeResults() {
        dayCount += 1
        print("DAY \(r.day): earned $\(r.earned) rent $\(r.rent) paid=\(r.paidRent) money $\(r.moneyAfter) rep \(Int(r.rep)) served \(r.served) lost \(r.lost) lose=\(r.lose)")
        for a in r.awards { print("   award slot \(a.slot): \(a.title) - \(a.detail)") }
        if r.lose != .none { break }
        sim.nextDay()
    }
    // Snapshot round trip every second (catches encode/decode mismatches).
    if Int(t * Tune.tickRate) % 30 == 0 {
        let snap = sim.makeSnapshot()
        let data = NetMessage.snapshot(snap).encode()
        guard case .snapshot(let back)? = NetMessage.decode(data), back.chars.count == snap.chars.count else {
            print("SNAPSHOT ROUNDTRIP FAILED at t=\(t)"); exit(1)
        }
    }
}
let w = sim.world
print("sim time \(Int(t))s, wall \(String(format: "%.2f", Date().timeIntervalSince(wallStart)))s, phase \(w.phase), day \(w.day), money $\(w.money), rep \(Int(w.rep))")
print("peak chars \(maxChars), items \(maxItems), messes \(maxMess), events \(eventsTotal), NaN \(nanFound)")
print("events: " + eventCounts.sorted { $0.value > $1.value }.prefix(25).map { "\($0.key)=\($0.value)" }.joined(separator: " "))
for s in w.stats.enumerated() {
    let v = s.element
    print("slot \(s.offset): made \(v.pizzasMade) delivered \(v.pizzasDelivered) cash \(v.cashCollected) cleaned \(v.messesCleaned)+\(v.tablesCleaned) trouble \(v.troubleStopped) slaps \(v.slaps) walked \(Int(v.distance))m")
}
if nanFound { print("FAIL: NaN position"); exit(1) }
print("SOAK DONE")
