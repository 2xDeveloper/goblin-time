import Foundation

// End-of-day awards from the per-day stats. Up to 6, max 2 per player, only real values > 0, ties go to the first slot.

enum EconomyAwards {
    private static func times(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }

    static func make(_ w: World) -> [Award] {
        struct Cat {
            let title: String
            let value: (PlayerStats) -> Int
            let detail: (Int, PlayerStats) -> String
        }
        let cats: [Cat] = [
            Cat(title: "LET HIM COOK", value: { Int($0.pizzasMade) }, detail: { n, _ in "cooked \(times(n, "pizza", "pizzas"))" }),
            Cat(title: "EMPLOYEE OF THE MONTH", value: { Int($0.cashCollected + $0.pizzasDelivered) },
                detail: { _, s in "$\(s.cashCollected) collected, \(times(Int(s.pizzasDelivered), "pizza", "pizzas")) moved" }),
            Cat(title: "MALL COP ENERGY", value: { Int($0.troubleStopped) },
                detail: { n, _ in "stopped \(times(n, "troublemaker", "troublemakers"))" }),
            Cat(title: "SQUEAKY CLEAN", value: { Int($0.messesCleaned + $0.tablesCleaned) },
                detail: { n, _ in "cleaned \(times(n, "thing", "things")). unpaid." }),
            Cat(title: "MOST AURA LOST", value: { Int($0.timesKnocked + $0.slips) },
                detail: { n, _ in "fell over \(times(n, "time", "times"))" }),
            Cat(title: "CERTIFIED MENACE", value: { Int($0.teamSlaps) },
                detail: { n, _ in "attacked teammates \(times(n, "time", "times"))" }),
            Cat(title: "YEET MASTER", value: { Int($0.yeets) },
                detail: { n, _ in "launched \(times(n, "person", "people"))" }),
            Cat(title: "ATE THE PROFITS", value: { Int($0.pizzasEaten) },
                detail: { n, _ in "ate \(times(n, "pizza", "pizzas")) off the clock" }),
            Cat(title: "GOBLIN SLAYER", value: { Int($0.goblinsBonked) },
                detail: { n, _ in "bonked \(times(n, "goblin", "goblins"))" }),
            Cat(title: "CUSTOMER SERVICE: 0/10", value: { Int($0.customersSlapped) },
                detail: { n, _ in "slapped \(times(n, "customer", "customers"))" }),
        ]

        var awards: [Award] = []
        var perPlayer = [Int](repeating: 0, count: w.stats.count)
        for cat in cats {
            if awards.count >= 6 { break }
            var best = -1, bestV = 0
            for slot in w.stats.indices where perPlayer[slot] < 2 {
                let v = cat.value(w.stats[slot])
                if v > bestV { bestV = v; best = slot }
            }
            if best >= 0 {
                awards.append(Award(slot: best, title: cat.title, detail: cat.detail(bestV, w.stats[best])))
                perPlayer[best] += 1
            }
        }

        // BRO WAS AFK: the human who walked the least (under 80 m).
        if awards.count < 6 {
            var afk = -1
            var least = Float(80)
            for slot in w.stats.indices where perPlayer[slot] < 2 {
                let isBot = w.staff(slot: slot)?.isBot ?? (slot < w.players.count ? w.players[slot].isBot : true)
                if isBot { continue }
                let d = w.stats[slot].distance
                if d < least { least = d; afk = slot }
            }
            if afk >= 0 {
                awards.append(Award(slot: afk, title: "BRO WAS AFK", detail: "walked \(Int(least)) m. touched no grass."))
            }
        }
        return awards
    }
}
