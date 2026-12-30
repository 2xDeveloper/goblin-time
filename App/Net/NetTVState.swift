import Foundation
import simd

// Builds the TV dashboard JSON on the game thread (host/solo only, ~4x/second) from the host's snapshot + World.
// Also keeps the rolling "feed" of funny one-liners built from GameEvents.

final class NetTVFeed {
    private struct Item { var id: Int; var text: String; var slot: Int }
    private var items: [Item] = []
    private var nextID = 1
    private var taskDone: [Bool] = [false, false, false, false]
    private var lastText = ""
    private var lastAt: Double = 0

    func reset() {
        items.removeAll(); nextID = 1
        taskDone = [false, false, false, false]
        lastText = ""
    }

    private func add(_ text: String, slot: Int = -1, now: Double) {
        if text == lastText && now - lastAt < 2.5 { return }
        lastText = text; lastAt = now
        items.append(Item(id: nextID, text: text, slot: slot))
        nextID += 1
        if items.count > 30 { items.removeFirst(items.count - 30) }
    }

    // MARK: Events -> sentences

    private struct Who { var name: String; var slot: Int; var staff: Bool }

    private func who(_ id: EntityID, _ w: World, _ lobby: LobbyState) -> Who {
        guard let c = w.char(id) else { return Who(name: "someone", slot: -1, staff: false) }
        switch c.kind {
        case .staff:
            if c.slot >= 0 && c.slot < lobby.players.count { return Who(name: lobby.players[c.slot].name, slot: c.slot, staff: true) }
            return Who(name: c.name.isEmpty ? "a hired worker" : c.name, slot: -1, staff: false)
        case .manager: return Who(name: c.name.isEmpty ? "the manager" : c.name, slot: -1, staff: false)
        case .goblin: return Who(name: "a goblin", slot: -1, staff: false)
        case .inspector: return Who(name: "the health inspector", slot: -1, staff: false)
        case .customer:
            switch c.custType {
            case .normal: return Who(name: "a customer", slot: -1, staff: false)
            case .complainer: return Who(name: "an angry customer", slot: -1, staff: false)
            case .thief: return Who(name: "a thief", slot: -1, staff: false)
            case .dasher: return Who(name: "a dine-and-dasher", slot: -1, staff: false)
            case .gymBro: return Who(name: "a gym bro", slot: -1, staff: false)
            case .streamer: return Who(name: "a streamer", slot: -1, staff: false)
            case .driver: return Who(name: "an angry driver", slot: -1, staff: false)
            }
        }
    }

    private static func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    private static func unlockName(_ u: UnlockID) -> String {
        switch u {
        case .oven2: return "Oven #2"
        case .oven3: return "Oven #3"
        case .register2: return "Register #2"
        case .table3: return "Table #3"
        case .table4: return "Table #4"
        case .table5: return "Table #5"
        case .table6: return "Table #6"
        case .driveThru: return "The drive-thru"
        case .partyRoom: return "Party Room"
        case .bobaBar: return "Boba Bar"
        }
    }

