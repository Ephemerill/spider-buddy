import AppKit
import CoreGraphics

// MARK: - Skin
//
// How the coat is painted. A flat coat is one colour for the body and one
// for the legs. Everything else — gradients, the living coats — is a
// *paint*: a function from a point in body space (and the clock) to a
// colour. The body is filled with it as a gradient clipped to the outline,
// with any texture (crust, stars, blobs) drawn on top; each leg segment is
// stroked in the colour sampled at its middle, which is what makes a
// rainbow spider's legs each a different colour.

/// A colour field over the body, in body units: +x toward the nose, +y up.
struct Paint {
    /// The colours in order along the axis.
    var stops: [RGB]
    var direction: GradientDirection
    /// Shift along the axis, in whole cycles; what the living coats move.
    var phase: CGFloat = 0
    /// How many times the colours repeat across the body. 1 = once.
    var repeats: CGFloat = 1
    /// Whether the stops wrap round (rainbow) or the ends hold (sunset).
    var wraps = false
    /// Mixed toward white by this much: a lightning flash, a pulse.
    var flash: CGFloat = 0
    var texture: Texture = .none

    enum Texture {
        case none
        /// Mottled blotches in the given tones.
        case blotches([RGB], drift: CGFloat)
        /// Dark plates floating over the glow beneath.
        case crust(RGB, t: CGFloat)
        /// Little points of light that come and go.
        case stars(RGB, t: CGFloat, count: Int)
        /// A lightning bolt across the abdomen.
        case bolt(CGFloat)
        /// Web lines spun out from the middle of each body part, and a
        /// little spider emblem on the abdomen.
        case webbing(RGB)
        /// Bone: a spine and ribs on the abdomen with the dark between
        /// them, and a cracked skull for the head.
        case ribcage(RGB)
        /// Rotting patches that creep about, stitched scars, and a torn
        /// hole in the abdomen with ribs showing through.
        case rot([RGB], stitch: RGB, bone: RGB, drift: CGFloat)
        /// Steel plates: seams, rivets, a vent, and a strip of lights on
        /// the abdomen with one lit dot sweeping to and fro.
        case plating(seam: RGB, light: RGB, t: CGFloat)
    }

    // The body spans roughly x -32…26, y -22…18; the axis maps that onto 0…1.
    static func axis(_ p: V2, _ dir: GradientDirection) -> CGFloat {
        switch dir {
        case .along: return (26 - p.x) / 58
        case .down: return (18 - p.y) / 40
        case .diagonal: return ((26 - p.x) * 58 + (18 - p.y) * 40) / (58 * 58 + 40 * 40)   // as drawn
        case .radial: return min((p - V2(-3, -2)).length / 30, 1)
        }
    }

    /// The colour at `u` along the axis, before texture.
    func colour(u raw: CGFloat) -> RGB {
        var u = raw * repeats + phase
        if wraps { u -= floor(u) } else { u = clamp(u, 0, 1) }
        let n = stops.count
        guard n > 1 else { return stops.first ?? RGB(0.5, 0.5, 0.5) }
        let segs = CGFloat(wraps ? n : n - 1)
        let f = u * segs
        let i = min(Int(f), Int(segs) - 1)
        let t = f - CGFloat(i)
        let a = stops[i % n], b = stops[(i + 1) % n]
        var c = a.mix(b, t)
        if flash > 0 { c = c.lighter(flash) }
        return c
    }

    func colour(at p: V2) -> RGB { colour(u: Paint.axis(p, direction)) }

    /// The colour of the whole thing, roughly: what the outline and eyes
    /// are derived from.
    var average: RGB {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        for s in stops { r += s.r; g += s.g; b += s.b }
        let n = CGFloat(max(stops.count, 1))
        var c = RGB(r / n, g / n, b / n)
        if case .crust(let k, _) = texture { c = c.mix(k, 0.5) }
        return c
    }

