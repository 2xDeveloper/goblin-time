import Foundation
import SpriteKit
import UIKit

// The 2D layer on top of the 3D view: popups, speech bubbles, banners, name tags.
// Everything is a sprite whose art is drawn once by WorldArt (chunky outlined game text, pill name tags with a role
// badge, bubbles with a tail) and cached as textures; per frame we only move/scale/fade sprites.

struct OverlayTag {
    var key: Int                // entity id
    var name: String
    var sub: String?            // small second line ("TRAINEE")
    var color: UInt32
    var icon: ArtIcon
    var kind: WorldArt.TagKind
    var anchor: V3              // world point above the head
    var local: Bool
    var dist: Float             // meters from the local player (shrink/fade far tags)
}

final class WorldOverlay {
    let scene: SKScene
    private final class Popup {
        let node = SKSpriteNode()
        var world: V3
        var age: Float = 0
        var life: Float
        var rise: Float
        var huge: Bool
        init(world: V3, life: Float, rise: Float, huge: Bool) { self.world = world; self.life = life; self.rise = rise; self.huge = huge }
    }
    private final class Bubble {
        let node = SKSpriteNode()
        let id: EntityID
        var age: Float = 0
        init(id: EntityID) { self.id = id }
    }
    private final class Tag {
        let node = SKSpriteNode()
        var name = ""
        var sub: String?
        var color: UInt32 = 0
        var kind: WorldArt.TagKind = .player
        var stamp = 0
        var alpha: Float = 0
    }
    private var popups: [Popup] = []
    private var bubbles: [Bubble] = []
    private var tags: [Int: Tag] = [:]
    private var dropBuf: [Int] = []
    private var stamp = 0
    private let bannerNode = SKSpriteNode()
    private var bannerAge: Float = 99
    private var bannerLife: Float = 0
    private var bannerFit: Float = 1
    private var size = CGSize(width: 390, height: 844)
    private var textures: [String: SKTexture] = [:]

    init() {
        scene = SKScene(size: CGSize(width: 390, height: 844))
        scene.scaleMode = .resizeFill
        scene.backgroundColor = .clear
        bannerNode.zPosition = 1000
        bannerNode.isHidden = true
        scene.addChild(bannerNode)
        dropBuf.reserveCapacity(8)
    }

    private func texture(_ key: String, _ make: () -> UIImage) -> (SKTexture, CGSize) {
        if let t = textures[key] { return (t, t.size()) }
        let img = make()
        let t = SKTexture(image: img)
        t.filteringMode = .linear
        if textures.count > 160 { textures.removeAll(keepingCapacity: true) }
        textures[key] = t
        return (t, img.size)
    }

    // MARK: Spawners

    func popup(text: String, style: PopupStyle, at world: V3) {
        if text.isEmpty { return }
        var life: Float = 1.15, rise: Float = 70, huge = false
        switch style {
        case .huge: life = 1.7; rise = 50; huge = true
        case .aura: life = 1.5; rise = 60
        default: break
        }
        let p = Popup(world: world, life: life, rise: rise, huge: huge)
        let (t, sz) = texture("p\(style.rawValue)|\(text)") { WorldArt.popup(text, style) }
        p.node.texture = t
        p.node.size = sz
        p.node.zPosition = 500
        p.node.isHidden = true
        scene.addChild(p.node)
        popups.append(p)
        if popups.count > 24 { let o = popups.removeFirst(); o.node.removeFromParent() }
    }

    func bubble(id: EntityID, text: String) {
        if text.isEmpty { return }
        for (i, b) in bubbles.enumerated() where b.id == id { b.node.removeFromParent(); bubbles.remove(at: i); break }
        let b = Bubble(id: id)
        let (t, sz) = texture("b|\(text)") { WorldArt.bubble(text) }
        b.node.texture = t
        b.node.size = sz
        b.node.anchorPoint = CGPoint(x: 0.5, y: 6 / max(sz.height, 1))      // tail tip (art margin is 6 pt)
        b.node.zPosition = 600
        b.node.isHidden = true
        scene.addChild(b.node)
        bubbles.append(b)
        if bubbles.count > 8 { let o = bubbles.removeFirst(); o.node.removeFromParent() }
    }

    func banner(text: String, seconds: Float) {
        let goblin = text.uppercased().contains("GOBLIN")
        let wrap = max(200, size.width * 0.86)
        let (t, sz) = texture("n\(goblin)|\(Int(wrap))|\(text)") { WorldArt.banner(text, goblin: goblin, wrap: wrap) }
        bannerNode.texture = t
        bannerNode.size = sz
        bannerNode.setScale(1)
        bannerFit = min(1, Float(size.width * 0.94) / max(1, Float(sz.width)))
        bannerAge = 0
        bannerLife = max(1.2, seconds)
        bannerNode.isHidden = false
    }

    // MARK: Per frame

