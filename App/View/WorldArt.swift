import Foundation
import SceneKit
import UIKit

// Game-style 2D art drawn once with CoreGraphics and cached: vector icons (chef hat, $, mop,
// shield, flame, pizza slice...), name-tag pills, chunky outlined popup text, speech bubbles, banners, order bubbles
// and the rubber floor mats that mark station spots. No emoji-as-UI, no flat web-looking labels.

enum ArtIcon: Int {
    case chef = 0, cash, mop, shield, star, flame, slice, dough, box, car, cup, trash, bell, clipboard, up, tie
}

enum WorldArt {
    private static let lock = NSLock()
    private static var cache: [String: UIImage] = [:]

    static func cached(_ key: String, _ make: () -> UIImage) -> UIImage {
        lock.lock()
        if let i = cache[key] { lock.unlock(); return i }
        lock.unlock()
        let i = make()
        lock.lock()
        if cache.count > 400 { cache.removeAll(keepingCapacity: true) }
        cache[key] = i
        lock.unlock()
        return i
    }

    static func render(_ size: CGSize, scale: CGFloat = 3, _ draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = scale
        f.opaque = false
        return UIGraphicsImageRenderer(size: size, format: f).image { ctx in draw(ctx.cgContext) }
    }

    static func font(_ s: CGFloat, _ w: UIFont.Weight = .heavy) -> UIFont { WK.roundedFont(s, w) }