    /// Fills `path` (in body space) with the paint. The gradient is
    /// resampled into many even stops, so moving and repeating ones need
    /// nothing special from Core Graphics.
    func fill(_ path: CGPath, head: Bool = false, in ctx: CGContext) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let n = 48
        var comps: [CGFloat] = []
        var locs: [CGFloat] = []
        comps.reserveCapacity(n * 4)
        for i in 0..<n {
            let u = CGFloat(i) / CGFloat(n - 1)
            let c = colour(u: u)
            comps += [c.r, c.g, c.b, 1]
            locs.append(u)
        }
        if let grad = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: comps, locations: locs, count: n) {
            let opts: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            switch direction {
            case .along:
                ctx.drawLinearGradient(grad, start: CGPoint(x: 26, y: 0), end: CGPoint(x: -32, y: 0), options: opts)
            case .down:
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 18), end: CGPoint(x: 0, y: -22), options: opts)
            case .diagonal:
                ctx.drawLinearGradient(grad, start: CGPoint(x: 26, y: 18), end: CGPoint(x: -32, y: -22), options: opts)
            case .radial:
                ctx.drawRadialGradient(grad, startCenter: CGPoint(x: -3, y: -2), startRadius: 0,
                                       endCenter: CGPoint(x: -3, y: -2), endRadius: 30, options: opts)
            }
        }
        drawTexture(in: ctx)
        let box = path.boundingBox
        switch texture {
        case .webbing(let ink): drawWebbing(ink, over: box, head: head, in: ctx)
        case .ribcage(let gap): drawRibcage(gap, over: box, head: head, in: ctx)
        case .rot(let tones, let stitch, let bone, let drift):
            drawRot(tones, stitch: stitch, bone: bone, drift: drift, over: box, head: head, in: ctx)
        case .plating(let seam, let light, let t): drawPlating(seam, light: light, t: t, over: box, head: head, in: ctx)
        default: break
        }
        ctx.restoreGState()
    }

    /// Fixed, well-spread spots over the body for blotches, plates and
    /// stars, so a texture never crawls about on its own.
    private static let spots: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
        (-22, 6, 7), (-9, 9, 6), (-18, -6, 5.5), (-4, -3, 6.5), (12, 5, 6), (4, 10, 4.5), (18, -4, 5),
        (-27, -2, 4), (-12, 1, 3.5), (8, -8, 4), (-2, 14, 3.5), (16, 12, 3), (-20, 14, 3), (22, 6, 3.5),
        (-8, -12, 3), (2, -13, 2.8), (-30, 8, 2.5), (10, 15, 2.5), (-14, 16, 2.4), (20, 0, 2.6),
    ]

    private func drawTexture(in ctx: CGContext) {
        switch texture {
        case .none:
            break
        case .blotches(let tones, let drift):
            guard !tones.isEmpty else { return }
            for (i, s) in Paint.spots.enumerated() {
                let tone = tones[i % tones.count]
                let dx = sin(drift * 0.7 + CGFloat(i) * 1.9) * 1.2
                let dy = cos(drift * 0.5 + CGFloat(i) * 1.3) * 1.0
                ctx.setFillColor(tone.cg)
                ctx.fillEllipse(in: CGRect(x: s.x + dx - s.r * 1.3, y: s.y + dy - s.r, width: s.r * 2.6, height: s.r * 2))
            }
        case .crust(let dark, let t):
            // Plates of cooled rock drifting over the glow, each with a
            // softer core so they read as thick.
            for (i, s) in Paint.spots.enumerated() where i % 2 == 0 {
                let k = CGFloat(i)
                let dx = sin(t * 0.45 + k * 2.1) * 2.2
                let dy = cos(t * 0.38 + k * 1.7) * 1.6
                let r = s.r * (0.95 + 0.12 * sin(t * 0.9 + k))
                let rect = CGRect(x: s.x + dx - r * 1.2, y: s.y + dy - r * 0.85, width: r * 2.4, height: r * 1.7)
                ctx.setFillColor(dark.cg)
                ctx.fillEllipse(in: rect)
                ctx.setFillColor(dark.lighter(0.12).cg)
                ctx.fillEllipse(in: rect.insetBy(dx: r * 0.45, dy: r * 0.4))
            }
        case .stars(let tint, let t, let count):
            for (i, s) in Paint.spots.prefix(count).enumerated() {
                let k = CGFloat(i)
                let tw = 0.5 + 0.5 * sin(t * (1.6 + 0.3 * CGFloat(i % 4)) + k * 2.3)
                let r = 0.6 + tw * 0.9
                ctx.setFillColor(tint.alpha(0.35 + 0.65 * tw))
                let c = CGPoint(x: s.x + sin(k * 3.1) * 3, y: s.y + cos(k * 2.7) * 3)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                if i % 5 == 0, tw > 0.6 {
                    // A four-point twinkle on the brightest.
                    ctx.setStrokeColor(tint.alpha((tw - 0.6) * 2))
                    ctx.setLineWidth(0.7)
                    let l = r * 2.6
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: c.x - l, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + l, y: c.y))
                    ctx.move(to: CGPoint(x: c.x, y: c.y - l)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + l))
                    ctx.strokePath()
                }
            }
        case .webbing, .ribcage, .rot, .plating:
            // Drawn per part, from its outline, in `fill`.
            break
        case .bolt(let a):
            guard a > 0.01 else { return }
            ctx.setStrokeColor(CGColor(red: 1, green: 0.98, blue: 0.75, alpha: a))
            ctx.setLineWidth(2.2)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -8, y: 15))
            ctx.addLine(to: CGPoint(x: -15, y: 4))
            ctx.addLine(to: CGPoint(x: -10, y: 4))
            ctx.addLine(to: CGPoint(x: -18, y: -9))
            ctx.strokePath()
        }
    }
}

