import Foundation
import SceneKit
import UIKit

// Job guide: a bouncing arrow over the next thing YOUR role should do, plus a floor chevron at your feet
// pointing at it when it's far away. Computed on every phone from the snapshot alone (works on clients too).

enum GuideLogic {
    struct Target { var pos: V2; var label: String; var tip: String = "" }

    /// Plain-language sentence for what this player should do right now (never empty during a shift).
    static func instruction(_ s: WorldSnapshot, slot: Int, ownPos: V2?, level: Level) -> String {
        guard s.global.phase == .prep || s.global.phase == .shift || s.global.phase == .lastCall else { return "" }
        let role = Role(rawValue: UInt8(min(max(slot, 0), 3))) ?? .cook
        guard let me = s.player(slot: slot) else { return "" }
        if me.mode == .knocked { return "You got knocked down. Wait a second, you'll get up." }
        if me.mode == .held { return "Someone grabbed you! Tap WIGGLE to break free." }
        if s.global.phase == .prep {
            switch role {
            case .cook: return "Doors open soon. Walk to the DOUGH table in the kitchen."
            case .cashier: return "Doors open soon. Stand behind the counter near the REGISTER."
            case .janitor: return "Doors open soon. Grab the mop and watch for spills."
            case .security: return "Doors open soon. Stand near the entrance and get ready."
            }
        }
        if let t = target(s, me: me, myPos: ownPos ?? me.pos.xz, level: level), !t.tip.isEmpty { return t.tip }
        switch role {
        case .cook: return "Nothing to bake right now. Wait by the DOUGH table for orders."
        case .cashier: return "No orders yet. Stand at a REGISTER and wait for customers."
        case .janitor: return "All clean! Walk the dining room and look for spills and dirty tables."
        case .security: return "All quiet. Patrol the dining room. Troublemakers get a red !"
        }
    }