    func note(events: [GameEvent], world w: World, lobby: LobbyState, now: Double) {
        if events.isEmpty { return }
        for e in events {
            switch e.kind {
            case .yeet:
                let a = who(e.a, w, lobby), b = who(e.b, w, lobby)
                add(NetTVFeed.cap("\(a.name) yeeted \(b.name) across the shop"), slot: a.slot, now: now)
            case .ejected:
                let a = who(e.a, w, lobby), b = who(e.b, w, lobby)
                if b.staff && !a.staff { add(NetTVFeed.cap("\(b.name) yeeted \(a.name) out the door"), slot: b.slot, now: now) }
            case .knock:
                let a = who(e.a, w, lobby), b = who(e.b, w, lobby)
                if a.staff {
                    if b.staff && b.slot != a.slot { add("\(b.name) flattened \(a.name) (friendly fire)", slot: b.slot, now: now) }
                    else if !b.staff && e.b != 0 { add(NetTVFeed.cap("\(b.name) knocked out \(a.name)"), slot: a.slot, now: now) }
                }
            case .slip:
                let a = who(e.a, w, lobby)
                if a.staff { add("\(a.name) slipped on a spill (-1000 aura)", slot: a.slot, now: now) }
            case .goblinTimeStart: add("GOBLIN TIME!", now: now)
            case .goblinTimeEnd: add("Goblin time is over. The vents are quiet. For now.", now: now)
            case .goblinBonk:
                let b = who(e.b, w, lobby)
                if b.staff { add("\(b.name) bonked a goblin", slot: b.slot, now: now) }
            case .inspectorArrive: add("Health inspector walked in", now: now)
            case .inspectorPass: add("The inspector approved the shop. Suspicious.", now: now)
            case .inspectorFail: add("The inspector FAILED the shop", now: now)
            case .complainerRage: add(NetTVFeed.cap("\(who(e.a, w, lobby).name) is losing it"), now: now)
            case .thiefSteal: add("A thief grabbed some loot and ran", now: now)
            case .thiefCaught:
                let b = who(e.b, w, lobby)
                if b.staff { add("\(b.name) caught a thief", slot: b.slot, now: now) }
            case .dash: add("A dine-and-dasher bolted for the door", now: now)
            case .fightStart: add("A fight broke out in line", now: now)
            case .fireStart: add("FIRE in the kitchen!", now: now)
            case .ovenBurnt:
                let a = who(e.a, w, lobby)
                if a.staff { add("\(a.name) burnt a pizza", slot: a.slot, now: now) } else { add("A pizza got burnt", now: now) }
            case .hire: add("Hired \(e.text.isEmpty ? "a worker" : e.text)", now: now)
            case .skate:
                let a = who(e.a, w, lobby)
                add("\(a.staff ? a.name : "Someone") bought \(e.text)", slot: a.slot, now: now)
            case .upgrade:
                if e.text != "Shoes" && !e.text.isEmpty {
                    let a = who(e.a, w, lobby)
                    add("\(a.staff ? a.name : "The crew") bought \(e.text)", slot: a.staff ? a.slot : -1, now: now)
                }
            case .expansion:
                if let u = UnlockID(rawValue: UInt8(clamping: Int(e.value))) { add("\(NetTVFeed.unlockName(u)) opened!", now: now) }
            case .unlock:
                if let u = UnlockID(rawValue: UInt8(clamping: Int(e.value))), u != .partyRoom, u != .bobaBar { add("\(NetTVFeed.unlockName(u)) unlocked", now: now) }
            case .rentPaid: add("Rent paid: $\(e.value)", now: now)
            case .dayStart: add("Day \(w.day) started", now: now)
            case .doorsOpen: add("Doors are open!", now: now)
            case .lastCall: add("Last call. No new customers.", now: now)
            case .gameOver: add("GAME OVER", now: now)
            case .viral:
                let a = who(e.a, w, lobby)
                add(NetTVFeed.cap("\(a.name) filmed something and it went viral"), now: now)
            default: break
            }
        }
    }

    func noteTasks(_ g: GlobalSnap, lobby: LobbyState, now: Double) {
        for s in 0..<min(4, g.tasks.count) {
            let t = g.tasks[s]
            let name = s < lobby.players.count ? lobby.players[s].name : "Someone"
            if t.done && !taskDone[s] && t.kind != .none {
                add("\(name) finished: \(t.kind.text(Int(t.target))) (+$\(t.reward))", slot: s, now: now)
            }
            taskDone[s] = t.done
        }
    }

    func json() -> String {
        var s = "["
        var first = true
        for it in items.suffix(30) {
            if !first { s += "," }
            first = false
            s += "{\"id\":\(it.id),\"t\":\(NetTVJSON.q(it.text)),\"s\":\(it.slot)}"
        }
        return s + "]"
    }
}

enum NetTVJSON {
    static func q(_ v: String) -> String {
        var o = "\""
        o.reserveCapacity(v.count + 2)
        for u in v.unicodeScalars {
            switch u {
            case "\"": o += "\\\""
            case "\\": o += "\\\\"
            case "\n": o += "\\n"
            case "\r": o += "\\r"
            case "\t": o += "\\t"
            default:
                if u.value < 0x20 { o += "\\u" + String(format: "%04x", u.value) } else { o.unicodeScalars.append(u) }
            }
        }
        return o + "\""
    }

    static func f1(_ v: Float) -> String {
        if !v.isFinite { return "0" }
        let r = Int((v * 10).rounded())
        let neg = r < 0
        let a = abs(r)
        return (neg ? "-" : "") + "\(a / 10).\(a % 10)"
    }