extension Paint {
    /// Spokes from the part's middle, joined by rings that sag toward the
    /// centre between each pair of spokes, like a suit's webbing. The
    /// abdomen also gets a small spider on its back.
    fileprivate func drawWebbing(_ ink: RGB, over box: CGRect, head: Bool, in ctx: CGContext) {
        let c = CGPoint(x: box.midX, y: box.midY)
        let reach = max(box.width, box.height) * 0.75
        let spokes = head ? 10 : 12
        let angle = { (i: Int) -> CGFloat in CGFloat(i) / CGFloat(spokes) * 2 * .pi + 0.2 }
        func at(_ i: Int, _ r: CGFloat) -> CGPoint {
            CGPoint(x: c.x + cos(angle(i)) * r, y: c.y + sin(angle(i)) * r)
        }
        ctx.setStrokeColor(ink.alpha(0.85))
        ctx.setLineWidth(0.75)
        ctx.setLineCap(.round)
        ctx.beginPath()
        for i in 0..<spokes {
            ctx.move(to: c)
            ctx.addLine(to: at(i, reach))
        }
        let rings = head ? 4 : 5
        for k in 1...rings {
            let r = reach * CGFloat(k) / CGFloat(rings + 1)
            ctx.move(to: at(0, r))
            for i in 0..<spokes {
                let mid = (angle(i) + angle(i + 1)) / 2
                let sag = r * 0.8
                ctx.addQuadCurve(to: at(i + 1, r), control: CGPoint(x: c.x + cos(mid) * sag, y: c.y + sin(mid) * sag))
            }
        }
        ctx.strokePath()

        guard !head else { return }
        // The emblem: a round body, a smaller head, four legs a side bent
        // at the knee.
        let s = min(box.width, box.height) * 0.2
        ctx.setFillColor(ink.cg)
        ctx.fillEllipse(in: CGRect(x: c.x - s * 0.55, y: c.y - s * 1.1, width: s * 1.1, height: s * 1.6))
        ctx.fillEllipse(in: CGRect(x: c.x - s * 0.38, y: c.y + s * 0.45, width: s * 0.76, height: s * 0.76))
        ctx.setStrokeColor(ink.cg)
        ctx.setLineWidth(s * 0.22)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        for side: CGFloat in [-1, 1] {
            for (knee, foot) in [(CGPoint(x: 1.3, y: 1.3), CGPoint(x: 1.6, y: 2.4)),
                                 (CGPoint(x: 1.5, y: 0.5), CGPoint(x: 2.2, y: 1.3)),
                                 (CGPoint(x: 1.5, y: -0.4), CGPoint(x: 2.2, y: -1.2)),
                                 (CGPoint(x: 1.3, y: -1.1), CGPoint(x: 1.6, y: -2.3))] {
                ctx.move(to: CGPoint(x: c.x + side * s * 0.3, y: c.y + (knee.y > 0 ? s * 0.3 : -s * 0.2)))
                ctx.addLine(to: CGPoint(x: c.x + side * s * knee.x, y: c.y + s * knee.y))
                ctx.addLine(to: CGPoint(x: c.x + side * s * foot.x, y: c.y + s * foot.y))
            }
        }
        ctx.strokePath()
    }

