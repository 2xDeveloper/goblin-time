import Foundation
import SceneKit
import UIKit

// Goofy procedural people (soft gummy bodies, googly eyes) built from
// primitives with procedural animation. Staff wear the same uniform; customers get random clothes.
// Rig + props: CharacterRig.swift. Effects: CharacterFx.swift. Pose solver: CharacterPose.swift.

/// Indices into the pose arrays.
enum CJ {
    static let bodyY = 0, bodyZ = 1, pitch = 2, roll = 3, twist = 4
    static let hPitch = 5, hRoll = 6, hYaw = 7
    static let aL = 8, aR = 12            // fwd, out, elbowFwd, elbowOut
    static let legL = 16, legR = 18       // fwd, out
    static let mouth = 20, lid = 21, brow = 22, frown = 23, red = 24
    static let wmL = 25, wmR = 26, tumble = 27
    static let count = 28
    static let rate: [Float] = [
        18, 20, 14, 16, 18,  18, 18, 18,
        24, 24, 26, 26,  24, 24, 26, 26,
        24, 22, 24, 22,
        26, 30, 14, 12, 6,
        10, 10, 10,
    ]
}

final class CharacterNode: SCNNode {
    /// Where WorldRenderer attaches carried stacks (in front of the chest, between the hands).
    let carryAnchor: SCNNode
    /// Shoe tier (0...5) from the moveSpeed upgrade; WorldActors sets it every frame for staff. See `Shoes`.
    var shoeLevel = 0
    /// Height of the top of the head above the feet (for bubbles and markers).
    private(set) var headTop: Float = 2.0

    let rig: CharRig
    var fx: CharFx?
    // pose state
    var cur = [Float](repeating: 0, count: CJ.count)
    var tgt = [Float](repeating: 0, count: CJ.count)
    var walkPhase: Float = 0
    var wmPhase: Float = 0
    var tumblePhase: Float = 0
    var yawCur: Float = 0
    var firstFrame = true
    var slotIndex = 0
    var trailNode: SCNNode?
    var shoeSpin: Float = 0
    var skPhase: Float = 0
    var phaseOff: Float
    // action one-shots
    var lastSeq: UInt8 = 0
    var actionKind: ActionKind = .none
    var actionT: Float = 99
    // mode tracking
    var lastMode: PhysMode = .normal
    var modeT: Float = 0
    var landKicked = false
    // squash/stretch + bobble springs
    var sq: Float = 0, sqV: Float = 0
    var hbP: Float = 0, hbPV: Float = 0, hbR: Float = 0, hbRV: Float = 0
    var lastPos = V3.zero, lastVel = V2.zero, lastBodyY: Float = 0
    var lastYawCur: Float = 0
    // eyes
    var pup: [SIMD2<Float>] = [SIMD2(0, -0.3), SIMD2(0, -0.3)]
    var pupV: [SIMD2<Float>] = [.zero, .zero]
    var blinkT: Float = 2
    var blinkPhase: Float = 99
    var redCur: Float = 0
    var rngState: UInt32
    var showSlice = false
    var tearsOn = false
    var toolOut = false
    /// Ragdoll hook: wobble springs, hit reactions and the floppy ragdoll (CharacterPhys.swift).
    let phys = CharPhys()

    /// kind/sub as in CharSnap. look: staff = the player's look; NPCs: CharacterLook.npc(seed:type:).
    /// slot >= 0 for staff (ring color = Palette.playerColors[slot]).
    /// Debug (chars harness): `-harnessManager` turns the goblin lane into a manager, `-harnessHired N` makes staff slot N a hire.
    static let debugManager = DebugFlags.has("-harnessManager")
    static let debugHiredSlot = Int(DebugFlags.value("-harnessHired") ?? "") ?? -99

    init(kind: CharKind, sub: UInt8, look: CharacterLook, slot slotIn: Int) {
        var slot = slotIn
        var kind = kind
        if kind == .goblin && CharacterNode.debugManager { kind = .manager }   // chars harness: the goblin lane becomes the manager
        if kind == .staff && slot == CharacterNode.debugHiredSlot { slot = -1 }   // chars harness: one staff lane becomes a hire
        let r = CharRig(kind: kind, sub: sub, look: look, slot: slot)
        rig = r
        carryAnchor = r.carryAnchor
        phaseOff = Float(hash32(UInt32(truncatingIfNeeded: slot + 3) &+ UInt32(look.skin) &* 7 &+ UInt32(look.hair) &* 31) % 628) / 100
        rngState = hash32(UInt32(truncatingIfNeeded: slot + 11) &+ UInt32(look.eyes) &* 131 &+ UInt32(look.hair) &* 17) | 1
        super.init()
        slotIndex = slot
        addChildNode(r.root)
        headTop = r.headTop
        fx = CharFx(rig: r, root: self)
        blinkT = 1 + Float(rngState % 300) / 100
        name = "char"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func rnd() -> Float {
        rngState = rngState &* 1664525 &+ 1013904223
        return Float((rngState >> 8) & 0xFFFF) / 65535
    }

    /// Pose + animate from the latest state. `time` = seconds since start (for idle wobble), `dt` frame time.
    func apply(_ s: CharSnap, dt dtIn: Float, time: Float) {
        isHidden = s.flags.contains(.hidden)
        if isHidden { return }
        let dt = max(0.001, min(dtIn, 0.1))
        position = SCNVector3(s.pos.x, s.pos.y, s.pos.z)
        if firstFrame {
            yawCur = s.yaw; lastSeq = s.actionSeq; lastMode = s.mode; lastPos = s.pos
            lastYawCur = yawCur
        }
        yawCur = angleLerp(yawCur, s.yaw, 1 - exp(-24 * dt))
        eulerAngles.y = yawCur

        // one-shot actions
        if s.actionSeq != lastSeq {
            lastSeq = s.actionSeq
            if s.action != .none { actionKind = s.action; actionT = 0 }
        }
        actionT += dt
        // mode changes
        if s.mode != lastMode {
            if s.mode == .knocked || s.mode == .slipping { sq = 0.18; sqV = 0; landKicked = false }
            if lastMode == .flying { sqV = -7 }
            if s.mode == .knocked || s.mode == .flying || s.mode == .held {
                for i in 0..<2 { pupV[i] += SIMD2(rnd() - 0.5, rnd() - 0.5) * 40 }
            }
            lastMode = s.mode
            modeT = 0
        }
        modeT += dt

        let wantShoes = effectiveShoeLevel()
        if wantShoes != rig.shoeBuilt { rig.buildShoes(level: wantShoes) }
        solve(s, dt: dt, time: time)

        // smooth
        for i in 0..<CJ.count {
            let k = 1 - exp(-CJ.rate[i] * dt)
            if firstFrame { cur[i] = tgt[i] } else { cur[i] += (tgt[i] - cur[i]) * k }
        }
        if s.mode == .knocked && modeT < 0.35 {
            // fast fall: pitch snaps harder
            cur[CJ.pitch] += (tgt[CJ.pitch] - cur[CJ.pitch]) * (1 - exp(-26 * dt))
        }
        firstFrame = false
        physPre(s, dt: dt, time: time)    // Ragdoll hook: wobble offsets into cur (CharacterWobble.swift)
        pose(s, dt: dt, time: time)
        physPost(s, dt: dt, time: time)   // Ragdoll hook: undo offsets, ragdoll overrides the rig (CharacterPhys.swift)
    }
}