    func update(dt: Float, viewSize: CGSize, project: (V3) -> CGPoint?, anchor: (EntityID) -> V3?, tags list: [OverlayTag]) {
        if viewSize.width > 1 && viewSize != size { size = viewSize; scene.size = viewSize }
        let h = size.height
        stamp &+= 1

        var i = 0
        while i < popups.count {
            let p = popups[i]
            p.age += dt
            if p.age >= p.life { p.node.removeFromParent(); popups.remove(at: i); continue }
            if let sp = project(p.world) {
                let t = p.age / p.life
                let r = 1 - (1 - t) * (1 - t)
                p.node.position = CGPoint(x: sp.x, y: h - sp.y + CGFloat(r * p.rise))
                p.node.isHidden = false
                var s: Float = p.age < 0.14 ? 0.45 + p.age / 0.14 * 0.8 : (p.age < 0.28 ? 1.25 - (p.age - 0.14) / 0.14 * 0.25 : 1)
                if p.huge { s *= 1 + 0.08 * sin(p.age * 14) }
                p.node.setScale(CGFloat(s))
                p.node.zRotation = CGFloat(p.huge ? 0.04 * sin(p.age * 9) : 0)
                p.node.alpha = CGFloat(t > 0.68 ? max(0, 1 - (t - 0.68) / 0.32) : 1)
            } else { p.node.isHidden = true }
            i += 1
        }

        i = 0
        while i < bubbles.count {
            let b = bubbles[i]
            b.age += dt
            guard b.age < 2.6, let a = anchor(b.id), let sp = project(a) else { b.node.removeFromParent(); bubbles.remove(at: i); continue }
            b.node.position = CGPoint(x: sp.x, y: h - sp.y + 10)
            b.node.isHidden = false
            b.node.alpha = CGFloat(b.age > 2.2 ? max(0, 1 - (b.age - 2.2) / 0.4) : 1)
            let s: Float = b.age < 0.16 ? 0.5 + b.age / 0.16 * 0.62 : (b.age < 0.3 ? 1.12 - (b.age - 0.16) / 0.14 * 0.12 : 1)
            b.node.setScale(CGFloat(s))
            i += 1
        }

        // banner: overshoot pop in, gentle float, fade out
        if bannerAge < bannerLife {
            bannerAge += dt
            bannerNode.position = CGPoint(x: size.width / 2, y: size.height * 0.64 + CGFloat(3 * sin(bannerAge * 2.4)))
            let t = min(1, bannerAge / 0.4)
            let c1: Float = 1.70158, c3 = c1 + 1
            let pop = 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
            bannerNode.setScale(CGFloat(max(0.01, pop * bannerFit)))
            let rem = bannerLife - bannerAge
            bannerNode.alpha = CGFloat(rem < 0.4 ? max(0, rem / 0.4) : 1)
            if bannerAge >= bannerLife { bannerNode.isHidden = true }
        } else if !bannerNode.isHidden { bannerNode.isHidden = true }

        // name tags
        let w = size.width
        for t in list {
            let tag: Tag
            if let g = tags[t.key] { tag = g } else {
                tag = Tag()
                tag.node.anchorPoint = CGPoint(x: 0.5, y: 0.1)
                tag.node.alpha = 0
                scene.addChild(tag.node)
                tags[t.key] = tag
            }
            if tag.name != t.name || tag.sub != t.sub || tag.color != t.color || tag.kind != t.kind || tag.node.texture == nil {
                tag.name = t.name; tag.sub = t.sub; tag.color = t.color; tag.kind = t.kind
                let img = WorldArt.tag(name: t.name, sub: t.sub, color: t.color, icon: t.icon, kind: t.kind)
                let tex = SKTexture(image: img)
                tag.node.texture = tex
                tag.node.size = img.size
                tag.node.anchorPoint = CGPoint(x: 0.5, y: 5 / max(img.size.height, 1))
            }
            tag.stamp = stamp
            guard let sp = project(t.anchor), sp.x > -80, sp.x < w + 80, sp.y > -60, sp.y < h + 60 else {
                tag.node.isHidden = true
                continue
            }
            // far tags shrink and fade so a busy shop doesn't turn into a wall of labels
            let far = max(0, t.dist - 5)
            let targetA: Float = t.local ? 1 : max(0.38, 1 - max(0, t.dist - 11) / 9)
            tag.alpha += (targetA - tag.alpha) * min(1, dt * 8)
            let s: Float = t.local ? 1.08 : max(0.74, 1 - far * 0.026)
            tag.node.isHidden = false
            tag.node.position = CGPoint(x: sp.x, y: h - sp.y)
            tag.node.setScale(CGFloat(s))
            tag.node.alpha = CGFloat(tag.alpha)
            tag.node.zPosition = 400 + (t.local ? 60 : CGFloat(min(50, max(0, sp.y / 20))))
        }
        dropBuf.removeAll(keepingCapacity: true)
        for (k, tag) in tags where tag.stamp != stamp {
            tag.node.isHidden = true
            if stamp &- tag.stamp > 90 { dropBuf.append(k) }
        }
        for k in dropBuf { tags[k]?.node.removeFromParent(); tags[k] = nil }
    }
}