    /// A spine along the abdomen with ribs sweeping back from it, the dark
    /// of the inside between them; the head is a skull with a crack in its
    /// crown.
    fileprivate func drawRibcage(_ gap: RGB, over box: CGRect, head: Bool, in ctx: CGContext) {
        let c = CGPoint(x: box.midX, y: box.midY)
        let hw = box.width / 2, hh = box.height / 2
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if head {
            ctx.setStrokeColor(gap.alpha(0.6))
            ctx.setLineWidth(0.8)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: c.x - hw * 0.12, y: c.y + hh))
            ctx.addLine(to: CGPoint(x: c.x - hw * 0.02, y: c.y + hh * 0.84))
            ctx.addLine(to: CGPoint(x: c.x - hw * 0.16, y: c.y + hh * 0.74))
            ctx.addLine(to: CGPoint(x: c.x - hw * 0.08, y: c.y + hh * 0.64))
            ctx.move(to: CGPoint(x: c.x - hw * 0.02, y: c.y + hh * 0.84))
            ctx.addLine(to: CGPoint(x: c.x + hw * 0.16, y: c.y + hh * 0.8))
            ctx.strokePath()
            return
        }
        // Four gaps, three ribs between them each side of the spine, all
        // curving back toward the tail; the ends of the gaps run off the
        // outline.
        let spine = hh * 0.15
        let gaps = 4
        let span = hw * 1.5
        let w = span / CGFloat(gaps - 1) * 0.5
        ctx.setStrokeColor(gap.cg)
        ctx.setLineWidth(w)
        for i in 0..<gaps {
            let x = c.x + (CGFloat(i) / CGFloat(gaps - 1) - 0.5) * span
            for side: CGFloat in [1, -1] {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x, y: c.y + side * (spine + w * 0.5)))
                ctx.addQuadCurve(to: CGPoint(x: x - hw * 0.3, y: c.y + side * hh * 1.1),
                                 control: CGPoint(x: x + hw * 0.08, y: c.y + side * hh * 0.7))
                ctx.strokePath()
            }
        }
        // The joins between the vertebrae, one where each rib leaves the spine.
        ctx.setStrokeColor(gap.alpha(0.55))
        ctx.setLineWidth(0.8)
        ctx.beginPath()
        for i in 0..<gaps {
            let x = c.x + (CGFloat(i) / CGFloat(gaps - 1) - 0.5) * span
            ctx.move(to: CGPoint(x: x, y: c.y - spine * 0.8))
            ctx.addLine(to: CGPoint(x: x, y: c.y + spine * 0.8))
        }
        ctx.strokePath()
    }

    /// Patches of rot that creep about, a stitched scar on each part, and
    /// a torn hole in the abdomen with two ribs showing through.
    fileprivate func drawRot(_ tones: [RGB], stitch: RGB, bone: RGB, drift: CGFloat,
                             over box: CGRect, head: Bool, in ctx: CGContext) {
        let c = CGPoint(x: box.midX, y: box.midY)
        let hw = box.width / 2, hh = box.height / 2
        if !tones.isEmpty {
            for (i, s) in Paint.spots.enumerated() where i % 3 != 2 {
                let k = CGFloat(i)
                let tone = tones[i % tones.count]
                let dx = sin(drift + k * 1.7) * 1.6
                let dy = cos(drift * 0.8 + k * 2.3) * 1.2
                let r = s.r * 0.8
                ctx.setFillColor(tone.alpha(0.8))
                ctx.fillEllipse(in: CGRect(x: s.x + dx - r * 1.2, y: s.y + dy - r * 0.8, width: r * 2.4, height: r * 1.6))
                ctx.fillEllipse(in: CGRect(x: s.x + dx + r * 0.2, y: s.y + dy - r * 0.2, width: r * 1.4, height: r * 1.3))
            }
        }

        func stitches(from a: CGPoint, to b: CGPoint, control: CGPoint, count: Int) {
            ctx.setStrokeColor(stitch.cg)
            ctx.setLineCap(.round)
            ctx.setLineWidth(0.8)
            ctx.beginPath()
            ctx.move(to: a)
            ctx.addQuadCurve(to: b, control: control)
            for k in 1...count {
                let u = CGFloat(k) / CGFloat(count + 1)
                let p = V2(lerp(lerp(a.x, control.x, u), lerp(control.x, b.x, u), u),
                           lerp(lerp(a.y, control.y, u), lerp(control.y, b.y, u), u))
                let tangent = V2(lerp(control.x - a.x, b.x - control.x, u), lerp(control.y - a.y, b.y - control.y, u)).normalized
                let across = tangent.perp * 1.7
                ctx.move(to: (p - across).point)
                ctx.addLine(to: (p + across).point)
            }
            ctx.strokePath()
        }

        if head {
            // Across the crown, above the eyes.
            stitches(from: CGPoint(x: c.x - hw * 0.6, y: c.y + hh * 0.7),
                     to: CGPoint(x: c.x + hw * 0.45, y: c.y + hh * 0.82),
                     control: CGPoint(x: c.x, y: c.y + hh * 0.9), count: 4)
            return
        }

        // The hole, ragged at its rim, toward the tail.
        let hc = CGPoint(x: c.x - hw * 0.4, y: c.y + hh * 0.06)
        let hole = CGMutablePath()
        let jags: [CGFloat] = [1, 0.7, 0.95, 0.62, 1.05, 0.8, 0.66, 1, 0.74, 0.9, 0.64]
        for (i, jag) in jags.enumerated() {
            let a = CGFloat(i) / CGFloat(jags.count) * 2 * .pi
            let p = CGPoint(x: hc.x + cos(a) * hw * 0.36 * jag, y: hc.y + sin(a) * hh * 0.38 * jag)
            if i == 0 { hole.move(to: p) } else { hole.addLine(to: p) }
        }
        hole.closeSubpath()
        ctx.saveGState()
        ctx.addPath(hole)
        ctx.clip()
        ctx.setFillColor(RGB(0.24, 0.10, 0.10).cg)
        ctx.fill(box)
        ctx.setStrokeColor(bone.cg)
        ctx.setLineWidth(hw * 0.12)
        ctx.beginPath()
        for dx: CGFloat in [-0.12, 0.12] {
            ctx.move(to: CGPoint(x: hc.x + hw * dx + hw * 0.08, y: hc.y + hh * 0.5))
            ctx.addQuadCurve(to: CGPoint(x: hc.x + hw * dx - hw * 0.06, y: hc.y - hh * 0.5),
                             control: CGPoint(x: hc.x + hw * dx + hw * 0.14, y: hc.y))
        }
        ctx.strokePath()
        ctx.restoreGState()
        ctx.addPath(hole)
        ctx.setStrokeColor((tones.first ?? stitch).darker(0.35).cg)
        ctx.setLineWidth(1.1)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        // A long scar from the waist up over its back.
        stitches(from: CGPoint(x: c.x + hw * 0.6, y: c.y - hh * 0.2),
                 to: CGPoint(x: c.x - hw * 0.1, y: c.y + hh * 0.72),
                 control: CGPoint(x: c.x + hw * 0.4, y: c.y + hh * 0.45), count: 5)
    }

    /// Steel plates: seams with rivets along them, a vent at the back, and
    /// a strip of lights on the abdomen with one lit dot sweeping to and
    /// fro; the head has a seam over the crown and one under the jaw.
    fileprivate func drawPlating(_ seam: RGB, light: RGB, t: CGFloat, over box: CGRect, head: Bool, in ctx: CGContext) {
        let c = CGPoint(x: box.midX, y: box.midY)
        let hw = box.width / 2, hh = box.height / 2
        func rivet(_ x: CGFloat, _ y: CGFloat) {
            let r: CGFloat = 0.95
            ctx.setFillColor(seam.cg)
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.7))
            ctx.fillEllipse(in: CGRect(x: x - r * 0.6, y: y, width: r * 0.7, height: r * 0.7))
        }
        ctx.setStrokeColor(seam.alpha(0.85))
        ctx.setLineWidth(0.9)
        ctx.setLineCap(.round)
        if head {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: c.x - hw, y: c.y + hh * 0.62))
            ctx.addQuadCurve(to: CGPoint(x: c.x + hw, y: c.y + hh * 0.62), control: CGPoint(x: c.x, y: c.y + hh * 0.9))
            ctx.move(to: CGPoint(x: c.x - hw, y: c.y - hh * 0.5))
            ctx.addQuadCurve(to: CGPoint(x: c.x + hw, y: c.y - hh * 0.5), control: CGPoint(x: c.x, y: c.y - hh * 0.78))
            ctx.strokePath()
            rivet(c.x - hw * 0.62, c.y + hh * 0.74)
            rivet(c.x + hw * 0.62, c.y + hh * 0.74)
            rivet(c.x - hw * 0.55, c.y - hh * 0.66)
            rivet(c.x + hw * 0.55, c.y - hh * 0.66)
            return
        }

        // Two seams across, bowed with the roundness of the abdomen.
        let seams: [CGFloat] = [0.22, -0.45]
        ctx.beginPath()
        for sx in seams {
            ctx.move(to: CGPoint(x: c.x + hw * sx, y: c.y + hh * 1.1))
            ctx.addQuadCurve(to: CGPoint(x: c.x + hw * sx, y: c.y - hh * 1.1),
                             control: CGPoint(x: c.x + hw * (sx + (sx > 0 ? 0.18 : -0.14)), y: c.y))
        }
        ctx.strokePath()
        for sx in seams {
            let bow = sx > 0 ? 0.18 : -0.14 as CGFloat
            for sy: CGFloat in [0.6, 0, -0.6] {
                // Where the seam is at this height, and just to one side of it.
                let u = (1 - sy / 1.1) / 2
                rivet(c.x + hw * (sx + 2 * u * (1 - u) * bow + 0.1), c.y + hh * sy)
            }
        }

        // The vent, at the back.
        ctx.setStrokeColor(seam.cg)
        ctx.setLineWidth(1.2)
        ctx.beginPath()
        for sy: CGFloat in [-0.1, -0.32, -0.54] {
            ctx.move(to: CGPoint(x: c.x - hw * 0.9, y: c.y + hh * sy))
            ctx.addLine(to: CGPoint(x: c.x - hw * 0.62, y: c.y + hh * sy))
        }
        ctx.strokePath()

        // The strip of lights, in the middle plate.
        let strip = CGRect(x: c.x - hw * 0.4, y: c.y + hh * 0.16, width: hw * 0.6, height: hh * 0.32)
        ctx.setFillColor(RGB(0.10, 0.11, 0.14).cg)
        ctx.addPath(CGPath(roundedRect: strip, cornerWidth: strip.height / 2, cornerHeight: strip.height / 2, transform: nil))
        ctx.fillPath()
        let leds = 4
        let lit = (sin(t * 2.4) + 1) / 2 * CGFloat(leds - 1)
        let lr = min(strip.height * 0.3, strip.width / CGFloat(leds) * 0.32)
        for k in 0..<leds {
            let x = strip.minX + strip.width * (CGFloat(k) + 0.5) / CGFloat(leds)
            let on = clamp(1.4 - abs(CGFloat(k) - lit), 0, 1)
            if on > 0.3 {
                ctx.setFillColor(light.alpha(0.3 * on))
                ctx.fillEllipse(in: CGRect(x: x - lr * 2.2, y: strip.midY - lr * 2.2, width: lr * 4.4, height: lr * 4.4))
            }
            ctx.setFillColor(light.mix(RGB(0.10, 0.20, 0.24), 1 - on).cg)
            ctx.fillEllipse(in: CGRect(x: x - lr, y: strip.midY - lr, width: lr * 2, height: lr * 2))
        }
    }
}