    static func lighten(_ hex: UInt32, _ k: CGFloat) -> UIColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        return UIColor(red: r + (1 - r) * k, green: g + (1 - g) * k, blue: b + (1 - b) * k, alpha: 1)
    }
    static func darken(_ hex: UInt32, _ k: CGFloat) -> UIColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        return UIColor(red: r * (1 - k), green: g * (1 - k), blue: b * (1 - k), alpha: 1)
    }
    static func luminance(_ hex: UInt32) -> CGFloat {
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    static func vGradient(_ cg: CGContext, _ rect: CGRect, _ top: UIColor, _ bottom: UIColor) {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let g = CGGradient(colorsSpace: cs, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) else { return }
        cg.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
    }

    // MARK: Icons (drawn in a unit box mapped onto `r`, y down)

    static func drawIcon(_ ic: ArtIcon, in r: CGRect, color: UIColor, detail: UIColor? = nil) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: r.minX + x * r.width, y: r.minY + y * r.height, width: w * r.width, height: h * r.height) }
        func circle(_ x: CGFloat, _ y: CGFloat, _ rad: CGFloat) -> UIBezierPath {
            UIBezierPath(ovalIn: CGRect(x: r.minX + (x - rad) * r.width, y: r.minY + (y - rad) * r.height, width: rad * 2 * r.width, height: rad * 2 * r.height))
        }
        let det = detail ?? UIColor(white: 0, alpha: 0.25)
        color.setFill(); color.setStroke()
        switch ic {
        case .chef:
            circle(0.3, 0.42, 0.17).fill(); circle(0.5, 0.31, 0.21).fill(); circle(0.7, 0.42, 0.17).fill()
            UIBezierPath(roundedRect: rr(0.28, 0.44, 0.44, 0.36), cornerRadius: r.width * 0.06).fill()
            det.setFill(); UIBezierPath(rect: rr(0.28, 0.64, 0.44, 0.05)).fill()
        case .cash:
            let s = "$" as NSString
            let a: [NSAttributedString.Key: Any] = [.font: font(r.height * 0.86, .black), .foregroundColor: color]
            let sz = s.size(withAttributes: a)
            s.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: a)
        case .mop:
            let stick = UIBezierPath(); stick.move(to: p(0.74, 0.1)); stick.addLine(to: p(0.44, 0.6))
            stick.lineWidth = r.width * 0.11; stick.lineCapStyle = .round; stick.stroke()
            let head = UIBezierPath(); head.move(to: p(0.26, 0.6)); head.addLine(to: p(0.62, 0.6)); head.addLine(to: p(0.74, 0.9))
            head.addLine(to: p(0.12, 0.9)); head.close(); head.fill()
            det.setFill(); UIBezierPath(rect: rr(0.22, 0.6, 0.44, 0.07)).fill()
        case .shield:
            let s = UIBezierPath(); s.move(to: p(0.5, 0.1)); s.addLine(to: p(0.84, 0.22))
            s.addCurve(to: p(0.5, 0.92), controlPoint1: p(0.84, 0.56), controlPoint2: p(0.72, 0.8))
            s.addCurve(to: p(0.16, 0.22), controlPoint1: p(0.28, 0.8), controlPoint2: p(0.16, 0.56)); s.close(); s.fill()
            det.setFill()
            star(center: p(0.5, 0.48), outer: r.width * 0.17, inner: r.width * 0.075).fill()
        case .star:
            star(center: p(0.5, 0.53), outer: r.width * 0.44, inner: r.width * 0.19).fill()
        case .flame:
            let f = UIBezierPath(); f.move(to: p(0.5, 0.08))
            f.addCurve(to: p(0.8, 0.6), controlPoint1: p(0.6, 0.3), controlPoint2: p(0.84, 0.42))
            f.addCurve(to: p(0.5, 0.92), controlPoint1: p(0.78, 0.8), controlPoint2: p(0.64, 0.92))
            f.addCurve(to: p(0.2, 0.6), controlPoint1: p(0.36, 0.92), controlPoint2: p(0.22, 0.8))
            f.addCurve(to: p(0.5, 0.08), controlPoint1: p(0.18, 0.42), controlPoint2: p(0.42, 0.3)); f.close(); f.fill()
            det.setFill()
            let i = UIBezierPath(); i.move(to: p(0.5, 0.5))
            i.addCurve(to: p(0.5, 0.86), controlPoint1: p(0.66, 0.66), controlPoint2: p(0.64, 0.86))
            i.addCurve(to: p(0.5, 0.5), controlPoint1: p(0.36, 0.86), controlPoint2: p(0.34, 0.66)); i.close(); i.fill()
        case .slice:
            let t = UIBezierPath(); t.move(to: p(0.16, 0.3)); t.addLine(to: p(0.84, 0.3)); t.addLine(to: p(0.5, 0.92)); t.close(); t.fill()
            UIBezierPath(roundedRect: rr(0.12, 0.14, 0.76, 0.2), cornerRadius: r.width * 0.09).fill()
            det.setFill()
            circle(0.42, 0.46, 0.07).fill(); circle(0.6, 0.5, 0.06).fill(); circle(0.5, 0.68, 0.06).fill()
        case .dough:
            UIBezierPath(ovalIn: rr(0.14, 0.34, 0.72, 0.5)).fill()
            det.setFill(); UIBezierPath(ovalIn: rr(0.3, 0.42, 0.24, 0.12)).fill()
        case .box:
            UIBezierPath(roundedRect: rr(0.14, 0.26, 0.72, 0.56), cornerRadius: r.width * 0.06).fill()
            det.setFill(); UIBezierPath(rect: rr(0.14, 0.42, 0.72, 0.06)).fill()
            UIBezierPath(rect: rr(0.44, 0.26, 0.12, 0.16)).fill()
        case .car:
            UIBezierPath(roundedRect: rr(0.1, 0.44, 0.8, 0.28), cornerRadius: r.width * 0.08).fill()
            let cab = UIBezierPath(); cab.move(to: p(0.28, 0.46)); cab.addLine(to: p(0.36, 0.26)); cab.addLine(to: p(0.66, 0.26))
            cab.addLine(to: p(0.76, 0.46)); cab.close(); cab.fill()
            circle(0.3, 0.74, 0.1).fill(); circle(0.7, 0.74, 0.1).fill()
            det.setFill(); UIBezierPath(rect: rr(0.4, 0.3, 0.2, 0.12)).fill()
        case .cup:
            let c = UIBezierPath(); c.move(to: p(0.27, 0.34)); c.addLine(to: p(0.73, 0.34)); c.addLine(to: p(0.66, 0.92))
            c.addLine(to: p(0.34, 0.92)); c.close(); c.fill()
            UIBezierPath(roundedRect: rr(0.22, 0.26, 0.56, 0.1), cornerRadius: r.width * 0.05).fill()
            let s = UIBezierPath(); s.move(to: p(0.55, 0.28)); s.addLine(to: p(0.64, 0.06))
            s.lineWidth = r.width * 0.08; s.lineCapStyle = .round; s.stroke()
            det.setFill(); circle(0.42, 0.8, 0.05).fill(); circle(0.56, 0.82, 0.05).fill(); circle(0.5, 0.72, 0.05).fill()
        case .trash:
            UIBezierPath(roundedRect: rr(0.18, 0.2, 0.64, 0.1), cornerRadius: r.width * 0.04).fill()
            UIBezierPath(roundedRect: rr(0.4, 0.1, 0.2, 0.12), cornerRadius: r.width * 0.04).fill()
            let b = UIBezierPath(); b.move(to: p(0.24, 0.34)); b.addLine(to: p(0.76, 0.34)); b.addLine(to: p(0.7, 0.9)); b.addLine(to: p(0.3, 0.9)); b.close(); b.fill()
            det.setFill()
            for x in [0.38, 0.5, 0.62] as [CGFloat] { UIBezierPath(roundedRect: rr(x - 0.025, 0.42, 0.05, 0.38), cornerRadius: 1).fill() }
        case .bell:
            UIBezierPath(roundedRect: rr(0.12, 0.74, 0.76, 0.12), cornerRadius: r.width * 0.04).fill()
            let d = UIBezierPath(); d.move(to: p(0.2, 0.72))
            d.addCurve(to: p(0.8, 0.72), controlPoint1: p(0.2, 0.26), controlPoint2: p(0.8, 0.26)); d.close(); d.fill()
            circle(0.5, 0.26, 0.07).fill()
            det.setFill(); UIBezierPath(ovalIn: rr(0.32, 0.46, 0.1, 0.16)).fill()
        case .clipboard:
            UIBezierPath(roundedRect: rr(0.2, 0.16, 0.6, 0.76), cornerRadius: r.width * 0.07).fill()
            det.setFill()
            UIBezierPath(roundedRect: rr(0.36, 0.1, 0.28, 0.12), cornerRadius: r.width * 0.04).fill()
            for y in [0.38, 0.52, 0.66] as [CGFloat] { UIBezierPath(roundedRect: rr(0.3, y, 0.4, 0.06), cornerRadius: 1).fill() }
        case .up:
            let a = UIBezierPath(); a.move(to: p(0.5, 0.1)); a.addLine(to: p(0.86, 0.5)); a.addLine(to: p(0.64, 0.5))
            a.addLine(to: p(0.64, 0.9)); a.addLine(to: p(0.36, 0.9)); a.addLine(to: p(0.36, 0.5)); a.addLine(to: p(0.14, 0.5)); a.close(); a.fill()
        case .tie:
            let k = UIBezierPath(); k.move(to: p(0.38, 0.1)); k.addLine(to: p(0.62, 0.1)); k.addLine(to: p(0.56, 0.26)); k.addLine(to: p(0.44, 0.26)); k.close(); k.fill()
            let t = UIBezierPath(); t.move(to: p(0.44, 0.28)); t.addLine(to: p(0.56, 0.28)); t.addLine(to: p(0.68, 0.78)); t.addLine(to: p(0.5, 0.92))
            t.addLine(to: p(0.32, 0.78)); t.close(); t.fill()
        }
    }

    static func star(center c: CGPoint, outer: CGFloat, inner: CGFloat) -> UIBezierPath {
        let s = UIBezierPath()
        for i in 0..<10 {
            let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
            let rad = i % 2 == 0 ? outer : inner
            let pt = CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad)
            if i == 0 { s.move(to: pt) } else { s.addLine(to: pt) }
        }
        s.close()
        return s
    }

    static func roleIcon(_ role: Int) -> ArtIcon {
        switch role {
        case 0: return .chef
        case 1: return .cash
        case 2: return .mop
        case 3: return .shield
        default: return .star
        }
    }

    // MARK: Name tags

    enum TagKind: Int { case player = 0, hire, manager }

    /// Pill name tag: role icon badge + name (+ small sub line). Anchor: bottom center (tail sits on the head).
    static func tag(name: String, sub: String?, color: UInt32, icon: ArtIcon, kind: TagKind) -> UIImage {
        let key = "tag|\(name)|\(sub ?? "")|\(color)|\(icon.rawValue)|\(kind.rawValue)"
        return cached(key) {
            let nameFont = font(sub == nil ? 14 : 13, .heavy)
            let subFont = font(8.5, .bold)
            var nm = name
            if nm.count > 14 { nm = String(nm.prefix(13)) + "…" }
            let nameStr = nm as NSString
            let nsz = nameStr.size(withAttributes: [.font: nameFont])
            let subStr = (sub ?? "") as NSString
            let ssz = sub == nil ? .zero : subStr.size(withAttributes: [.font: subFont, .kern: 0.8])
            let h: CGFloat = sub == nil ? 26 : 31
            let badge = h - 6
            let textW = max(nsz.width, ssz.width)
            let w = 3 + badge + 6 + textW + 11
            let m: CGFloat = 5
            let tail: CGFloat = 5
            let size = CGSize(width: w + m * 2, height: h + tail + m * 2)
            return render(size) { cg in
                let pill = CGRect(x: m, y: m, width: w, height: h)
                let path = UIBezierPath(roundedRect: pill, cornerRadius: h / 2)
                let tp = UIBezierPath()
                tp.move(to: CGPoint(x: pill.midX - 5, y: pill.maxY - 1)); tp.addLine(to: CGPoint(x: pill.midX, y: pill.maxY + tail))
                tp.addLine(to: CGPoint(x: pill.midX + 5, y: pill.maxY - 1)); tp.close()
                path.append(tp)
                let top: UIColor, bottom: UIColor, stroke: UIColor, text: UIColor, badgeFill: UIColor, iconCol: UIColor
                switch kind {
                case .player:
                    top = lighten(color, 0.22); bottom = darken(color, 0.06); stroke = UIColor(white: 1, alpha: 0.95)
                    text = luminance(color) > 0.62 ? WK.ui(0x1E1C26) : .white
                    badgeFill = .white; iconCol = darken(color, 0.12)
                case .hire:
                    top = .white; bottom = WK.ui(0xECEAF2); stroke = darken(color, 0.05)
                    text = WK.ui(0x24222C); badgeFill = WK.ui(color); iconCol = .white
                case .manager:
                    top = WK.ui(0xFFE680); bottom = WK.ui(0xF1A928); stroke = WK.ui(0x7A4A00)
                    text = WK.ui(0x3A2600); badgeFill = WK.ui(0x3A2600); iconCol = WK.ui(0xFFD34D)
                }
                // soft drop shadow
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 3.5, color: UIColor(white: 0, alpha: 0.4).cgColor)
                bottom.setFill(); path.fill()
                cg.restoreGState()
                cg.saveGState()
                path.addClip()
                vGradient(cg, pill.insetBy(dx: 0, dy: -2), top, bottom)
                // glossy top highlight
                UIColor(white: 1, alpha: 0.16).setFill()
                UIBezierPath(roundedRect: CGRect(x: pill.minX + 4, y: pill.minY + 2, width: pill.width - 8, height: h * 0.38), cornerRadius: h * 0.19).fill()
                cg.restoreGState()
                stroke.setStroke(); path.lineWidth = kind == .player ? 1.6 : 2; path.stroke()
                // badge
                let br = CGRect(x: pill.minX + 3, y: pill.minY + 3, width: badge, height: badge)
                badgeFill.setFill(); UIBezierPath(ovalIn: br).fill()
                drawIcon(icon, in: br.insetBy(dx: badge * 0.18, dy: badge * 0.18), color: iconCol, detail: kind == .player ? WK.ui(color, 0.5) : UIColor(white: 0, alpha: 0.22))
                // text
                let tx = br.maxX + 6
                let shadow = NSShadow()
                shadow.shadowColor = UIColor(white: 0, alpha: text == .white ? 0.35 : 0)
                shadow.shadowOffset = CGSize(width: 0, height: 1)
                shadow.shadowBlurRadius = 1
                if sub == nil {
                    nameStr.draw(at: CGPoint(x: tx, y: pill.midY - nsz.height / 2), withAttributes: [.font: nameFont, .foregroundColor: text, .shadow: shadow])
                } else {
                    nameStr.draw(at: CGPoint(x: tx, y: pill.minY + 2.5), withAttributes: [.font: nameFont, .foregroundColor: text, .shadow: shadow])
                    subStr.draw(at: CGPoint(x: tx + 0.5, y: pill.minY + 2.5 + nsz.height - 3), withAttributes: [.font: subFont, .kern: 0.8, .foregroundColor: kind == .hire ? darken(color, 0.25) : text.withAlphaComponent(0.8)])
                }
            }
        }
    }

    // MARK: Popups / banners (chunky outlined game text)

    struct TextStyle { var size: CGFloat; var top: UInt32; var bottom: UInt32; var outline: UInt32 }

    static func popupStyle(_ s: PopupStyle) -> TextStyle {
        switch s {
        case .normal: return TextStyle(size: 21, top: 0xFFFFFF, bottom: 0xE4E2EC, outline: 0x1E1B26)
        case .money: return TextStyle(size: 25, top: 0xC9FFD2, bottom: 0x2FCF66, outline: 0x0B4521)
        case .bad: return TextStyle(size: 25, top: 0xFFC2B8, bottom: 0xFF4040, outline: 0x520A0A)
        case .good: return TextStyle(size: 25, top: 0xEBFFB0, bottom: 0x7BDD3C, outline: 0x22450A)
        case .huge: return TextStyle(size: 37, top: 0xFFF7B0, bottom: 0xFFAE1F, outline: 0x5E2400)
        case .aura: return TextStyle(size: 29, top: 0xF0DCFF, bottom: 0xA45CFF, outline: 0x2C0A55)
        }
    }

    /// Outlined, gradient-filled text with a hard drop shadow. Emoji keep their own colors.
    static func gameText(_ text: String, _ st: TextStyle, wrap: CGFloat) -> UIImage {
        let key = "gt|\(text)|\(st.size)|\(st.top)|\(st.bottom)|\(st.outline)|\(Int(wrap))"
        return cached(key) {
            let f = font(st.size, .black)
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byWordWrapping
            para.lineHeightMultiple = 0.92
            let base: [NSAttributedString.Key: Any] = [.font: f, .paragraphStyle: para]
            let bound = (text as NSString).boundingRect(with: CGSize(width: wrap, height: 1000), options: [.usesLineFragmentOrigin], attributes: base, context: nil)
            let pad = st.size * 0.28 + 4
            let size = CGSize(width: ceil(bound.width) + pad * 2, height: ceil(bound.height) + pad * 2 + 3)
            let rect = CGRect(x: pad, y: pad, width: ceil(bound.width), height: ceil(bound.height))
            // gradient as a pattern color, aligned to the canvas
            let grad = render(CGSize(width: 4, height: size.height), scale: 1) { cg in
                cg.setFillColor(WK.ui(st.top).cgColor); cg.fill(CGRect(x: 0, y: 0, width: 4, height: size.height))
                vGradient(cg, CGRect(x: 0, y: rect.minY + st.size * 0.1, width: 4, height: rect.height - st.size * 0.1), WK.ui(st.top), WK.ui(st.bottom))
            }
            return render(size) { cg in
                var o = base
                o[.strokeColor] = WK.ui(st.outline)
                o[.strokeWidth] = 24
                o[.foregroundColor] = WK.ui(st.outline)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: st.size * 0.1 + 1.5), blur: 0.5, color: UIColor(white: 0, alpha: 0.45).cgColor)
                (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: o, context: nil)
                cg.restoreGState()
                var fill = base
                fill[.foregroundColor] = UIColor(patternImage: grad)
                (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: fill, context: nil)
            }
        }
    }

    static func popup(_ text: String, _ style: PopupStyle) -> UIImage { gameText(text, popupStyle(style), wrap: 300) }

    static func banner(_ text: String, goblin: Bool, wrap: CGFloat) -> UIImage {
        let st = goblin ? TextStyle(size: 38, top: 0xE6FFB0, bottom: 0x4FD43A, outline: 0x0C3610)
                        : TextStyle(size: 38, top: 0xFFF6B0, bottom: 0xFFB52A, outline: 0x5C0F1E)
        return gameText(text, st, wrap: wrap)
    }

    // MARK: Speech bubble (tail at the bottom center; anchor = (0.5, 0))

    static func bubble(_ text: String) -> UIImage {
        cached("bub|\(text)") {
            let f = font(14, .bold)
            let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineBreakMode = .byWordWrapping
            let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: WK.ui(0x2A2430), .paragraphStyle: para]
            let b = (text as NSString).boundingRect(with: CGSize(width: 170, height: 400), options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
            let bw = max(56, ceil(b.width) + 24), bh = max(32, ceil(b.height) + 16)
            let m: CGFloat = 6, tail: CGFloat = 10
            let size = CGSize(width: bw + m * 2, height: bh + tail + m * 2)
            return render(size) { cg in
                let r = CGRect(x: m, y: m, width: bw, height: bh)
                let p = UIBezierPath(roundedRect: r, cornerRadius: min(16, bh / 2))
                let t = UIBezierPath()
                t.move(to: CGPoint(x: r.midX - 8, y: r.maxY - 2)); t.addLine(to: CGPoint(x: r.midX - 1, y: r.maxY + tail))
                t.addLine(to: CGPoint(x: r.midX + 7, y: r.maxY - 2)); t.close()
                p.append(t)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2.5), blur: 4, color: UIColor(white: 0, alpha: 0.35).cgColor)
                UIColor.white.setFill(); p.fill()
                cg.restoreGState()
                cg.saveGState(); p.addClip()
                vGradient(cg, r, .white, WK.ui(0xEEEAF4))
                cg.restoreGState()
                WK.ui(0x2A2430).setStroke(); p.lineWidth = 2.2; p.stroke()
                (text as NSString).draw(with: CGRect(x: r.minX + 12, y: r.minY + (bh - ceil(b.height)) / 2, width: bw - 24, height: ceil(b.height) + 2),
                                        options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
            }
        }
    }

    // MARK: 3D billboards: order bubble, alert badges

    /// "🍕 1/2" order bubble: white bubble, drawn pizza slice (+ boba cup), counts. Points; draw at 3x.
    static func orderBubble(got: Int, order: Int, bobaGot: Int, bobaOrder: Int) -> UIImage {
        cached("ord|\(got)|\(order)|\(bobaGot)|\(bobaOrder)") {
            let f = font(22, .black)
            let s1 = "\(got)/\(order)" as NSString
            let s2 = "\(bobaGot)/\(bobaOrder)" as NSString
            let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: WK.ui(0x2A2430)]
            let w1 = s1.size(withAttributes: a).width, w2 = bobaOrder > 0 ? s2.size(withAttributes: a).width : 0
            let ic: CGFloat = 26
            var w = 10 + ic + 4 + w1 + 12
            if bobaOrder > 0 { w += ic + 4 + w2 + 8 }
            let h: CGFloat = 40, m: CGFloat = 5, tail: CGFloat = 8
            let size = CGSize(width: w + m * 2, height: h + tail + m * 2)
            return render(size, scale: 2.5) { cg in
                let r = CGRect(x: m, y: m, width: w, height: h)
                let p = UIBezierPath(roundedRect: r, cornerRadius: h / 2)
                let t = UIBezierPath()
                t.move(to: CGPoint(x: r.midX - 7, y: r.maxY - 2)); t.addLine(to: CGPoint(x: r.midX, y: r.maxY + tail))
                t.addLine(to: CGPoint(x: r.midX + 7, y: r.maxY - 2)); t.close()
                p.append(t)
                let done = got >= order && bobaGot >= bobaOrder
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 3, color: UIColor(white: 0, alpha: 0.3).cgColor)
                UIColor.white.setFill(); p.fill()
                cg.restoreGState()
                (done ? WK.ui(0x2FCF66) : WK.ui(0x2A2430)).setStroke(); p.lineWidth = 2.4; p.stroke()
                var x = r.minX + 10
                drawIcon(.slice, in: CGRect(x: x, y: r.midY - ic / 2, width: ic, height: ic), color: WK.ui(0xF2A93B), detail: WK.ui(0xD6402E))
                x += ic + 4
                s1.draw(at: CGPoint(x: x, y: r.midY - s1.size(withAttributes: a).height / 2), withAttributes: a)
                x += w1 + 8
                if bobaOrder > 0 {
                    WK.ui(0xE4DEEA).setFill(); UIBezierPath(rect: CGRect(x: x - 4, y: r.minY + 8, width: 2, height: h - 16)).fill()
                    drawIcon(.cup, in: CGRect(x: x + 2, y: r.midY - ic / 2, width: ic, height: ic), color: WK.ui(0xD9A06C), detail: WK.ui(0x3A2418))
                    x += ic + 6
                    s2.draw(at: CGPoint(x: x, y: r.midY - s2.size(withAttributes: a).height / 2), withAttributes: a)
                }
            }
        }
    }

    /// Round alert badge ("!" troublemaker, anger puff).
    static func alertBadge(_ kind: Int) -> UIImage {
        cached("alert\(kind)") {
            render(CGSize(width: 48, height: 48), scale: 2.5) { cg in
                let r = CGRect(x: 5, y: 4, width: 38, height: 38)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 2.5, color: UIColor(white: 0, alpha: 0.35).cgColor)
                if kind == 0 {
                    WK.ui(0xE8352B).setFill(); UIBezierPath(ovalIn: r).fill()
                } else {
                    // anger puff: four lobes
                    WK.ui(0xFF4A3A).setFill()
                    for (dx, dy) in [(-7, -7), (7, -7), (-7, 7), (7, 7)] as [(CGFloat, CGFloat)] {
                        UIBezierPath(ovalIn: CGRect(x: r.midX + dx - 12, y: r.midY + dy - 12, width: 24, height: 24)).fill()
                    }
                }
                cg.restoreGState()
                if kind == 0 {
                    UIColor.white.setStroke()
                    let p = UIBezierPath(ovalIn: r.insetBy(dx: 1.5, dy: 1.5)); p.lineWidth = 3; p.stroke()
                    let s = "!" as NSString
                    let a: [NSAttributedString.Key: Any] = [.font: font(28, .black), .foregroundColor: UIColor.white]
                    let sz = s.size(withAttributes: a)
                    s.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: a)
                } else {
                    UIColor.white.setStroke()
                    for (a0, a1) in [(0.0, 1.2), (1.57, 2.77), (3.14, 4.34), (4.71, 5.91)] as [(CGFloat, CGFloat)] {
                        let c = UIBezierPath(arcCenter: CGPoint(x: r.midX, y: r.midY), radius: 6, startAngle: a0, endAngle: a1, clockwise: true)
                        c.lineWidth = 3.4; c.lineCapStyle = .round; c.stroke()
                    }
                }
            }
        }
    }

    // MARK: Floor art

    /// Rubber anti-fatigue mat with a job icon: marks where to stand at a station. 256 px.
    static func stationMat(_ icon: ArtIcon, accent: UInt32) -> UIImage {
        cached("mat|\(icon.rawValue)|\(accent)") {
            render(CGSize(width: 256, height: 256), scale: 1) { cg in
                let r = CGRect(x: 18, y: 18, width: 220, height: 220)
                let p = UIBezierPath(roundedRect: r, cornerRadius: 30)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 3), blur: 10, color: UIColor(white: 0, alpha: 0.45).cgColor)
                WK.ui(0x3A3D45).setFill(); p.fill()
                cg.restoreGState()
                cg.saveGState(); p.addClip()
                vGradient(cg, r, WK.ui(0x545860), WK.ui(0x3C3F46))
                // drainage holes
                WK.ui(0x22242A).setFill()
                var y = r.minY + 16
                var row = 0
                while y < r.maxY - 8 {
                    var x = r.minX + (row % 2 == 0 ? 16 : 28)
                    while x < r.maxX - 8 { UIBezierPath(ovalIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)).fill(); x += 24 }
                    y += 20; row += 1
                }
                cg.restoreGState()
                UIColor(white: 1, alpha: 0.12).setStroke(); p.lineWidth = 3; p.stroke()
                // icon badge; the mat lies along the grid, so turn the icon 45 degrees to read upright from the camera
                cg.saveGState()
                cg.translateBy(x: 128, y: 128); cg.rotate(by: -.pi / 4); cg.translateBy(x: -128, y: -128)
                let br = CGRect(x: 128 - 50, y: 128 - 50, width: 100, height: 100)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor(white: 0, alpha: 0.5).cgColor)
                WK.ui(accent).setFill(); UIBezierPath(ovalIn: br).fill()
                cg.restoreGState()
                UIColor(white: 1, alpha: 0.9).setStroke()
                let ring = UIBezierPath(ovalIn: br.insetBy(dx: 3, dy: 3)); ring.lineWidth = 5; ring.stroke()
                drawIcon(icon, in: br.insetBy(dx: 23, dy: 23), color: .white, detail: darken(accent, 0.25))
                cg.restoreGState()
            }
        }
    }

    /// Glowing round room pad (HR / Upgrades): ring + icon.
    static func roomPad(_ icon: ArtIcon, accent: UInt32) -> UIImage {
        cached("pad|\(icon.rawValue)|\(accent)") {
            render(CGSize(width: 256, height: 256), scale: 1) { cg in
                let cs = CGColorSpaceCreateDeviceRGB()
                if let g = CGGradient(colorsSpace: cs, colors: [WK.ui(accent, 0.55).cgColor, WK.ui(accent, 0.12).cgColor, WK.ui(accent, 0).cgColor] as CFArray, locations: [0, 0.7, 1]) {
                    cg.drawRadialGradient(g, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: 128, y: 128), endRadius: 126, options: [])
                }
                UIColor(white: 1, alpha: 0.9).setStroke()
                let ring = UIBezierPath(ovalIn: CGRect(x: 22, y: 22, width: 212, height: 212)); ring.lineWidth = 7; ring.stroke()
                let dash = UIBezierPath(ovalIn: CGRect(x: 38, y: 38, width: 180, height: 180)); dash.lineWidth = 4
                dash.setLineDash([14, 12], count: 2, phase: 0)
                WK.ui(accent).setStroke(); dash.stroke()
                let br = CGRect(x: 78, y: 78, width: 100, height: 100)
                WK.ui(accent).setFill(); UIBezierPath(ovalIn: br).fill()
                drawIcon(icon, in: br.insetBy(dx: 22, dy: 22), color: .white, detail: darken(accent, 0.3))
            }
        }
    }

    // MARK: Wall art

    /// A drawn pizza (top view) for menus and pictures.
    static func drawPizza(_ cg: CGContext, center c: CGPoint, r: CGFloat, chalk: Bool) {
        let crust = chalk ? WK.ui(0xF0C27A, 0.95) : WK.ui(0xD99A45)
        let sauce = chalk ? WK.ui(0xE8664E, 0.9) : WK.ui(0xC9402C)
        let cheese = chalk ? WK.ui(0xFFE7A0, 0.92) : WK.ui(0xF7D46A)
        crust.setFill(); UIBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
        sauce.setFill(); UIBezierPath(ovalIn: CGRect(x: c.x - r * 0.84, y: c.y - r * 0.84, width: r * 1.68, height: r * 1.68)).fill()
        cheese.setFill(); UIBezierPath(ovalIn: CGRect(x: c.x - r * 0.74, y: c.y - r * 0.74, width: r * 1.48, height: r * 1.48)).fill()
        let pep = chalk ? WK.ui(0xD9442E, 0.95) : WK.ui(0xA92A1E)
        pep.setFill()
        for (dx, dy) in [(-0.35, -0.3), (0.32, -0.28), (0.0, 0.08), (-0.38, 0.32), (0.36, 0.3), (0.02, -0.5)] as [(CGFloat, CGFloat)] {
            UIBezierPath(ovalIn: CGRect(x: c.x + dx * r - r * 0.13, y: c.y + dy * r - r * 0.13, width: r * 0.26, height: r * 0.26)).fill()
        }
        // slice cuts
        (chalk ? WK.ui(0x26302C, 0.5) : WK.ui(0x8A5A2A, 0.4)).setStroke()
        for k in 0..<3 {
            let a = CGFloat(k) * .pi / 3
            let l = UIBezierPath(); l.move(to: CGPoint(x: c.x - cos(a) * r * 0.95, y: c.y - sin(a) * r * 0.95))
            l.addLine(to: CGPoint(x: c.x + cos(a) * r * 0.95, y: c.y + sin(a) * r * 0.95)); l.lineWidth = max(1, r * 0.04); l.stroke()
        }
    }

    static func chalkMenu() -> UIImage {
        render(CGSize(width: 512, height: 215), scale: 1.5) { cg in
            WorldArt.vGradient(cg, CGRect(x: 0, y: 0, width: 512, height: 215), WK.ui(0x2C3833), WK.ui(0x222B27))
            // chalk dust smudges
            for i in 0..<40 {
                let x = CGFloat((i * 97) % 512), y = CGFloat((i * 61) % 215)
                WK.ui(0xFFFFFF, 0.025 + CGFloat(i % 4) * 0.008).setFill()
                UIBezierPath(ovalIn: CGRect(x: x - 30, y: y - 10, width: 60 + CGFloat(i % 5) * 10, height: 20)).fill()
            }
            let chalk = WK.ui(0xF6F0DC)
            let t = "TODAY'S MENU" as NSString
            let ta: [NSAttributedString.Key: Any] = [.font: font(36, .black), .foregroundColor: WK.ui(0xFFD86B), .kern: 2]
            let tsz = t.size(withAttributes: ta)
            t.draw(at: CGPoint(x: 256 - tsz.width / 2, y: 8), withAttributes: ta)
            chalk.setStroke()
            let u = UIBezierPath(); u.move(to: CGPoint(x: 256 - tsz.width / 2, y: 50)); u.addLine(to: CGPoint(x: 256 + tsz.width / 2, y: 50))
            u.lineWidth = 2; u.setLineDash([10, 6], count: 2, phase: 0); u.stroke()
            let items: [(String, CGFloat)] = [("CHEESE", 80), ("PEPPERONI", 200), ("MYSTERY", 320)]
            for (name, x) in items {
                drawPizza(cg, center: CGPoint(x: x, y: 105), r: 34, chalk: true)
                let a: [NSAttributedString.Key: Any] = [.font: font(17, .heavy), .foregroundColor: chalk]
                let s = "\(name) $8" as NSString
                let sz = s.size(withAttributes: a)
                s.draw(at: CGPoint(x: x - sz.width / 2, y: 146), withAttributes: a)
            }
            drawIcon(.cup, in: CGRect(x: 400, y: 66, width: 70, height: 70), color: WK.ui(0xF4B7D2), detail: WK.ui(0x2C3833))
            let b = "BOBA $\(Tune.bobaPrice)" as NSString
            let ba: [NSAttributedString.Key: Any] = [.font: font(17, .heavy), .foregroundColor: WK.ui(0xF4B7D2)]
            let bsz = b.size(withAttributes: ba)
            b.draw(at: CGPoint(x: 435 - bsz.width / 2, y: 146), withAttributes: ba)
            let n = "No refunds. Goblins bite." as NSString
            let na: [NSAttributedString.Key: Any] = [.font: font(14, .bold), .foregroundColor: WK.ui(0xFF9E8A)]
            let nsz = n.size(withAttributes: na)
            n.draw(at: CGPoint(x: 256 - nsz.width / 2, y: 182), withAttributes: na)
        }
    }

    static func clockFace() -> UIImage {
        render(CGSize(width: 128, height: 128), scale: 2) { cg in
            UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 124, height: 124)).fill()
            WK.ui(0x2A2430).setFill()
            for i in 0..<12 {
                let a = CGFloat(i) / 12 * 2 * .pi
                let len: CGFloat = i % 3 == 0 ? 12 : 6
                let p = CGPoint(x: 64 + sin(a) * 52, y: 64 - cos(a) * 52)
                cg.saveGState(); cg.translateBy(x: p.x, y: p.y); cg.rotate(by: a)
                cg.fill(CGRect(x: -2, y: -len / 2, width: 4, height: len)); cg.restoreGState()
            }
            WK.ui(0x2A2430).setStroke()
            let h = UIBezierPath(); h.move(to: CGPoint(x: 64, y: 64)); h.addLine(to: CGPoint(x: 64 + 22, y: 64 - 18)); h.lineWidth = 6; h.lineCapStyle = .round; h.stroke()
            let m = UIBezierPath(); m.move(to: CGPoint(x: 64, y: 64)); m.addLine(to: CGPoint(x: 64 - 6, y: 64 - 44)); m.lineWidth = 4; m.lineCapStyle = .round; m.stroke()
            WK.ui(0xC72F2B).setFill(); UIBezierPath(ovalIn: CGRect(x: 58, y: 58, width: 12, height: 12)).fill()
        }
    }

    static func employeeOfMonth() -> UIImage {
        render(CGSize(width: 180, height: 200), scale: 1.5) { cg in
            vGradient(cg, CGRect(x: 0, y: 0, width: 180, height: 200), WK.ui(0xFFE3A3), WK.ui(0xF2B85C))
            // goblin portrait
            let g = WK.ui(0x6DBE45)
            g.setFill()
            let ear1 = UIBezierPath(); ear1.move(to: CGPoint(x: 52, y: 78)); ear1.addLine(to: CGPoint(x: 10, y: 50)); ear1.addLine(to: CGPoint(x: 50, y: 100)); ear1.close(); ear1.fill()
            let ear2 = UIBezierPath(); ear2.move(to: CGPoint(x: 128, y: 78)); ear2.addLine(to: CGPoint(x: 170, y: 50)); ear2.addLine(to: CGPoint(x: 130, y: 100)); ear2.close(); ear2.fill()
            UIBezierPath(ovalIn: CGRect(x: 40, y: 40, width: 100, height: 100)).fill()
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 58, y: 70, width: 26, height: 26)).fill(); UIBezierPath(ovalIn: CGRect(x: 96, y: 66, width: 30, height: 30)).fill()
            WK.ui(0x111111).setFill()
            UIBezierPath(ovalIn: CGRect(x: 68, y: 80, width: 10, height: 10)).fill(); UIBezierPath(ovalIn: CGRect(x: 106, y: 78, width: 11, height: 11)).fill()
            WK.ui(0x2A1A10).setFill()
            let mouth = UIBezierPath(); mouth.move(to: CGPoint(x: 66, y: 112)); mouth.addQuadCurve(to: CGPoint(x: 118, y: 110), controlPoint: CGPoint(x: 92, y: 134)); mouth.close(); mouth.fill()
            UIColor.white.setFill(); cg.fill(CGRect(x: 80, y: 111, width: 8, height: 7)); cg.fill(CGRect(x: 96, y: 111, width: 8, height: 7))
            // caption band
            WK.ui(0x2A2430).setFill(); cg.fill(CGRect(x: 0, y: 152, width: 180, height: 48))
            let a: [NSAttributedString.Key: Any] = [.font: font(14, .black), .foregroundColor: WK.ui(0xFFD86B)]
            for (i, line) in ["EMPLOYEE", "OF THE MONTH"].enumerated() {
                let s = line as NSString
                let sz = s.size(withAttributes: a)
                s.draw(at: CGPoint(x: 90 - sz.width / 2, y: 155 + CGFloat(i) * 20), withAttributes: a)
            }
        }
    }

    static func certificate() -> UIImage {
        render(CGSize(width: 160, height: 120), scale: 2) { cg in
            WK.ui(0xFBF8EF).setFill(); cg.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
            WK.ui(0x2F6BC8).setFill(); cg.fill(CGRect(x: 0, y: 0, width: 160, height: 26))
            let h = "HEALTH SCORE" as NSString
            let ha: [NSAttributedString.Key: Any] = [.font: font(14, .black), .foregroundColor: UIColor.white]
            let hsz = h.size(withAttributes: ha)
            h.draw(at: CGPoint(x: 80 - hsz.width / 2, y: 5), withAttributes: ha)
            let g = "C-" as NSString
            let ga: [NSAttributedString.Key: Any] = [.font: font(54, .black), .foregroundColor: WK.ui(0xD63A2E)]
            let gsz = g.size(withAttributes: ga)
            g.draw(at: CGPoint(x: 80 - gsz.width / 2, y: 30), withAttributes: ga)
            WK.ui(0x2A2430, 0.7).setStroke()
            let s = UIBezierPath(); s.move(to: CGPoint(x: 96, y: 106)); s.addCurve(to: CGPoint(x: 146, y: 102), controlPoint1: CGPoint(x: 110, y: 88), controlPoint2: CGPoint(x: 124, y: 120))
            s.lineWidth = 1.6; s.stroke()
        }
    }

    /// Coir doormat with pressed-in lettering.
    static func doormat(_ text: String, base: UInt32, ink: UInt32) -> UIImage {
        cached("door|\(text)|\(base)") {
            render(CGSize(width: 256, height: 128), scale: 1) { cg in
                let r = CGRect(x: 4, y: 4, width: 248, height: 120)
                let p = UIBezierPath(roundedRect: r, cornerRadius: 12)
                WK.ui(base).setFill(); p.fill()
                cg.saveGState(); p.addClip()
                // fibers
                for i in 0..<900 {
                    let x = CGFloat((i * 37) % 248) + 4, y = CGFloat((i * 53 + i / 7) % 120) + 4
                    let k = CGFloat((i * 17) % 10) / 10
                    (k > 0.5 ? darken(base, 0.2) : lighten(base, 0.15)).setStroke()
                    let l = UIBezierPath(); l.move(to: CGPoint(x: x, y: y)); l.addLine(to: CGPoint(x: x + 3, y: y + (k - 0.5) * 4))
                    l.lineWidth = 1.4; l.stroke()
                }
                cg.restoreGState()
                darken(base, 0.35).setStroke(); p.lineWidth = 7; p.stroke()
                var fs: CGFloat = 52
                var a: [NSAttributedString.Key: Any] = [.font: font(fs, .black), .foregroundColor: WK.ui(ink, 0.85)]
                var sz = (text as NSString).size(withAttributes: a)
                while sz.width > 220 && fs > 16 { fs -= 3; a[.font] = font(fs, .black); sz = (text as NSString).size(withAttributes: a) }
                (text as NSString).draw(at: CGPoint(x: 128 - sz.width / 2, y: 64 - sz.height / 2), withAttributes: a)
            }
        }
    }
}
