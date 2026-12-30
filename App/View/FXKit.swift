import Foundation
import SceneKit
import UIKit

// Particle effects built in code: cached templates, short-lived emitters, a bill pool.

enum FXBurst: Int, CaseIterable {
    case stars, dust, bigDust, speed, splash, splat, poof, confetti, flames, sparkle, pearls
}

final class FXKit {
    let root = SCNNode()
    private var templates: [FXBurst: SCNParticleSystem] = [:]
    private var bills: [SCNNode] = []
    private var nextBill = 0
    private var lastBill: Float = 0
    /// 1 = full particle counts; lowered by WorldRenderer on slow devices.
    var quality: Float = 1
    /// Wall-clock expiry of every live one-shot burst (caps the number of emitters in the scene).
    private var liveUntil: [Double] = []
    private static let maxBursts = 18

    init() {
        root.name = "fx"
        let m = WK.mat(0x52C26A, emit: 0x1D5A2A)
        for _ in 0..<24 {
            let n = SCNNode(geometry: WK.boxGeo(0.26, 0.025, 0.16, 0.005, m))
            n.isHidden = true
            n.castsShadow = false
            root.addChildNode(n)
            bills.append(n)
        }
        for k in FXBurst.allCases { templates[k] = FXKit.makeBurst(k) }
    }

    // MARK: Images