    static func hex(_ c: RGB) -> String {
        func b(_ v: Float) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.r), b(c.g), b(c.b))
    }
}

enum NetTVState {
    /// The map, built once (and again when an expansion opens).
    static func levelJSON(_ lv: Level) -> String {
        var rows: [String] = []
        var zones: [String] = []
        for z in 0..<lv.height {
            var r = "", zr = ""
            for x in 0..<lv.width {
                let g = GridPos(x, z)
                switch lv.type(g) {
                case .outside: r += ","
                case .floor: r += "."
                case .wall: r += "#"
                case .door: r += "D"
                case .counter: r += "C"
                case .lane: r += "="
                case .blocked: r += "X"
                case .expansion: r += "E"
                }
                zr += String(lv.zone(g).rawValue)
            }
            rows.append(NetTVJSON.q(r)); zones.append(NetTVJSON.q(zr))
        }
        var st = "["
        var first = true
        for d in lv.stations where !d.cells.isEmpty {
            if !first { st += "," }
            first = false
            let cells = d.cells.map { "[\($0.x),\($0.z)]" }.joined(separator: ",")
            st += "{\"k\":\(d.kind.rawValue),\"l\":\(NetTVJSON.q(d.label)),\"c\":[\(cells)],\"u\":\(d.unlock.map { Int($0.rawValue) } ?? -1)}"
        }
        st += "]"
        var tb = "["
        for (i, t) in lv.tables.enumerated() {
            if i > 0 { tb += "," }
            let cells = t.cells.map { "[\($0.x),\($0.z)]" }.joined(separator: ",")
            tb += "{\"c\":[\(cells)],\"u\":\(t.unlock.map { Int($0.rawValue) } ?? -1)}"
        }
        tb += "]"
        return "{\"w\":\(lv.width),\"h\":\(lv.height),\"rows\":[\(rows.joined(separator: ","))],\"zones\":[\(zones.joined(separator: ","))],\"stations\":\(st),\"tables\":\(tb)}"
    }

    private static func phaseName(_ p: GamePhase) -> String {
        switch p {
        case .lobby: return "lobby"
        case .prep: return "prep"
        case .shift: return "shift"
        case .lastCall: return "lastCall"
        case .results: return "results"
        case .gameOver: return "gameOver"
        }
    }

    private static func carryText(_ c: CharSnap) -> String {
        if c.carryCount == 0 || c.carryKind == .none { return "" }
        let n = Int(c.carryCount)
        switch c.carryKind {
        case .dough: return n == 1 ? "1 dough" : "\(n) doughs"
        case .pizza: return n == 1 ? "1 pizza" : "\(n) pizzas"
        case .burnt: return n == 1 ? "1 burnt pizza" : "\(n) burnt pizzas"
        case .box: return n == 1 ? "1 box" : "\(n) boxes"
        case .trash: return "\(n) trash"
        case .trashBag: return "a trash bag"
        case .cash: return "$\(n)"
        case .extinguisher: return "the extinguisher"
        case .boba: return n == 1 ? "1 boba" : "\(n) boba"
        case .none: return ""
        }
    }

    private static func statusText(_ c: CharSnap) -> String {
        switch c.mode {
        case .held: return "BEING HELD"
        case .flying: return "FLYING"
        case .slipping: return "SLIPPING"
        case .knocked: return "KNOCKED OUT"
        case .diving: return "TACKLING"
        case .normal: break
        }
        if c.flags.contains(.onFire) { return "ON FIRE" }
        if c.anim == .dance || c.emote != .none { return "DANCING" }
        if c.flags.contains(.turbo) { return "TURBO" }
        if c.flags.contains(.splat) { return "PIZZA IN THE FACE" }
        return ""
    }

    static func mvp(_ s: PlayerStats) -> Int {
        Int(s.cashCollected) + Int(s.pizzasDelivered) * 8 + Int(s.pizzasMade) * 4
            + Int(s.messesCleaned + s.tablesCleaned) * 12 + Int(s.troubleStopped) * 30 + Int(s.goblinsBonked) * 15
            - Int(s.teamSlaps) * 25
    }