// MARK: - Palette

/// The derived colours the renderer actually paints with.
struct Palette {
    var outline: CGColor
    var outlineFar: CGColor
    var bodyFill: CGColor
    var bodyLight: CGColor
    var headFill: CGColor
    var legFill: CGColor
    var legLight: CGColor
    var legFar: CGColor
    var eyeDark: CGColor
    var accent: CGColor
    var accentRGB: RGB
    /// Present for anything that is not one flat colour.
    var paint: Paint?
    /// For paints whose legs should not simply sample the gradient (lava
    /// legs are cooled rock, camouflage legs are its tones).
    var legTones: [RGB]?
    /// How much of the body's own light/shadow to keep over a paint.
    var sheen: CGFloat = 1
    /// Markings that melt into the camouflage: their second shades are a
    /// touch darker, always, rather than whichever way contrasts more —
    /// which, as the colour behind it drifts, would flip back and forth.
    var quietAccent = false
    /// What the legs are made of, for coats that are not flesh all the way
    /// through.
    var limbs: Limbs = .flesh
    /// A ring of light in each eye, for coats that are lit from within.
    var eyeGlow: RGB?
    /// Debug Legs: each leg's own colour, by which leg it is — the right
    /// side's front to back, then the left's — wherever it is drawn.
    var legKey: [RGB]?
    static let legKeyColours: [RGB] = [
        RGB(0.90, 0.10, 0.18), RGB(1.00, 0.55, 0.05), RGB(1.00, 0.90, 0.10), RGB(0.20, 0.75, 0.25),
        RGB(0.15, 0.35, 0.95), RGB(0.20, 0.85, 0.95), RGB(0.55, 0.15, 0.75), RGB(1.00, 0.40, 0.80),
    ]

    enum Limbs {
        case flesh
        /// Two bones a leg, knuckled at each end.
        case bones
        /// Flesh, with a stitched cut on some legs and a bandage on others.
        case stitched(RGB, bandage: RGB)
        /// Plated steel with a piston down each segment and lit joints.
        case machine(joint: RGB, glow: RGB)
    }

    /// A second shade of the accent that stands out from it: darker on a
    /// light accent, lighter on a dark one.
    func accentShade(darker d: CGFloat, lighter l: CGFloat, over threshold: CGFloat = 0.5) -> CGColor {
        if quietAccent { return accentRGB.darker(0.1).cg }
        return (accentRGB.luma > threshold ? accentRGB.darker(d) : accentRGB.lighter(l)).cg
    }

