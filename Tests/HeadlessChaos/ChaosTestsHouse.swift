import Foundation
import simd

// Messes, slipping, cleaning, tables, bin, dumpster.

func testSlipping() {
    let r = Rig(day: 3)
    let w = r.w
    w.addMess(.spill, at: V2(25.5, 14.5), radius: 0.6)
    let cook = r.staff(.cook), jan = r.staff(.janitor), sec = r.staff(.security)
    cook.pos = V3(25.5, 0, 14.5); cook.speed = 4.2
    jan.pos = V3(25.4, 0, 14.5); jan.speed = 4.2
    sec.pos = V3(25.6, 0, 14.5); sec.speed = 2.0      // careful walk
    let cust = r.customer(.normal, .queue, at: V2(25.5, 14.7))
    cust.speed = 4; cust.patience = 1
    r.step()
    check("slip: fast cook slips", cook.mode == .slipping && cook.modeTime > 1 && simd_length(cook.vel) >= 4)
    check("slip: janitor never slips", jan.mode == .normal)
    check("slip: careful walker does not slip", sec.mode == .normal)
    check("slip: event + stat + popup", r.count(.slip) == 2 && w.stats[0].slips == 1 && r.popups.contains { Lines.slip.contains($0) })
    check("slip: customer patience drops", cust.mode == .slipping && near(cust.patience, 0.8, 0.01))

    // wet floor dries by itself
    let r2 = Rig(day: 3)
    r2.w.addMess(.wet, at: V2(27.5, 12.5), radius: 0.7)
    r2.run(Tune.wetTime - 1)
    check("wet: still there before it dries", r2.w.messes.contains { $0.kind == .wet })
    r2.run(2)
    check("wet: dried up", !r2.w.messes.contains { $0.kind == .wet })
    r2.w.addMess(.foam, at: V2(27.5, 12.5), radius: 0.7)
    r2.run(Tune.foamTime + 0.5)
    check("foam: dried up", !r2.w.messes.contains { $0.kind == .foam })

    // rep drains when more than 2 real messes are lying around
    let r3 = Rig(day: 3)
    for i in 0..<5 { r3.w.addMess(.trash, at: V2(26.5 + Float(i) * 0.5, 15.5), radius: 0.5) }
    let before = r3.w.rep
    r3.run(10)
    let drop = before - r3.w.rep
    check("messes: rep drain 0.06*(5-2)/s", near(drop, 1.8, 0.2), "drop \(drop)")
    check("messes: messMade events", r3.count(.messMade) == 5)
}

func testCleaning() {
    // non-janitor staff: slow clean
    let r = Rig(day: 3)
    let w = r.w
    let sec = r.staff(.security)
    w.addMess(.trash, at: V2(29.5, 15.5), radius: 0.5)
    sec.pos = V3(29.5, 0, 15.5)
    r.run(2.0)
    check("clean: security still cleaning at 2.0 s", w.messes.contains { $0.kind == .trash })
    r.run(0.6)
    check("clean: security done after ~2.2 s", !w.messes.contains { $0.kind == .trash } && r.count(.messCleaned) == 1 && w.stats[3].messesCleaned == 1)
    check("clean: non-janitor leaves no wet floor", !w.messes.contains { $0.kind == .wet })

    // janitor: fast clean, mop animation, wet spot left behind, slippery spill never slips him
    let r2 = Rig(day: 3)
    let jan = r2.staff(.janitor)
    r2.w.addMess(.spill, at: V2(19.5, 15.5), radius: 0.5)
    jan.pos = V3(19.5, 0, 15.5)
    r2.run(0.4)
    check("clean: janitor mops (anim + ring)", jan.anim == .mop && jan.work > 0.3 && jan.mode == .normal)
    r2.run(0.7)
    let wet = r2.w.messes.first { $0.kind == .wet }
    check("clean: janitor clears the spill in ~0.8 s and leaves a wet spot", !r2.w.messes.contains { $0.kind == .spill } && wet != nil && near(wet?.radius ?? 0, 0.7, 0.01))
    check("clean: janitor stat", r2.w.stats[2].messesCleaned == 1 && jan.anim == .none)

    // mop swing: instant clean in a radius
    let r3 = Rig(day: 3)
    r3.w.addMess(.slime, at: V2(23.5, 15.5), radius: 0.5)
    r3.w.addMess(.poop, at: V2(24.5, 15.5), radius: 0.5)
    r3.w.addMess(.trash, at: V2(30.5, 15.5), radius: 0.5)
    let n = Chaos.cleanMesses(r3.sim, at: V2(24, 15.5), radius: 1.9, by: r3.staff(.janitor))
    check("cleanMesses: only the two in range", n == 2 && r3.w.messes.filter { !$0.dead }.count == 1)

    // dirty table: tips paid, trash in hands
    let r4 = Rig(day: 3)
    let j4 = r4.staff(.janitor)
    r4.w.tables[0].dirty = true
    r4.w.tables[0].tip = 3
    j4.pos = V3(xz: r4.level.center(r4.level.tables[0].seats[0]))
    let money = r4.w.money
    r4.run(1.0)
    check("table: cleaned", !r4.w.tables[0].dirty && r4.w.tables[0].tip == 0 && r4.count(.tableCleaned) == 1)
    check("table: trash in hands, tip paid, stat", j4.carryKind == .trash && j4.carryCount == 1 && r4.w.money == money + 3 && r4.w.stats[2].tablesCleaned == 1 && r4.w.stats[2].cashCollected == 3)
    // cook holding pizza can't clean a table
    let r5 = Rig(day: 3)
    let c5 = r5.staff(.cook)
    r5.w.tables[0].dirty = true
    c5.pos = V3(xz: r5.level.center(r5.level.tables[0].seats[0])); c5.setCarry(.pizza, 2)
    r5.run(1.5)
    check("table: hands full of pizza = no cleaning", r5.w.tables[0].dirty)
}

func testBin() {
    let r = Rig(day: 3)
    let w = r.w
    let jan = r.staff(.janitor)
    let bin = w.stations[r.level.bin]
    jan.pos = V3(xz: r.level.standPos(r.level.bin)); jan.setCarry(.trash, 8)
    r.run(1.6)
    check("bin: binFull announced once", r.count(.binFull) == 1 && r.popups.contains("BIN FULL"))
    check("bin: 8 deposits, then empty hands take the bag", r.count(.trashDump) == 8 && jan.carryKind == .trashBag && jan.carryCount == 1 && bin.count == 0)
    jan.pos = V3(xz: r.level.standPos(r.level.dumpster))
    let rep = w.rep
    r.run(0.2)
    check("dumpster: bag gone, rep +1", jan.carryCount == 0 && near(w.rep, rep + 1, 0.05) && r.count(.trashDump) == 9)

    // trash bin left full: overflow messes
    let r2 = Rig(day: 3)
    r2.w.stations[r2.level.bin].count = Tune.binCap
    r2.run(32)
    let trash = r2.w.messes.filter { $0.kind == .trash }.count
    check("bin: full for 20 s overflows every 10 s", trash == 2 && r2.count(.binFull) == 1, "trash messes \(trash)")
}