    static func target(_ s: WorldSnapshot, me: CharSnap, myPos: V2, level: Level) -> Target? {
        guard s.global.phase == .prep || s.global.phase == .shift || s.global.phase == .lastCall else { return nil }
        guard me.mode == .normal else { return nil }
        let st = s.stations
        guard st.count == level.stations.count else { return nil }
        func stand(_ i: Int) -> V2 {
            // closest stand spot of station i
            var best = level.standPos(i, 0), bd = Float.greatestFiniteMagnitude
            for k in level.stations[i].stands.indices {
                let p = level.standPos(i, k); let d = simd_distance(p, myPos)
                if d < bd { bd = d; best = p }
            }
            return best
        }
        let carry = me.carryKind
        let n = Int(me.carryCount)

        // Holding someone: yeet them out the front door.
        if me.holding != 0 { return Target(pos: level.throwSpot, label: "YEET OUT ⬇︎", tip: "Got them! Carry them to the front door and hit THROW.") }
        // Fire beats everything for anyone with the extinguisher.
        if carry == .extinguisher {
            if let f = s.fires.min(by: { simd_distance(V2(Float($0.x) + 0.5, Float($0.z) + 0.5), myPos) < simd_distance(V2(Float($1.x) + 0.5, Float($1.z) + 0.5), myPos) }) {
                return Target(pos: V2(Float(f.x) + 0.5, Float(f.z) + 1.6), label: "SPRAY 🧯", tip: "Fire! Get close and hit SPRAY.")
            }
            return nil
        }
        let role = Role(rawValue: me.sub) ?? .cook

        // Boba (once the Boba Bar is open): cups in hand always go to the boba pickup counter.
        let bobaOpen = st[level.bobaCounter].unlocked
        var bobaDemand = 0
        if bobaOpen {
            for c in s.chars where c.kind == .customer && c.extraKind == .boba { bobaDemand += max(0, Int(c.extraOrder) - Int(c.extraGot)) }
        }
        if carry == .boba { return Target(pos: stand(level.bobaCounter), label: "BOBA PICKUP", tip: "Boba is ready! Bring it to the BOBA counter.") }

        // Customer demand: pizzas still owed to customers who already ordered.
        var demand = 0
        var needsOrder: [Int] = []          // register indices whose front customer hasn't ordered
        for c in s.chars where c.kind == .customer && c.mode == .normal && !c.flags.contains(.trouble) {
            if c.flags.contains(.waiting) { demand += max(0, Int(c.order) - Int(c.got)) }
            for (r, line) in level.queueLines.enumerated() where !c.flags.contains(.waiting) {
                if simd_distance(c.pos.xz, level.center(line[0])) < 0.6 && (c.anim == .order || c.anim == .wait) { needsOrder.append(r) }
            }
        }
        let carWaiting = s.cars.contains { $0.state == 2 && $0.got < $0.order }

        switch role {
        case .cook:
            if !s.fires.isEmpty && st[level.extinguisherMount].count > 0 { return Target(pos: stand(level.extinguisherMount), label: "FIRE! GRAB 🧯", tip: "FIRE! Run to the extinguisher on the wall and grab it.") }
            if carry == .burnt { return Target(pos: stand(level.kitchenBin), label: "BURNT BIN", tip: "Burnt pizza! Throw it in the BURNT BIN.") }
            if carry == .dough {
                if let o = level.ovens.first(where: { st[$0].unlocked && !st[$0].onFire && st[$0].slotState.contains(0) }) {
                    return Target(pos: stand(o), label: "OVEN", tip: "Put the dough in an OVEN. Just stand in front of it.")
                }
            }
            if carry == .pizza {
                if demand > Int(st[level.tray].count) { return Target(pos: stand(level.tray), label: "PICKUP COUNTER", tip: "Customers are waiting! Drop pizzas on the PICKUP counter.") }
                return Target(pos: stand(level.shelf), label: "SHELF", tip: "Drop pizzas on the SHELF so the cashier can grab them.")
            }
            if carry == .none || carry == .pizza {
                if let o = level.ovens.first(where: { st[$0].unlocked && st[$0].slotState.contains(where: { $0 == 2 || $0 == 3 }) }) {
                    let burning = st[o].slotState.contains(3)
                    return Target(pos: stand(o), label: burning ? "BURNING!" : "PIZZA READY",
                                  tip: burning ? "It's burning! Run to the oven and grab it NOW." : "Pizza's ready! Grab it before it burns.")
                }
            }
            let freeSlots = level.ovens.reduce(0) { acc, o in acc + (st[o].unlocked && !st[o].onFire ? st[o].slotState.filter { $0 == 0 }.count : 0) }
            if freeSlots > 0 && (carry == .none || (carry == .dough && n < freeSlots)) { return Target(pos: stand(level.prep), label: "DOUGH", tip: "Stand at the DOUGH table to grab dough.") }
            return nil
        case .cashier:
            if carry == .box { return carWaiting ? Target(pos: stand(level.window), label: "DRIVE-THRU", tip: "Bring the boxes to the DRIVE-THRU window.") : nil }
            if carry == .pizza {
                if carWaiting && st[level.boxer].unlocked && st[level.boxer].count == 0 && demand <= Int(st[level.tray].count) {
                    return Target(pos: stand(level.boxer), label: "BOX IT", tip: "A car is waiting! Put pizzas in the BOX station.")
                }
                return Target(pos: stand(level.tray), label: "PICKUP COUNTER", tip: "Put the pizzas on the PICKUP counter for customers.")
            }
            for r in needsOrder where r < level.registers.count {
                let reg = level.registers[r]
                if st[reg].unlocked && !st[reg].manned { return Target(pos: stand(reg), label: "TAKE ORDER", tip: "A customer is waiting: stand at the REGISTER to take their order.") }
            }
            if carry == .none {
                if bobaDemand > Int(st[level.bobaCounter].count), let m = level.bobaMachines.min(by: { simd_distance(stand($0), myPos) < simd_distance(stand($1), myPos) }) {
                    return Target(pos: stand(m), label: "MAKE BOBA", tip: "Someone wants boba! Stand at a BOBA machine.")
                }
                if carWaiting && st[level.boxer].unlocked && st[level.boxer].count > 0 { return Target(pos: stand(level.boxer), label: "GRAB BOXES", tip: "Grab the boxes, then run them to the drive-thru window.") }
                if demand > Int(st[level.tray].count) && st[level.shelf].count > 0 { return Target(pos: stand(level.shelf), label: "GRAB PIZZA", tip: "Bring pizzas from the SHELF to the PICKUP counter.") }
                let piles = level.cashPiles + [level.windowCash]
                if let p = piles.filter({ st[$0].unlocked && st[$0].cash >= 30 }).max(by: { st[$0].cash < st[$1].cash }) {
                    return Target(pos: stand(p), label: "COLLECT $\(st[p].cash)", tip: "Collect the cash pile before someone steals it.")
                }
            }
            return nil
        case .janitor:
            if carry == .trashBag { return Target(pos: stand(level.dumpster), label: "DUMPSTER", tip: "Trash can full: take the bag to the DUMPSTER outside.") }
            if carry == .none && Int(st[level.bin].count) >= Tune.binCap { return Target(pos: stand(level.bin), label: "TAKE OUT TRASH", tip: "The trash can is full! Stand at it to pick up the bag.") }
            if carry == .trash && n >= 3 { return Target(pos: stand(level.bin), label: "TRASH CAN", tip: "Your hands are full. Dump the trash in the TRASH CAN.") }
            let messes = s.messes.filter { $0.kind != .wet && $0.kind != .foam && level.isInside($0.pos) && !level.isLockedArea($0.pos) }
            if let m = messes.min(by: { simd_distance($0.pos, myPos) < simd_distance($1.pos, myPos) }) {
                return Target(pos: m.pos, label: "MOP", tip: "Mop the spill: stand on it until it's clean.")
            }
            for (i, t) in s.tables.enumerated() where i < level.tables.count && t.unlocked && t.dirty {
                if carry == .none || carry == .trash { return Target(pos: level.center(level.tables[i].seats[0]), label: "CLEAN TABLE", tip: "Clean the dirty table. Stand next to it.") }
            }
            if carry == .trash { return Target(pos: stand(level.bin), label: "TRASH CAN", tip: "Dump the trash in the TRASH CAN.") }
            return nil
        case .security:
            let bad = s.chars.filter { c in
                (c.kind == .goblin || (c.flags.contains(.trouble) && !c.flags.contains(.ejected))) && c.mode != .held && c.heldBy == 0
            }
            if let b = bad.min(by: { simd_distance($0.pos.xz, myPos) < simd_distance($1.pos.xz, myPos) }) {
                if b.kind == .goblin { return Target(pos: b.pos.xz, label: "BONK IT", tip: "Goblins! SLAP them back into the vents.") }
                if b.mode == .knocked { return Target(pos: b.pos.xz, label: "GRAB & YEET", tip: "They're down! Walk up, GRAB, carry to the door and THROW.") }
                let ct = CustomerType(rawValue: b.sub) ?? .normal
                let tip: String
                switch ct {
                case .thief: tip = "A thief is stealing! Run at them and hit TACKLE."
                case .dasher: tip = "Dine-and-dasher! TACKLE them before they reach the door."
                case .complainer, .driver: tip = "An angry customer is causing trouble! SLAP them, then GRAB and THROW them out the door."
                default: tip = "Troublemaker! SLAP or TACKLE them, then GRAB and THROW them out."
                }
                return Target(pos: b.pos.xz, label: "STOP THEM", tip: tip)
            }
            let tk = s.global.tasks[min(max(Int(me.slot), 0), 3)]
            if tk.kind == .patrol && !tk.done {
                return Target(pos: tk.point, label: "PATROL HERE", tip: "Patrol: walk to the glowing checkpoint.")
            }
            return nil
        }
    }
}