    init(body: RGB, legs: RGB, accent: RGB, paint: Paint? = nil) {
        // Dark coats need a rim that is lighter than the body, not darker,
        // or the outline disappears.
        let dark = body.luma < 0.3
        let rim = dark ? body.lighter(0.22) : body.darker(0.66)
        outline = rim.cg
        outlineFar = (dark ? rim.darker(0.25) : rim.darker(0.15)).cg
        bodyFill = body.cg
        bodyLight = body.lighter(dark ? 0.16 : 0.34).cg
        headFill = body.mix(legs, 0.25).lighter(0.06).cg
        legFill = legs.cg
        legLight = legs.lighter(0.18).cg
        legFar = legs.darker(0.24).cg
        eyeDark = (dark ? RGB(0.05, 0.04, 0.05) : body.darker(0.78)).cg
        accentRGB = accent
        self.accent = accent.cg
        self.paint = paint
    }

    /// The leg colour at a point, for whichever way the coat is painted.
    func legColour(at p: V2, segment: Int) -> RGB {
        if let tones = legTones, !tones.isEmpty {
            // By segment, never by where the segment happens to be: a tone
            // picked by position flickers as the leg swings through a step.
            return tones[segment % tones.count]
        }
        if let paint { return paint.colour(at: p).darker(0.12) }
        let c = legFill.components ?? [0.5, 0.5, 0.5, 1]
        return RGB(c[0], c[1], c[2])
    }

    /// Fills a body part: the flat colour, or the paint.
    func fillBody(_ path: CGPath, head: Bool, in ctx: CGContext) {
        if let paint {
            paint.fill(path, head: head, in: ctx)
        } else {
            ctx.addPath(path)
            ctx.setFillColor(head ? headFill : bodyFill)
            ctx.fillPath()
        }
    }
}

extension SpiderLook {
    /// The palette for this look at this moment. `surroundings` is what is
    /// behind it, for camouflage.
    func palette(time: CGFloat, surroundings: RGB) -> Palette {
        if isCamouflaged, camoMarkings {
            var pal = living.palette(time: time, surroundings: surroundings, accent: surroundings.darker(0.1))
            pal.quietAccent = true
            return pal
        }
        let accent = accentRGB
        switch skin {
        case .coat:
            return Palette(body: coat.body, legs: coat.legs, accent: accent)
        case .custom:
            return Palette(body: custom.body, legs: custom.legs, accent: accent)
        case .gradient:
            let p = Paint(stops: gradient.stops, direction: gradient.direction)
            return Palette.painted(p, accent: accent)
        case .customGradient:
            var p = Paint(stops: customGradient.stops, direction: customGradient.direction)
            if customGradient.shimmer { p.phase = sin(time * 0.6) * 0.18 }
            return Palette.painted(p, accent: accent)
        case .living:
            return living.palette(time: time, surroundings: surroundings, accent: accent)
        }
    }
}

extension Palette {
    /// A palette for a paint: outline and eyes from its average colour.
    static func painted(_ paint: Paint, accent: RGB, legTones: [RGB]? = nil, sheen: CGFloat = 1) -> Palette {
        let avg = paint.average
        var pal = Palette(body: avg, legs: avg.darker(0.12), accent: accent, paint: paint)
        pal.legTones = legTones
        pal.sheen = sheen
        return pal
    }
}