    private static func statsJSON(_ s: PlayerStats) -> String {
        "{\"made\":\(s.pizzasMade),\"deliv\":\(s.pizzasDelivered),\"cash\":\(s.cashCollected),\"trouble\":\(s.troubleStopped),"
            + "\"goblins\":\(s.goblinsBonked),\"cleaned\":\(s.messesCleaned + s.tablesCleaned),\"slaps\":\(s.slaps),\"teamSlaps\":\(s.teamSlaps),"
            + "\"knocked\":\(s.timesKnocked),\"slips\":\(s.slips),\"yeets\":\(s.yeets),\"eaten\":\(s.pizzasEaten),\"dist\":\(Int(s.distance.isFinite ? s.distance : 0))}"
    }

    static func build(lobby: LobbyState, sim: Simulation?, snap: WorldSnapshot?, results: DayResults?, feed: NetTVFeed,
                      ip: String?, port: Int, levelVersion: Int, shop: String, now: Double) -> String {
        var o = "{"
        let phase: GamePhase = sim?.world.phase ?? .lobby
        let started = sim != nil && snap != nil
        o += "\"v\":1,\"phase\":\(NetTVJSON.q(phaseName(phase))),\"levelV\":\(levelVersion),"
        o += "\"join\":{\"host\":\(NetTVJSON.q(lobby.hostName)),\"shop\":\(NetTVJSON.q(shop)),\"ip\":\(NetTVJSON.q(ip ?? "")),\"port\":\(port),"
        o += "\"url\":\(NetTVJSON.q(ip.map { "http://\($0):\(port)" } ?? ""))},"

        let g = snap?.global ?? GlobalSnap()
        let w = sim?.world
        if started {
            let day = Int(w?.day ?? Int(g.day))
            let left = max(0, g.shiftLength - g.clock)
            o += "\"day\":\(day),\"clock\":\(NetTVJSON.f1(g.clock)),\"shiftLength\":\(NetTVJSON.f1(g.shiftLength)),\"timeLeft\":\(NetTVJSON.f1(left)),\"phaseTimer\":\(NetTVJSON.f1(g.phaseTimer)),"
            o += "\"money\":\(g.money),\"rent\":\(g.rent),\"wages\":\(g.wages),\"earnedToday\":\(g.earnedToday),\"rep\":\(NetTVJSON.f1(g.rep)),"
            o += "\"goblinTime\":\(NetTVJSON.f1(g.goblinTime)),\"inspector\":\(g.inspector != 0 ? "true" : "false"),"
            o += "\"served\":\(g.customersServed),\"lost\":\(g.customersLost),\"lose\":\(g.lose.rawValue),"
            var ex: [String] = []
            for u in UnlockID.allCases where g.isUnlocked(u) { ex.append(NetTVJSON.q(unlockLabel(u))) }
            o += "\"unlocked\":[\(ex.joined(separator: ","))],"
            o += "\"unlockedIds\":[\(UnlockID.allCases.filter { g.isUnlocked($0) }.map { String($0.rawValue) }.joined(separator: ","))],"
            let hiredCook = g.level(.hireCook), hiredCash = g.level(.hireCashier), hiredJan = g.level(.hireJanitor)
            let hiredSec = g.level(.hireSecurity), hiredBar = g.level(.hireBarista), hiredMgr = g.level(.hireManager)
            o += "\"hired\":{\"cook\":\(hiredCook),\"cashier\":\(hiredCash),\"janitor\":\(hiredJan),\"security\":\(hiredSec),\"barista\":\(hiredBar),\"manager\":\(hiredMgr),"
            o += "\"total\":\(hiredCook + hiredCash + hiredJan + hiredSec + hiredBar + hiredMgr)},"
        }

        // Players
        o += "\"players\":["
        for s in 0..<4 {
            if s > 0 { o += "," }
            let info = s < lobby.players.count ? lobby.players[s] : PlayerInfo.bot(Role(rawValue: UInt8(s)) ?? .cook)
            let col = s < Palette.playerColors.count ? NetTVJSON.hex(Palette.playerColors[s]) : "#FFFFFF"
            o += "{\"slot\":\(s),\"name\":\(NetTVJSON.q(info.name)),\"role\":\(NetTVJSON.q(info.role.title)),\"color\":\"\(col)\",\"bot\":\(info.isBot),\"connected\":\(info.connected),\"host\":\(info.isHost)"
            if started {
                let st = (w?.stats.count ?? 0) > s ? (w?.stats[s] ?? PlayerStats()) : PlayerStats()
                o += ",\"stats\":\(statsJSON(st)),\"mvp\":\(mvp(st))"
                if s < g.tasks.count {
                    let t = g.tasks[s]
                    if t.kind != .none {
                        o += ",\"task\":{\"text\":\(NetTVJSON.q(t.kind.text(Int(t.target)))),\"progress\":\(t.progress),\"target\":\(t.target),\"left\":\(NetTVJSON.f1(t.timeLeft)),\"reward\":\(t.reward),\"done\":\(t.done)}"
                    } else {
                        o += ",\"task\":null"
                    }
                }
                if let c = snap?.player(slot: s) {
                    o += ",\"status\":\(NetTVJSON.q(statusText(c))),\"carry\":\(NetTVJSON.q(carryText(c)))"
                }
                o += ",\"shoes\":\(NetTVJSON.q(Shoes.name(g.level(.moveSpeed))))"
            }
            o += "}"
        }
        o += "],"

        // Map
        if let sn = snap, started {
            o += "\"pts\":["
            var firstPt = true
            for c in sn.chars where !c.flags.contains(.hidden) {
                let t: String
                var extra = 0
                switch c.kind {
                case .staff:
                    if c.slot >= 0 { t = "p"; extra = Int(c.slot) } else { t = "h"; extra = Int(c.sub) }
                case .customer: t = c.flags.contains(.trouble) ? "t" : "c"
                case .goblin: t = "g"
                case .inspector: t = "i"
                case .manager: t = "m"
                }
                if !firstPt { o += "," }
                firstPt = false
                o += "[\"\(t)\",\(NetTVJSON.f1(c.pos.x)),\(NetTVJSON.f1(c.pos.z)),\(extra)]"
            }
            o += "],\"cars\":["
            for (i, c) in sn.cars.enumerated() { if i > 0 { o += "," }; o += "[\(NetTVJSON.f1(c.pos.x)),\(NetTVJSON.f1(c.pos.z)),\(c.state)]" }
            o += "],\"fires\":["
            for (i, f) in sn.fires.enumerated() { if i > 0 { o += "," }; o += "[\(f.x),\(f.z)]" }
            o += "],\"messes\":["
            for (i, m) in sn.messes.prefix(80).enumerated() { if i > 0 { o += "," }; o += "[\(NetTVJSON.f1(m.pos.x)),\(NetTVJSON.f1(m.pos.y)),\(m.kind.rawValue)]" }
            o += "],"
        }

        o += "\"feed\":\(feed.json()),"

        if (phase == .results || phase == .gameOver), let r = results {
            o += "\"results\":{\"day\":\(r.day),\"earned\":\(r.earned),\"rent\":\(r.rent),\"paid\":\(r.paidRent),\"moneyAfter\":\(r.moneyAfter),\"rep\":\(NetTVJSON.f1(r.rep)),"
            o += "\"served\":\(r.served),\"lost\":\(r.lost),\"lose\":\(r.lose.rawValue),\"wages\":\(r.wages),\"awards\":["
            for (i, a) in r.awards.enumerated() {
                if i > 0 { o += "," }
                let nm = a.slot >= 0 && a.slot < lobby.players.count ? lobby.players[a.slot].name : ""
                o += "{\"slot\":\(a.slot),\"name\":\(NetTVJSON.q(nm)),\"title\":\(NetTVJSON.q(a.title)),\"detail\":\(NetTVJSON.q(a.detail))}"
            }
            o += "]},"
        }
        o += "\"t\":\(Int(now * 1000))}"
        return o
    }

    private static func unlockLabel(_ u: UnlockID) -> String {
        switch u {
        case .oven2: return "Oven #2"
        case .oven3: return "Oven #3"
        case .register2: return "Register #2"
        case .table3: return "Table 3"
        case .table4: return "Table 4"
        case .table5: return "Table 5"
        case .table6: return "Table 6"
        case .driveThru: return "Drive-thru"
        case .partyRoom: return "Party Room"
        case .bobaBar: return "Boba Bar"
        }
    }
}