final class WorldGuide {
    private let root = SCNNode()
    private let arrow = SCNNode()
    private let label: SCNNode
    private let chevron: SCNNode
    private var lastLabel = ""
    private var shown: Float = 0
    private var pos = V3.zero
    private var hasPos = false

    init(parent: SCNNode) {
        let m = WK.glow(0xFFD23F)
        WK.cone(arrow, 0.36, 0.0, 0.62, m, 0, 0, 0, seg: 20, shadow: false)
        label = WK.billboard(2.4, 0.6, WK.textMat(" ", 480, 120, size: 64, fg: 0x1B1B1B, bg: 0xFFD23F, corner: 50))
        label.position = SCNVector3(0, 1.0, 0)
        arrow.addChildNode(label)
        root.addChildNode(arrow)
        // Floor chevron near the player that points at the target when it's far away.
        let chev = UIBezierPath()
        chev.move(to: CGPoint(x: 0, y: 0.45)); chev.addLine(to: CGPoint(x: 0.32, y: 0)); chev.addLine(to: CGPoint(x: 0.16, y: 0))
        chev.addLine(to: CGPoint(x: 0, y: 0.25)); chev.addLine(to: CGPoint(x: -0.16, y: 0)); chev.addLine(to: CGPoint(x: -0.32, y: 0)); chev.close()
        let shape = SCNShape(path: chev, extrusionDepth: 0.02)
        shape.firstMaterial = WK.glow(0xFFD23F, alpha: 0.9)
        let flat = SCNNode(geometry: shape)
        flat.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)   // lie flat; the tip (+y of the shape) now points to -z
        flat.castsShadow = false
        flat.renderingOrder = 6
        chevron = SCNNode()                                  // holder: yaw only
        chevron.addChildNode(flat)
        root.addChildNode(chevron)
        root.opacity = 0
        parent.addChildNode(root)
    }

    func update(_ s: WorldSnapshot, me: CharSnap?, myPos: V3?, level: Level, time: Float, dt: Float) {
        var target: GuideLogic.Target? = nil
        if let me = me, let p = myPos { target = GuideLogic.target(s, me: me, myPos: p.xz, level: level) }
        var dist: Float = 0
        if let t = target, let p = myPos { dist = simd_distance(t.pos, p.xz) }
        let want: Float = (target != nil && dist > 1.15) ? 1 : 0
        shown += (want - shown) * min(1, dt * 8)
        root.opacity = CGFloat(shown)
        guard let t = target, let p = myPos else { return }

        if t.label != lastLabel {
            lastLabel = t.label
            label.geometry?.firstMaterial = WK.textMat(t.label, 480, 120, size: 64, fg: 0x1B1B1B, bg: 0xFFD23F, corner: 50)
        }
        let goal = V3(t.pos.x, 2.3, t.pos.y)
        if !hasPos { pos = goal; hasPos = true }
        pos += (goal - pos) * min(1, dt * 10)
        arrow.position = SCNVector3(pos.x, pos.y + 0.22 * sin(time * 5.5), pos.z)

        let dir = normOrZero(t.pos - p.xz)
        let far = dist > 3.2
        chevron.opacity = far ? CGFloat(0.65 + 0.35 * sin(time * 6)) : 0
        let c = p.xz + dir * 1.15
        chevron.position = SCNVector3(c.x, 0.04, c.y)
        // The flat chevron's tip points along yaw = pi; rotating the holder by (yaw(dir) - pi) points it at the target.
        chevron.eulerAngles = SCNVector3(0, yawOf(dir) - .pi, 0)
    }
}