extension LivingCoat {
    func palette(time t: CGFloat, surroundings: RGB, accent: RGB) -> Palette {
        switch self {
        case .rainbow:
            var p = Paint(stops: (0..<7).map { RGB.hue(CGFloat($0) / 7, sat: 0.85, val: 0.95) }, direction: .along)
            p.wraps = true
            p.repeats = 1.2
            p.phase = t * 0.25
            return .painted(p, accent: accent, sheen: 0.5)
        case .lava:
            var p = Paint(stops: [RGB(0.98, 0.86, 0.22), RGB(0.98, 0.42, 0.08), RGB(0.72, 0.10, 0.04), RGB(0.98, 0.42, 0.08)], direction: .diagonal)
            p.wraps = true
            p.repeats = 1.6
            p.phase = t * 0.18
            let crust = RGB(0.16, 0.08, 0.06)
            p.texture = .crust(crust, t: t)
            var pal = Palette.painted(p, accent: accent, legTones: [crust.lighter(0.08), RGB(0.42, 0.14, 0.06), crust.lighter(0.16)], sheen: 0.3)
            pal.outline = RGB(0.10, 0.04, 0.03).cg
            pal.outlineFar = RGB(0.06, 0.02, 0.02).cg
            pal.eyeDark = RGB(0.10, 0.04, 0.03).cg
            return pal
        case .camo:
            // Its base is whatever is behind it; the blotches are that
            // colour pushed a little either way, so it still reads as a
            // spider up close and melts away from across the room.
            // Every shade is a fixed step from the base, whatever the base:
            // one that switched from darker to lighter on a dark enough
            // background would flash as the colour behind it drifted past
            // the switch.
            let base = surroundings
            // (Blotches kept faint: it reads as one colour, the colour of
            // what is behind it, with just enough pattern to be a spider.)
            let tones = [base.darker(0.07), base.lighter(0.06), base.darker(0.11)]
            var p = Paint(stops: [base, base.mix(tones[0], 0.4), base], direction: .down)
            p.texture = .blotches(tones, drift: t)
            // The legs are the one colour, all of them, all the time.
            var pal = Palette.painted(p, accent: accent, legTones: [base.darker(0.04)], sheen: 0.35)
            // The outline just a shade darker than the body, always.
            pal.outline = base.darker(0.14).cg
            pal.outlineFar = base.darker(0.2).cg
            pal.bodyLight = base.lighter(0.2).cg
            pal.eyeDark = base.darker(0.72).cg
            return pal
        case .galaxy:
            var p = Paint(stops: [RGB(0.08, 0.06, 0.22), RGB(0.30, 0.12, 0.46), RGB(0.10, 0.20, 0.50), RGB(0.08, 0.06, 0.22)], direction: .diagonal)
            p.wraps = true
            p.repeats = 1.3
            p.phase = t * 0.06
            p.texture = .stars(RGB(1, 0.98, 0.92), t: t, count: 16)
            var pal = Palette.painted(p, accent: accent, sheen: 0.4)
            pal.outline = RGB(0.36, 0.30, 0.56).cg
            pal.outlineFar = RGB(0.26, 0.22, 0.42).cg
            return pal
        case .ocean:
            var p = Paint(stops: [RGB(0.10, 0.36, 0.62), RGB(0.24, 0.72, 0.78), RGB(0.86, 0.96, 0.98), RGB(0.24, 0.72, 0.78)], direction: .down)
            p.wraps = true
            p.repeats = 1.5
            p.phase = -t * 0.35
            return .painted(p, accent: accent, sheen: 0.4)
        case .aurora:
            var p = Paint(stops: [RGB(0.10, 0.14, 0.30), RGB(0.16, 0.80, 0.56), RGB(0.42, 0.28, 0.72), RGB(0.16, 0.62, 0.80)], direction: .diagonal)
            p.wraps = true
            p.repeats = 1.4
            p.phase = t * 0.12 + sin(t * 0.7) * 0.08
            var pal = Palette.painted(p, accent: accent, sheen: 0.5)
            pal.outline = RGB(0.12, 0.16, 0.30).cg
            pal.outlineFar = RGB(0.08, 0.10, 0.22).cg
            return pal
        case .disco:
            let h = (t * 0.08).truncatingRemainder(dividingBy: 1)
            let body = RGB.hue(h, sat: 0.75, val: 0.92)
            return Palette(body: body, legs: RGB.hue(h + 0.06, sat: 0.8, val: 0.78), accent: accent)
        case .fire:
            let flick = sin(t * 9.1) * 0.05 + sin(t * 13.7) * 0.035
            var p = Paint(stops: [RGB(0.98, 0.94, 0.42), RGB(0.98, 0.58, 0.10), RGB(0.86, 0.18, 0.06), RGB(0.30, 0.06, 0.04)], direction: .down)
            p.phase = -0.1 + flick
            p.repeats = 1.15
            var pal = Palette.painted(p, accent: accent, sheen: 0.3)
            pal.outline = RGB(0.34, 0.08, 0.04).cg
            pal.outlineFar = RGB(0.24, 0.05, 0.03).cg
            return pal
        case .frost:
            var p = Paint(stops: [RGB(0.90, 0.97, 1.0), RGB(0.68, 0.86, 0.98), RGB(0.86, 0.94, 1.0)], direction: .diagonal)
            p.phase = sin(t * 0.5) * 0.1
            p.texture = .stars(RGB(1, 1, 1), t: t * 1.6, count: 12)
            var pal = Palette.painted(p, accent: accent, sheen: 0.7)
            pal.outline = RGB(0.44, 0.60, 0.76).cg
            pal.outlineFar = RGB(0.36, 0.50, 0.66).cg
            pal.eyeDark = RGB(0.16, 0.26, 0.42).cg
            return pal
        case .toxic:
            let pulse = 0.5 + 0.5 * sin(t * 2.4)
            let glow = RGB(0.56, 1.0, 0.18).mix(RGB(0.30, 0.78, 0.10), 1 - pulse)
            var p = Paint(stops: [RGB(0.12, 0.16, 0.10), RGB(0.16, 0.26, 0.12)], direction: .down)
            p.texture = .blotches([glow, glow.darker(0.2), glow.lighter(0.25)], drift: t * 0.8)
            var pal = Palette.painted(p, accent: accent, legTones: [RGB(0.16, 0.22, 0.12), glow.darker(0.35), RGB(0.16, 0.22, 0.12)], sheen: 0.3)
            pal.outline = RGB(0.08, 0.10, 0.06).cg
            pal.outlineFar = RGB(0.05, 0.06, 0.04).cg
            pal.eyeDark = glow.darker(0.5).cg
            return pal
        case .pearl:
            var p = Paint(stops: (0..<6).map { RGB.hue(CGFloat($0) / 6, sat: 0.22, val: 0.98) }, direction: .diagonal)
            p.wraps = true
            p.repeats = 0.8
            p.phase = t * 0.05
            var pal = Palette.painted(p, accent: accent, sheen: 0.9)
            pal.outline = RGB(0.62, 0.56, 0.62).cg
            pal.outlineFar = RGB(0.52, 0.46, 0.52).cg
            pal.eyeDark = RGB(0.30, 0.24, 0.32).cg
            return pal
        case .candy:
            let red = RGB(0.88, 0.16, 0.20), white = RGB(0.99, 0.97, 0.95)
            var p = Paint(stops: [red, red, white, white], direction: .diagonal)
            p.wraps = true
            p.repeats = 3
            p.phase = t * 0.3
            var pal = Palette.painted(p, accent: accent, sheen: 0.4)
            pal.outline = RGB(0.42, 0.08, 0.10).cg
            pal.outlineFar = RGB(0.30, 0.05, 0.07).cg
            return pal
        case .storm:
            // Grey cloud; every few seconds a flash, with a bolt on the
            // abdomen at its brightest.
            let cycle = t.truncatingRemainder(dividingBy: 5.3)
            let flash = cycle < 0.35 ? max(0, sin(cycle / 0.35 * .pi)) : (cycle > 0.5 && cycle < 0.62 ? 0.5 : 0)
            var p = Paint(stops: [RGB(0.36, 0.38, 0.44), RGB(0.22, 0.24, 0.30), RGB(0.30, 0.32, 0.38)], direction: .down)
            p.phase = sin(t * 0.4) * 0.06
            p.flash = flash * 0.55
            p.texture = .bolt(flash)
            var pal = Palette.painted(p, accent: accent, sheen: 0.5)
            pal.outline = RGB(0.14, 0.15, 0.18).lighter(flash * 0.4).cg
            pal.outlineFar = RGB(0.10, 0.11, 0.14).cg
            return pal
        case .chrome:
            var p = Paint(stops: [RGB(0.62, 0.64, 0.68), RGB(0.98, 0.98, 1.0), RGB(0.40, 0.42, 0.48), RGB(0.86, 0.88, 0.92), RGB(0.62, 0.64, 0.68)], direction: .diagonal)
            p.wraps = true
            p.repeats = 1.1
            p.phase = t * 0.2
            var pal = Palette.painted(p, accent: accent, sheen: 0.2)
            pal.outline = RGB(0.22, 0.23, 0.26).cg
            pal.outlineFar = RGB(0.16, 0.17, 0.20).cg
            return pal
        case .webSlinger:
            // Red over a blue belly, black webbing; blue upper legs and red
            // boots.
            let red = RGB(0.84, 0.10, 0.12), blue = RGB(0.10, 0.24, 0.66)
            var p = Paint(stops: [red, red, red, blue], direction: .down)
            p.texture = .webbing(RGB(0.06, 0.04, 0.05))
            var pal = Palette.painted(p, accent: accent, legTones: [blue, red], sheen: 0.45)
            pal.outline = RGB(0.10, 0.04, 0.05).cg
            pal.outlineFar = RGB(0.07, 0.03, 0.04).cg
            pal.eyeDark = RGB(0.06, 0.04, 0.05).cg
            return pal
        case .skeleton:
            let bone = RGB(0.93, 0.90, 0.82)
            var p = Paint(stops: [bone.lighter(0.3), bone, RGB(0.80, 0.76, 0.66)], direction: .down)
            p.texture = .ribcage(RGB(0.13, 0.11, 0.12))
            var pal = Palette.painted(p, accent: accent, legTones: [bone], sheen: 0.5)
            pal.outline = RGB(0.30, 0.27, 0.24).cg
            pal.outlineFar = RGB(0.22, 0.20, 0.18).cg
            pal.eyeDark = RGB(0.07, 0.06, 0.07).cg
            pal.limbs = .bones
            return pal
        case .zombie:
            var p = Paint(stops: [RGB(0.60, 0.70, 0.50), RGB(0.54, 0.64, 0.44), RGB(0.40, 0.50, 0.34)], direction: .down)
            p.texture = .rot([RGB(0.40, 0.47, 0.30), RGB(0.47, 0.40, 0.42), RGB(0.34, 0.42, 0.27)],
                             stitch: RGB(0.14, 0.10, 0.09), bone: RGB(0.92, 0.88, 0.78), drift: t * 0.25)
            var pal = Palette.painted(p, accent: accent, legTones: [RGB(0.48, 0.58, 0.40), RGB(0.42, 0.52, 0.35)], sheen: 0.25)
            pal.outline = RGB(0.18, 0.22, 0.14).cg
            pal.outlineFar = RGB(0.13, 0.16, 0.10).cg
            pal.eyeDark = RGB(0.12, 0.10, 0.10).cg
            pal.limbs = .stitched(RGB(0.14, 0.10, 0.09), bandage: RGB(0.84, 0.80, 0.66))
            return pal
        case .robot:
            // The joints and eyes breathe a little; the lights on its back
            // sweep to and fro.
            let pulse = 0.5 + 0.5 * sin(t * 2.6)
            let glow = RGB(0.30, 0.88, 1.0)
            var p = Paint(stops: [RGB(0.86, 0.88, 0.92), RGB(0.66, 0.69, 0.74), RGB(0.50, 0.53, 0.58)], direction: .diagonal)
            p.texture = .plating(seam: RGB(0.24, 0.26, 0.30), light: glow, t: t)
            var pal = Palette.painted(p, accent: accent, legTones: [RGB(0.72, 0.74, 0.79), RGB(0.62, 0.65, 0.70)], sheen: 0.55)
            pal.outline = RGB(0.18, 0.19, 0.22).cg
            pal.outlineFar = RGB(0.13, 0.14, 0.16).cg
            pal.eyeDark = RGB(0.05, 0.07, 0.10).cg
            pal.eyeGlow = glow.lighter(pulse * 0.3)
            pal.limbs = .machine(joint: RGB(0.26, 0.28, 0.33), glow: glow.lighter(pulse * 0.3))
            return pal
        case .legKey:
            var pal = Palette(body: RGB(0.80, 0.80, 0.82), legs: RGB(0.6, 0.6, 0.6), accent: accent)
            pal.legKey = Palette.legKeyColours
            return pal
        }
    }
}