    static func dotImage() -> UIImage {
        WK.image("fxDot", CGSize(width: 64, height: 64)) { cg in
            let cs = CGColorSpaceCreateDeviceRGB()
            let cols = [UIColor(white: 1, alpha: 1).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 1]) {
                cg.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
            }
        }
    }

    static func starImage() -> UIImage {
        WK.image("fxStar", CGSize(width: 64, height: 64)) { cg in
            let p = UIBezierPath()
            for i in 0..<10 {
                let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                let r: CGFloat = i % 2 == 0 ? 30 : 13
                let pt = CGPoint(x: 32 + cos(a) * r, y: 32 + sin(a) * r)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.close()
            UIColor.white.setFill(); p.fill()
        }
    }

    static func squareImage() -> UIImage {
        WK.image("fxSquare", CGSize(width: 32, height: 32)) { cg in
            UIColor.white.setFill()
            cg.fill(CGRect(x: 4, y: 8, width: 24, height: 16))
        }
    }

    // MARK: Builders

    private static func fade(_ p: SCNParticleSystem, size: [Double]? = nil) {
        let a = CAKeyframeAnimation()
        a.values = [0.0, 1.0, 1.0, 0.0]
        a.keyTimes = [0.0, 0.1, 0.55, 1.0]
        a.duration = 1.0
        var ctrl: [SCNParticleSystem.ParticleProperty: SCNParticlePropertyController] = [.opacity: SCNParticlePropertyController(animation: a)]
        if let sz = size {
            let b = CAKeyframeAnimation()
            b.values = sz
            b.keyTimes = sz.count == 3 ? [0.0, 0.4, 1.0] : [0.0, 1.0]
            b.duration = 1.0
            ctrl[.size] = SCNParticlePropertyController(animation: b)
        }
        p.propertyControllers = ctrl
    }

    private static func base(_ img: UIImage, life: CGFloat, size: CGFloat, vel: CGFloat, spread: CGFloat, color: UIColor, grav: Float, additive: Bool) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.particleImage = img
        p.particleLifeSpan = life
        p.particleLifeSpanVariation = life * 0.3
        p.particleSize = size
        p.particleSizeVariation = size * 0.4
        p.particleVelocity = vel
        p.particleVelocityVariation = vel * 0.5
        p.emittingDirection = SCNVector3(0, 1, 0)
        p.spreadingAngle = spread
        p.particleColor = color
        p.acceleration = SCNVector3(0, grav, 0)
        p.blendMode = additive ? .additive : .alpha
        p.isLocal = false
        p.isLightingEnabled = false
        p.writesToDepthBuffer = false
        return p
    }

    private static func makeBurst(_ k: FXBurst) -> SCNParticleSystem {
        let dot = dotImage(), star = starImage(), sq = squareImage()
        let p: SCNParticleSystem
        var count: CGFloat = 12
        switch k {
        case .stars:
            p = base(star, life: 0.7, size: 0.38, vel: 4.2, spread: 180, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1), grav: -7, additive: false)
            count = 9; fade(p, size: [0.4, 1.0, 0.6])
        case .dust:
            p = base(dot, life: 0.6, size: 0.55, vel: 1.6, spread: 100, color: UIColor(red: 0.9, green: 0.85, blue: 0.78, alpha: 0.85), grav: 0.5, additive: false)
            count = 8; fade(p, size: [0.5, 1.0, 1.7])
        case .bigDust:
            p = base(dot, life: 0.9, size: 1.0, vel: 2.6, spread: 120, color: UIColor(red: 0.88, green: 0.83, blue: 0.75, alpha: 0.9), grav: 0.5, additive: false)
            count = 22; fade(p, size: [0.5, 1.0, 1.9])
        case .speed:
            p = base(dot, life: 0.35, size: 0.3, vel: 3.2, spread: 140, color: UIColor(white: 1, alpha: 0.9), grav: 0, additive: false)
            count = 7; fade(p, size: [1.0, 0.5])
        case .splash:
            p = base(dot, life: 0.6, size: 0.2, vel: 4.2, spread: 60, color: UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 0.95), grav: -10, additive: false)
            count = 16; fade(p)
        case .splat:
            p = base(dot, life: 0.65, size: 0.26, vel: 4.4, spread: 150, color: UIColor(red: 0.9, green: 0.25, blue: 0.12, alpha: 1), grav: -10, additive: false)
            p.particleColorVariation = SCNVector4(0.06, 0.1, 0.2, 0)
            count = 18; fade(p)
        case .poof:
            p = base(dot, life: 0.7, size: 0.7, vel: 1.8, spread: 180, color: UIColor(red: 0.4, green: 0.9, blue: 0.3, alpha: 0.9), grav: 0.4, additive: false)
            count = 14; fade(p, size: [0.5, 1.0, 1.6])
        case .confetti:
            p = base(sq, life: 1.5, size: 0.2, vel: 6.5, spread: 120, color: UIColor(red: 1, green: 0.4, blue: 0.4, alpha: 1), grav: -6, additive: false)
            p.particleColorVariation = SCNVector4(1, 0.2, 0.2, 0)
            p.particleAngularVelocity = 8
            p.particleAngularVelocityVariation = 6
            count = 46; fade(p)
        case .flames:
            p = base(dot, life: 0.55, size: 0.6, vel: 4.5, spread: 140, color: UIColor(red: 1, green: 0.55, blue: 0.12, alpha: 0.95), grav: 2, additive: true)
            count = 32; fade(p, size: [0.5, 1.0, 0.2])
        case .sparkle:
            p = base(star, life: 0.7, size: 0.24, vel: 1.6, spread: 180, color: UIColor(red: 1, green: 0.95, blue: 0.5, alpha: 1), grav: -1.5, additive: true)
            count = 10; fade(p, size: [0.4, 1.0, 0.3])
        case .pearls:
            p = base(dot, life: 0.7, size: 0.16, vel: 3.2, spread: 55, color: UIColor(red: 0.2, green: 0.11, blue: 0.08, alpha: 1), grav: -9, additive: false)
            count = 12; fade(p)
        }
        p.loops = false
        p.emissionDuration = 0.08
        p.idleDuration = 0
        p.birthRate = count / 0.08
        return p
    }

    /// Continuous smoke (birthRate is adjusted by the owner).
    func smoke() -> SCNParticleSystem {
        let p = FXKit.base(FXKit.dotImage(), life: 1.3, size: 0.22, vel: 0.8, spread: 18, color: UIColor(red: 0.4, green: 0.4, blue: 0.42, alpha: 0.5), grav: 0.4, additive: false)
        FXKit.fade(p, size: [0.5, 1.0, 1.8])
        p.birthRate = 10
        return p
    }

    /// Continuous flames. size 1 = a floor cell fire.
    func flames(size: Float) -> SCNParticleSystem {
        let s = CGFloat(size)
        let p = FXKit.base(FXKit.dotImage(), life: 0.6, size: 0.55 * s, vel: 1.5 * s, spread: 22, color: UIColor(red: 1, green: 0.5, blue: 0.1, alpha: 0.95), grav: 1.5, additive: true)
        p.particleColorVariation = SCNVector4(0.08, 0.1, 0.25, 0)
        FXKit.fade(p, size: [0.8, 1.0, 0.15])
        let sh = SCNSphere(radius: 0.18 * s)
        p.emitterShape = sh
        p.birthRate = 70
        return p
    }

    /// Continuous glitter (cash piles).
    func sparkle() -> SCNParticleSystem {
        let p = FXKit.base(FXKit.starImage(), life: 0.9, size: 0.14, vel: 0.35, spread: 180, color: UIColor(red: 1, green: 0.95, blue: 0.5, alpha: 1), grav: 0.2, additive: true)
        FXKit.fade(p, size: [0.3, 1.0, 0.2])
        p.emitterShape = SCNBox(width: 0.5, height: 0.1, length: 0.3, chamferRadius: 0)
        p.birthRate = 5
        return p
    }

    // MARK: One-shots

    func burst(_ k: FXBurst, at pos: V3) {
        guard let t = templates[k] else { return }
        let nowT = ProcessInfo.processInfo.systemUptime
        if !liveUntil.isEmpty { liveUntil.removeAll(where: { $0 <= nowT }) }
        if liveUntil.count >= FXKit.maxBursts { return }
        if quality < 0.99 && (k == .dust || k == .speed) && liveUntil.count >= 6 { return }
        guard let p = t.copy() as? SCNParticleSystem else { return }
        if quality < 0.99 { p.birthRate *= CGFloat(max(0.25, quality)) }
        let n = SCNNode()
        n.position = SCNVector3(pos.x, pos.y, pos.z)
        n.addParticleSystem(p)
        root.addChildNode(n)
        let life = Double(p.particleLifeSpan * 1.4 + p.emissionDuration) + 0.2
        liveUntil.append(nowT + life)
        n.runAction(SCNAction.sequence([SCNAction.wait(duration: life), SCNAction.removeFromParentNode()]))
    }

    /// A green bill hops up and flies to `target` (world).
    func flyBill(from: V3, to target: V3, now: Float) {
        if now - lastBill < 0.09 { return }
        lastBill = now
        let n = bills[nextBill]
        nextBill = (nextBill + 1) % bills.count
        n.removeAllActions()
        n.isHidden = false
        n.position = SCNVector3(from.x, from.y + 0.3, from.z)
        n.eulerAngles = SCNVector3(0, Float.random(in: 0..<6.28), 0)
        n.scale = SCNVector3(1, 1, 1)
        let up = SCNAction.move(to: SCNVector3(from.x + Float.random(in: -0.4...0.4), from.y + 1.2, from.z + Float.random(in: -0.4...0.4)), duration: 0.18)
        up.timingMode = .easeOut
        let fly = SCNAction.move(to: SCNVector3(target.x, target.y + 1.0, target.z), duration: 0.32)
        fly.timingMode = .easeIn
        let spin = SCNAction.rotateBy(x: 6, y: 6, z: 0, duration: 0.5)
        let shrink = SCNAction.scale(to: 0.3, duration: 0.5)
        n.runAction(SCNAction.group([SCNAction.sequence([up, fly]), spin, shrink])) { [weak n] in n?.isHidden = true }
    }
}
