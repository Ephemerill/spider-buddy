import AppKit
import CoreGraphics

/// Draws the spider from a pose, in body-local units:
///   +x is forward (the way it faces), +y is to its left.
/// One local unit is one point at scale 1. The whole critter is ~46 units long.
enum SpiderRenderer {

    // MARK: Palette (sampled from the reference art)

    static let outline   = CGColor(red: 0.298, green: 0.180, blue: 0.086, alpha: 1)
    static let bodyFill  = CGColor(red: 0.878, green: 0.604, blue: 0.333, alpha: 1)
    static let bodyLight = CGColor(red: 0.945, green: 0.729, blue: 0.486, alpha: 1)
    static let headFill  = CGColor(red: 0.898, green: 0.655, blue: 0.392, alpha: 1)
    static let legFill   = CGColor(red: 0.788, green: 0.518, blue: 0.278, alpha: 1)
    static let legLight  = CGColor(red: 0.855, green: 0.596, blue: 0.345, alpha: 1)
    /// Legs on the far side of the body sit in its shadow.
    static let legFar    = CGColor(red: 0.690, green: 0.435, blue: 0.220, alpha: 1)
    static let outlineFar = CGColor(red: 0.255, green: 0.150, blue: 0.070, alpha: 1)
    static let eyeDark   = CGColor(red: 0.239, green: 0.129, blue: 0.055, alpha: 1)
    static let white     = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

    /// Palettes are derived from the look, so the still ones are cached;
    /// a living coat is worked out afresh every frame.
    private static var paletteCache: [SpiderLook: Palette] = [:]
    /// (The spider is drawn off the main thread — see `SpriteDrawer` — while
    /// the main thread may draw it too: the caches are shared between them.)
    private static let cacheLock = NSLock()
    static func palette(for look: SpiderLook, time: CGFloat = 0, surroundings: RGB = SpiderPose.defaultSurroundings) -> Palette {
        if look.isAnimated { return look.palette(time: time, surroundings: surroundings) }
        var key = look
        key.hat = .none; key.accessory = .none; key.eyes = .classic; key.brows = .none; key.fangs = .none
        key.body = .classic; key.fuzz = 0; key.faceOverLegs = true; key.pattern = .plain
        cacheLock.lock()
        let cached = paletteCache[key]
        cacheLock.unlock()
        if let cached { return cached }
        let p = look.palette(time: 0, surroundings: surroundings)
        cacheLock.lock()
        if paletteCache.count > 64 { paletteCache.removeAll() }
        paletteCache[key] = p
        cacheLock.unlock()
        return p
    }

    // MARK: Metrics
    //
    // The spider is drawn in profile, standing on a ledge: +x is the way it is
    // facing, +y is up off the ledge, and the origin is the body centre. Its
    // feet reach down to `ground`. Seen from the side, a spider on a shelf
    // reads as standing on the shelf; seen from above it reads as crawling
    // across whatever is behind it.

    static let ground: CGFloat = -22
    /// What the body leans about: a point between the hips.
    static let leanPivot = V2(1, -8)
    static let abdomen = (c: V2(-14.0, 3.0), rx: CGFloat(14.0), ry: CGFloat(13.0))
    static let head    = (c: V2(9.5, 0.5), r: CGFloat(13.0))

    /// Face is turned three-quarters toward the viewer, so all four front eyes
    /// show even though the body is in profile.
    static let eyes: [(c: V2, r: CGFloat, big: Bool)] = [
        (V2(16.2, 1.2), 4.7, true),     // near anterior median
        (V2(10.0, 3.6), 3.8, true),     // far anterior median
        (V2(19.6, 6.4), 2.5, false),    // near lateral
        (V2(5.6, 7.0), 2.1, false),     // far lateral
    ]

    // MARK: Leg rig

    struct LegRig {
        var hip: V2
        var knee: V2
        var foot: V2
    }

    /// The classic side-on spider silhouette: each leg rises from the hip to a
    /// knee above the body line and drops to the ledge. Near-side legs are
    /// drawn in front of the body, far-side legs behind it and a shade darker,
    /// with the feet staggered so all eight are visible.
    static let nearLegs: [LegRig] = [
        LegRig(hip: V2(9, -9), knee: V2(24, 2), foot: V2(30, ground)),     // reaches ahead of the face
        LegRig(hip: V2(6, -10), knee: V2(15, -8), foot: V2(18, ground)),   // short, tucked under the chin
        LegRig(hip: V2(1, -10), knee: V2(-6, -5), foot: V2(-6, ground)),
        LegRig(hip: V2(-3, -9), knee: V2(-17, -1), foot: V2(-24, ground)),
    ]
    static let farLegs: [LegRig] = [
        LegRig(hip: V2(7, -7), knee: V2(21, 5), foot: V2(26, ground)),
        LegRig(hip: V2(4, -8), knee: V2(11, 1), foot: V2(13, ground)),
        LegRig(hip: V2(-1, -8), knee: V2(-11, 2), foot: V2(-13, ground)),
        LegRig(hip: V2(-5, -7), knee: V2(-21, 3), foot: V2(-30, ground)),
    ]

    /// Legs 0-3 are the near side, 4-7 the far side, front to back.
    static func rig(_ index: Int) -> LegRig {
        index < 4 ? nearLegs[index] : farLegs[index - 4]
    }
    static let legCount = 8

    // MARK: Front view
    //
    // Turning round is drawn as a real turn: the profile swings through a
    // front view (the pose of the reference art) and out the other side. Every
    // layout below is interpolated between profile and front by `profile`
    // (1 = side on, 0 = facing you).

    static let frontAbdomen = (c: V2(0, 7.0), rx: CGFloat(13.5), ry: CGFloat(12.5))
    static let frontHead    = (c: V2(0, -1.0), r: CGFloat(13.0))
    /// Same order as `eyes`: near AME, far AME, near lateral, far lateral.
    static let frontEyes: [(c: V2, r: CGFloat, big: Bool)] = [
        (V2(4.8, 0.2), 4.5, true),
        (V2(-4.8, 0.2), 4.5, true),
        (V2(11.6, 1.4), 2.9, false),
        (V2(-11.6, 1.4), 2.9, false),
    ]
    /// Indexed like the profile rig. Each leg's front-view spot is the one
    /// nearest its profile spot, so feet only shuffle a few units in a turn;
    /// and the layout is symmetric under i <-> 7-i, which is what lets the
    /// sprite mirror at the front view without any foot jumping.
    static let frontLegs: [LegRig] = [
        LegRig(hip: V2(8, -8), knee: V2(31, -4), foot: V2(38, ground)),
        LegRig(hip: V2(7, -9), knee: V2(18, 0), foot: V2(22, ground)),
        LegRig(hip: V2(-5, -9), knee: V2(-11, -3), foot: V2(-14, ground)),
        LegRig(hip: V2(-8, -8), knee: V2(-25, -1), foot: V2(-31, ground)),
        LegRig(hip: V2(8, -8), knee: V2(25, -1), foot: V2(31, ground)),
        LegRig(hip: V2(5, -9), knee: V2(11, -3), foot: V2(14, ground)),
        LegRig(hip: V2(-7, -9), knee: V2(-18, 0), foot: V2(-22, ground)),
        LegRig(hip: V2(-8, -8), knee: V2(-31, -4), foot: V2(-38, ground)),
    ]

    static func rig(_ index: Int, profile: CGFloat, look: SpiderLook = SpiderLook()) -> LegRig {
        let a = rig(index), b = frontLegs[index]
        let f = clamp(profile, 0, 1)
        var r = LegRig(hip: V2.lerp(b.hip, a.hip, f), knee: V2.lerp(b.knee, a.knee, f),
                       foot: V2.lerp(b.foot, a.foot, f))
        // Leg styles stretch or shorten the reach from the hip; the feet stay
        // on the ledge, so a long-legged spider stands wider and higher-kneed.
        let m = look.legMetrics
        if m.reach != 1 || m.knee != 0 {
            r.foot.x = r.hip.x + (r.foot.x - r.hip.x) * m.reach
            r.knee = r.hip + (r.knee - r.hip) * m.reach + V2(0, m.knee)
        }
        return r
    }

    /// Abdomen and head metrics for a body shape, in profile.
    static func abdomen(for look: SpiderLook) -> (c: V2, rx: CGFloat, ry: CGFloat) {
        let m = look.bodyMetrics
        return (abdomen.c, abdomen.rx * m.arx, abdomen.ry * m.ary)
    }
    static func head(for look: SpiderLook) -> (c: V2, r: CGFloat) {
        (head.c, head.r * look.bodyMetrics.head)
    }

    /// Balled up for a roll, the body folds at the waist: the head tips
    /// down and under toward the abdomen and the abdomen tips to meet it,
    /// so the two make one lump with the legs wrapped round it. This is
    /// where the lump's middle ends up, in sprite space.
    static let ballCentre = V2(-6, -5)
    static let neck = V2(-2, 0)
    static func foldHead(_ pose: SpiderPose, profile f: CGFloat, in ctx: CGContext) {
        let b = pose.ball * f
        guard b > 0.001 else { return }
        ctx.translateBy(x: neck.x, y: neck.y)
        ctx.rotate(by: -1.2 * b)
        ctx.scaleBy(x: 1 - 0.15 * b, y: 1 - 0.15 * b)
        ctx.translateBy(x: -neck.x - 3 * b, y: -neck.y)
    }

    /// Eased blend so the turn dwells briefly at the front view.
    static func profileAmount(yaw: CGFloat) -> CGFloat {
        smoothstep(abs(yaw))
    }

    /// Where the knee goes for a leg whose foot has moved away from its rest
    /// position: the rest shape swung about the hip and stretched to reach.
    /// A leg in the air folds up — the crook deepens rather than the limb
    /// lengthening — which is what a raised leg looks like.
    static func knee(leg index: Int, hip: V2, foot: V2, lift: CGFloat, profile: CGFloat = 1,
                     look: SpiderLook = SpiderLook()) -> V2 {
        let r = rig(index, profile: profile, look: look)
        let restVec = r.foot - r.hip
        let curVec = foot - hip
        let restLen = max(restVec.length, 0.01)
        let swing = angleDelta(restVec.angle, curVec.angle)
        let reach = clamp(curVec.length / restLen, 0.5, 1.3)
        var off = (r.knee - r.hip).rotated(by: swing) * reach
        if reach < 1 {
            // Closer in than it stands: the leg folds — thigh and shin keep
            // their lengths and the knee rises — rather than the whole leg
            // shrinking. (At its standing reach this is the rest shape
            // exactly, so there is no seam.)
            let a = max((r.knee - r.hip).length, 1)
            let b = max((r.foot - r.knee).length, 1)
            let dist = max(curVec.length, 0.01)
            let dir = curVec / dist
            let d = clamp(dist, abs(a - b) + 0.5, a + b - 0.5)
            let x = (a * a - b * b + d * d) / (2 * d)
            let h = max(a * a - x * x, 0).squareRoot()
            let side: CGFloat = restVec.cross(r.knee - r.hip) >= 0 ? 1 : -1
            off = dir * x + dir.perp * (h * side)
        }
        if lift > 0.001 {
            let bulge: CGFloat = restVec.cross(r.knee - r.hip) >= 0 ? 1 : -1
            off = off.rotated(by: bulge * lift * 0.18)
        }
        return hip + off
    }

    /// Two-bone IK for a leg holding something: femur and tibia keep their
    /// rest lengths and the knee goes to whichever side of the hip-foot line
    /// `away` points, so a leg wrapped round a thread bends outward from it.
    /// Beyond full stretch the knee sits on the line and the tibia reaches.
    static func kneeIK(leg index: Int, hip: V2, foot: V2, away: V2, profile: CGFloat = 1,
                       look: SpiderLook = SpiderLook()) -> V2 {
        let r = rig(index, profile: profile, look: look)
        let a = max((r.knee - r.hip).length, 1)
        let b = max((r.foot - r.knee).length, 1)
        var d = foot - hip
        var dist = d.length
        if dist < 0.01 { d = V2(1, 0); dist = 1 }
        let dir = d / dist
        let reach = clamp(dist, abs(a - b) + 0.5, a + b - 0.5)
        let x = (a * a - b * b + reach * reach) / (2 * reach)
        let h = max(a * a - x * x, 0).squareRoot()
        let perp = dir.perp
        // Which way it bends, eased through a straight leg where the line
        // swings past `away`, rather than snapping from one side to the
        // other in a frame.
        let side = clamp(perp.dot(away.normalized) / 0.35, -1, 1)
        return hip + dir * x + perp * (h * side)
    }

    // MARK: Legs in the round (the new leg system)
    //
    // The new leg system (`Gait.newLegs`) is a spider in three dimensions.
    // Each leg is always the same leg — its front, front middle, back
    // middle and back leg on either side — from a hip fixed on the body to
    // a foot planted in the world, with its knee where its own thigh and
    // shin put it. Nothing about a leg depends on which way it is seen
    // from: the body turns about its upright axis, really turns, and the
    // legs are simply drawn from wherever that leaves them — each where it
    // is, the nearer over the further. Past the front view the sprite is
    // mirrored and each leg carries on in its twin's slot on the other side
    // (i <-> i+4), the same leg in the same place.
    //
    // The body's own frame: x the way it faces, y up, z out to its near
    // side (toward you, side on). The far side mirrors the near side. The
    // view is from a touch behind and a touch above (`viewTurn`,
    // `viewRise`), which is what sets the far legs a little back and up
    // from the near ones, side on.

    /// How far out to its side each leg's hip is, front to back.
    static let roundHipOut: [CGFloat] = [5, 6, 6, 5]
    /// How far along the body each leg's hip is, front to back: in a row
    /// under it, each a good leg's width from the next. (Two hips nearer
    /// than their thighs are wide are drawn over one another where they
    /// start, whichever way the body is turned — and which is over which
    /// there changes as it turns.)
    static let roundHipAlong: [CGFloat] = [13, 6.5, 0, -6]
    /// Where each foot stands, from where the classic leg's hip is drawn:
    /// along the body and out to its own side (a classic leg's; leg styles
    /// scale it with their reach).
    /// One stance, whichever way it is seen from: the long front legs
    /// reach forward and well out to the side, the back legs back and out,
    /// and the short middle legs stand straight out to the side between
    /// them — every leg in a sector of its own round the body, well clear
    /// of the next, so that two legs are only ever as near you as each
    /// other where they point either side of straight toward you, and
    /// neither is drawn over the other. Side on, each middle leg stands in
    /// under the arch of the long leg beside it, nearer you than its
    /// thigh; face on, the front legs arch out wide either side of the
    /// face, nearest, with the rest standing in behind them.
    static let roundStance: [(along: CGFloat, out: CGFloat)] = [(27, 24), (5.5, 13.5), (-6, 16), (-19, 17)]
    /// How much longer than the classic leg's the front legs' bones are:
    /// they stand out to the side as well as forward, and side on look as
    /// long as the classic ones.
    static let roundFrontBones: CGFloat = 1.1
    /// The middle legs' thigh and shin (a classic leg's; leg styles scale
    /// them with their reach): a little shorter than the front and back
    /// legs', as a real spider's are.
    static let roundMiddleBones: (thigh: CGFloat, shin: CGFloat) = (14, 16)
    /// The most of its length a leg is let out to, standing at rest: the
    /// stance is drawn in to this for a leg style too short to reach it.
    static let roundStandReach: CGFloat = 0.8
    /// How far out of the head's surface a hip on it stands.
    static let roundHipProud: CGFloat = 0.3
    /// The view's own small turn, side on (radians, from a little behind),
    /// gone face on; and how much higher a point is drawn for every unit
    /// it is further away (the view is from a little above).
    static let viewTurn: CGFloat = 0.11
    static let viewRise: CGFloat = 0.1
    /// One leg in the body's own frame, standing: hip, knee and foot, and
    /// its thigh and shin.
    struct LegRig3D {
        var hip: V3
        var knee: V3
        var foot: V3
        var thigh: CGFloat
        var shin: CGFloat
        /// Which way its knee bends, standing: square to the hip-to-foot
        /// line, toward the knee.
        var bend: V3
        /// Where its foot stands, side on.
        var stand: V3
        /// Which way out from the body its foot stands, seen from above.
        var out: V2 { V2(foot.x - hip.x, foot.z - hip.z).normalized }
        var length: CGFloat { thigh + shin }
    }

    /// How far round toward you the legs are turned for a yaw: 0 side on,
    /// pi/2 face on — the angle whose cosine is how side on the body is
    /// drawn, so legs and body turn together.
    static func legTurn(yaw: CGFloat) -> CGFloat { acos(clamp(profileAmount(yaw: yaw), 0, 1)) }

    /// The turn the view puts on a body turned `psi` round: `psi`, less the
    /// view's own slant side on.
    static func viewAngle(_ psi: CGFloat) -> CGFloat { psi - viewTurn * cos(psi) }
    /// The body's frame to the sprite's, and back (both 3D).
    static func toSprite3D(_ p: V3, turn psi: CGFloat) -> V3 { p.turned(by: viewAngle(psi)) }
    static func toBody3D(_ p: V3, turn psi: CGFloat) -> V3 { p.turned(by: -viewAngle(psi)) }
    /// Where a sprite-space point is drawn: raised the further back it is.
    /// A foot is drawn where it stands, on the edge.
    static func drawn(_ p: V3) -> V2 { V2(p.x, p.y - viewRise * p.z) }

    private static var rig3DCache: [Int: [LegRig3D]] = [:]
    private static let rig3DLock = NSLock()

    /// Leg `i` (0-3 near side, 4-7 far, front to back) in the body's own
    /// frame, for this look's legs.
    static func rig3D(_ i: Int, look: SpiderLook = SpiderLook()) -> LegRig3D {
        let m = look.legMetrics
        let headR = head.r * look.bodyMetrics.head
        let key = (Int((m.reach * 1000).rounded()) &* 100_003 &+ Int((m.knee * 1000).rounded())) &* 10_007 &+ Int((headR * 100).rounded())
        rig3DLock.lock()
        if let legs = rig3DCache[key] { rig3DLock.unlock(); return legs[i] }
        rig3DLock.unlock()
        var legs: [LegRig3D] = []
        for j in 0..<legCount {
            let k = j % 4
            let c = nearLegs[k]
            // The hip: where the classic rig draws it side on (the view is
            // turned by -viewTurn there: a body-frame point (x, z) is drawn
            // at x cos b + z sin b, and is z cos b - x sin b toward you).
            let b = viewTurn, cb = cos(b), sb = sin(b)
            let hz = roundHipOut[k]
            let hx = (c.hip.x - hz * sb) / cb
            let root = V3(hx, c.hip.y + viewRise * (hz * cb - hx * sb), hz)
            let along = roundHipAlong[k]
            // A leg joins the body on its surface, not inside it: a hip
            // that would be inside the ball of the head is out on it, the
            // way it was from the head's middle. (Inside, how much of the
            // thigh the head hid would change with every move of the leg
            // and tip of the head — the leg seen to come out of the head
            // now here, now there. On it, a leg starts at one spot on the
            // head, whatever it does.)
            let ball = V3(head.c.x / cb, head.c.y - viewRise * head.c.x * sb / cb, 0)
            var hip = V3(along, root.y, hz)
            let fromBall = hip - ball
            if fromBall.length < headR + roundHipProud, fromBall.length > 0.01 {
                hip = ball + fromBall * ((headR + roundHipProud) / fromBall.length)
            }
            // Its bones: the classic leg's as drawn side on, for this style
            // (longer or shorter, its knee higher or lower); the middle
            // legs' their own.
            var thigh: CGFloat, shin: CGFloat
            if k == 1 || k == 2 {
                thigh = roundMiddleBones.thigh * m.reach
                shin = roundMiddleBones.shin * m.reach
            } else {
                let knee2 = c.hip + (c.knee - c.hip) * m.reach + V2(0, m.knee)
                let foot2 = V2(c.hip.x + (c.foot.x - c.hip.x) * m.reach, c.foot.y)
                thigh = knee2.distance(to: c.hip)
                shin = foot2.distance(to: knee2)
                if k == 0 { thigh *= roundFrontBones; shin *= roundFrontBones }
            }
            // Where it stands: the one stance, as far out as the style
            // reaches — never further than the leg comfortably lets out.
            var flat = V2(roundStance[k].along, roundStance[k].out) * m.reach
            // (Measured from where the classic hip is, so the feet stand
            // where they always have, wherever on the head the hip is.)
            let drop = root.y - ground
            let most = max(pow((thigh + shin) * roundStandReach, 2) - drop * drop, 16).squareRoot()
            if flat.length > most { flat = flat * (most / flat.length) }
            let foot = V3(root.x + flat.x, ground, root.z + flat.y)
            // Its knee, standing: up, in the upright plane through hip and
            // foot.
            let knee = knee3D(hip: hip, foot: foot, thigh: thigh, shin: shin,
                              pole: standingPole(out: V2(foot.x - hip.x, foot.z - hip.z).normalized))
            let line = (foot - hip).normalized
            let off = (knee - hip) - line * (knee - hip).dot(line)
            let sign: CGFloat = j < 4 ? 1 : -1
            func side(_ p: V3) -> V3 { V3(p.x, p.y, p.z * sign) }
            legs.append(LegRig3D(hip: side(hip), knee: side(knee), foot: side(foot),
                                 thigh: thigh, shin: shin,
                                 bend: side(off.normalized), stand: side(foot)))
        }
        rig3DLock.lock()
        if rig3DCache.count > 32 { rig3DCache.removeAll() }
        rig3DCache[key] = legs
        rig3DLock.unlock()
        return legs[i]
    }

    /// Where leg `i` stands, in the body's own frame: the same place
    /// however the body is turned (`psi` is not looked at — a real spider's
    /// stance does not depend on where it is seen from).
    static func standingFoot3D(_ i: Int, look: SpiderLook = SpiderLook(), turn psi: CGFloat = 0) -> V3 {
        rig3D(i, look: look).stand
    }

    /// The knee of a leg in the round: thigh and shin at their own lengths
    /// (`a`, `b`), on whichever side of the hip-to-foot line `pole` points —
    /// up and out from the body, for a standing leg: over the foot, in the
    /// upright plane through hip and foot, as it stands; folded out to its
    /// side when the foot is right under the hip.
    static func knee3D(hip: V3, foot: V3, thigh a: CGFloat, shin b: CGFloat, pole: V3) -> V3 {
        var d = foot - hip
        var dist = d.length
        if dist < 0.01 { d = V3(0, -1, 0); dist = 1 }
        let dir = d / dist
        let reach = clamp(dist, abs(a - b) + 0.01, a + b - 0.01)
        let x = (a * a - b * b + reach * reach) / (2 * reach)
        let h = max(a * a - x * x, 0).squareRoot()
        var w = pole - dir * pole.dot(dir)
        if w.length < 1e-4 {
            // (Pointing right along the pole: any way square to the leg,
            // up if it can be.)
            w = V3(0, 1, 0) - dir * dir.y
            if w.length < 1e-4 { w = V3(1, 0, 0) - dir * dir.x }
        }
        return hip + dir * x + w.normalized * h
    }

    /// The way a standing leg's knee points: up, in the upright plane
    /// through its hip and foot — and a little out from the body the way
    /// its foot stands (`out`, seen from above, in the frame the leg is
    /// in), so a foot drawn right in under its hip still has its knee out
    /// to the side rather than nowhere in particular.
    static func standingPole(out: V2) -> V3 { V3(out.x * 0.15, 1, out.y * 0.15) }

    /// A smooth curve through the line's points, in world space; a plain
    /// sagging thread when there are none.
    static func silkPath(_ pose: SpiderPose, origin: V2 = .zero) -> CGPath? {
        guard let web = pose.web else { return nil }
        let p = CGMutablePath()
        let pts = pose.webPoints.count >= 2 ? pose.webPoints : [web.anchor, pose.silkAttach]
        let a = (pts[0] - origin).point
        if pts.count == 2 {
            let b = (pts[1] - origin).point
            let sag = 4 + web.slack * 36
            p.move(to: a)
            p.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - sag))
        } else {
            // Catmull-Rom through the points, as cubic Beziers.
            p.move(to: a)
            let n = pts.count
            for i in 0..<(n - 1) {
                let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, n - 1)]
                let c1 = p1 + (p2 - p0) / 6, c2 = p2 - (p3 - p1) / 6
                p.addCurve(to: (p2 - origin).point, control1: (c1 - origin).point, control2: (c2 - origin).point)
            }
        }
        // Anchor tuft
        for i in 0..<3 {
            let ang = CGFloat(i) * 2.1 + 0.5
            p.move(to: a)
            p.addLine(to: CGPoint(x: a.x + cos(ang) * 4.5, y: a.y + sin(ang) * 3.0))
        }
        return p
    }

    /// The stretch of line it is holding, drawn in the sprite between the
    /// far legs and the body, so the far feet sit behind it and the near
    /// feet in front. With it, any loose silk trailing from the spinnerets.
    private static func drawThread(_ pose: SpiderPose, in ctx: CGContext) {
        guard let th = pose.thread, th.alpha > 0.01 else { return }
        let w = 1.1 / max(pose.scale, 0.2)
        ctx.setLineCap(.round)
        // Its far end runs on into the line drawn in the world, which has a
        // shadow of its own: the dark edging stops a little short of it so
        // the join does not show.
        let back = (th.a - th.b).normalized
        // Rolling over, the silk from the spinnerets comes in against the
        // belly and runs along it to the held stretch: the loop from the
        // spinnerets ends there, and hangs on from there.
        let silkEnd = pose.threadVia ?? th.a
        let endBack = pose.threadVia.map { ($0 - th.a).normalized } ?? back
        func line(to end: V2) -> CGPath {
            let p = CGMutablePath()
            p.move(to: th.a.point)
            p.addLine(to: end.point)
            if let from = pose.threadFrom {
                // The silk it has hauled in: out of the tip of its abdomen,
                // and round in a loop into the line under its feet.
                p.move(to: from.point)
                p.addQuadCurve(to: silkEnd.point, control: (from + endBack * max((silkEnd - from).dot(endBack), 4)).point)
                if pose.threadVia != nil { p.addLine(to: th.a.point) }
            }
            return p
        }
        let full = th.a.distance(to: th.b)
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: Double(0.28 * th.alpha)))
        ctx.setLineWidth(w * 2.4)
        ctx.addPath(line(to: th.b + back * min(5, full))); ctx.strokePath()
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: Double(0.62 * th.alpha)))
        ctx.setLineWidth(w)
        ctx.addPath(line(to: th.b)); ctx.strokePath()
        if th.tail > 0.01 {
            // A wisp of the gathered silk hanging loose below, wavering.
            let side = endBack.perp
            let t = pose.time
            let loose = 11 * th.tail
            let p = CGMutablePath()
            p.move(to: silkEnd.point)
            let c1 = silkEnd + endBack * (loose * 0.35) + side * (sin(t * 4.1) * 1.2)
            let c2 = silkEnd + endBack * (loose * 0.7) + side * (sin(t * 3.3 + 1.7) * 1.8)
            let e = silkEnd + endBack * loose + side * (sin(t * 2.6 + 0.9) * 2.4)
            p.addCurve(to: e.point, control1: c1.point, control2: c2.point)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: Double(0.45 * th.alpha * th.tail)))
            ctx.setLineWidth(w * 0.9)
            ctx.addPath(p); ctx.strokePath()
        }
    }

    /// The furthest anything is drawn from the body origin, in body units.
    /// `./build/Preview x --cliptest` measures the real figure; raise this if
    /// that ever reports it is too small.
    static let drawRadius: CGFloat = 72

    /// Side of the layer the spider is drawn into. Single source of truth: the
    /// app and the clip check both use it, so they cannot drift apart.
    static func spriteSide(for scale: CGFloat) -> CGFloat {
        max(100, (drawRadius * 2 * scale).rounded())
    }

    // MARK: Entry point

    /// `bounds` is the layer's rect; the body origin is drawn at its centre.
    static func draw(_ pose: SpiderPose, in ctx: CGContext, bounds: CGRect) {
        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.translateBy(x: bounds.midX, y: bounds.midY)
        // Normalise to y-up regardless of how the backing context is oriented.
        if ctx.ctm.d < 0 { ctx.scaleBy(x: 1, y: -1) }

        let pal = palette(for: pose.outfit, time: pose.time, surroundings: pose.surroundings)

        // Peek-a-boo, hiding: its front feet stay out in front of the
        // clip below, gripping the edge, as little dots.
        if !pose.peekGrip.isEmpty {
            let dotColour = pal.legFill
            ctx.setFillColor(dotColour)
            for g in pose.peekGrip {
                ctx.fillEllipse(in: CGRect(x: g.x - 2.2, y: g.y - 2.2, width: 4.4, height: 4.4))
            }
        }

        // Whatever falls inside a window in front of it is behind that
        // window: cut it out of everything drawn from here on.
        if !pose.hiddenBy.isEmpty {
            let big = CGRect(x: -bounds.width, y: -bounds.height, width: bounds.width * 2, height: bounds.height * 2)
            // One clip per window, so windows that overlap each other
            // don't un-cut the part they share.
            for r in pose.hiddenBy {
                let p = CGMutablePath()
                p.addRect(big)
                p.addRect(r.offsetBy(dx: -pose.pos.x, dy: -pose.pos.y).intersection(big))
                ctx.addPath(p)
                ctx.clip(using: .evenOdd)
            }
        }

        // Emotes ride above the spider in screen space, so draw them before the
        // body transform is applied.
        drawEmote(pose, in: ctx)
        drawNameTag(pose, in: ctx)
        let look = pose.outfit

        // Weather on its coat — wet, dusty, chilled — tints all of it, legs
        // and all: it is drawn into a layer of its own and washed over.
        let coat = pose.wet > 0.01 || pose.dust > 0.01 || pose.chill > 0.05
        if coat { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }

        ctx.saveGState()
        ctx.rotate(by: pose.heading)
        // `facing` is a yaw: its sign picks the mirror, its magnitude how far
        // toward profile (1) or the front view (0) the body has turned.
        let mirror: CGFloat = pose.facing >= 0 ? 1 : -1
        ctx.scaleBy(x: pose.scale * mirror, y: pose.scale)
        // Squash and stretch: along the body when leaping, vertically when it
        // lands, with the feet as the pivot so it squashes *onto* the ledge.
        ctx.translateBy(x: 0, y: ground)
        ctx.scaleBy(x: pose.stretch, y: pose.fatten)
        ctx.translateBy(x: 0, y: -ground)

        let profile = profileAmount(yaw: pose.facing)
        drawGroundShadow(pose, in: ctx)
        if pose.spin != 0 {
            // Rolling: the body turns about the middle of the ball it has
            // made of itself.
            ctx.translateBy(x: ballCentre.x, y: ballCentre.y)
            ctx.rotate(by: pose.spin)
            ctx.translateBy(x: -ballCentre.x, y: -ballCentre.y)
        }
        // The lean turns the body, face and hat about the hips; the legs are
        // drawn outside it, from hips the pose has already moved, so planted
        // feet stay on the ground while the body leans over them.
        func lean(_ ctx: CGContext) {
            let pv = leanPivot
            ctx.translateBy(x: pv.x + pose.bodyShift.x, y: pv.y + pose.bodyShift.y)
            ctx.rotate(by: pose.bodyPitch)
            ctx.translateBy(x: -pv.x, y: -pv.y)
        }
        // The far legs are always behind everything. The face goes over
        // or under the near legs as the look says; the hat is always on
        // top, since nothing reaches up past the head.
        //
        // Head and abdomen can be turned further round than the legs are
        // standing: they are drawn for their own yaw (see `upperTurn`),
        // mirrored when that is round past the front view from the legs'.
        let upper = upperTurn(pose)
        let fu = upper.f
        let hrN = lerp(frontHead.r, head.r, fu) * look.bodyMetrics.head
        func face(_ ctx: CGContext) {
            ctx.saveGState()
            lean(ctx)
            enterHead(pose, upper: upper, hr: hrN, in: ctx)
            ctx.translateBy(x: 0, y: faceLift(pose, profile: fu))
            drawFace(pose, profile: fu, look: look, pal: pal, in: ctx)
            drawFaceAccessory(pose, profile: fu, look: look, pal: pal, in: ctx)
            ctx.restoreGState()
        }
        // (Legs in the round: which are behind the body, which in front,
        // and which is over which — see `roundLayout`.)
        let layout = pose.legsInRound ? roundLayout(pose, upper: upper, hr: hrN, look: look, pal: pal, lean: lean, in: ctx) : nil
        if let layout {
            drawLegsInRound(layout, front: false, look: look, pal: pal, in: ctx)
        } else {
            drawLegs(pose, far: true, profile: profile, look: look, pal: pal, in: ctx)
        }
        ctx.saveGState()
        lean(ctx)
        drawThread(pose, in: ctx)
        if upper.flip { ctx.scaleBy(x: -1, y: 1) }
        drawBody(pose, profile: fu, flipped: upper.flip, look: look, pal: pal, in: ctx)
        ctx.restoreGState()
        func hat(_ ctx: CGContext) {
            ctx.saveGState()
            lean(ctx)
            enterHead(pose, upper: upper, hr: hrN, in: ctx)
            drawHat(pose, profile: fu, look: look, pal: pal, in: ctx)
            ctx.restoreGState()
        }
        // The near legs are in front of the hat — a front leg reaching up
        // past the head as it walks crosses in front of it, not behind —
        // and the far legs behind it, with the rest of the body. Where the
        // face goes over the near legs, a near leg is split at the head's
        // outline: the part over the head is drawn under the face, the
        // rest over the hat, each part once.
        if look.faceOverLegs {
            let head = headOutline(pose, hr: hrN, lean: lean, in: ctx)
            ctx.saveGState()
            ctx.addPath(head); ctx.clip()
            if let layout {
                drawLegsInRound(layout, front: true, look: look, pal: pal, in: ctx)
            } else {
                drawLegs(pose, far: false, profile: profile, look: look, pal: pal, in: ctx)
            }
            ctx.restoreGState()
            face(ctx)
            hat(ctx)
            ctx.saveGState()
            ctx.addRect(CGRect(x: -400, y: -400, width: 800, height: 800))
            ctx.addPath(head)
            ctx.clip(using: .evenOdd)
            if let layout {
                drawLegsInRound(layout, front: true, look: look, pal: pal, in: ctx)
            } else {
                drawLegs(pose, far: false, profile: profile, look: look, pal: pal, in: ctx)
            }
            ctx.restoreGState()
        } else {
            face(ctx)
            hat(ctx)
            if let layout {
                drawLegsInRound(layout, front: true, look: look, pal: pal, in: ctx)
            } else {
                drawLegs(pose, far: false, profile: profile, look: look, pal: pal, in: ctx)
            }
        }

        ctx.restoreGState()
        if coat {
            washCoat(pose, in: ctx)
            ctx.endTransparencyLayer()
        }
        drawSpecks(pose, in: ctx)
        ctx.restoreGState()
    }

    // MARK: Weather on it

    /// A number in 0…1 that is always the same for the same two.
    private static func hash01(_ a: Int, _ b: Int) -> CGFloat {
        let x = sin(CGFloat(a) * 12.9898 + CGFloat(b) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    /// Washes the whole of it (drawn in a layer of its own) with the
    /// weather's tint: a cold blue, sandy dust, the dark of a soaked coat.
    private static func washCoat(_ pose: SpiderPose, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setBlendMode(.sourceAtop)
        let all = CGRect(x: -600, y: -600, width: 1200, height: 1200)
        if pose.chill > 0.05 {
            ctx.setFillColor(CGColor(red: 0.6, green: 0.76, blue: 1, alpha: 0.2 * pose.chill))
            ctx.fill(all)
        }
        if pose.dust > 0.01 {
            ctx.setFillColor(CGColor(red: 0.86, green: 0.72, blue: 0.5, alpha: 0.34 * pose.dust))
            ctx.fill(all)
        }
        if pose.wet > 0.01 {
            ctx.setFillColor(CGColor(red: 0.05, green: 0.09, blue: 0.19, alpha: 0.3 * pose.wet))
            ctx.fill(all)
        }
        ctx.restoreGState()
    }

    /// Soaked: a wet shine across the top of it and beads of water standing
    /// on it — more of them the wetter it is.
    private static func drawWetCoat(_ c: V2, _ rx: CGFloat, _ ry: CGFloat, wet: CGFloat, seed: Int, in ctx: CGContext) {
        guard wet > 0.02 else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        for (k, (a0, a1, r, w, al)) in [(CGFloat(2.2), CGFloat(1.0), CGFloat(0.74), CGFloat(1.7), CGFloat(0.6)),
                                        (2.5, 1.9, 0.5, 1.1, 0.35)].enumerated() {
            let shine = CGMutablePath()
            for i in 0...10 {
                let a = a0 + (a1 - a0) * CGFloat(i) / 10
                let p = CGPoint(x: c.x + cos(a) * rx * r, y: c.y + sin(a) * ry * r)
                if i == 0 { shine.move(to: p) } else { shine.addLine(to: p) }
            }
            ctx.addPath(shine)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: al * min(wet * 1.4, 1) * (k == 0 ? 1 : 0.9)))
            ctx.setLineWidth(w)
            ctx.strokePath()
        }
        let beads = Int((wet * 9).rounded())
        for i in 0..<beads {
            let a = 0.2 + hash01(seed, i) * 2.7
            let rr = 0.5 + 0.38 * hash01(seed + 1, i)
            let p = CGPoint(x: c.x + cos(a) * rx * rr, y: c.y + sin(a) * ry * rr)
            let r = 0.9 + hash01(seed + 2, i) * 0.9
            let bead = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(CGColor(red: 0.82, green: 0.9, blue: 1, alpha: 0.5))
            ctx.fillEllipse(in: bead)
            ctx.setStrokeColor(CGColor(red: 0.22, green: 0.3, blue: 0.45, alpha: 0.4))
            ctx.setLineWidth(0.5)
            ctx.strokeEllipse(in: bead)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
            ctx.fillEllipse(in: CGRect(x: p.x - r * 0.55, y: p.y + r * 0.1, width: r * 0.6, height: r * 0.6))
        }
        ctx.restoreGState()
    }

    /// Snow settled on it: a lumpy white cap along whichever side of it is
    /// up (`up`, in this frame), thicker the more has fallen.
    private static func drawSnowCap(_ c: V2, _ rx: CGFloat, _ ry: CGFloat, amount: CGFloat, up: V2, seed: Int, in ctx: CGContext) {
        guard amount > 0.02, up.length > 0.01 else { return }
        let u = up.normalized
        let mid = atan2(u.y * ry, u.x * rx)
        let span: CGFloat = 1.45
        let steps = 24
        var outer: [CGPoint] = [], inner: [CGPoint] = []
        for k in 0...steps {
            let a = mid - span + 2 * span * CGFloat(k) / CGFloat(steps)
            let e = V2(c.x + cos(a) * rx, c.y + sin(a) * ry)
            let n = V2(cos(a) / rx, sin(a) / ry).normalized
            let face = smoothstep(clamp((n.dot(u) - 0.1) / 0.6, 0, 1))
            let lump = 1 + 0.22 * sin(a * 7 + CGFloat(seed)) + 0.12 * sin(a * 13 + CGFloat(seed) * 2)
            let thick = (1.2 + 4.8 * amount) * face * lump
            outer.append((e + n * thick).point)
            inner.append((e - n * (0.9 * face)).point)
        }
        let a = min(1, amount * 3)
        ctx.saveGState()
        let cap = CGMutablePath()
        cap.addLines(between: outer + inner.reversed())
        cap.closeSubpath()
        ctx.addPath(cap)
        ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 1, alpha: a))
        ctx.fillPath()
        // Blue in the shade where it sits on the fur, crisp along the top.
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addLines(between: inner)
        ctx.setStrokeColor(CGColor(red: 0.72, green: 0.8, blue: 0.94, alpha: 0.8 * a))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.addLines(between: outer)
        ctx.setStrokeColor(CGColor(red: 0.55, green: 0.64, blue: 0.8, alpha: 0.75 * a))
        ctx.setLineWidth(0.7)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Sand in its fur: a sprinkle of grains.
    private static func drawDust(_ c: V2, _ rx: CGFloat, _ ry: CGFloat, amount: CGFloat, seed: Int, in ctx: CGContext) {
        let n = Int(amount * 22)
        guard n > 0 else { return }
        ctx.saveGState()
        for i in 0..<n {
            let a = hash01(seed, i) * 2 * .pi
            let rr = hash01(seed + 3, i).squareRoot() * 0.85
            let r = 0.45 + hash01(seed + 4, i) * 0.5
            ctx.setFillColor(CGColor(red: 0.8 + hash01(seed + 5, i) * 0.15, green: 0.66, blue: 0.44, alpha: 0.9))
            ctx.fillEllipse(in: CGRect(x: c.x + cos(a) * rx * rr - r, y: c.y + sin(a) * ry * rr - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
    }

    /// What is falling off it: drops (drawn out as they fall), the rings
    /// where they land, snow and dust shaken off, hail glancing off it.
    private static func drawSpecks(_ pose: SpiderPose, in ctx: CGContext) {
        guard !pose.specks.isEmpty else { return }
        ctx.saveGState()
        for s in pose.specks where s.alpha > 0.01 {
            let a = s.alpha
            switch s.kind {
            case .water:
                let w = s.r, h = s.r * s.stretch
                let drop = CGRect(x: s.p.x - w, y: s.p.y - s.r, width: w * 2, height: h + s.r)
                ctx.setFillColor(CGColor(red: 0.74, green: 0.86, blue: 1, alpha: 0.85 * a))
                ctx.fillEllipse(in: drop)
                ctx.setStrokeColor(CGColor(red: 0.28, green: 0.42, blue: 0.62, alpha: 0.55 * a))
                ctx.setLineWidth(0.5)
                ctx.strokeEllipse(in: drop)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9 * a))
                let g = s.r * 0.35
                ctx.fillEllipse(in: CGRect(x: s.p.x - s.r * 0.45 - g, y: drop.maxY - s.r * 0.9 - g, width: g * 2, height: g * 2))
            case .ring:
                ctx.setStrokeColor(CGColor(red: 0.93, green: 0.97, blue: 1, alpha: 0.9 * a))
                ctx.setLineWidth(0.85)
                ctx.strokeEllipse(in: CGRect(x: s.p.x - s.r, y: s.p.y - s.r * 0.28, width: s.r * 2, height: s.r * 0.56))
            case .snow:
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.45 * a))
                ctx.fillEllipse(in: CGRect(x: s.p.x - s.r, y: s.p.y - s.r, width: s.r * 2, height: s.r * 2))
                let r = s.r * 0.62
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95 * a))
                ctx.fillEllipse(in: CGRect(x: s.p.x - r, y: s.p.y - r, width: r * 2, height: r * 2))
            case .sand:
                ctx.setFillColor(CGColor(red: 0.86, green: 0.72, blue: 0.5, alpha: 0.9 * a))
                ctx.fillEllipse(in: CGRect(x: s.p.x - s.r, y: s.p.y - s.r, width: s.r * 2, height: s.r * 2))
            case .hail:
                let r = CGRect(x: s.p.x - s.r, y: s.p.y - s.r, width: s.r * 2, height: s.r * 2)
                ctx.setFillColor(CGColor(red: 0.93, green: 0.97, blue: 1, alpha: a))
                ctx.fillEllipse(in: r)
                ctx.setStrokeColor(CGColor(red: 0.52, green: 0.62, blue: 0.78, alpha: 0.8 * a))
                ctx.setLineWidth(0.5)
                ctx.strokeEllipse(in: r)
            }
        }
        ctx.restoreGState()
    }

    // MARK: Shapes

    /// An ellipse with a soft scalloped rim — the "fuzzy" silhouette of the art.
    static func fuzzyEllipse(_ c: V2, _ rx: CGFloat, _ ry: CGFloat,
                             bumps: Int, amp: CGFloat, phase: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        let steps = max(bumps * 5, 48)
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps)
        for i in 0..<steps {
            let a = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let m = 1 + amp * sin(a * CGFloat(bumps) + phase)
            pts.append(CGPoint(x: c.x + cos(a) * rx * m, y: c.y + sin(a) * ry * m))
        }
        path.move(to: midpoint(pts[pts.count - 1], pts[0]))
        for i in 0..<pts.count {
            let cur = pts[i]
            let next = pts[(i + 1) % pts.count]
            path.addQuadCurve(to: midpoint(cur, next), control: cur)
        }
        path.closeSubpath()
        return path
    }

    private static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    /// A soft highlight faked with concentric fills: clipping a gradient to the
    /// outline looks marginally better and costs several times more.
    private static func sheen(_ ctx: CGContext, at c: V2, rx: CGFloat, ry: CGFloat, alpha: CGFloat,
                              colour: CGColor = bodyLight) {
        let rings = 4
        for i in 0..<rings {
            let f = CGFloat(i + 1) / CGFloat(rings)
            ctx.setFillColor(colour.copy(alpha: alpha / CGFloat(rings))!)
            ctx.fillEllipse(in: CGRect(x: c.x - rx * f, y: c.y - ry * f,
                                       width: rx * f * 2, height: ry * f * 2))
        }
    }

    // MARK: Pieces

    private static func drawGroundShadow(_ pose: SpiderPose, in ctx: CGContext) {
        // A contact shadow along the ledge, under the feet.
        guard pose.grounded > 0.01 else { return }
        ctx.setFillColor(CGColor(red: 0.20, green: 0.12, blue: 0.05, alpha: Double(0.05 * pose.grounded)))
        for i in 0..<3 {
            let grow = CGFloat(3 - i) * 2.2
            ctx.fillEllipse(in: CGRect(x: -30 - grow, y: ground - 3.5 - grow * 0.35,
                                       width: 60 + grow * 2, height: 7 + grow * 0.7))
        }
    }

    private static func drawLegs(_ pose: SpiderPose, far: Bool, profile: CGFloat,
                                 look: SpiderLook, pal: Palette, in ctx: CGContext) {
        // Back legs first so the front pair sits on top.
        let order = far ? [7, 6, 5, 4] : [3, 2, 1, 0]
        for idx in order where idx < pose.legs.count {
            drawLeg(pose.legs[idx], index: whichLeg(idx, pose), far: far, profile: profile, look: look, pal: pal,
                    which: whichLeg(idx, pose), in: ctx)
        }
    }

    /// How the legs in the round are drawn, for one drawing of a pose (see
    /// `roundLayout`).
    struct RoundLayout {
        /// The pose whose legs these are.
        var pose: SpiderPose
        /// Each pass's legs (behind the body, in front of it), from the
        /// furthest back to the nearest.
        var order: [[Int]] = [[], []]
        /// Where each leg is left out: under the head or abdomen it passes
        /// behind, and under another leg drawn before it that is nearer.
        var hidden: [[CGPath]]
        var leaveOut: [[[V2]]]
    }

    /// Works out how the legs in the round are drawn: which are behind the
    /// body and which in front of it, and which of two that overlap is
    /// nearer — all of it from where each leg really is.
    ///
    /// The head is a ball and the abdomen an egg, and no leg goes through
    /// either: so wherever a leg is drawn over one of them it is all on
    /// your side of its middle, or all round the back. A leg that joins
    /// the head does so on its surface (see `rig3D`): on the side you see,
    /// it is in front of the head, from its hip; on the far side, behind
    /// it. As the body turns, a leg goes from one to the other just as its
    /// hip crosses the head's rim — nothing pops.
    private static func roundLayout(_ pose: SpiderPose, upper: (f: CGFloat, flip: Bool), hr: CGFloat, look: SpiderLook, pal: Palette,
                                    lean: (CGContext) -> Void, in ctx: CGContext) -> RoundLayout {
        let cover = bodyCover(pose, upper: upper, hr: hr, look: look, lean: lean, in: ctx)
        let drawn = pose
        let n = pose.legs.count
        var front = [Bool](repeating: true, count: n)
        var hidden = [[CGPath]](repeating: [], count: n)
        let headPath = cover.headPath, abdomenPath = cover.abdomenPath
        for i in 0..<n {
            let leg = pose.legs[i]
            let pts = [V3(leg.hip, leg.hipZ), V3(leg.knee, leg.kneeZ), V3(leg.foot, leg.footZ)]
            // The head, and the abdomen: on your side of it or round the
            // back, wherever it is drawn over it. (A hip is on the head's
            // surface: on the side you see, its leg starts there, in front
            // of the head; on the far side, it comes out from behind the
            // rim. As the body turns, a hip goes from one to the other
            // just as it crosses the rim.)
            var headSide: Bool?
            func inHead(_ p: V3) -> V3 {
                let q = p.xy.point.applying(cover.toHead)
                return V3(q.x - cover.hc.x, q.y - cover.hc.y, p.z - cover.hz)
            }
            let r2 = cover.hr * cover.hr
            var headSum: CGFloat = 0, headN = 0, abSum: CGFloat = 0, abN = 0
            let m = 8
            for s in 0..<2 {
                for k in 0...m {
                    let p = V3.lerp(pts[s], pts[s + 1], CGFloat(k) / CGFloat(m))
                    let h = inHead(p)
                    if h.x * h.x + h.y * h.y < r2 { headSum += h.z; headN += 1 }
                    let a = p.xy.point.applying(cover.toAbdomen)
                    let dx = (a.x - cover.ac.x) / cover.arx, dy = (a.y - cover.ac.y) / cover.ary
                    if dx * dx + dy * dy < 1 { abSum += p.z - cover.az; abN += 1 }
                }
            }
            if headN > 0 {
                // (Much the same depth as the head's middle where it is
                // drawn over it — a leg held up beside the head, moving a
                // little — it stays on the side of it that it was.)
                let mean = headSum / CGFloat(headN)
                let which = whichLeg(i, pose)
                if let mem = pose.layerMemory, let was = mem.headSide[which], abs(mean) < 1.5 {
                    headSide = was
                } else {
                    headSide = mean >= 0
                }
                pose.layerMemory?.headSide[which] = headSide
            } else {
                // (Clear of the head: next time over it, it is judged afresh.)
                pose.layerMemory?.headSide[whichLeg(i, pose)] = nil
            }
            // (A leg that joins the head, by its hip alone: on the head's
            // surface, that is on your side of its middle or the far side
            // just as it crosses the rim — where its leg, taken as a whole,
            // would change over with its root already in over the head.)
            let root = inHead(pts[0])
            if root.length < cover.hr + 2 { headSide = root.z >= 0 }
            let abSide: Bool? = abN > 0 ? abSum >= 0 : nil
            // In front of the body if it is in front of either part of it
            // (left out where it is behind the other); behind it if it is
            // behind either and in front of neither; clear of the body
            // altogether, by its own root.
            if headSide == true || abSide == true {
                front[i] = true
                if headSide == false { hidden[i].append(headPath) }
                if abSide == false { hidden[i].append(abdomenPath) }
            } else if headSide == false || abSide == false {
                front[i] = false
            } else {
                front[i] = leg.hipZ >= 0
            }
        }
        debugCover?(cover, front, hidden)
        var layout = RoundLayout(pose: drawn, hidden: hidden, leaveOut: [[[V2]]](repeating: [], count: n))
        if let mem = pose.layerMemory { mem.drawn() }
        // Which of each two legs is nearer, wherever they are drawn over
        // one another.
        let pieces = (0..<n).map { layerPieces($0, drawn, look: look, pal: pal) }
        var pairs: [(top: Int, under: Int)] = []
        var places: [Overlap] = []
        var log: [LayerPatch] = []
        for x in 0..<n { for y in (x + 1)..<n {
            guard let t = overlaps(x, y, pieces[x], pieces[y], pose: drawn) else { continue }
            pairs.append(t.xFirst ? (y, x) : (x, y))
            places += t.places
            if debugLayers != nil {
                for o in t.places {
                    log.append(LayerPatch(front: front[x], a: whichLeg(x, pose), pa: pieces[x][o.px].kind, b: whichLeg(y, pose), pb: pieces[y][o.py].kind,
                                          area: o.area, depthSaysA: o.xOnTop, lead: o.lead))
                }
            }
        } }
        debugLayers?(log)
        // Each pass in an order that has every leg under all those nearer
        // than it — each next the furthest back of those with none left
        // under them — so the nearer simply goes over, outline whole.
        func mean(_ k: Int) -> CGFloat {
            let l = drawn.legs[k]
            return (l.hipZ + l.kneeZ + l.footZ) / 3
        }
        var rank = [Int](repeating: 0, count: n)
        var next = 0
        for pass in 0..<2 {
            let mine = (0..<n).filter { front[$0] == (pass == 1) }
            var under = [Int: Int]()
            for k in mine { under[k] = 0 }
            for p in pairs where under[p.top] != nil && under[p.under] != nil { under[p.top]! += 1 }
            var left = mine
            while !left.isEmpty {
                let free = left.filter { under[$0] == 0 }
                let k = (free.isEmpty ? left : free).min { mean($0) < mean($1) }!
                left.removeAll { $0 == k }
                layout.order[pass].append(k)
                rank[k] = next; next += 1
                for p in pairs where p.under == k && under[p.top] != nil { under[p.top]! -= 1 }
            }
        }
        // Wherever the one drawn later is the further of the two — a leg
        // behind another's thigh and in front of its shin, three each over
        // the next round in a ring, a leg behind the body nearer than one in
        // front of it — it is left out there, under the other.
        for o in places {
            let (top, tp, under, up) = o.xOnTop ? (o.x, o.px, o.y, o.py) : (o.y, o.py, o.x, o.px)
            guard rank[top] < rank[under] else { continue }
            let both = intersectConvex(pieces[top][tp].outline(), pieces[under][up].outline(grow: 1))
            if both.count >= 3 { layout.leaveOut[under].append(both) }
        }
        return layout
    }

    /// One pass of the legs in the round: those behind the body (`front`
    /// false) or those in front of it.
    private static func drawLegsInRound(_ layout: RoundLayout, front: Bool, look: SpiderLook, pal: Palette, in ctx: CGContext) {
        let far = CGRect(x: -2000, y: -2000, width: 4000, height: 4000)
        for k in layout.order[front ? 1 : 0] {
            ctx.saveGState()
            for path in layout.hidden[k] {
                ctx.addRect(far)
                ctx.addPath(path)
                ctx.clip(using: .evenOdd)
            }
            for poly in layout.leaveOut[k] {
                ctx.addRect(far)
                ctx.move(to: poly[0].point)
                for p in poly.dropFirst() { ctx.addLine(to: p.point) }
                ctx.closePath()
                ctx.clip(using: .evenOdd)
            }
            drawLegInRound(k, layout.pose, look: look, pal: pal, in: ctx)
            ctx.restoreGState()
        }
    }

    /// How dark a leg in the round is drawn: by how far behind the body it is.
    private static func roundShade(_ leg: LegPose) -> CGFloat {
        smoothstep(clamp(-(leg.hipZ + leg.kneeZ + leg.footZ) / 3 / 10, 0, 1))
    }

    private static func drawLegInRound(_ i: Int, _ pose: SpiderPose, look: SpiderLook, pal: Palette, in ctx: CGContext) {
        let leg = pose.legs[i]
        let which = whichLeg(i, pose)
        let shade = roundShade(leg)
        // (Painted from where that leg stands side on.)
        let r = rig(which)
        let spots = ((r.hip + r.knee) * 0.5, (r.knee + r.foot) * 0.5)
        drawLeg(leg, index: which, far: shade > 0.5, profile: 1, look: look, pal: pal, which: which,
                shading: shade, paintAt: spots, in: ctx)
    }

    // MARK: Legs layered by depth

    /// Which leg was on top where two legs overlap, as it was last drawn
    /// (one per spider, carried on its pose): two at much the same depth
    /// keep the order they had.
    final class LayerMemory {
        var top: [Int: (lowOnTop: Bool, seen: Int, waiting: Int)] = [:]
        /// Which side of the head each leg (by which leg it is) was last
        /// drawn on, where it is drawn over it.
        var headSide: [Int: Bool] = [:]
        var tick = 0
        func drawn() {
            tick += 1
            if top.count > 1500 { top = top.filter { $0.value.seen >= tick - 3 } }
        }
    }

    /// A piece of a leg as drawn — thigh, shin or foot — as a convex outline
    /// (anticlockwise) a touch inside the paint, and how near you it is at
    /// each point in it: straight along the bone, from one end's depth to
    /// the other's.
    private struct LayerPiece {
        var kind = 0
        var centre: V2
        var radius: CGFloat
        /// The bone it lies along, how near you its ends are, and how thick
        /// it is.
        var a = V2.zero, b = V2.zero, za: CGFloat = 0, zb: CGFloat = 0, r: CGFloat = 0
        /// How near you it is at `p`: the nearest part of it that is drawn
        /// there. A bone seen from the side is as near as it is at that
        /// point along it; one pointing toward you is, all over, as near as
        /// its near end — which is what is seen of it.
        func depth(_ p: V2) -> CGFloat {
            let d = b - a, l2 = d.lengthSquared
            guard l2 > 0.0001 else { return max(za, zb) }
            let len = l2.squareRoot()
            let t = (p - a).dot(d) / l2
            let off = abs((p - a).cross(d)) / len
            let half = max(r * r - off * off, 0).squareRoot() / len
            let t0 = clamp(t - half, 0, 1), t1 = clamp(t + half, 0, 1)
            return max(za + (zb - za) * t0, za + (zb - za) * t1)
        }
        /// Its outline (anticlockwise), `grow` further out all round, each
        /// rounded end in `n` steps: coarse to see where two overlap and
        /// which is nearer there, fine to cut one out from under another.
        func outline(grow: CGFloat = 0, steps n: Int = 14) -> [V2] {
            let d = b - a
            let l2 = d.lengthSquared
            let dir = l2 > 0.0001 ? d / l2.squareRoot() : V2(1, 0)
            let rr = r + grow
            var poly: [V2] = []
            poly.reserveCapacity(2 * n + 2)
            // Round the far end from right to left, then the near end back.
            for k in 0...n {
                let t = -CGFloat.pi / 2 + CGFloat.pi * CGFloat(k) / CGFloat(n)
                poly.append(b + (dir * cos(t) + dir.perp * sin(t)) * rr)
            }
            for k in 0...n {
                let t = CGFloat.pi / 2 + CGFloat.pi * CGFloat(k) / CGFloat(n)
                poly.append(a + (dir * cos(t) + dir.perp * sin(t)) * rr)
            }
            return poly
        }
        /// Whether it and `o` are drawn over one another at all: their
        /// bones nearer than their two widths.
        func touches(_ o: LayerPiece) -> Bool {
            let reach = r + o.r
            guard centre.distance(to: o.centre) < radius + o.radius else { return false }
            func dist(_ p: V2, _ s0: V2, _ s1: V2) -> CGFloat {
                let e = s1 - s0, l2 = e.lengthSquared
                let t = l2 > 1e-9 ? clamp((p - s0).dot(e) / l2, 0, 1) : 0
                return p.distance(to: s0 + e * t)
            }
            // (Two segments are nearest at an end of one of them, unless
            // they cross.)
            let d1 = b - a, d2 = o.b - o.a
            let den = d1.cross(d2)
            if abs(den) > 1e-9 {
                let t = (o.a - a).cross(d2) / den, u = (o.a - a).cross(d1) / den
                if t >= 0, t <= 1, u >= 0, u <= 1 { return true }
            }
            return min(dist(a, o.a, o.b), dist(b, o.a, o.b), dist(o.a, a, b), dist(o.b, a, b)) < reach
        }
    }

    private static func layerPieces(_ i: Int, _ pose: SpiderPose, look: SpiderLook, pal: Palette) -> [LayerPiece] {
        let leg = pose.legs[i]
        let shade = roundShade(leg)
        let wm = look.legMetrics.width
        let ow: CGFloat = 2.3
        let femurW = lerp(5.6, 4.8, shade) * wm, tibiaW = lerp(4.4, 3.8, shade) * wm
        // (A touch inside the paint, so nothing is ever left showing through
        // where another leg is not quite drawn.)
        let inset: CGFloat = 0.25
        var out: [LayerPiece] = []
        var kind = -1
        func capsule(_ a: V2, _ b: V2, _ za: CGFloat, _ zb: CGFloat, _ r: CGFloat) {
            kind += 1
            out.append(LayerPiece(kind: kind, centre: (a + b) * 0.5, radius: (b - a).length / 2 + r + 1,
                                  a: a, b: b, za: za, zb: zb, r: r))
        }
        func disc(_ p: V2, _ z: CGFloat, _ r: CGFloat) { capsule(p, p, z, z, r - inset) }
        // (As `drawLeg` and its coats draw it: no more, or another leg would
        // show through where this one is not drawn.)
        switch pal.limbs {
        case .bones:
            // A shaft, and a knuckle either side of each end.
            for (a, b, za, zb, w) in [(leg.hip, leg.knee, leg.hipZ, leg.kneeZ, femurW), (leg.knee, leg.foot, leg.kneeZ, leg.footZ, tibiaW)] {
                capsule(a, b, za, zb, (w * 0.52 + 2) / 2 - inset)
                let d = b - a, len = max(d.length, 0.01)
                let along = d * (1 / len), across = along.perp
                let r = w * 0.4, sink = min(r * 0.8, len * 0.2)
                for (end, z, dir) in [(a, za, along), (b, zb, along * -1)] {
                    let p = end + dir * sink
                    disc(p + across * (r * 0.72), z, r + 1)
                    disc(p - across * (r * 0.72), z, r + 1)
                }
            }
            return out
        case .machine:
            capsule(leg.hip, leg.knee, leg.hipZ, leg.kneeZ, (femurW + ow) / 2 - inset)
            capsule(leg.knee, leg.foot, leg.kneeZ, leg.footZ, (tibiaW + ow) / 2 - inset)
            disc(leg.foot, leg.footZ, tibiaW * 0.72 + ow / 2)
            disc(leg.knee, leg.kneeZ, femurW * 0.66 + 1)
            disc(leg.hip, leg.hipZ, femurW * 0.54 + 1)
            return out
        default:
            break
        }
        capsule(leg.hip, leg.knee, leg.hipZ, leg.kneeZ, (femurW + ow) / 2 - inset)
        capsule(leg.knee, leg.foot, leg.kneeZ, leg.footZ, (tibiaW + ow) / 2 - inset)
        disc(leg.foot, leg.footZ, tibiaW * 0.62 + ow / 2)
        // (Debug Legs: the leg's own colour and nothing else on it.)
        guard pal.legKey == nil else { return out }
        switch look.legs {
        case .robot:
            disc(leg.knee, leg.kneeZ, femurW * 0.62 + 1)
            disc(leg.hip, leg.hipZ, femurW * 0.5 + 1)
        case .knobbly:
            disc(leg.knee, leg.kneeZ, femurW * 0.72 + ow / 2)
            disc(leg.hip, leg.hipZ, femurW * 0.55 + ow / 2)
        case .boots:
            let ankle = V2.lerp(leg.knee, leg.foot, 0.7)
            capsule(ankle, leg.foot, lerp(leg.kneeZ, leg.footZ, 0.7), leg.footZ, (tibiaW * 1.45 + ow) / 2 - inset)
        default:
            break
        }
        return out
    }

    /// The part of convex polygon `poly` where `keep` holds (a convex
    /// polygon), cut where `edge` says along each side it crosses.
    private static func clipConvex(_ poly: [V2], keep: (V2) -> Bool, edge: (V2, V2) -> V2) -> [V2] {
        guard poly.count >= 3 else { return [] }
        var out: [V2] = []
        for k in 0..<poly.count {
            let p = poly[k], q = poly[(k + 1) % poly.count]
            let kp = keep(p), kq = keep(q)
            if kp { out.append(p) }
            if kp != kq { out.append(edge(p, q)) }
        }
        return out
    }

    /// Convex `a` within convex anticlockwise `b`.
    private static func intersectConvex(_ a: [V2], _ b: [V2]) -> [V2] {
        var out = a
        for k in 0..<b.count where out.count >= 3 {
            let p0 = b[k], p1 = b[(k + 1) % b.count]
            let e = p1 - p0
            func side(_ p: V2) -> CGFloat { e.cross(p - p0) }
            out = clipConvex(out, keep: { side($0) >= 0 }, edge: { p, q in
                let sp = side(p), sq = side(q)
                return V2.lerp(p, q, clamp(sp / (sp - sq), 0, 1))
            })
        }
        return out
    }

    /// (Tools: every place two legs are drawn over one another — leg and
    /// piece of each, how much of them, and which is on top there.)
    struct LayerPatch { var front: Bool; var a: Int; var pa: Int; var b: Int; var pb: Int; var area: CGFloat; var depthSaysA: Bool; var lead: CGFloat = 0 }
    static var debugLayers: (([LayerPatch]) -> Void)?
    /// Tools only: the body as the legs in the round were laid out against
    /// it, and which legs were drawn in front of it, each drawing.
    static var debugCover: ((BodyCover, [Bool], [[CGPath]]) -> Void)?

    /// One place two legs are drawn over one another: a piece of leg `x`
    /// over a piece of leg `y` (or under it).
    private struct Overlap {
        var x: Int, y: Int
        var px: Int, py: Int
        var area: CGFloat
        /// How much nearer you `x`'s piece is there than `y`'s.
        var lead: CGFloat
        var xOnTop: Bool
    }

    /// Everywhere legs `x` and `y` are drawn over one another, and which is
    /// the nearer at each: each place judged by itself, from how near you
    /// the two legs really are there — so a leg that is behind another's
    /// thigh and in front of its shin is drawn so. Which is on top is kept
    /// (`memory`) until the other is clearly the nearer, so two at much the
    /// same depth never flicker; and a place where there is nothing in it
    /// goes with the rest of the two legs.
    private static func overlaps(_ x: Int, _ y: Int, _ px: [LayerPiece], _ py: [LayerPiece], pose: SpiderPose) -> (places: [Overlap], xFirst: Bool)? {
        var found: [Overlap] = []
        var area: CGFloat = 0, lead: CGFloat = 0
        for (iu, u) in px.enumerated() { for (iv, v) in py.enumerated() where u.touches(v) {
            let both = intersectConvex(u.outline(steps: 5), v.outline(steps: 5))
            guard both.count >= 3 else { continue }
            var a: CGFloat = 0
            for k in both.indices { a += both[k].cross(both[(k + 1) % both.count]) / 2 }
            guard a > 0.05 else { continue }
            let mid = both.reduce(V2.zero, +) / CGFloat(both.count)
            let d = u.depth(mid) - v.depth(mid)
            area += a
            lead += a * d
            found.append(Overlap(x: x, y: y, px: iu, py: iv, area: a, lead: d, xOnTop: d > 0))
        } }
        guard area > 0 else { return nil }
        lead /= area
        let wx = whichLeg(x, pose), wy = whichLeg(y, pose)
        let swap = wx > wy
        let pairKey = min(wx, wy) | (max(wx, wy) << 3)
        // Two as near you as each other (to within `tie`) keep the order
        // they have; with none yet, the middle legs go over the long ones
        // and the nearer side over the further — the same way every time.
        // The other must be plainly the nearer, three frames running, to
        // take over. (Kept by the legs themselves, whichever slots they are
        // drawing in.)
        let tie: CGFloat = 3
        let order = [1, 3, 2, 0]
        let xUsual = (x < legCount / 2) != (y < legCount / 2) ? x < y : order[x % 4] > order[y % 4]
        func settle(_ key: Int, _ d: CGFloat, usual: Bool, area: CGFloat) -> Bool {
            // (A sliver of an overlap — two thighs side by side where they
            // leave the body — changes hands only once it has plainly done
            // so for a good while: a leg stepping past swings it about.)
            let patience = area < 12 ? 10 : 3
            var top = abs(d) < tie ? usual : d > 0
            guard let mem = pose.layerMemory else { return top }
            var waiting = 0
            if let was = mem.top[key], was.seen >= mem.tick - 2 {
                let wasX = was.lowOnTop != swap
                if was.seen == mem.tick { return wasX }
                let other = wasX ? d < -tie : d > tie
                waiting = other ? was.waiting + 1 : 0
                top = waiting >= patience ? !wasX : wasX
                if waiting >= patience { waiting = 0 }
            }
            mem.top[key] = (top != swap, mem.tick, waiting)
            return top
        }
        // The two legs as a whole (which is drawn first), then each place.
        let xOver = settle(pairKey, lead, usual: xUsual, area: area)
        for k in found.indices {
            let o = found[k]
            let ku = swap ? py[o.py].kind : px[o.px].kind, kv = swap ? px[o.px].kind : py[o.py].kind
            let key = pairKey | (1 << 6) | (ku << 7) | (kv << 11)
            found[k].xOnTop = settle(key, o.lead, usual: xUsual, area: o.area)
        }
        return (found, !xOver)
    }

    /// Which leg slot `i` of this pose is drawing (for the Debug Legs coat):
    /// past the front view the sprite is mirrored and each leg carries on in
    /// slot 7-i.
    static func whichLeg(_ i: Int, _ pose: SpiderPose) -> Int {
        guard pose.legs.count == legCount, pose.facing < 0 else { return i }
        // (Standing in the round, each carries on in its twin's slot on the
        // other side: the same leg, from the same end of the body.)
        if pose.legsInRound { return (i + 4) % legCount }
        return legCount - 1 - i
    }

    private static func mix(_ a: CGColor, _ b: CGColor, _ t: CGFloat) -> CGColor {
        let ca = a.components ?? [0, 0, 0, 1], cb = b.components ?? [0, 0, 0, 1]
        return CGColor(red: lerp(ca[0], cb[0], t), green: lerp(ca[1], cb[1], t),
                       blue: lerp(ca[2], cb[2], t), alpha: 1)
    }

    private static func drawLeg(_ leg: LegPose, index: Int, far: Bool, profile: CGFloat,
                                look: SpiderLook, pal: Palette, which: Int,
                                shading: CGFloat? = nil, paintAt: (V2, V2)? = nil, in ctx: CGContext) {
        let hip = leg.hip.point
        let knee = leg.knee.point
        let foot = leg.foot.point

        // Far-side legs are thinner and darker in profile; the difference
        // fades away as it turns to face you. (In the round, by how far
        // behind the body the leg is.)
        let shade = shading ?? (far ? profile : 0)
        let wm = look.legMetrics.width
        let femurW: CGFloat = lerp(5.6, 4.8, shade) * wm
        let tibiaW: CGFloat = lerp(4.4, 3.8, shade) * wm
        let ow: CGFloat = 2.3
        let rim = mix(pal.outline, pal.outlineFar, shade)
        // A lifted foot is lit a touch more, blended by how far it is lifted
        // rather than switched, so nothing pops.
        let lit = clamp(leg.lift, 0, 1) * (1 - shade) * 0.8
        func segColour(_ a: CGPoint, _ b: CGPoint, _ seg: Int) -> CGColor {
            if let key = pal.legKey { return key[which % key.count].darker(shade * 0.24).cg }
            if pal.paint != nil || pal.legTones != nil {
                // (In the round, each leg is painted from its own spot as it
                // stands side on, wherever it is: the same leg, the same colour.)
                let mid = paintAt.map { seg == 0 ? $0.0 : $0.1 } ?? V2((a.x + b.x) / 2, (a.y + b.y) / 2)
                let c = pal.legColour(at: mid, segment: seg)
                return c.darker(shade * 0.24).lighter(lit * 0.18).cg
            }
            return mix(mix(pal.legFill, pal.legFar, shade), pal.legLight, lit)
        }
        let femurFill = segColour(hip, knee, 0)
        let tibiaFill = segColour(knee, foot, 1)
        let fill = tibiaFill

        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Coats that are not flesh all the way through draw their own legs.
        switch pal.limbs {
        case .bones:
            drawBoneLeg(hip: leg.hip, knee: leg.knee, foot: leg.foot, femurW: femurW, tibiaW: tibiaW,
                        rim: rim, fills: [femurFill, tibiaFill], in: ctx)
            return
        case .machine(let joint, let glow):
            drawMachineLeg(hip: leg.hip, knee: leg.knee, foot: leg.foot, femurW: femurW, tibiaW: tibiaW,
                           rim: rim, fills: [femurFill, tibiaFill], joint: joint.darker(shade * 0.3),
                           glow: glow, shade: shade, in: ctx)
            return
        default:
            break
        }

        // Fuzzy legs: a fringe of short hairs along each segment, under the outline.
        if look.legs == .fuzzy || look.fuzz == 2 {
            ctx.setStrokeColor(rim)
            ctx.setLineWidth(1.1)
            let n = look.legs == .fuzzy ? 5 : 3
            for (a, b) in [(hip, knee), (knee, foot)] {
                let d = V2(b.x - a.x, b.y - a.y)
                let len = max(d.length, 0.01)
                let perp = V2(-d.y / len, d.x / len)
                let hair: CGFloat = look.legs == .fuzzy ? 3.2 : 2.2
                for i in 0..<n {
                    let u = (CGFloat(i) + 0.5) / CGFloat(n)
                    let p = V2(a.x + d.x * u, a.y + d.y * u)
                    for side in [CGFloat(1), -1] {
                        let tip = p + perp * (side * ((femurW + ow) / 2 + hair)) + d * (0.04 / len * 10)
                        ctx.beginPath(); ctx.move(to: p.point); ctx.addLine(to: tip.point); ctx.strokePath()
                    }
                }
            }
        }

        ctx.setStrokeColor(rim)
        ctx.setLineWidth(femurW + ow)
        ctx.beginPath(); ctx.move(to: hip); ctx.addLine(to: knee); ctx.strokePath()
        ctx.setLineWidth(tibiaW + ow)
        ctx.beginPath(); ctx.move(to: knee); ctx.addLine(to: foot); ctx.strokePath()

        let padR = tibiaW * 0.62
        ctx.setFillColor(rim)
        ctx.fillEllipse(in: CGRect(x: foot.x - padR - ow / 2, y: foot.y - padR - ow / 2,
                                   width: (padR + ow / 2) * 2, height: (padR + ow / 2) * 2))

        ctx.setStrokeColor(femurFill)
        ctx.setLineWidth(femurW)
        ctx.beginPath(); ctx.move(to: hip); ctx.addLine(to: knee); ctx.strokePath()
        ctx.setStrokeColor(tibiaFill)
        ctx.setLineWidth(tibiaW)
        ctx.beginPath(); ctx.move(to: knee); ctx.addLine(to: foot); ctx.strokePath()
        ctx.setFillColor(fill)
        ctx.fillEllipse(in: CGRect(x: foot.x - padR, y: foot.y - padR,
                                   width: padR * 2, height: padR * 2))

        // (Debug Legs: nothing over the leg's own colour.)
        if pal.legKey != nil { return }
        // Markings, painted inside the leg's own width.
        let accentC = mix(pal.accent, pal.legFar, shade * 0.5)
        switch look.legs {
        case .striped:
            // Many thin rings along both segments.
            ctx.setStrokeColor(accentC)
            ctx.setLineCap(.butt)
            for (a, b, w) in [(hip, knee, femurW), (knee, foot, tibiaW)] {
                let d = V2(b.x - a.x, b.y - a.y)
                ctx.setLineWidth(w)
                for k in 0..<4 {
                    let u = 0.18 + CGFloat(k) * 0.2
                    let p0 = V2(a.x + d.x * (u - 0.035), a.y + d.y * (u - 0.035))
                    let p1 = V2(a.x + d.x * (u + 0.035), a.y + d.y * (u + 0.035))
                    ctx.beginPath(); ctx.move(to: p0.point); ctx.addLine(to: p1.point); ctx.strokePath()
                }
            }
            ctx.setLineCap(.round)
        case .boots:
            // A boot: the accent from the ankle down, with a heel and a
            // rolled top.
            ctx.setStrokeColor(rim)
            ctx.setLineWidth(tibiaW * 1.45 + ow)
            let d = V2(foot.x - knee.x, foot.y - knee.y)
            let ankle = V2(knee.x + d.x * 0.7, knee.y + d.y * 0.7)
            ctx.beginPath(); ctx.move(to: ankle.point); ctx.addLine(to: foot); ctx.strokePath()
            ctx.setStrokeColor(accentC)
            ctx.setLineWidth(tibiaW * 1.45)
            ctx.beginPath(); ctx.move(to: ankle.point); ctx.addLine(to: foot); ctx.strokePath()
            let br = tibiaW * 0.95
            ctx.setFillColor(rim)
            ctx.fillEllipse(in: CGRect(x: foot.x - br - ow / 2 + 1, y: foot.y - br - ow / 2, width: (br + ow / 2) * 2, height: (br + ow / 2) * 1.6))
            ctx.setFillColor(accentC)
            ctx.fillEllipse(in: CGRect(x: foot.x - br + 1, y: foot.y - br, width: br * 2, height: br * 1.6))
            ctx.setStrokeColor(pal.accentRGB.darker(0.35).cg)
            ctx.setLineWidth(1)
            let cuff0 = ankle + V2(-d.y, d.x).normalized * (tibiaW * 0.7)
            let cuff1 = ankle - V2(-d.y, d.x).normalized * (tibiaW * 0.7)
            ctx.beginPath(); ctx.move(to: cuff0.point); ctx.addLine(to: cuff1.point); ctx.strokePath()
        case .robot:
            // Riveted metal segments with round joints.
            let steel = mix(CGColor(red: 0.70, green: 0.72, blue: 0.76, alpha: 1), CGColor(red: 0.45, green: 0.47, blue: 0.52, alpha: 1), shade)
            ctx.setStrokeColor(steel)
            ctx.setLineWidth(femurW * 0.8)
            ctx.beginPath(); ctx.move(to: hip); ctx.addLine(to: knee); ctx.strokePath()
            ctx.setLineWidth(tibiaW * 0.8)
            ctx.beginPath(); ctx.move(to: knee); ctx.addLine(to: foot); ctx.strokePath()
            ctx.setStrokeColor(rim)
            ctx.setLineWidth(1)
            for (a, b) in [(hip, knee), (knee, foot)] {
                let d = V2(b.x - a.x, b.y - a.y)
                let n = V2(-d.y, d.x).normalized * (femurW * 0.4)
                for u in [CGFloat(0.35), 0.65] {
                    let p = V2(a.x + d.x * u, a.y + d.y * u)
                    ctx.beginPath(); ctx.move(to: (p - n).point); ctx.addLine(to: (p + n).point); ctx.strokePath()
                }
            }
            for (j, r) in [(knee, femurW * 0.62), (hip, femurW * 0.5)] {
                ctx.setFillColor(rim)
                ctx.fillEllipse(in: CGRect(x: j.x - r - 1, y: j.y - r - 1, width: r * 2 + 2, height: r * 2 + 2))
                ctx.setFillColor(accentC)
                ctx.fillEllipse(in: CGRect(x: j.x - r, y: j.y - r, width: r * 2, height: r * 2))
                ctx.setFillColor(steel)
                ctx.fillEllipse(in: CGRect(x: j.x - r * 0.4, y: j.y - r * 0.4, width: r * 0.8, height: r * 0.8))
            }
        case .knobbly:
            // Bulbous knees and hips, like bamboo.
            for (j, r) in [(knee, femurW * 0.72), (hip, femurW * 0.55)] {
                ctx.setFillColor(rim)
                ctx.fillEllipse(in: CGRect(x: j.x - r - ow / 2, y: j.y - r - ow / 2, width: r * 2 + ow, height: r * 2 + ow))
                ctx.setFillColor(femurFill)
                ctx.fillEllipse(in: CGRect(x: j.x - r, y: j.y - r, width: r * 2, height: r * 2))
                ctx.setFillColor(pal.legLight.copy(alpha: 0.5)!)
                ctx.fillEllipse(in: CGRect(x: j.x - r * 0.5, y: j.y, width: r * 0.8, height: r * 0.6))
            }
        case .banded:
            let accent = mix(pal.accent, pal.legFar, shade * 0.5)
            ctx.setStrokeColor(accent)
            ctx.setLineCap(.butt)
            for (a, b, w) in [(hip, knee, femurW), (knee, foot, tibiaW)] {
                let d = V2(b.x - a.x, b.y - a.y)
                ctx.setLineWidth(w)
                for u in [CGFloat(0.35), 0.62] {
                    let p0 = V2(a.x + d.x * (u - 0.07), a.y + d.y * (u - 0.07))
                    let p1 = V2(a.x + d.x * (u + 0.07), a.y + d.y * (u + 0.07))
                    ctx.beginPath(); ctx.move(to: p0.point); ctx.addLine(to: p1.point); ctx.strokePath()
                }
            }
            ctx.setLineCap(.round)
        case .socks:
            let accent = mix(pal.accent, pal.legFar, shade * 0.5)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(tibiaW)
            let d = V2(foot.x - knee.x, foot.y - knee.y)
            let p0 = V2(knee.x + d.x * 0.62, knee.y + d.y * 0.62)
            ctx.beginPath(); ctx.move(to: p0.point); ctx.addLine(to: foot); ctx.strokePath()
            ctx.setFillColor(accent)
            ctx.fillEllipse(in: CGRect(x: foot.x - padR, y: foot.y - padR, width: padR * 2, height: padR * 2))
        default:
            break
        }

        if case .stitched(let thread, let bandage) = pal.limbs {
            // The same legs always: a stitched cut up the thigh of one on
            // each side, a bandage round the shin of another.
            let h = V2(hip), k = V2(knee), ft = V2(foot)
            if index % 4 == 1 {
                let d = k - h
                let across = d.normalized.perp * (femurW * 0.5)
                ctx.setStrokeColor(thread.cg)
                ctx.setLineWidth(0.7)
                ctx.beginPath()
                ctx.move(to: (h + d * 0.28).point); ctx.addLine(to: (h + d * 0.72).point)
                for u: CGFloat in [0.36, 0.5, 0.64] {
                    let p = h + d * u
                    ctx.move(to: (p - across).point); ctx.addLine(to: (p + across).point)
                }
                ctx.strokePath()
            } else if index % 4 == 2 {
                let d = ft - k
                let along = d.normalized, across = along.perp
                let wrap = bandage.darker(shade * 0.3)
                for u: CGFloat in [0.3, 0.44, 0.58] {
                    let p = k + d * u
                    let a = p - across * (tibiaW * 0.75) - along * (tibiaW * 0.35)
                    let b = p + across * (tibiaW * 0.75) + along * (tibiaW * 0.35)
                    ctx.setStrokeColor(rim)
                    ctx.setLineWidth(tibiaW * 0.5 + 1.4)
                    ctx.beginPath(); ctx.move(to: a.point); ctx.addLine(to: b.point); ctx.strokePath()
                    ctx.setStrokeColor(wrap.cg)
                    ctx.setLineWidth(tibiaW * 0.5)
                    ctx.beginPath(); ctx.move(to: a.point); ctx.addLine(to: b.point); ctx.strokePath()
                }
            }
        }
    }

    /// A leg of two bones, each a thin shaft with a pair of knuckles at
    /// either end. The shin is drawn over the thigh, so the knee reads as
    /// a joint between two bones.
    private static func drawBoneLeg(hip: V2, knee: V2, foot: V2, femurW: CGFloat, tibiaW: CGFloat,
                                    rim: CGColor, fills: [CGColor], in ctx: CGContext) {
        let ow: CGFloat = 2.0
        for (i, (a, b, w)) in [(hip, knee, femurW), (knee, foot, tibiaW)].enumerated() {
            let d = b - a
            let len = max(d.length, 0.01)
            let along = d * (1 / len), across = along.perp
            let r = w * 0.4
            let inset = min(r * 0.8, len * 0.2)
            var knuckles: [V2] = []
            for (end, dir) in [(a, along), (b, along * -1)] {
                let p = end + dir * inset
                knuckles.append(p + across * (r * 0.72))
                knuckles.append(p - across * (r * 0.72))
            }
            for (colour, grow) in [(rim, ow), (fills[i], 0)] {
                ctx.setStrokeColor(colour)
                ctx.setLineWidth(w * 0.52 + grow)
                ctx.beginPath(); ctx.move(to: a.point); ctx.addLine(to: b.point); ctx.strokePath()
                ctx.setFillColor(colour)
                let rr = r + grow / 2
                for k in knuckles {
                    ctx.fillEllipse(in: CGRect(x: k.x - rr, y: k.y - rr, width: rr * 2, height: rr * 2))
                }
            }
        }
    }

    /// A plated steel leg: a piston down each segment, a rubber foot, and a
    /// disc at the hip and knee with a light in it.
    private static func drawMachineLeg(hip: V2, knee: V2, foot: V2, femurW: CGFloat, tibiaW: CGFloat,
                                       rim: CGColor, fills: [CGColor], joint: RGB, glow: RGB,
                                       shade: CGFloat, in ctx: CGContext) {
        let ow: CGFloat = 2.3
        func disc(_ c: V2, _ r: CGFloat, _ colour: CGColor) {
            ctx.setFillColor(colour)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
        let segs = [(hip, knee, femurW), (knee, foot, tibiaW)]
        for (a, b, w) in segs {
            ctx.setStrokeColor(rim)
            ctx.setLineWidth(w + ow)
            ctx.beginPath(); ctx.move(to: a.point); ctx.addLine(to: b.point); ctx.strokePath()
        }
        disc(foot, tibiaW * 0.72 + ow / 2, rim)
        for (i, (a, b, w)) in segs.enumerated() {
            ctx.setStrokeColor(fills[i])
            ctx.setLineWidth(w)
            ctx.beginPath(); ctx.move(to: a.point); ctx.addLine(to: b.point); ctx.strokePath()
            // The piston, with a collar at each end.
            let d = b - a
            let p0 = a + d * 0.24, p1 = a + d * 0.76
            ctx.setStrokeColor(joint.cg)
            ctx.setLineWidth(w * 0.34)
            ctx.beginPath(); ctx.move(to: p0.point); ctx.addLine(to: p1.point); ctx.strokePath()
            let across = d.normalized.perp * (w * 0.5)
            ctx.setStrokeColor(rim)
            ctx.setLineWidth(0.9)
            ctx.beginPath()
            for p in [p0, p1] {
                ctx.move(to: (p - across).point); ctx.addLine(to: (p + across).point)
            }
            ctx.strokePath()
        }
        disc(foot, tibiaW * 0.72, joint.darker(0.45).cg)
        let lit = glow.mix(joint, shade * 0.5)
        for (c, r) in [(knee, femurW * 0.66), (hip, femurW * 0.54)] {
            disc(c, r * 1.55, lit.alpha(0.16 * (1 - shade)))
            disc(c, r + 1, rim)
            disc(c, r, joint.cg)
            disc(c, r * 0.46, lit.cg)
        }
    }

    /// The abdomen and head, for the upper body's yaw `f`. `flipped`: drawn
    /// mirrored (turned round past the front view from the legs), which
    /// their fuzzy outlines are not — so those do not flip over as the body
    /// passes the front view.
    private static func drawBody(_ pose: SpiderPose, profile f: CGFloat, flipped: Bool = false,
                                 look: SpiderLook, pal: Palette, in ctx: CGContext) {
        let bm = look.bodyMetrics
        let ac = V2.lerp(frontAbdomen.c, abdomen.c, f)
        let arx = lerp(frontAbdomen.rx, abdomen.rx, f) * bm.arx
        let ary = lerp(frontAbdomen.ry, abdomen.ry, f) * bm.ary
        let hc = V2.lerp(frontHead.c, head.c, f)
        let hr = lerp(frontHead.r, head.r, f) * bm.head
        let amp: CGFloat = [0.012, 0.030, 0.048][clamp(look.fuzz, 0, 2)]

        // Wings and the balloon rise from behind the body.
        if look.accessory == .wings || look.accessory == .batWings || look.accessory == .balloon {
            drawBackwear(look, pose: pose, ac: ac, arx: arx, ary: ary, hc: hc, hr: hr, profile: f, pal: pal, in: ctx)
        }

        // The abdomen bobs a touch as it walks, hinged where it meets the head.
        // Tipped on its waist, it swings about the same hinge side on; face
        // on, the far end of it is going down (or up) out of sight behind
        // the head.
        ctx.saveGState()
        if pose.abdomenTilt != 0 { ctx.translateBy(x: 0, y: -abdomenDrop * sin(pose.abdomenTilt) * (1 - f)) }
        ctx.translateBy(x: ac.x + arx * 0.6 * f, y: ac.y)
        ctx.rotate(by: (pose.abdomenSway * 0.18 + pose.ball * 0.5 + pose.abdomenTilt) * f)
        ctx.translateBy(x: -(ac.x + arx * 0.6 * f), y: -ac.y)
        let abShape = fuzzyEllipse(ac, arx, ary, bumps: 15, amp: amp, phase: 0.4)
        var abPath = abShape
        var unflip = CGAffineTransform(translationX: 2 * ac.x, y: 0).scaledBy(x: -1, y: 1)
        if flipped, let p = abPath.copy(using: &unflip) { abPath = p }
        if look.fuzz == 2 {
            ctx.saveGState()
            if flipped { ctx.concatenate(unflip) }
            drawHairs(ac, arx, ary, count: 22, colour: pal.outline, in: ctx)
            ctx.restoreGState()
        }
        // Its coat isn't mirrored either, as the head's isn't (below): a
        // gradient or a living coat stays where it was as the upper body
        // turns past the front view, rather than jumping across.
        ctx.saveGState()
        if flipped { ctx.concatenate(unflip) }
        pal.fillBody(abShape, head: false, in: ctx)
        ctx.restoreGState()
        sheen(ctx, at: V2(ac.x - 2 * f, ac.y + 5), rx: arx * 0.7, ry: ary * 0.68, alpha: 0.30 * pal.sheen, colour: pal.bodyLight)
        drawPattern(look, ac: ac, arx: arx, ary: ary, profile: f, path: abPath, pal: pal, in: ctx)
        if look.accessory == .sweater { drawSweater(ac: ac, arx: arx, ary: ary, profile: f, path: abPath, pal: pal, in: ctx) }
        ctx.addPath(abPath)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(2.5)
        ctx.strokePath()
        // The weather on it: beads of water, grains of sand.
        if pose.wet > 0.02 { drawWetCoat(ac, arx, ary, wet: pose.wet, seed: 11, in: ctx) }
        if pose.dust > 0.02 { drawDust(ac, arx, ary, amount: pose.dust, seed: 21, in: ctx) }
        if look.accessory == .tutu { drawTutu(pose: pose, ac: ac, arx: arx, ary: ary, profile: f, pal: pal, in: ctx) }
        if look.accessory == .backpack { drawBackpack(ac: ac, arx: arx, ary: ary, profile: f, pal: pal, in: ctx) }
        if look.accessory == .jetpack { drawJetpack(pose: pose, ac: ac, arx: arx, ary: ary, profile: f, pal: pal, in: ctx) }
        if look.accessory == .satchel { drawSatchel(ac: ac, arx: arx, ary: ary, profile: f, pal: pal, in: ctx) }
        if look.accessory == .bindle { drawBindle(ac: ac, arx: arx, ary: ary, hc: hc, hr: hr, profile: f, pal: pal, in: ctx) }
        if look.accessory == .cape { drawBackwear(look, pose: pose, ac: ac, arx: arx, ary: ary, hc: hc, hr: hr, profile: f, pal: pal, in: ctx) }
        // Snow settled on its back — whichever side of it is up — over
        // whatever it is wearing.
        let up = V2((pose.facing >= 0 ? 1 : -1) * sin(pose.heading), cos(pose.heading))
        if pose.snow > 0.02 { drawSnowCap(ac, arx, ary, amount: pose.snow, up: V2(flipped ? -up.x : up.x, up.y), seed: 3, in: ctx) }
        ctx.restoreGState()

        // Neckwear sits between the two body segments, under the head.
        if look.accessory == .scarf || look.accessory == .bandana || look.accessory == .collar
            || look.accessory == .necktie || look.accessory == .lei || look.accessory == .pearls
            || look.accessory == .medal {
            drawNeckwear(look, hc: hc, hr: hr, ac: ac, ary: ary, profile: f, pal: pal, in: ctx)
        }

        // The head (with the palps, face and hat) can tip up on its neck,
        // separately from the body's own lean — that is the look of it
        // gazing up at something.
        ctx.saveGState()
        headTurn(pose, hc: hc, hr: hr, profile: f, in: ctx)
        foldHead(pose, profile: f, in: ctx)
        defer { ctx.restoreGState() }

        // Pedipalps: two little paddles held out in front of the face. Side by
        // side in profile, the far one a touch thinner; either side of the
        // chin, and alike, from the front.
        let lift = faceLift(pose, profile: f)
        let palps: [(V2, V2, CGFloat)] = [
            (V2.lerp(V2(3.5, -9), V2(head.c.x + 7.5, -7.0), f),
             V2.lerp(V2(4.5, -14.5), V2(head.c.x + 14.5, -10.5 - pose.happy * 1.2), f), lerp(0.9, 1.0, f)),
            (V2.lerp(V2(-3.5, -9), V2(head.c.x + 7.5, -4.5), f),
             V2.lerp(V2(-4.5, -14.5), V2(head.c.x + 14.5, -8.0 - pose.happy * 1.2), f), lerp(0.9, 0.8, f)),
        ]
        for (k, (base0, tip0, w)) in palps.enumerated() {
            let base = base0 + V2(0, lift)
            var tip = tip0 + V2(0, lift)
            // A flick: side on, the tip swung up about the base; face on,
            // where the head hides the top of it, the palp bobs down and
            // out below the chin, each to its own side.
            let flick = clamp(k == 0 ? pose.palpNear : pose.palpFar, 0, 1)
            if flick > 0.001 {
                tip = base + (tip - base).rotated(by: 0.75 * flick * f)
                tip += V2((k == 0 ? 1.5 : -1.5), -3) * (flick * (1 - f))
            }
            ctx.setLineCap(.round)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(5.6 * w)
            ctx.beginPath(); ctx.move(to: base.point); ctx.addLine(to: tip.point); ctx.strokePath()
            // (Painted legs take their colour from where the palp would be
            // un-mirrored, as the coat does.)
            let mid = (base + tip) * 0.5
            ctx.setStrokeColor(pal.paint != nil || pal.legTones != nil
                               ? pal.legColour(at: flipped ? V2(-mid.x, mid.y) : mid, segment: 0).cg : pal.legFill)
            ctx.setLineWidth(3.6 * w)
            ctx.beginPath(); ctx.move(to: base.point); ctx.addLine(to: tip.point); ctx.strokePath()
        }

        // (The head's round outline is not mirrored with the rest; its
        // shine is put back where the mirror had it.)
        if flipped {
            ctx.translateBy(x: hc.x, y: 0)
            ctx.scaleBy(x: -1, y: 1)
            ctx.translateBy(x: -hc.x, y: 0)
        }
        let hdPath = fuzzyEllipse(hc, hr, hr, bumps: 12, amp: amp * 0.9, phase: 2.0)
        if look.fuzz == 2 { drawHairs(hc, hr, hr, count: 14, colour: pal.outline, in: ctx) }
        pal.fillBody(hdPath, head: true, in: ctx)
        sheen(ctx, at: V2(hc.x + (flipped ? 2 : -2) * f, hc.y + 4), rx: hr * 0.66, ry: hr * 0.66, alpha: 0.28 * pal.sheen, colour: pal.bodyLight)
        ctx.addPath(hdPath)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(2.5)
        ctx.strokePath()
        if pose.wet > 0.02 { drawWetCoat(hc, hr, hr, wet: pose.wet * 0.7, seed: 31, in: ctx) }
        if pose.dust > 0.02 { drawDust(hc, hr, hr, amount: pose.dust * 0.6, seed: 41, in: ctx) }
        if pose.snow > 0.02 {
            // (The head is not mirrored with the rest: see above.)
            let up = V2((pose.facing >= 0 ? 1 : -1) * sin(pose.heading), cos(pose.heading))
            drawSnowCap(hc, hr, hr, amount: pose.snow * 0.8, up: up, seed: 7, in: ctx)
        }
    }

    /// Where the body is as drawn, for legs in the round: its head and its
    /// abdomen, and how near you the middle of each is (see `roundLayout`).
    struct BodyCover {
        /// Into the abdomen's own frame, and its outline there (a touch out
        /// past its rim, for the outline drawn round it).
        var toAbdomen: CGAffineTransform
        var ac: V2, arx: CGFloat, ary: CGFloat
        /// How near you its middle is.
        var az: CGFloat
        var toHead: CGAffineTransform
        var hc: V2, hr: CGFloat
        /// How near you the head's middle is.
        var hz: CGFloat
        /// The head and the abdomen as painted, outline and all (in the
        /// frame the legs are drawn in).
        var headPath: CGPath
        var abdomenPath: CGPath
    }

    private static func bodyCover(_ pose: SpiderPose, upper: (f: CGFloat, flip: Bool), hr: CGFloat, look: SpiderLook,
                                  lean: (CGContext) -> Void, in ctx: CGContext) -> BodyCover {
        let f = upper.f
        let bm = look.bodyMetrics
        let ac = V2.lerp(frontAbdomen.c, abdomen.c, f)
        let arx = lerp(frontAbdomen.rx, abdomen.rx, f) * bm.arx
        let ary = lerp(frontAbdomen.ry, abdomen.ry, f) * bm.ary
        // The abdomen's frame, as `drawBody` puts it.
        ctx.saveGState()
        let base = ctx.ctm
        lean(ctx)
        if upper.flip { ctx.scaleBy(x: -1, y: 1) }
        if pose.abdomenTilt != 0 { ctx.translateBy(x: 0, y: -abdomenDrop * sin(pose.abdomenTilt) * (1 - f)) }
        ctx.translateBy(x: ac.x + arx * 0.6 * f, y: ac.y)
        ctx.rotate(by: (pose.abdomenSway * 0.18 + pose.ball * 0.5 + pose.abdomenTilt) * f)
        ctx.translateBy(x: -(ac.x + arx * 0.6 * f), y: -ac.y)
        let toAbdomen = ctx.ctm.concatenating(base.inverted()).inverted()
        ctx.restoreGState()
        // And the head's, as the face is drawn on it.
        ctx.saveGState()
        let base2 = ctx.ctm
        lean(ctx)
        enterHead(pose, upper: upper, hr: hr, in: ctx)
        let toHead = ctx.ctm.concatenating(base2.inverted()).inverted()
        ctx.restoreGState()
        // How near you the abdomen's middle is, turned as the body is drawn,
        // and how far its near side comes out toward you: its length seen
        // end on, its width seen side on.
        let a = viewAngle(acos(clamp(f, 0, 1)))
        // (A touch inside the outline's outer edge, so a leg left out under
        // one of them comes right up to it.)
        let rim: CGFloat = 0.9
        let hc = V2.lerp(frontHead.c, head.c, f)
        var fromHead = toHead.inverted(), fromAbdomen = toAbdomen.inverted()
        let headPath = CGPath(ellipseIn: CGRect(x: hc.x - hr - rim, y: hc.y - hr - rim, width: (hr + rim) * 2, height: (hr + rim) * 2),
                              transform: &fromHead)
        let abdomenPath = CGPath(ellipseIn: CGRect(x: ac.x - arx - rim, y: ac.y - ary - rim, width: (arx + rim) * 2, height: (ary + rim) * 2),
                                 transform: &fromAbdomen)
        return BodyCover(toAbdomen: toAbdomen, ac: ac, arx: arx + rim, ary: ary + rim,
                         az: abdomen.c.x * sin(a),
                         toHead: toHead, hc: hc, hr: hr,
                         hz: head.c.x * sin(a), headPath: headPath, abdomenPath: abdomenPath)
    }

    /// The head's outline where the face is drawn — leaned, tipped and
    /// folded as the face is — in the current frame, for splitting the near
    /// legs round it. (A touch generous, for the fuzz of its rim.)
    static func headOutline(_ pose: SpiderPose, hr: CGFloat,
                            lean: (CGContext) -> Void, in ctx: CGContext) -> CGPath {
        ctx.saveGState()
        let base = ctx.ctm
        lean(ctx)
        let upper = upperTurn(pose)
        enterHead(pose, upper: upper, hr: hr, in: ctx)
        var rel = ctx.ctm.concatenating(base.inverted())
        ctx.restoreGState()
        let hc = V2.lerp(frontHead.c, head.c, upper.f)
        let r = hr * 1.08
        return CGPath(ellipseIn: CGRect(x: hc.x - r, y: hc.y - r, width: r * 2, height: r * 2), transform: &rel)
    }

    /// Where the head joins the body: the head tips about this.
    static func neck(hc: V2, hr: CGFloat, profile f: CGFloat) -> V2 {
        V2(hc.x - hr * 0.55 * f, hc.y - hr * 0.35)
    }

    /// Face on, tipping the head up is not a turn in the picture but the
    /// head rising a little on its neck and the face going up it (see
    /// `faceLift`), in body units per radian — both mirror-free, so the
    /// look carries on through the front view to the other side.
    static let headRise: CGFloat = 3
    static let faceRise: CGFloat = 7
    /// Face on, how far the abdomen drops out of sight behind the head for
    /// a tail-down tip of its waist, in body units per unit of sine.
    static let abdomenDrop: CGFloat = 7

    /// Rotates the context for the head's tilt, nose up for a positive tilt.
    /// Side on, a tip about the neck; face on (where the same turn in the
    /// picture would cock the head over, and flip it as it passed the front
    /// view), the head rises on its neck instead.
    static func headTurn(_ pose: SpiderPose, hc: V2, hr: CGFloat, profile f: CGFloat, in ctx: CGContext) {
        let cock = drawnCock(pose, profile: f)
        guard abs(pose.headTilt) > 0.0005 || abs(cock) > 0.0005 else { return }
        let n = neck(hc: hc, hr: hr, profile: f)
        ctx.translateBy(x: n.x, y: n.y + headRise * sin(pose.headTilt) * (1 - f))
        ctx.rotate(by: pose.headTilt * f + cock)
        ctx.translateBy(x: -n.x, y: -n.y)
    }

    /// The head's cock as a turn in the head's own frame — which is
    /// mirrored with the legs, and again if the upper body is round past
    /// the front view from them — so that on the screen it stays tipped
    /// the same way as it turns through the front view, rather than
    /// flipping over with the mirror. Only the face-on share of it shows.
    static func drawnCock(_ pose: SpiderPose, profile f: CGFloat) -> CGFloat {
        guard abs(pose.headCock) > 0.0005 else { return 0 }
        let mirror: CGFloat = (pose.facing >= 0 ? 1 : -1) * (upperTurn(pose).flip ? -1 : 1)
        return pose.headCock * mirror * (1 - f)
    }

    /// Face on, the face goes up the head as it looks up (and down it as it
    /// looks down): drawn on top of `headTurn`, for the face and palps only.
    static func faceLift(_ pose: SpiderPose, profile f: CGFloat) -> CGFloat {
        faceRise * sin(pose.headTilt) * (1 - f)
    }

    /// The yaw of the head and abdomen, which can be turned further round
    /// than the legs are standing (`facing + headTurn`): how far round it
    /// is (1 = side on, 0 = facing you), and whether it is round past the
    /// front view from the way the legs face — then it is drawn mirrored
    /// about the body's middle. Everything of it is laid out symmetrically
    /// about that line face on, so it goes past the front view unseen; the
    /// legs, whose layering is not symmetric there, stay as they stand.
    static func upperTurn(_ pose: SpiderPose) -> (f: CGFloat, flip: Bool) {
        let legs = profileAmount(yaw: pose.facing)
        guard pose.headTurn != 0 else { return (legs, false) }
        let y = clamp(pose.facing + pose.headTurn, -1, 1)
        return (profileAmount(yaw: y), (y >= 0) != (pose.facing >= 0))
    }

    /// Whether this look's head and abdomen are their own mirror image face
    /// on, so they can be turned round past the front view from the legs
    /// unseen. A lopsided hat, an eyepatch or a wink would flip over to the
    /// other side as they went past: with those the head stays on the legs'
    /// side of the front view. Worked out once per look by drawing the upper
    /// body both ways round and comparing.
    static func faceOnSymmetric(_ look: SpiderLook) -> Bool {
        cacheLock.lock()
        let known = symmetryKnown[look]
        cacheLock.unlock()
        if let known { return known }
        var p = SpiderPose()
        p.outfit = look
        p.grounded = 0
        p.facing = 0.5
        let side = 128
        func picture(_ turn: CGFloat) -> [UInt8] {
            p.headTurn = turn
            guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
            // (Body units, 2 px each: the body's middle low enough in the
            // picture that the tallest hat is in it.)
            c.scaleBy(x: 2, y: 2)
            draw(p, in: c, bounds: CGRect(x: 0, y: -6, width: 64, height: 64))
            guard let d = c.data else { return [] }
            return Array(UnsafeBufferPointer(start: d.bindMemory(to: UInt8.self, capacity: side * side * 4), count: side * side * 4))
        }
        let a = picture(-0.5 + 0.0005), b = picture(-0.5 - 0.0005)
        var off = 0
        for k in stride(from: 0, to: min(a.count, b.count), by: 4) {
            let d = abs(Int(a[k]) - Int(b[k])) + abs(Int(a[k + 1]) - Int(b[k + 1])) + abs(Int(a[k + 2]) - Int(b[k + 2]))
                + abs(Int(a[k + 3]) - Int(b[k + 3]))
            if d > 90 { off += 1 }
        }
        let symmetric = !a.isEmpty && off <= 40
        cacheLock.lock()
        symmetryKnown[look] = symmetric
        cacheLock.unlock()
        return symmetric
    }
    private static var symmetryKnown: [SpiderLook: Bool] = [:]

    /// From the legs' frame into the head's: mirrored if the upper body is
    /// round past the front view from them, tipped on its neck, and folded
    /// for a roll.
    /// The head's frame as `enterHead` draws it — tipped and cocked about
    /// the neck, folded into a ball, mirrored with the upper body — taken
    /// back into the legs' own (unmirrored) frame, before the lean: what a
    /// point fixed on the head (a hip) is carried by.
    static func headCarry(_ pose: SpiderPose) -> CGAffineTransform {
        let upper = upperTurn(pose)
        let f = upper.f
        let hr = lerp(frontHead.r, head.r, f) * pose.outfit.bodyMetrics.head
        let hc = V2.lerp(frontHead.c, head.c, f)
        let mirror = upper.flip ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        var t = mirror
        let cock = drawnCock(pose, profile: f)
        if abs(pose.headTilt) > 0.0005 || abs(cock) > 0.0005 {
            let n = neck(hc: hc, hr: hr, profile: f)
            t = t.translatedBy(x: n.x, y: n.y + headRise * sin(pose.headTilt) * (1 - f))
            t = t.rotated(by: pose.headTilt * f + cock)
            t = t.translatedBy(x: -n.x, y: -n.y)
        }
        let b = pose.ball * f
        if b > 0.001 {
            t = t.translatedBy(x: neck.x, y: neck.y)
            t = t.rotated(by: -1.2 * b)
            t = t.scaledBy(x: 1 - 0.15 * b, y: 1 - 0.15 * b)
            t = t.translatedBy(x: -neck.x - 3 * b, y: -neck.y)
        }
        // (A point in the legs' frame is in the head's at its mirror image.)
        return mirror.concatenating(t)
    }

    static func enterHead(_ pose: SpiderPose, upper: (f: CGFloat, flip: Bool), hr: CGFloat, in ctx: CGContext) {
        if upper.flip { ctx.scaleBy(x: -1, y: 1) }
        let hc = V2.lerp(frontHead.c, head.c, upper.f)
        headTurn(pose, hc: hc, hr: hr, profile: upper.f, in: ctx)
        foldHead(pose, profile: upper.f, in: ctx)
    }

    /// Short hairs standing off an ellipse's rim.
    private static func drawHairs(_ c: V2, _ rx: CGFloat, _ ry: CGFloat, count: Int,
                                  colour: CGColor, in ctx: CGContext) {
        ctx.setStrokeColor(colour.copy(alpha: 0.75)!)
        ctx.setLineWidth(1.2)
        ctx.setLineCap(.round)
        for i in 0..<count {
            let a = (CGFloat(i) + 0.5) / CGFloat(count) * 2 * .pi
            let n = V2(cos(a) * ry, sin(a) * rx).normalized
            let p = V2(c.x + cos(a) * rx, c.y + sin(a) * ry)
            let len = 2.2 + sin(a * 3.7 + CGFloat(count)) * 0.8
            let tip = p + n * len + V2(0, 0.4)
            ctx.beginPath(); ctx.move(to: p.point); ctx.addLine(to: tip.point); ctx.strokePath()
        }
    }

    /// Markings on the abdomen, clipped to it. Patterns are laid out in the
    /// abdomen's own frame (u toward the head, v up), and squeezed onto the
    /// centre line as the body turns to the front view, so they never jump
    /// when the sprite mirrors.
    private static func drawPattern(_ look: SpiderLook, ac: V2, arx: CGFloat, ary: CGFloat,
                                    profile f: CGFloat, path: CGPath, pal: Palette, in ctx: CGContext) {
        guard look.pattern != .plain else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.translateBy(x: ac.x, y: ac.y)
        // The layout narrows toward the front view, and a mirrored copy fades
        // in there, so at the moment the sprite mirrors the marking is
        // already symmetric and nothing jumps.
        let squeeze = lerp(0.55, 1, f)
        let mirrorAlpha = 1 - smoothstep(f)
        paintPattern(look.pattern, arx: arx * squeeze, ary: ary, alpha: 1, pal: pal, in: ctx)
        if mirrorAlpha > 0.01 {
            paintPattern(look.pattern, arx: -arx * squeeze, ary: ary, alpha: mirrorAlpha, pal: pal, in: ctx)
        }
        ctx.restoreGState()
    }

    /// One copy of a marking in the abdomen's unit frame (u toward the head,
    /// v up), scaled by the given radii. A negative `arx` mirrors it.
    private static func paintPattern(_ pattern: Pattern, arx: CGFloat, ary: CGFloat, alpha: CGFloat,
                                     pal: Palette, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.scaleBy(x: arx, y: ary)
        ctx.setFillColor(pal.accent)
        ctx.setStrokeColor(pal.accent)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let sx = abs(arx)
        func ellipse(_ u: CGFloat, _ v: CGFloat, _ ru: CGFloat, _ rv: CGFloat) {
            ctx.fillEllipse(in: CGRect(x: u - ru, y: v - rv, width: ru * 2, height: rv * 2))
        }
        switch pattern {
        case .plain:
            break
        case .stripe:
            ellipse(0.05, 0.95, 0.78, 0.5)
        case .spots:
            ellipse(0.35, 0.35, 0.22, 0.22)
            ellipse(-0.32, 0.18, 0.17, 0.17)
            ellipse(0.06, -0.36, 0.15, 0.15)
            ellipse(-0.5, -0.4, 0.12, 0.12)
        case .chevron:
            ctx.setLineWidth(0.2)
            for du in [CGFloat(0), -0.45] {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: du - 0.25, y: 0.62))
                ctx.addLine(to: CGPoint(x: du + 0.22, y: 0.05))
                ctx.addLine(to: CGPoint(x: du - 0.25, y: -0.55))
                ctx.strokePath()
            }
        case .heart:
            ctx.saveGState()
            ctx.scaleBy(x: 1 / sx, y: 1 / ary)
            drawHeart(at: CGPoint(x: 0, y: -ary * 0.02), size: min(sx, ary) * 0.42, colour: pal.accent, in: ctx)
            ctx.restoreGState()
        case .star:
            ctx.saveGState()
            ctx.scaleBy(x: 1 / sx, y: 1 / ary)
            drawStar(at: CGPoint(x: 0, y: 0), size: min(sx, ary) * 0.55, colour: pal.accent, in: ctx)
            ctx.restoreGState()
        case .saddle:
            ellipse(0.05, 0.55, 0.86, 0.6)
        case .bands:
            for u in [CGFloat(-0.55), 0, 0.55] {
                ctx.fill(CGRect(x: u - 0.09, y: -1.3, width: 0.18, height: 2.6))
            }
        case .diamond:
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0, y: 0.6))
            ctx.addLine(to: CGPoint(x: 0.5, y: 0))
            ctx.addLine(to: CGPoint(x: 0, y: -0.6))
            ctx.addLine(to: CGPoint(x: -0.5, y: 0))
            ctx.closePath()
            ctx.fillPath()
        case .speckle:
            // A scatter of tiny flecks, fixed so they never crawl.
            for k in 0..<26 {
                let a = CGFloat(k) * 2.399
                let rr = 0.18 + 0.75 * ((CGFloat(k * 37 % 17)) / 17)
                let x = cos(a) * rr, y = sin(a) * rr
                let r = 0.045 + 0.035 * CGFloat(k % 3)
                ellipse(x, y, r, r)
            }
        case .zigzag:
            ctx.setLineWidth(0.16)
            for v in [CGFloat(0.35), -0.3] {
                ctx.beginPath()
                var x: CGFloat = -1.1
                var up = true
                ctx.move(to: CGPoint(x: x, y: v))
                while x < 1.1 {
                    x += 0.22
                    ctx.addLine(to: CGPoint(x: x, y: v + (up ? 0.22 : -0.22)))
                    up.toggle()
                }
                ctx.strokePath()
            }
        case .skull:
            ellipse(0.05, 0.12, 0.34, 0.34)
            ctx.fill(CGRect(x: -0.2, y: -0.45, width: 0.5, height: 0.32))
            ctx.setFillColor(pal.bodyFill)
            ellipse(-0.1, 0.16, 0.1, 0.12)
            ellipse(0.2, 0.16, 0.1, 0.12)
            ctx.fill(CGRect(x: -0.06, y: -0.45, width: 0.06, height: 0.18))
            ctx.fill(CGRect(x: 0.1, y: -0.45, width: 0.06, height: 0.18))
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0.05, y: 0.0)); ctx.addLine(to: CGPoint(x: -0.03, y: -0.12)); ctx.addLine(to: CGPoint(x: 0.13, y: -0.12))
            ctx.closePath(); ctx.fillPath()
        case .moon:
            ellipse(0.0, 0.05, 0.42, 0.42)
            ctx.setFillColor(pal.bodyFill)
            ellipse(0.18, 0.15, 0.34, 0.34)
            ctx.setFillColor(pal.accent)
            for (x, y) in [(CGFloat(0.5), CGFloat(-0.35)), (-0.55, 0.5), (0.45, 0.6)] {
                ctx.saveGState(); ctx.scaleBy(x: 1 / sx, y: 1 / ary)
                drawStar(at: CGPoint(x: x * sx, y: y * ary), size: min(sx, ary) * 0.09, colour: pal.accent, in: ctx)
                ctx.restoreGState()
            }
        case .flower:
            for k in 0..<6 {
                let a = CGFloat(k) / 6 * 2 * .pi
                ellipse(cos(a) * 0.3, sin(a) * 0.3, 0.17, 0.17)
            }
            ctx.setFillColor(pal.accentShade(darker: 0.4, lighter: 0.5))
            ellipse(0, 0, 0.14, 0.14)
        case .eyespots:
            // Two false eyes on the back, to scare the birds.
            for x in [CGFloat(-0.38), 0.4] {
                ellipse(x, 0.2, 0.3, 0.3)
                ctx.setFillColor(pal.bodyFill)
                ellipse(x, 0.2, 0.2, 0.2)
                ctx.setFillColor(pal.eyeDark)
                ellipse(x, 0.2, 0.11, 0.11)
                ctx.setFillColor(pal.accent)
            }
        case .hourglass:
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -0.3, y: 0.55)); ctx.addLine(to: CGPoint(x: 0.3, y: 0.55))
            ctx.addLine(to: CGPoint(x: 0.05, y: 0.05)); ctx.addLine(to: CGPoint(x: 0.3, y: -0.5))
            ctx.addLine(to: CGPoint(x: -0.3, y: -0.5)); ctx.addLine(to: CGPoint(x: -0.05, y: 0.05))
            ctx.closePath(); ctx.fillPath()
        case .tiger:
            ctx.setLineWidth(0.14)
            ctx.setLineCap(.round)
            for (u, len) in [(CGFloat(-0.6), CGFloat(0.5)), (-0.25, 0.75), (0.15, 0.8), (0.5, 0.55), (0.8, 0.35)] {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: u, y: 1.1))
                ctx.addQuadCurve(to: CGPoint(x: u + 0.12, y: 1.1 - len * 1.4), control: CGPoint(x: u - 0.18, y: 1.1 - len * 0.7))
                ctx.strokePath()
            }
        case .leopard:
            let dark = pal.accentShade(darker: 0.55, lighter: 0.4, over: 0.45)
            for (x, y, r) in [(CGFloat(0.35), CGFloat(0.35), CGFloat(0.2)), (-0.35, 0.2, 0.17), (0.05, -0.35, 0.16), (-0.5, -0.45, 0.13), (0.55, -0.25, 0.14), (-0.05, 0.6, 0.12)] {
                ctx.setFillColor(pal.accent)
                ellipse(x, y, r, r)
                ctx.setFillColor(dark)
                for k in 0..<3 {
                    let a = CGFloat(k) / 3 * 2 * .pi + x * 5
                    ellipse(x + cos(a) * r * 0.75, y + sin(a) * r * 0.75, r * 0.4, r * 0.4)
                }
            }
        case .checker:
            let n = 5
            for i in 0..<n { for j in 0..<n where (i + j) % 2 == 0 {
                let x = -1.0 + CGFloat(i) * 0.4, y = -1.0 + CGFloat(j) * 0.4
                ctx.fill(CGRect(x: x, y: y, width: 0.4, height: 0.4))
            } }
        case .lightning:
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0.15, y: 0.7)); ctx.addLine(to: CGPoint(x: -0.3, y: 0.05))
            ctx.addLine(to: CGPoint(x: 0.0, y: 0.05)); ctx.addLine(to: CGPoint(x: -0.2, y: -0.65))
            ctx.addLine(to: CGPoint(x: 0.3, y: -0.05)); ctx.addLine(to: CGPoint(x: 0.02, y: -0.05))
            ctx.closePath(); ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// A knitted jumper over the abdomen: clipped to it, with a ribbed hem
    /// low down and a collar where the head joins.
    private static func drawSweater(ac: V2, arx: CGFloat, ary: CGFloat, profile f: CGFloat, path: CGPath,
                                    pal: Palette, in ctx: CGContext) {
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let hem = ac.y - ary * 0.35
        ctx.setFillColor(pal.accent)
        ctx.fill(CGRect(x: ac.x - arx * 1.5, y: hem, width: arx * 3, height: ary * 2))
        // Ribbing along the hem, and a stitch texture above it.
        ctx.setStrokeColor(pal.accentRGB.darker(0.3).cg)
        ctx.setLineWidth(0.9)
        var x = ac.x - arx * 1.2
        while x < ac.x + arx * 1.2 {
            ctx.beginPath(); ctx.move(to: CGPoint(x: x, y: hem)); ctx.addLine(to: CGPoint(x: x, y: hem + 3.2)); ctx.strokePath()
            x += 2.4
        }
        ctx.setLineWidth(1.4)
        ctx.beginPath(); ctx.move(to: CGPoint(x: ac.x - arx * 1.5, y: hem + 3.2)); ctx.addLine(to: CGPoint(x: ac.x + arx * 1.5, y: hem + 3.2)); ctx.strokePath()
        ctx.setStrokeColor(pal.accentRGB.darker(0.18).cg)
        ctx.setLineWidth(0.8)
        var y = hem + 6
        while y < ac.y + ary * 1.1 {
            ctx.beginPath()
            var xx = ac.x - arx * 1.3
            ctx.move(to: CGPoint(x: xx, y: y))
            while xx < ac.x + arx * 1.3 { xx += 2.2; ctx.addLine(to: CGPoint(x: xx, y: y + (Int(xx / 2.2) % 2 == 0 ? 0.8 : -0.8))) }
            ctx.strokePath()
            y += 3.4
        }
        ctx.restoreGState()
        // The collar, at the neck.
        let n = V2.lerp(V2(0, ac.y - ary * 0.5), V2(ac.x + arx * 0.85, ac.y + ary * 0.05), f)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(6.5)
        ctx.setLineCap(.round)
        ctx.beginPath(); ctx.move(to: CGPoint(x: n.x, y: n.y + 5 * f + 6 * (1 - f))); ctx.addLine(to: CGPoint(x: n.x + 8 * (1 - f), y: n.y - 6 * f + 6 * (1 - f))); ctx.strokePath()
        ctx.setStrokeColor(pal.accentRGB.darker(0.2).cg)
        ctx.setLineWidth(4.5)
        ctx.beginPath(); ctx.move(to: CGPoint(x: n.x, y: n.y + 5 * f + 6 * (1 - f))); ctx.addLine(to: CGPoint(x: n.x + 8 * (1 - f), y: n.y - 6 * f + 6 * (1 - f))); ctx.strokePath()
    }

    /// A frilly skirt round the abdomen's waist, its scalloped hem hanging
    /// below the belly and swishing with the walk.
    private static func drawTutu(pose: SpiderPose, ac: V2, arx: CGFloat, ary: CGFloat, profile f: CGFloat,
                                 pal: Palette, in ctx: CGContext) {
        let tint = pal.accentRGB.lighter(0.25)
        let swish = pose.abdomenSway * 3
        let waistY = ac.y - ary * 0.15
        for layer in 0..<2 {
            let alpha: CGFloat = layer == 0 ? 0.6 : 0.9
            // Stiff net: it flares out from the waist rather than hanging.
            let flare = arx * (1.6 + CGFloat(layer) * 0.2)
            let hemY = ac.y - ary * (1.2 - CGFloat(layer) * 0.2)
            let p = CGMutablePath()
            let wl = ac.x - arx * 0.9, wr = ac.x + arx * lerp(0.85, 0.6, f)
            let left = ac.x - flare, right = ac.x + flare * lerp(0.95, 0.6, f)
            p.move(to: CGPoint(x: wl, y: waistY))
            let n = 8
            for k in 0...n {
                let u = CGFloat(k) / CGFloat(n)
                let x = lerp(left, right, u) + swish * (1 - abs(u - 0.5) * 2)
                let y = hemY + (k % 2 == 0 ? 0 : 2.6) - sin(u * .pi) * 2.5
                if k == 0 { p.addLine(to: CGPoint(x: x, y: y)) }
                else { p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - (right - left) / CGFloat(n) / 2, y: y - 2.2)) }
            }
            p.addLine(to: CGPoint(x: wr, y: waistY))
            p.closeSubpath()
            ctx.addPath(p); ctx.setFillColor(tint.alpha(alpha)); ctx.fillPath()
            ctx.addPath(p); ctx.setStrokeColor(pal.accentRGB.darker(0.3).alpha(alpha)); ctx.setLineWidth(1.1); ctx.setLineJoin(.round); ctx.strokePath()
            // Gathers falling from the waist.
            ctx.setStrokeColor(pal.accentRGB.darker(0.2).alpha(alpha * 0.6))
            ctx.setLineWidth(0.8)
            for k in 1..<n {
                let u = CGFloat(k) / CGFloat(n)
                let x0 = lerp(wl, wr, u), x1 = lerp(left, right, u) + swish * (1 - abs(u - 0.5) * 2)
                ctx.beginPath(); ctx.move(to: CGPoint(x: x0, y: waistY)); ctx.addLine(to: CGPoint(x: x1, y: hemY + 1.5)); ctx.strokePath()
            }
        }
        // The waistband.
        ctx.setStrokeColor(pal.accentRGB.darker(0.35).cg)
        ctx.setLineWidth(2.4)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: ac.x - arx * 0.95, y: waistY + 1))
        ctx.addLine(to: CGPoint(x: ac.x + arx * lerp(0.9, 0.65, f), y: waistY + 1))
        ctx.strokePath()
    }

    /// Twin rockets on the back, with a flame that only burns when it is
    /// in the air.
    private static func drawJetpack(pose: SpiderPose, ac: V2, arx: CGFloat, ary: CGFloat, profile f: CGFloat,
                                    pal: Palette, in ctx: CGContext) {
        let c = V2(ac.x - 2 * f, ac.y + ary * 0.45)
        let steel = CGColor(red: 0.66, green: 0.68, blue: 0.72, alpha: 1)
        let dark = CGColor(red: 0.42, green: 0.44, blue: 0.48, alpha: 1)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(3.6)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: c.x - 4, y: c.y + 2))
        ctx.addQuadCurve(to: CGPoint(x: c.x + 5, y: c.y + 2), control: CGPoint(x: c.x + 1, y: c.y - ary * 0.7))
        ctx.strokePath()
        let burn = 1 - pose.grounded
        for (dx, w) in [(CGFloat(-4.5), CGFloat(7.5)), (4.5, 7.5)] {
            let tank = CGRect(x: c.x + dx - w / 2, y: c.y - 4, width: w, height: 16)
            let p = CGPath(roundedRect: tank, cornerWidth: 3, cornerHeight: 3, transform: nil)
            ctx.setLineWidth(2)
            ctx.addPath(p); ctx.setFillColor(steel); ctx.fillPath()
            ctx.addPath(p); ctx.strokePath()
            ctx.setFillColor(dark)
            ctx.fill(CGRect(x: tank.minX + 1, y: tank.minY + 3, width: w - 2, height: 2))
            ctx.setFillColor(pal.accent)
            ctx.fillEllipse(in: CGRect(x: tank.midX - 1.8, y: tank.maxY - 6, width: 3.6, height: 3.6))
            // Nozzle and flame.
            ctx.setFillColor(dark)
            ctx.fill(CGRect(x: tank.minX + 1, y: tank.minY - 2.5, width: w - 2, height: 2.5))
            if burn > 0.05 {
                let len = (6 + sin(pose.time * 31 + dx) * 2) * burn
                let flame = CGMutablePath()
                flame.move(to: CGPoint(x: tank.minX + 1, y: tank.minY - 2.5))
                flame.addLine(to: CGPoint(x: tank.maxX - 1, y: tank.minY - 2.5))
                flame.addLine(to: CGPoint(x: tank.midX, y: tank.minY - 2.5 - len))
                flame.closeSubpath()
                ctx.addPath(flame); ctx.setFillColor(CGColor(red: 1, green: 0.6, blue: 0.1, alpha: 0.9 * burn)); ctx.fillPath()
                let inner = CGMutablePath()
                inner.move(to: CGPoint(x: tank.minX + 2, y: tank.minY - 2.5))
                inner.addLine(to: CGPoint(x: tank.maxX - 2, y: tank.minY - 2.5))
                inner.addLine(to: CGPoint(x: tank.midX, y: tank.minY - 2.5 - len * 0.55))
                inner.closeSubpath()
                ctx.addPath(inner); ctx.setFillColor(CGColor(red: 1, green: 0.95, blue: 0.5, alpha: 0.95 * burn)); ctx.fillPath()
            }
        }
    }

    /// A stick over the shoulder with a spotted bundle on the end.
    private static func drawBindle(ac: V2, arx: CGFloat, ary: CGFloat, hc: V2, hr: CGFloat, profile f: CGFloat,
                                   pal: Palette, in ctx: CGContext) {
        let shoulder = V2.lerp(V2(6, 2), V2(hc.x - hr * 0.3, hc.y + hr * 0.2), f)
        let tip = V2.lerp(V2(14, 24), V2(ac.x - arx * 0.9, ac.y + ary * 1.75), f)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(3.6)
        ctx.beginPath(); ctx.move(to: shoulder.point); ctx.addLine(to: tip.point); ctx.strokePath()
        ctx.setStrokeColor(CGColor(red: 0.62, green: 0.42, blue: 0.24, alpha: 1))
        ctx.setLineWidth(2)
        ctx.beginPath(); ctx.move(to: shoulder.point); ctx.addLine(to: tip.point); ctx.strokePath()
        // The bundle hangs off the end.
        let b = tip + V2(-1, -6.5)
        let bundle = CGMutablePath()
        bundle.addEllipse(in: CGRect(x: b.x - 6.5, y: b.y - 5.5, width: 13, height: 11))
        ctx.addPath(bundle); ctx.setFillColor(pal.accent); ctx.fillPath()
        ctx.saveGState()
        ctx.addPath(bundle); ctx.clip()
        ctx.setFillColor(pal.accentShade(darker: 0.4, lighter: 0.5))
        for (x, y) in [(CGFloat(-3), CGFloat(2)), (2, 3), (-1, -2), (4, -1), (-4, -3)] {
            ctx.fillEllipse(in: CGRect(x: b.x + x - 1.1, y: b.y + y - 1.1, width: 2.2, height: 2.2))
        }
        ctx.restoreGState()
        ctx.addPath(bundle); ctx.setStrokeColor(pal.outline); ctx.setLineWidth(1.6); ctx.strokePath()
        // The knot at the stick.
        ctx.setFillColor(pal.accentRGB.darker(0.2).cg)
        ctx.fillEllipse(in: CGRect(x: tip.x - 2.2, y: tip.y - 2.2, width: 4.4, height: 4.4))
        ctx.strokeEllipse(in: CGRect(x: tip.x - 2.2, y: tip.y - 2.2, width: 4.4, height: 4.4))
    }

    private static func drawBackpack(ac: V2, arx: CGFloat, ary: CGFloat, profile f: CGFloat,
                                     pal: Palette, in ctx: CGContext) {
        // A little pack riding on top of the abdomen, with a flap and a strap.
        let c = V2(ac.x + 1 * f, ac.y + ary * 0.55)
        let w: CGFloat = 12, h: CGFloat = 9.5
        let body = CGRect(x: c.x - w / 2, y: c.y, width: w, height: h)
        let p = CGPath(roundedRect: body, cornerWidth: 3, cornerHeight: 3, transform: nil)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(3.8)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: c.x - w * 0.3, y: c.y + 1))
        ctx.addQuadCurve(to: CGPoint(x: c.x + w * 0.3, y: c.y + 1), control: CGPoint(x: c.x, y: c.y - ary * 0.7))
        ctx.strokePath()
        ctx.setLineWidth(2.2)
        ctx.addPath(p); ctx.setFillColor(pal.accent); ctx.fillPath()
        ctx.addPath(p); ctx.strokePath()
        let flap = CGRect(x: c.x - w / 2, y: c.y + h * 0.55, width: w, height: h * 0.45)
        let fp = CGPath(roundedRect: flap, cornerWidth: 3, cornerHeight: 3, transform: nil)
        ctx.addPath(fp); ctx.setFillColor(pal.accentRGB.darker(0.3).cg); ctx.fillPath()
        ctx.addPath(fp); ctx.strokePath()
        ctx.setFillColor(pal.outline)
        ctx.fillEllipse(in: CGRect(x: c.x - 1.3, y: c.y + h * 0.55 - 1.3, width: 2.6, height: 2.6))
    }

    private static func drawNeckwear(_ look: SpiderLook, hc: V2, hr: CGFloat, ac: V2, ary: CGFloat,
                                     profile f: CGFloat, pal: Palette, in ctx: CGContext) {
        // Wrapped where the two segments meet: a vertical band in profile that
        // the head then covers the front half of.
        let x = lerp(0, 0.5, f)
        let top = V2.lerp(V2(-11, hc.y + hr * 0.55), V2(x, 9.5), f)
        let bot = V2.lerp(V2(11, hc.y + hr * 0.55), V2(x, -9), f)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(9.5)
        ctx.beginPath(); ctx.move(to: top.point); ctx.addLine(to: bot.point); ctx.strokePath()
        ctx.setStrokeColor(pal.accent)
        ctx.setLineWidth(7.2)
        ctx.beginPath(); ctx.move(to: top.point); ctx.addLine(to: bot.point); ctx.strokePath()
        switch look.accessory {
        case .scarf:
            // A tail trailing back over the abdomen.
            let a = V2.lerp(V2(-6, hc.y + hr * 0.4), V2(x - 1, 6), f)
            let b = V2.lerp(V2(-10, hc.y + hr * 1.3), V2(x - 11, 13 + ary * 0.15), f)
            let cpt = V2.lerp(V2(-9, hc.y + hr * 0.7), V2(x - 4, 12), f)
            for (col, w) in [(pal.outline, 7.4), (pal.accent, 5.2)] {
                ctx.setStrokeColor(col)
                ctx.setLineWidth(w)
                ctx.beginPath(); ctx.move(to: a.point)
                ctx.addQuadCurve(to: b.point, control: cpt.point)
                ctx.strokePath()
            }
            ctx.setStrokeColor(pal.accentRGB.darker(0.35).cg)
            ctx.setLineWidth(1.4)
            for k in 0..<3 {
                let u = 0.3 + CGFloat(k) * 0.25
                let q = V2.lerp(V2.lerp(a, cpt, u), V2.lerp(cpt, b, u), u)
                ctx.beginPath(); ctx.move(to: (q + V2(-2, 0)).point); ctx.addLine(to: (q + V2(2, 0)).point)
                ctx.strokePath()
            }
        case .bandana:
            // The knotted triangle hangs below the neck.
            let p0 = V2.lerp(V2(-8, hc.y + hr * 0.55), V2(x - 3, -6), f)
            let p1 = V2.lerp(V2(8, hc.y + hr * 0.55), V2(x + 4, -8), f)
            let p2 = V2.lerp(V2(0, hc.y - hr * 0.2), V2(x - 2, -19), f)
            for (col, fill) in [(pal.outline, false), (pal.accent, true)] {
                ctx.beginPath(); ctx.move(to: p0.point); ctx.addLine(to: p1.point); ctx.addLine(to: p2.point); ctx.closePath()
                if fill { ctx.setFillColor(col); ctx.fillPath() }
                else { ctx.setStrokeColor(col); ctx.setLineWidth(4.5); ctx.setLineJoin(.round); ctx.strokePath() }
            }
            ctx.setFillColor(pal.accentRGB.lighter(0.5).cg)
            let m = (p0 + p1 + p2) / 3
            ctx.fillEllipse(in: CGRect(x: m.x - 1.2, y: m.y - 1.2, width: 2.4, height: 2.4))
        case .collar:
            // A little bell hanging under the chin.
            let b = V2.lerp(V2(2, -13), V2(hc.x - hr * 0.25, hc.y - hr * 1.0), f)
            let gold = CGColor(red: 0.96, green: 0.78, blue: 0.28, alpha: 1)
            ctx.setFillColor(gold)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(1.4)
            ctx.fillEllipse(in: CGRect(x: b.x - 3.2, y: b.y - 3.2, width: 6.4, height: 6.4))
            ctx.strokeEllipse(in: CGRect(x: b.x - 3.2, y: b.y - 3.2, width: 6.4, height: 6.4))
            ctx.setFillColor(pal.outline)
            ctx.fillEllipse(in: CGRect(x: b.x - 0.9, y: b.y - 3.6, width: 1.8, height: 1.8))
            ctx.beginPath(); ctx.move(to: CGPoint(x: b.x - 2.6, y: b.y - 0.8)); ctx.addLine(to: CGPoint(x: b.x + 2.6, y: b.y - 0.8)); ctx.strokePath()
        case .necktie:
            // Hangs down from the knot, swinging a touch.
            let k = V2.lerp(V2(1, -12), V2(hc.x - hr * 0.35, hc.y - hr * 0.85), f)
            let tip = k + V2(lerp(0, -3, f), -11)
            let tie = CGMutablePath()
            tie.move(to: CGPoint(x: k.x - 2.4, y: k.y))
            tie.addLine(to: CGPoint(x: k.x + 2.4, y: k.y))
            tie.addLine(to: CGPoint(x: tip.x + 3.2, y: tip.y + 3))
            tie.addLine(to: CGPoint(x: tip.x, y: tip.y))
            tie.addLine(to: CGPoint(x: tip.x - 3.2, y: tip.y + 3))
            tie.closeSubpath()
            ctx.setLineJoin(.round)
            ctx.addPath(tie); ctx.setFillColor(pal.accentRGB.darker(0.25).cg); ctx.fillPath()
            ctx.addPath(tie); ctx.setStrokeColor(pal.outline); ctx.setLineWidth(1.6); ctx.strokePath()
            ctx.setFillColor(pal.accentRGB.lighter(0.3).cg)
            ctx.fill(CGRect(x: k.x - 2.4, y: k.y - 1.5, width: 4.8, height: 3))
        case .pearls:
            // A string of pearls, drawn over the plain band.
            ctx.setStrokeColor(pal.accent)
            ctx.setLineWidth(7.2)
            ctx.beginPath(); ctx.move(to: top.point); ctx.addLine(to: bot.point); ctx.strokePath()
            let centre = V2(hc.x - hr * 0.45, hc.y - hr * 0.15)
            for k in 0..<9 {
                let u = CGFloat(k) / 8
                let a = lerp(3.5, 6.0, u)
                let arc = centre + V2.angle(a) * (hr * 0.95)
                let flat = V2.lerp(top, bot, u) + V2(-1, -5)
                let c = V2.lerp(flat, arc, f)
                let r: CGFloat = k == 4 ? 2.6 : 2.0
                ctx.setFillColor(CGColor(red: 0.97, green: 0.95, blue: 0.92, alpha: 1))
                ctx.setStrokeColor(pal.outline.copy(alpha: 0.7)!)
                ctx.setLineWidth(0.8)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
                ctx.fillEllipse(in: CGRect(x: c.x - r * 0.5, y: c.y + r * 0.1, width: r * 0.6, height: r * 0.5))
            }
        case .medal:
            // A ribbon round the neck with a gold medal hanging from it.
            let m = V2.lerp(V2(1, -15), V2(hc.x - hr * 0.35, hc.y - hr * 1.05), f)
            let gold = CGColor(red: 0.96, green: 0.78, blue: 0.28, alpha: 1)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(1.4)
            ctx.setFillColor(gold)
            ctx.fillEllipse(in: CGRect(x: m.x - 4.2, y: m.y - 4.2, width: 8.4, height: 8.4))
            ctx.strokeEllipse(in: CGRect(x: m.x - 4.2, y: m.y - 4.2, width: 8.4, height: 8.4))
            ctx.setStrokeColor(CGColor(red: 0.72, green: 0.52, blue: 0.12, alpha: 1))
            ctx.setLineWidth(0.9)
            ctx.strokeEllipse(in: CGRect(x: m.x - 3, y: m.y - 3, width: 6, height: 6))
            drawStar(at: m.point, size: 2.2, colour: CGColor(red: 0.72, green: 0.52, blue: 0.12, alpha: 1), in: ctx)
        case .lei:
            // Flowers all round the neck, alternating colours.
            let cols = [pal.accent, CGColor(red: 1, green: 0.85, blue: 0.4, alpha: 1), pal.accentRGB.lighter(0.5).cg]
            // Round the neck: in profile an arc under and in front of the
            // head; face on, across the chest.
            let centre = V2(hc.x - hr * 0.45, hc.y - hr * 0.15)
            for k in 0..<7 {
                let u = CGFloat(k) / 6
                let a = lerp(3.6, 5.9, u)
                let arc = centre + V2.angle(a) * (hr * 0.95)
                let flat = V2.lerp(top, bot, u) + V2(-2, -6)
                let c = V2.lerp(flat, arc, f)
                ctx.setFillColor(cols[k % 3])
                ctx.setStrokeColor(pal.outline)
                ctx.setLineWidth(0.9)
                for q in 0..<5 {
                    let a = CGFloat(q) / 5 * 2 * .pi + u * 4
                    let pc = c + V2.angle(a) * 2.8
                    ctx.fillEllipse(in: CGRect(x: pc.x - 2, y: pc.y - 2, width: 4, height: 4))
                }
                ctx.setFillColor(CGColor(red: 1, green: 0.95, blue: 0.7, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: c.x - 1.4, y: c.y - 1.4, width: 2.8, height: 2.8))
            }
        default:
            break
        }
    }

    /// A satchel slung low on the side of the abdomen, on a strap.
    private static func drawSatchel(ac: V2, arx: CGFloat, ary: CGFloat, profile f: CGFloat,
                                    pal: Palette, in ctx: CGContext) {
        let c = V2(ac.x - 3 * f, ac.y - ary * 0.2)
        let w: CGFloat = 15, h: CGFloat = 11
        // The strap goes up over the top of the abdomen.
        ctx.setStrokeColor(pal.outline)
        ctx.setLineCap(.round)
        ctx.setLineWidth(3.2)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: c.x - w * 0.3, y: c.y + h * 0.4))
        ctx.addQuadCurve(to: CGPoint(x: c.x + w * 0.35, y: c.y + h * 0.4), control: CGPoint(x: c.x + 3, y: c.y + ary * 1.3))
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(red: 0.45, green: 0.28, blue: 0.15, alpha: 1))
        ctx.setLineWidth(1.6)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: c.x - w * 0.3, y: c.y + h * 0.4))
        ctx.addQuadCurve(to: CGPoint(x: c.x + w * 0.35, y: c.y + h * 0.4), control: CGPoint(x: c.x + 3, y: c.y + ary * 1.3))
        ctx.strokePath()
        ctx.setStrokeColor(pal.outline)
        let brown = CGColor(red: 0.62, green: 0.42, blue: 0.24, alpha: 1)
        let body = CGPath(roundedRect: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
        ctx.setLineWidth(2)
        ctx.addPath(body); ctx.setFillColor(brown); ctx.fillPath()
        ctx.addPath(body); ctx.strokePath()
        let flap = CGPath(roundedRect: CGRect(x: c.x - w / 2, y: c.y - 0.5, width: w, height: h / 2 + 0.5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
        ctx.addPath(flap); ctx.setFillColor(CGColor(red: 0.45, green: 0.28, blue: 0.15, alpha: 1)); ctx.fillPath()
        ctx.addPath(flap); ctx.strokePath()
        ctx.setFillColor(CGColor(red: 0.96, green: 0.78, blue: 0.28, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: c.x - 1.2, y: c.y - 2, width: 2.4, height: 2.4))
    }

    /// A cape flowing back from the shoulders, or a pair of fairy wings —
    /// both drawn behind the body.
    private static func drawBackwear(_ look: SpiderLook, pose: SpiderPose, ac: V2, arx: CGFloat, ary: CGFloat,
                                     hc: V2, hr: CGFloat, profile f: CGFloat, pal: Palette, in ctx: CGContext) {
        switch look.accessory {
        case .cape:
            // Pinned at the neck, draped over the top of the abdomen and
            // streaming back past it, lifting with the abdomen's sway.
            let lift = pose.abdomenSway * 30
            let neck = V2.lerp(V2(0, 9), V2(ac.x + arx * 0.75, ac.y + ary * 0.55), f)
            let crest = V2.lerp(V2(-6, 12), V2(ac.x - arx * 0.2, ac.y + ary * 1.05), f)
            let tail = V2.lerp(V2(-13, -12), V2(ac.x - arx * 1.7, ac.y - ary * 0.35 + lift), f)
            let hem = V2.lerp(V2(-10, -14), V2(ac.x - arx * 1.0, ac.y - ary * 0.95), f)
            let p = CGMutablePath()
            p.move(to: neck.point)
            p.addQuadCurve(to: tail.point, control: crest.point)
            p.addQuadCurve(to: hem.point, control: CGPoint(x: (tail.x + hem.x) / 2 - 2, y: (tail.y + hem.y) / 2 - 3))
            p.addQuadCurve(to: neck.point, control: CGPoint(x: lerp(-2, ac.x - arx * 0.1, f), y: lerp(-2, ac.y - ary * 0.1, f)))
            p.closeSubpath()
            ctx.setLineJoin(.round)
            ctx.addPath(p); ctx.setFillColor(pal.accentRGB.darker(0.1).cg); ctx.fillPath()
            ctx.addPath(p); ctx.setStrokeColor(pal.outline); ctx.setLineWidth(2.2); ctx.strokePath()
            // A fold line, and the clasp.
            ctx.setStrokeColor(pal.accentRGB.darker(0.4).cg)
            ctx.setLineWidth(1.2)
            ctx.beginPath(); ctx.move(to: CGPoint(x: neck.x - 3, y: neck.y - 2))
            ctx.addQuadCurve(to: CGPoint(x: tail.x + 4, y: tail.y + 3), control: CGPoint(x: crest.x, y: crest.y - 6)); ctx.strokePath()
            ctx.setFillColor(CGColor(red: 0.96, green: 0.78, blue: 0.28, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: neck.x - 2, y: neck.y - 2, width: 4, height: 4))
            ctx.setStrokeColor(pal.outline); ctx.setLineWidth(1)
            ctx.strokeEllipse(in: CGRect(x: neck.x - 2, y: neck.y - 2, width: 4, height: 4))
        case .batWings:
            // Leathery scalloped wings, flapping slowly.
            let base = V2.lerp(V2(0, 6), V2(ac.x + arx * 0.3, ac.y + ary * 0.5), f)
            let flap = sin(pose.time * 2.2) * 0.12
            let skin = CGColor(red: 0.20, green: 0.14, blue: 0.24, alpha: 1)
            let rim = CGColor(red: 0.10, green: 0.06, blue: 0.12, alpha: 1)
            for side in [CGFloat(-1), 1] {
                let sw = lerp(side, 1, f)
                let span = V2.lerp(V2(sw * 26, 18), V2(-24 * (side > 0 ? 1 : 0.8), 16 + (side > 0 ? 5 : 0)), f)
                ctx.saveGState()
                ctx.translateBy(x: base.x, y: base.y)
                ctx.rotate(by: flap * (side > 0 ? 1 : -1))
                let w = CGMutablePath()
                w.move(to: .zero)
                w.addQuadCurve(to: CGPoint(x: span.x, y: span.y), control: CGPoint(x: span.x * 0.3, y: span.y * 1.4))
                // Three scallops back to the body.
                for k in 0..<3 {
                    let u0 = 1 - CGFloat(k) / 3, u1 = 1 - CGFloat(k + 1) / 3
                    let a = CGPoint(x: span.x * u0, y: span.y * u0 - (1 - u0) * 6)
                    let b = CGPoint(x: span.x * u1 * 0.9, y: span.y * u1 * 0.4 - 4)
                    w.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2, y: min(a.y, b.y) - 5))
                }
                w.closeSubpath()
                ctx.addPath(w); ctx.setFillColor(skin); ctx.fillPath()
                ctx.addPath(w); ctx.setStrokeColor(rim); ctx.setLineWidth(1.6); ctx.setLineJoin(.round); ctx.strokePath()
                ctx.setStrokeColor(rim)
                ctx.setLineWidth(1)
                for u in [CGFloat(0.35), 0.65] {
                    ctx.beginPath(); ctx.move(to: .zero)
                    ctx.addLine(to: CGPoint(x: span.x * u * 0.95, y: span.y * u * 0.55 - 3)); ctx.strokePath()
                }
                ctx.restoreGState()
            }
        case .balloon:
            // Tied to the top of the abdomen, bobbing about on its string.
            let knot = V2.lerp(V2(0, 17), V2(ac.x, ac.y + ary * 0.95), f)
            let t = pose.time
            let bob = V2(sin(t * 1.3) * 3 - 6 * f, 24 + cos(t * 0.9) * 2)
            let b = knot + bob
            ctx.setStrokeColor(CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 0.9))
            ctx.setLineWidth(0.9)
            ctx.beginPath(); ctx.move(to: knot.point)
            ctx.addQuadCurve(to: CGPoint(x: b.x, y: b.y - 8), control: CGPoint(x: knot.x + bob.x * 0.2, y: knot.y + bob.y * 0.6))
            ctx.strokePath()
            let body = CGRect(x: b.x - 7, y: b.y - 8, width: 14, height: 17)
            ctx.setFillColor(pal.accent)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(1.6)
            ctx.fillEllipse(in: body); ctx.strokeEllipse(in: body)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.45))
            ctx.fillEllipse(in: CGRect(x: b.x - 4.5, y: b.y + 1, width: 3.5, height: 5))
            ctx.setFillColor(pal.accentRGB.darker(0.3).cg)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: b.x - 1.8, y: b.y - 10)); ctx.addLine(to: CGPoint(x: b.x + 1.8, y: b.y - 10)); ctx.addLine(to: CGPoint(x: b.x, y: b.y - 7.5))
            ctx.closePath(); ctx.fillPath()
        case .wings:
            // Two translucent wings rising from the back, fluttering gently.
            let base = V2.lerp(V2(0, 6), V2(ac.x + arx * 0.3, ac.y + ary * 0.5), f)
            let flutter = sin(pose.odometer * 0.9 + pose.abdomenSway * 4) * 0.08
            let tint = CGColor(red: 0.78, green: 0.93, blue: 1, alpha: 0.7)
            let rim = CGColor(red: 0.45, green: 0.68, blue: 0.95, alpha: 0.95)
            for side in [CGFloat(-1), 1] {
                let sw = lerp(side, 1, f)          // in profile both trail the same way
                let dir = V2.lerp(V2(sw * 22, 24), V2(-20 * (side > 0 ? 1 : 0.75), 22 + (side > 0 ? 6 : 0)), f)
                ctx.saveGState()
                ctx.translateBy(x: base.x, y: base.y)
                ctx.rotate(by: flutter * (side > 0 ? 1 : -1))
                let w = CGMutablePath()
                w.move(to: .zero)
                w.addQuadCurve(to: CGPoint(x: dir.x, y: dir.y), control: CGPoint(x: dir.x * 0.2, y: dir.y * 1.1))
                w.addQuadCurve(to: CGPoint(x: dir.x * 0.85, y: dir.y * 0.25), control: CGPoint(x: dir.x * 1.25, y: dir.y * 0.7))
                w.addQuadCurve(to: .zero, control: CGPoint(x: dir.x * 0.5, y: -1))
                w.closeSubpath()
                ctx.addPath(w); ctx.setFillColor(tint); ctx.fillPath()
                ctx.addPath(w); ctx.setStrokeColor(rim); ctx.setLineWidth(1.2); ctx.strokePath()
                ctx.setStrokeColor(CGColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 0.45))
                ctx.setLineWidth(0.8)
                ctx.beginPath(); ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: dir.x * 0.7, y: dir.y * 0.7)); ctx.strokePath()
                ctx.restoreGState()
            }
        default:
            break
        }
    }

    /// The gaze in the face's own frame. The look is a screen-space
    /// direction, and the face is drawn turned by the heading, mirrored,
    /// leaned and tilted: all of that is undone, so the eyes look at the
    /// pointer on a window's side or hanging under the menu bar just as
    /// they do on a shelf, and a glance to the left stays a glance to the
    /// left whichever way it faces.
    static func faceGaze(_ pose: SpiderPose, profile f: CGFloat) -> V2 {
        var g = pose.look.rotated(by: -pose.heading)
        g.x *= pose.facing >= 0 ? 1 : -1
        g = g.rotated(by: -pose.bodyPitch)
        if upperTurn(pose).flip { g.x = -g.x }
        return g.rotated(by: -pose.headTilt * f - drawnCock(pose, profile: f)).clampedLength(1)
    }

    /// Tools only: the screen direction the glints are drawn toward — the
    /// face-frame gaze carried out through the head's tilt, the upper
    /// body's turn, the lean, the mirror and the heading, as the context
    /// does.
    static func drawnGaze(_ pose: SpiderPose) -> V2 {
        let turned = upperTurn(pose)
        let mirror: CGFloat = pose.facing >= 0 ? 1 : -1
        var g = faceGaze(pose, profile: turned.f).rotated(by: pose.headTilt * turned.f + drawnCock(pose, profile: turned.f))
        if turned.flip { g.x = -g.x }
        g = g.rotated(by: pose.bodyPitch)
        g.x *= mirror
        return g.rotated(by: pose.heading)
    }

    private static func drawFace(_ pose: SpiderPose, profile f: CGFloat,
                                 look: SpiderLook, pal: Palette, in ctx: CGContext) {
        let grow = (1 + pose.startled * 0.16) * look.eyeSize
        let happy = pose.happy
        let blink = clamp(max(pose.blink, look.eyeLid), 0, 1)
        let look2 = faceGaze(pose, profile: f)
        let hc = V2.lerp(frontHead.c, head.c, f)
        let hr = lerp(frontHead.r, head.r, f) * look.bodyMetrics.head
        let hm = look.bodyMetrics.head
        // The glints sit toward the back of each eye in profile. Face on,
        // they come round to one side of the picture whichever way the face
        // is mirrored, so they stay put as it turns through the front view.
        let facingSign: CGFloat = pose.facing + pose.headTurn >= 0 ? 1 : -1
        let glintSide = lerp(facingSign, 1, smoothstep(clamp(f / 0.6, 0, 1)))

        // Blush, when it is pleased with you (the same either side face on).
        if happy > 0.25 {
            let a = Double(0.42 * (happy - 0.25) / 0.75)
            ctx.setFillColor(CGColor(red: 0.898, green: 0.451, blue: 0.325, alpha: a))
            let b1 = V2.lerp(V2(7.5, -6.5), V2(15.0, -5.0), f)
            let b2 = V2.lerp(V2(-7.5, -6.5), V2(4.7, -3.0), f)
            let s1 = V2(lerp(6.2, 7.0, f), lerp(3.8, 4.2, f)), s2 = V2(lerp(6.2, 5.4, f), lerp(3.8, 3.4, f))
            ctx.fillEllipse(in: CGRect(x: b1.x - s1.x / 2, y: b1.y - s1.y / 2 + 0.1, width: s1.x, height: s1.y))
            ctx.fillEllipse(in: CGRect(x: b2.x - s2.x / 2, y: b2.y - s2.y / 2, width: s2.x, height: s2.y))
        }

        let squint = happy > 0.5 ? remap(happy, 0.5, 1, 0, 1) : 0
        var eyeSpots: [(c: V2, r: CGFloat)] = []

        for (i, side) in eyes.enumerated() {
            let front = frontEyes[i]
            // Eyes ride out with a bigger head.
            let ec = V2.lerp(front.c, side.c, f)
            let e = (c: hc + (ec - hc) * hm * look.eyeSpread, r: lerp(front.r, side.r, f) * hm, big: side.big)
            let r = e.r * grow
            eyeSpots.append((e.c, r))
            // A wink closes the far-side eyes; a happy squint closes them all.
            if squint > 0.55 || (look.eyes == .wink && i % 2 == 1) {
                // Happy eyes: an upturned crescent.
                ctx.setStrokeColor(pal.eyeDark)
                ctx.setLineWidth(e.big ? 2.3 : 1.8)
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.addArc(center: CGPoint(x: e.c.x, y: e.c.y - r * 0.5), radius: r * 1.1,
                           startAngle: 0.5, endAngle: .pi - 0.5, clockwise: false)
                ctx.strokePath()
                continue
            }

            let ry = r * look.eyeSquash
            let rect = CGRect(x: e.c.x - r, y: e.c.y - ry, width: r * 2, height: ry * 2)
            // Lids and the closed-eye lashes, for every eye style.
            // (A wink shuts one of each pair.)
            let shut = i % 2 == 1 ? max(blink, clamp(pose.wink, 0, 1)) : blink
            func lids() {
                if shut > 0.01 {
                    ctx.saveGState()
                    ctx.addEllipse(in: rect.insetBy(dx: -0.7, dy: -0.7))
                    ctx.clip()
                    let top = e.c.y + ry + 1.2
                    let coverH = (ry * 2 + 2.4) * shut
                    ctx.setFillColor(pal.paint?.colour(at: e.c).cg ?? pal.headFill)
                    ctx.fill(CGRect(x: e.c.x - r - 1.5, y: top - coverH,
                                    width: r * 2 + 3, height: coverH))
                    ctx.setStrokeColor(pal.outline.copy(alpha: 0.55)!)
                    ctx.setLineWidth(1.0)
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: e.c.x - r - 1, y: top - coverH))
                    ctx.addLine(to: CGPoint(x: e.c.x + r + 1, y: top - coverH))
                    ctx.strokePath()
                    ctx.restoreGState()
                }
                // Shut tight — asleep, or the bottom of a blink — the eye is
                // still there, closed: the lid's lashes in a soft downward curve
                // across it, not just head where the eye was.
                let closed = smoothstep(clamp((shut - 0.6) / 0.35, 0, 1))
                if closed > 0.01 {
                    let y = e.c.y - ry * 0.2
                    let w = r * 0.92
                    ctx.setStrokeColor(pal.eyeDark.copy(alpha: closed)!)
                    ctx.setLineWidth(e.big ? 1.9 : 1.3)
                    ctx.setLineCap(.round)
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: e.c.x - w, y: y + ry * 0.12))
                    ctx.addQuadCurve(to: CGPoint(x: e.c.x + w, y: y + ry * 0.12), control: CGPoint(x: e.c.x, y: y - ry * 0.5))
                    ctx.strokePath()
                }
            }
            if look.eyes == .glowing {
                // Lit from within: a halo round each, and a pale iris.
                let glow = RGB(0.55, 1.0, 0.72)
                for k in 1...3 {
                    let g = CGFloat(k) * 1.4
                    ctx.setFillColor(glow.alpha(0.12 * (1 - shut)))
                    ctx.fillEllipse(in: rect.insetBy(dx: -g, dy: -g))
                }
                ctx.setFillColor(pal.eyeDark)
                ctx.fillEllipse(in: rect)
                ctx.setFillColor(glow.cg)
                ctx.fillEllipse(in: rect.insetBy(dx: r * 0.2, dy: ry * 0.2))
                ctx.setFillColor(pal.eyeDark)
                let pr = r * 0.3
                ctx.fillEllipse(in: CGRect(x: e.c.x + look2.x * r * 0.25 - pr, y: e.c.y + look2.y * r * 0.25 - pr, width: pr * 2, height: pr * 2))
                lids()
                continue
            }
            ctx.setFillColor(pal.eyeDark)
            ctx.fillEllipse(in: rect)
            if let glow = pal.eyeGlow {
                // Lit from within: a faint halo and a bright ring.
                ctx.setFillColor(glow.alpha(0.18))
                ctx.fillEllipse(in: rect.insetBy(dx: -1.6, dy: -1.6))
                ctx.setFillColor(pal.eyeDark)
                ctx.fillEllipse(in: rect)
                ctx.setStrokeColor(glow.cg)
                ctx.setLineWidth(max(r * 0.16, 0.7))
                ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.2, dy: ry * 0.2))
            }
            if look.eyes == .dizzy {
                // A spiral instead of a glint.
                ctx.setStrokeColor(white)
                ctx.setLineWidth(e.big ? 1.1 : 0.8)
                ctx.setLineCap(.round)
                ctx.beginPath()
                let turns = 2.5
                let n = 30
                for k in 0...n {
                    let u = CGFloat(k) / CGFloat(n)
                    let a = u * turns * 2 * .pi + pose.time * 4
                    let rr = u * r * 0.72
                    let pt = CGPoint(x: e.c.x + cos(a) * rr, y: e.c.y + sin(a) * rr)
                    if k == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
                }
                ctx.strokePath()
                lids()
                continue
            }
            if look.eyes == .hearts {
                let beat = 1 + 0.08 * sin(pose.time * 6)
                drawHeart(at: CGPoint(x: e.c.x + look2.x * r * 0.15, y: e.c.y + look2.y * r * 0.15 + r * 0.05),
                          size: r * 0.5 * beat, colour: CGColor(red: 0.98, green: 0.40, blue: 0.52, alpha: 1), in: ctx)
                ctx.setFillColor(white)
                let g = r * 0.16
                ctx.fillEllipse(in: CGRect(x: e.c.x - r * 0.4 * glintSide - g, y: e.c.y + r * 0.45 - g, width: g * 2, height: g * 2))
                lids()
                continue
            }
            if look.eyes == .button {
                // Sewn on: a ring and four thread holes.
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
                ctx.setLineWidth(0.9)
                ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.22, dy: ry * 0.22))
                ctx.setFillColor(pal.headFill.copy(alpha: 0.85)!)
                let hr2 = max(r * 0.11, 0.5)
                for (dx, dy) in [(CGFloat(-0.28), CGFloat(0.28)), (0.28, 0.28), (-0.28, -0.28), (0.28, -0.28)] {
                    ctx.fillEllipse(in: CGRect(x: e.c.x + dx * r - hr2, y: e.c.y + dy * r - hr2, width: hr2 * 2, height: hr2 * 2))
                }
                ctx.setStrokeColor(CGColor(red: 0.9, green: 0.9, blue: 0.85, alpha: 0.8))
                ctx.setLineWidth(0.7)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: e.c.x - 0.28 * r, y: e.c.y + 0.28 * r)); ctx.addLine(to: CGPoint(x: e.c.x + 0.28 * r, y: e.c.y - 0.28 * r))
                ctx.move(to: CGPoint(x: e.c.x + 0.28 * r, y: e.c.y + 0.28 * r)); ctx.addLine(to: CGPoint(x: e.c.x - 0.28 * r, y: e.c.y - 0.28 * r))
                ctx.strokePath()
                lids()
                continue
            }

            // Glints slide toward whatever it is watching.
            var gaze = look2
            if look.eyes == .cross, e.big {
                // Each big eye looks at the other one.
                gaze = V2(i == 0 ? -0.9 : 0.9, -0.2)
            }
            let off = gaze * (r * 0.28)
            ctx.setFillColor(white)
            let g1 = r * (look.eyes == .beady ? 0.34 : 0.42)
            ctx.fillEllipse(in: CGRect(x: e.c.x + off.x - r * 0.22 * glintSide - g1,
                                       y: e.c.y + off.y + r * 0.24 - g1,
                                       width: g1 * 2, height: g1 * 2))
            if e.big {
                let g2 = r * 0.19
                ctx.fillEllipse(in: CGRect(x: e.c.x + off.x + r * 0.34 * glintSide - g2,
                                           y: e.c.y + off.y - r * 0.30 - g2,
                                           width: g2 * 2, height: g2 * 2))
                if look.eyes == .sparkly {
                    drawStar(at: CGPoint(x: e.c.x + off.x + r * 0.30 * glintSide, y: e.c.y + off.y + r * 0.35),
                             size: r * 0.4, colour: white, in: ctx)
                }
            }

            lids()
        }

        drawBrows(look, eyes: eyeSpots, profile: f, pal: pal, in: ctx)
        drawMouth(look, pose: pose, hc: hc, hr: hr, profile: f, pal: pal, in: ctx)
    }

    private static func drawBrows(_ look: SpiderLook, eyes: [(c: V2, r: CGFloat)], profile f: CGFloat,
                                  pal: Palette, in ctx: CGContext) {
        guard look.brows != .none, eyes.count >= 2 else { return }
        ctx.setStrokeColor(pal.outline)
        ctx.setLineCap(.round)
        ctx.setLineWidth(look.brows == .thick ? 3.4 : (look.brows == .bushy ? 3.8 : (look.brows == .flat ? 2.8 : 2.1)))
        if look.brows == .unibrow {
            let a = eyes[1].c + V2(-eyes[1].r * 0.9, eyes[1].r * 1.5)
            let b = eyes[0].c + V2(eyes[0].r * 0.9, eyes[0].r * 1.5)
            let m = (a + b) * 0.5 + V2(0, 1.8)
            ctx.setLineWidth(3.0)
            ctx.beginPath(); ctx.move(to: a.point); ctx.addQuadCurve(to: b.point, control: m.point); ctx.strokePath()
            return
        }
        for (i, e) in eyes.prefix(2).enumerated() {
            // "Inner" is toward the other big eye.
            let other = eyes[1 - i].c
            let inward: CGFloat = other.x > e.c.x ? 1 : -1
            let y = e.c.y + e.r * 1.45
            let half = e.r * 0.85
            let inner = V2(e.c.x + inward * half, y)
            let outer = V2(e.c.x - inward * half, y)
            var ctrl = V2(e.c.x, y + e.r * 0.3)
            var pIn = inner, pOut = outer
            switch look.brows {
            case .soft: ctrl.y = y + e.r * 0.25
            case .thick, .bushy: ctrl.y = y + e.r * 0.3
            case .arched: ctrl.y = y + e.r * 0.9
            case .flat: ctrl.y = y
            case .stern: pIn.y -= e.r * 0.35; pOut.y += e.r * 0.3; ctrl = (pIn + pOut) * 0.5
            case .worried: pIn.y += e.r * 0.4; pOut.y -= e.r * 0.2; ctrl = (pIn + pOut) * 0.5 + V2(0, e.r * 0.2)
            case .quizzical:
                // One up high and arched, the other flat and low.
                if i == 0 { pIn.y += e.r * 0.5; pOut.y += e.r * 0.5; ctrl.y = y + e.r * 1.3 }
                else { pIn.y -= e.r * 0.1; pOut.y -= e.r * 0.1; ctrl.y = y - e.r * 0.1 }
            default: break
            }
            ctx.beginPath(); ctx.move(to: pOut.point); ctx.addQuadCurve(to: pIn.point, control: ctrl.point); ctx.strokePath()
            if look.brows == .bushy {
                // Tufts sticking up off the top.
                ctx.setLineWidth(1.3)
                for k in 0..<5 {
                    let u = (CGFloat(k) + 0.5) / 5
                    let q = V2.lerp(V2.lerp(pOut, ctrl, u), V2.lerp(ctrl, pIn, u), u)
                    let tip = q + V2(inward * (CGFloat(k % 2) - 0.5) * 1.6, 2.2 + CGFloat(k % 3) * 0.6)
                    ctx.beginPath(); ctx.move(to: q.point); ctx.addLine(to: tip.point); ctx.strokePath()
                }
                ctx.setLineWidth(3.8)
            }
        }
    }

    private static func drawMouth(_ look: SpiderLook, pose: SpiderPose, hc: V2, hr: CGFloat, profile f: CGFloat,
                                  pal: Palette, in ctx: CGContext) {
        guard look.fangs != .none else { return }
        // Fangs hang under the front of the face, between the palps.
        var chin = V2.lerp(V2(0, hc.y - hr * 0.62), V2(hc.x + hr * 0.62, hc.y - hr * 0.62), f)
        // Chewing: the fangs work in and out and the chin bobs.
        chin.y -= pose.chew * 1.2
        let spread: CGFloat = lerp(3.4, 2.4, f) - pose.chew * 1.1
        ctx.setLineJoin(.round)
        switch look.fangs {
        case .none:
            break
        case .tiny, .big:
            let len: CGFloat = look.fangs == .tiny ? 3.6 : 6.5
            let w: CGFloat = look.fangs == .tiny ? 1.6 : 2.4
            for side in [CGFloat(-1), 1] {
                let x = chin.x + side * spread
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x - w, y: chin.y + 0.5))
                ctx.addLine(to: CGPoint(x: x + w, y: chin.y + 0.5))
                ctx.addLine(to: CGPoint(x: x + side * 0.4, y: chin.y - len))
                ctx.closePath()
                ctx.setFillColor(white); ctx.fillPath()
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x - w, y: chin.y + 0.5))
                ctx.addLine(to: CGPoint(x: x + side * 0.4, y: chin.y - len))
                ctx.addLine(to: CGPoint(x: x + w, y: chin.y + 0.5))
                ctx.setStrokeColor(pal.outline); ctx.setLineWidth(1.0); ctx.strokePath()
            }
        case .tusks:
            for side in [CGFloat(-1), 1] {
                let x = chin.x + side * (spread + 1.5)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x, y: chin.y + 1))
                ctx.addQuadCurve(to: CGPoint(x: x + side * 4.5, y: chin.y - 7.5),
                                 control: CGPoint(x: x + side * 0.5, y: chin.y - 6))
                ctx.setStrokeColor(pal.outline); ctx.setLineCap(.round); ctx.setLineWidth(4.2); ctx.strokePath()
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x, y: chin.y + 1))
                ctx.addQuadCurve(to: CGPoint(x: x + side * 4.5, y: chin.y - 7.5),
                                 control: CGPoint(x: x + side * 0.5, y: chin.y - 6))
                ctx.setStrokeColor(white); ctx.setLineWidth(2.4); ctx.strokePath()
            }
        case .emerald:
            // The iridescent chelicerae of a bold jumper.
            let green = CGColor(red: 0.16, green: 0.72, blue: 0.48, alpha: 1)
            let light = CGColor(red: 0.55, green: 0.95, blue: 0.72, alpha: 1)
            for side in [CGFloat(-1), 1] {
                let x = chin.x + side * spread
                let rect = CGRect(x: x - 3.2, y: chin.y - 6.5, width: 6.4, height: 8.5)
                let p = CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil)
                ctx.addPath(p); ctx.setStrokeColor(pal.outline); ctx.setLineWidth(2.2); ctx.strokePath()
                ctx.addPath(p); ctx.setFillColor(green); ctx.fillPath()
                ctx.setFillColor(light)
                ctx.fillEllipse(in: CGRect(x: x - 1.8, y: chin.y - 2.5, width: 2.2, height: 3))
                ctx.setFillColor(white)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x - 1.2, y: chin.y - 6.2))
                ctx.addLine(to: CGPoint(x: x + 1.2, y: chin.y - 6.2))
                ctx.addLine(to: CGPoint(x: x + side * 0.6, y: chin.y - 9))
                ctx.closePath(); ctx.fillPath()
            }
        case .smile, .frown:
            // A little curve, wider when it is happy; the frown turns it over.
            let w = 3.5 + pose.happy * 2.5
            let m = V2.lerp(V2(0, hc.y - hr * 0.55), V2(hc.x + hr * 0.7, hc.y - hr * 0.5), f)
            let sgn: CGFloat = look.fangs == .frown ? -1 : 1
            ctx.setStrokeColor(pal.eyeDark)
            ctx.setLineCap(.round)
            ctx.setLineWidth(1.6)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: m.x - w, y: m.y + 1 - (sgn < 0 ? 2 : 0)))
            ctx.addQuadCurve(to: CGPoint(x: m.x + w, y: m.y + 1 - (sgn < 0 ? 2 : 0)), control: CGPoint(x: m.x, y: m.y - (2.2 + pose.happy * 2) * sgn - (sgn < 0 ? 2 : 0)))
            ctx.strokePath()
        case .grin:
            // A wide open smile with a row of teeth.
            let w = 5.0 + pose.happy * 1.5
            let m = V2.lerp(V2(0, hc.y - hr * 0.5), V2(hc.x + hr * 0.7, hc.y - hr * 0.45), f)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: m.x - w, y: m.y + 1))
            p.addQuadCurve(to: CGPoint(x: m.x + w, y: m.y + 1), control: CGPoint(x: m.x, y: m.y - 5.5 - pose.happy * 1.5))
            p.closeSubpath()
            ctx.addPath(p); ctx.setFillColor(CGColor(red: 0.35, green: 0.12, blue: 0.14, alpha: 1)); ctx.fillPath()
            ctx.saveGState()
            ctx.addPath(p); ctx.clip()
            ctx.setFillColor(white)
            ctx.fill(CGRect(x: m.x - w, y: m.y - 1.6, width: w * 2, height: 2.8))
            ctx.setStrokeColor(pal.eyeDark)
            ctx.setLineWidth(0.6)
            for k in 1..<5 {
                let x = m.x - w + CGFloat(k) * w * 2 / 5
                ctx.beginPath(); ctx.move(to: CGPoint(x: x, y: m.y + 1.2)); ctx.addLine(to: CGPoint(x: x, y: m.y - 1.6)); ctx.strokePath()
            }
            ctx.restoreGState()
            ctx.addPath(p); ctx.setStrokeColor(pal.eyeDark); ctx.setLineWidth(1.4); ctx.setLineJoin(.round); ctx.strokePath()
        case .blep:
            // A little tongue poking out.
            let m = V2.lerp(V2(0, hc.y - hr * 0.6), V2(hc.x + hr * 0.7, hc.y - hr * 0.55), f)
            let wag = sin(pose.time * 3) * 0.4
            let tongue = CGPath(roundedRect: CGRect(x: m.x - 2.2 + wag, y: m.y - 5.5, width: 4.4, height: 6), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)
            ctx.addPath(tongue); ctx.setFillColor(CGColor(red: 0.96, green: 0.48, blue: 0.58, alpha: 1)); ctx.fillPath()
            ctx.addPath(tongue); ctx.setStrokeColor(pal.eyeDark); ctx.setLineWidth(1.1); ctx.strokePath()
            ctx.setStrokeColor(CGColor(red: 0.80, green: 0.30, blue: 0.42, alpha: 1))
            ctx.setLineWidth(0.7)
            ctx.beginPath(); ctx.move(to: CGPoint(x: m.x + wag, y: m.y - 1)); ctx.addLine(to: CGPoint(x: m.x + wag, y: m.y - 4.5)); ctx.strokePath()
            ctx.setStrokeColor(pal.eyeDark)
            ctx.setLineCap(.round)
            ctx.setLineWidth(1.4)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: m.x - 4, y: m.y + 0.5))
            ctx.addQuadCurve(to: CGPoint(x: m.x + 4, y: m.y + 0.5), control: CGPoint(x: m.x, y: m.y - 1.5))
            ctx.strokePath()
        case .buckTeeth:
            let m = V2.lerp(V2(0, hc.y - hr * 0.6), V2(hc.x + hr * 0.7, hc.y - hr * 0.55), f)
            ctx.setStrokeColor(pal.eyeDark)
            ctx.setLineCap(.round)
            ctx.setLineWidth(1.4)
            ctx.beginPath(); ctx.move(to: CGPoint(x: m.x - 4, y: m.y + 0.5)); ctx.addLine(to: CGPoint(x: m.x + 4, y: m.y + 0.5)); ctx.strokePath()
            for dx in [CGFloat(-2.2), 0.2] {
                let tooth = CGRect(x: m.x + dx, y: m.y - 4, width: 2.0, height: 4.5)
                ctx.setFillColor(white); ctx.fill(tooth)
                ctx.setLineWidth(0.9); ctx.stroke(tooth)
            }
        case .open:
            // A small round "oh".
            let m = V2.lerp(V2(0, hc.y - hr * 0.58), V2(hc.x + hr * 0.7, hc.y - hr * 0.52), f)
            let o = 1 + pose.startled * 0.6
            let rect = CGRect(x: m.x - 2.2 * o, y: m.y - 2.8 * o, width: 4.4 * o, height: 5.2 * o)
            ctx.setFillColor(CGColor(red: 0.35, green: 0.12, blue: 0.14, alpha: 1))
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(pal.eyeDark); ctx.setLineWidth(1.2); ctx.strokeEllipse(in: rect)
        }
    }

    private static func drawFaceAccessory(_ pose: SpiderPose, profile f: CGFloat,
                                          look: SpiderLook, pal: Palette, in ctx: CGContext) {
        let hm = look.bodyMetrics.head
        let hc = V2.lerp(frontHead.c, head.c, f)
        let hr = lerp(frontHead.r, head.r, f) * hm
        func eye(_ i: Int) -> (c: V2, r: CGFloat) {
            let ec = V2.lerp(frontEyes[i].c, eyes[i].c, f)
            return (hc + (ec - hc) * hm * look.eyeSpread, lerp(frontEyes[i].r, eyes[i].r, f) * hm * look.eyeSize)
        }
        let dark = CGColor(red: 0.16, green: 0.12, blue: 0.10, alpha: 1)
        switch look.accessory {
        case .glasses, .sunglasses:
            let e0 = eye(0), e1 = eye(1)
            let r0 = e0.r * 1.3, r1 = e1.r * 1.3
            ctx.setLineCap(.round)
            if look.accessory == .sunglasses {
                ctx.setFillColor(dark)
                ctx.fillEllipse(in: CGRect(x: e0.c.x - r0, y: e0.c.y - r0 * 0.9, width: r0 * 2, height: r0 * 1.8))
                ctx.fillEllipse(in: CGRect(x: e1.c.x - r1, y: e1.c.y - r1 * 0.9, width: r1 * 2, height: r1 * 1.8))
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
                ctx.fillEllipse(in: CGRect(x: e0.c.x - r0 * 0.6, y: e0.c.y + r0 * 0.15, width: r0 * 0.7, height: r0 * 0.35))
                ctx.fillEllipse(in: CGRect(x: e1.c.x - r1 * 0.6, y: e1.c.y + r1 * 0.15, width: r1 * 0.7, height: r1 * 0.35))
            }
            ctx.setStrokeColor(dark)
            ctx.setLineWidth(1.7)
            ctx.strokeEllipse(in: CGRect(x: e0.c.x - r0, y: e0.c.y - r0 * 0.9, width: r0 * 2, height: r0 * 1.8))
            ctx.strokeEllipse(in: CGRect(x: e1.c.x - r1, y: e1.c.y - r1 * 0.9, width: r1 * 2, height: r1 * 1.8))
            // Bridge between the two, and an arm back toward the ear.
            let a = e1.c.x < e0.c.x ? (e1.c + V2(r1, 0)) : (e1.c - V2(r1, 0))
            let b = e1.c.x < e0.c.x ? (e0.c - V2(r0, 0)) : (e0.c + V2(r0, 0))
            ctx.beginPath(); ctx.move(to: a.point)
            ctx.addQuadCurve(to: b.point, control: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + 1.5))
            ctx.strokePath()
            if f > 0.3 {
                ctx.setStrokeColor(dark.copy(alpha: Double(f))!)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: e1.c.x - r1, y: e1.c.y + r1 * 0.2))
                ctx.addLine(to: CGPoint(x: hc.x - hr * 0.75, y: hc.y + hr * 0.15))
                ctx.strokePath()
            }
        case .heartShades:
            // Heart-shaped pink lenses, a little rim on each.
            for i in 0..<2 {
                let e = eye(i)
                drawHeart(at: CGPoint(x: e.c.x, y: e.c.y + e.r * 0.15), size: e.r * 1.25, colour: CGColor(red: 0.96, green: 0.30, blue: 0.52, alpha: 0.92), in: ctx)
                drawHeart(at: CGPoint(x: e.c.x, y: e.c.y + e.r * 0.15), size: e.r * 1.0, colour: CGColor(red: 0.98, green: 0.55, blue: 0.70, alpha: 0.75), in: ctx)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.4))
                ctx.fillEllipse(in: CGRect(x: e.c.x - e.r * 0.6, y: e.c.y + e.r * 0.2, width: e.r * 0.5, height: e.r * 0.35))
            }
            let e0 = eye(0), e1 = eye(1)
            ctx.setStrokeColor(CGColor(red: 0.96, green: 0.30, blue: 0.52, alpha: 1))
            ctx.setLineWidth(1.4)
            ctx.beginPath(); ctx.move(to: CGPoint(x: e1.c.x + (e1.c.x < e0.c.x ? e1.r : -e1.r), y: e1.c.y + 1))
            ctx.addLine(to: CGPoint(x: e0.c.x + (e1.c.x < e0.c.x ? -e0.r : e0.r), y: e0.c.y + 1)); ctx.strokePath()
        case .goggles:
            // Chunky round lenses on a strap, pushed down over the eyes.
            let e0 = eye(0), e1 = eye(1)
            let strap = pal.accent
            ctx.setStrokeColor(strap)
            ctx.setLineWidth(3.2)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: e1.c.x, y: e1.c.y + 0.5))
            ctx.addQuadCurve(to: CGPoint(x: hc.x - hr * 0.95, y: hc.y + hr * 0.1), control: CGPoint(x: hc.x - hr * 0.4, y: hc.y + hr * 0.55))
            ctx.strokePath()
            ctx.beginPath(); ctx.move(to: e1.c.point); ctx.addLine(to: e0.c.point); ctx.strokePath()
            let brass = CGColor(red: 0.72, green: 0.56, blue: 0.24, alpha: 1)
            for e in [e1, e0] {
                let r = e.r * 1.38
                let rect = CGRect(x: e.c.x - r, y: e.c.y - r, width: r * 2, height: r * 2)
                ctx.setFillColor(CGColor(red: 0.62, green: 0.86, blue: 0.92, alpha: 0.45)); ctx.fillEllipse(in: rect)
                ctx.setStrokeColor(dark); ctx.setLineWidth(3.4); ctx.strokeEllipse(in: rect)
                ctx.setStrokeColor(brass); ctx.setLineWidth(1.8); ctx.strokeEllipse(in: rect)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.5))
                ctx.fillEllipse(in: CGRect(x: e.c.x - r * 0.55, y: e.c.y + r * 0.25, width: r * 0.6, height: r * 0.35))
            }
        case .eyepatch:
            // Over the near big eye, on a strap round the head.
            let e = eye(0)
            let r = e.r * 1.25
            ctx.setStrokeColor(dark)
            ctx.setLineWidth(1.6)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: e.c.x - r * 0.9, y: e.c.y + r * 0.6))
            ctx.addQuadCurve(to: CGPoint(x: hc.x - hr * 0.95, y: hc.y + hr * 0.35), control: CGPoint(x: hc.x - hr * 0.3, y: hc.y + hr * 0.9))
            ctx.move(to: CGPoint(x: e.c.x + r * 0.9, y: e.c.y + r * 0.6))
            ctx.addQuadCurve(to: CGPoint(x: hc.x + hr * 0.95, y: hc.y + hr * 0.55), control: CGPoint(x: hc.x + hr * 0.6, y: hc.y + hr * 0.95))
            ctx.strokePath()
            let patch = CGPath(roundedRect: CGRect(x: e.c.x - r, y: e.c.y - r * 0.9, width: r * 2, height: r * 1.8), cornerWidth: r * 0.7, cornerHeight: r * 0.7, transform: nil)
            ctx.addPath(patch); ctx.setFillColor(dark); ctx.fillPath()
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
            ctx.fillEllipse(in: CGRect(x: e.c.x - r * 0.5, y: e.c.y + r * 0.15, width: r * 0.6, height: r * 0.35))
        case .mask:
            // A hero's domino mask: a band across both big eyes with the
            // eyes showing through.
            let e0 = eye(0), e1 = eye(1)
            let band = CGMutablePath()
            let l = min(e0.c.x, e1.c.x) - max(e0.r, e1.r) * 1.5, rgt = max(e0.c.x, e1.c.x) + max(e0.r, e1.r) * 1.5
            let cy = (e0.c.y + e1.c.y) / 2, h = max(e0.r, e1.r) * 1.35
            band.move(to: CGPoint(x: l, y: cy + h * 0.2))
            band.addQuadCurve(to: CGPoint(x: (l + rgt) / 2, y: cy + h * 0.6), control: CGPoint(x: l + (rgt - l) * 0.25, y: cy + h * 1.25))
            band.addQuadCurve(to: CGPoint(x: rgt, y: cy + h * 0.2), control: CGPoint(x: l + (rgt - l) * 0.75, y: cy + h * 1.25))
            band.addQuadCurve(to: CGPoint(x: (l + rgt) / 2, y: cy - h * 0.55), control: CGPoint(x: rgt - 1, y: cy - h * 0.9))
            band.addQuadCurve(to: CGPoint(x: l, y: cy + h * 0.2), control: CGPoint(x: l + 1, y: cy - h * 0.9))
            band.closeSubpath()
            for e in [e0, e1] {
                band.addEllipse(in: CGRect(x: e.c.x - e.r * 1.05, y: e.c.y - e.r * 1.05, width: e.r * 2.1, height: e.r * 2.1))
            }
            ctx.saveGState()
            ctx.addPath(band); ctx.clip(using: .evenOdd)
            ctx.setFillColor(pal.accent)
            ctx.fill(CGRect(x: l - 2, y: cy - h * 2, width: rgt - l + 4, height: h * 4))
            ctx.restoreGState()
            ctx.addPath(band); ctx.setStrokeColor(pal.accentRGB.darker(0.45).cg); ctx.setLineWidth(1.1); ctx.strokePath()
        case .moustache, .beard:
            // Under the nose, between the palps.
            let m = V2.lerp(V2(0, hc.y - hr * 0.5), V2(hc.x + hr * 0.68, hc.y - hr * 0.45), f)
            let hair = CGColor(red: 0.24, green: 0.15, blue: 0.10, alpha: 1)
            ctx.setFillColor(hair)
            ctx.setStrokeColor(hair)
            ctx.setLineCap(.round)
            ctx.setLineWidth(2.4)
            for side in [CGFloat(-1), 1] {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: m.x, y: m.y))
                ctx.addQuadCurve(to: CGPoint(x: m.x + side * 6.5, y: m.y + 2.5), control: CGPoint(x: m.x + side * 4.5, y: m.y - 2.5))
                ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: m.x + side * 6.5 - 1.3, y: m.y + 2.5 - 1.3, width: 2.6, height: 2.6))
            }
            if look.accessory == .beard {
                // And a scruffy beard hanging off the chin.
                let beard = fuzzyEllipse(V2(m.x, m.y - 5.5), 6.5, 5.5, bumps: 9, amp: 0.12, phase: 1)
                ctx.addPath(beard); ctx.fillPath()
                ctx.setStrokeColor(CGColor(red: 0.40, green: 0.28, blue: 0.20, alpha: 1))
                ctx.setLineWidth(0.8)
                for k in 0..<4 {
                    let x = m.x - 4 + CGFloat(k) * 2.6
                    ctx.beginPath(); ctx.move(to: CGPoint(x: x, y: m.y - 3)); ctx.addLine(to: CGPoint(x: x + 0.6, y: m.y - 8.5)); ctx.strokePath()
                }
            }
        case .clownNose:
            let n = V2.lerp(V2(0, hc.y - hr * 0.4), V2(hc.x + hr * 0.78, hc.y - hr * 0.3), f)
            let r: CGFloat = 4.2
            ctx.setFillColor(CGColor(red: 0.92, green: 0.16, blue: 0.16, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: n.x - r, y: n.y - r, width: r * 2, height: r * 2))
            ctx.setStrokeColor(pal.outline); ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: CGRect(x: n.x - r, y: n.y - r, width: r * 2, height: r * 2))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
            ctx.fillEllipse(in: CGRect(x: n.x - r * 0.55, y: n.y + r * 0.15, width: r * 0.6, height: r * 0.45))
        case .monocle:
            let e = eye(0)
            let r = e.r * 1.32
            ctx.setStrokeColor(CGColor(red: 0.85, green: 0.68, blue: 0.25, alpha: 1))
            ctx.setLineWidth(1.8)
            ctx.strokeEllipse(in: CGRect(x: e.c.x - r, y: e.c.y - r, width: r * 2, height: r * 2))
            ctx.setLineWidth(1.0)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: e.c.x - r * 0.7, y: e.c.y - r * 0.7))
            ctx.addQuadCurve(to: CGPoint(x: e.c.x - r * 1.1, y: e.c.y - r * 2.6),
                             control: CGPoint(x: e.c.x - r * 1.5, y: e.c.y - r * 1.4))
            ctx.strokePath()
        case .bowTie:
            let c = V2.lerp(V2(0, hc.y - hr * 0.95), V2(hc.x + hr * 0.15, hc.y - hr * 0.98), f)
            let w: CGFloat = 6.0, h: CGFloat = 3.6
            for (col, stroke) in [(pal.outline, true), (pal.accent, false)] {
                ctx.beginPath()
                ctx.move(to: c.point)
                ctx.addLine(to: CGPoint(x: c.x - w, y: c.y + h)); ctx.addLine(to: CGPoint(x: c.x - w, y: c.y - h)); ctx.closePath()
                ctx.move(to: c.point)
                ctx.addLine(to: CGPoint(x: c.x + w, y: c.y + h)); ctx.addLine(to: CGPoint(x: c.x + w, y: c.y - h)); ctx.closePath()
                if stroke { ctx.setStrokeColor(col); ctx.setLineWidth(3.2); ctx.setLineJoin(.round); ctx.strokePath() }
                else { ctx.setFillColor(col); ctx.fillPath() }
            }
            ctx.setFillColor(pal.accentRGB.darker(0.35).cg)
            ctx.fillEllipse(in: CGRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2))
        case .headphones:
            let cupNear = V2.lerp(V2(hr * 0.98, hc.y - 1), V2(hc.x - hr * 0.62, hc.y - hr * 0.1), f)
            let cupFar = V2.lerp(V2(-hr * 0.98, hc.y - 1), V2(hc.x + hr * 0.95, hc.y - hr * 0.05), f)
            let top = V2(hc.x, hc.y + hr * 1.12)
            ctx.setStrokeColor(dark)
            ctx.setLineWidth(2.6)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: cupFar.point)
            ctx.addQuadCurve(to: top.point, control: CGPoint(x: (cupFar.x + top.x) / 2 - 2 * f, y: top.y + 1))
            ctx.addQuadCurve(to: cupNear.point, control: CGPoint(x: (cupNear.x + top.x) / 2, y: top.y + 1))
            ctx.strokePath()
            for (c, big) in [(cupFar, false), (cupNear, true)] {
                let r: CGFloat = big ? 4.6 : 3.6
                ctx.setFillColor(dark)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.setFillColor(pal.accent)
                ctx.fillEllipse(in: CGRect(x: c.x - r * 0.55, y: c.y - r * 0.55, width: r * 1.1, height: r * 1.1))
            }
        default:
            break
        }
    }

    private static func drawHat(_ pose: SpiderPose, profile f: CGFloat,
                                look: SpiderLook, pal: Palette, in ctx: CGContext) {
        guard look.hat != .none else { return }
        let hc = V2.lerp(frontHead.c, head.c, f)
        let hr = lerp(frontHead.r, head.r, f) * look.bodyMetrics.head
        let top = V2(hc.x, hc.y + hr * 0.9)
        let w = hr
        let accent = pal.accent
        let dark = CGColor(red: 0.16, green: 0.12, blue: 0.10, alpha: 1)
        let gold = CGColor(red: 0.96, green: 0.78, blue: 0.28, alpha: 1)
        ctx.saveGState()
        ctx.translateBy(x: top.x, y: top.y)
        // Hats tilt forward a touch in profile; the tilt fades in the front view.
        ctx.rotate(by: -0.10 * f)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(pal.outline)
        ctx.setLineWidth(2.2)

        func outlined(_ path: CGPath, fill: CGColor) {
            ctx.addPath(path); ctx.setFillColor(fill); ctx.fillPath()
            ctx.addPath(path); ctx.strokePath()
        }

        switch look.hat {
        case .none:
            break
        case .topHat:
            let brim = CGPath(roundedRect: CGRect(x: -w * 1.05, y: -1.5, width: w * 2.1, height: 3.4),
                              cornerWidth: 1.6, cornerHeight: 1.6, transform: nil)
            let crown = CGPath(roundedRect: CGRect(x: -w * 0.7, y: 1, width: w * 1.4, height: w * 1.35),
                               cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            outlined(crown, fill: dark)
            ctx.setFillColor(accent)
            ctx.fill(CGRect(x: -w * 0.7 + 1, y: 2.4, width: w * 1.4 - 2, height: 3.2))
            outlined(brim, fill: dark)
        case .partyHat:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.65, y: 0))
            p.addLine(to: CGPoint(x: w * 0.65, y: 0))
            // (Its tip leans a touch to the back side on, and is square on
            // the front view, so it does not hop across there.)
            let tip = 0.5 * f
            p.addLine(to: CGPoint(x: tip, y: w * 1.75))
            p.closeSubpath()
            outlined(p, fill: accent)
            ctx.saveGState()
            ctx.addPath(p); ctx.clip()
            ctx.setFillColor(pal.accentRGB.lighter(0.5).cg)
            for k in 0..<3 {
                let y = CGFloat(k) * w * 0.55 + w * 0.2
                ctx.fill(CGRect(x: -w, y: y, width: w * 2, height: w * 0.18))
            }
            ctx.restoreGState()
            ctx.setFillColor(pal.accentRGB.lighter(0.5).cg)
            ctx.fillEllipse(in: CGRect(x: tip - 2.6, y: w * 1.75 - 2.2, width: 5.2, height: 5.2))
            ctx.strokeEllipse(in: CGRect(x: tip - 2.6, y: w * 1.75 - 2.2, width: 5.2, height: 5.2))
        case .crown:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.8, y: 0))
            p.addLine(to: CGPoint(x: w * 0.8, y: 0))
            p.addLine(to: CGPoint(x: w * 0.8, y: w * 0.9))
            p.addLine(to: CGPoint(x: w * 0.4, y: w * 0.45))
            p.addLine(to: CGPoint(x: 0, y: w * 1.0))
            p.addLine(to: CGPoint(x: -w * 0.4, y: w * 0.45))
            p.addLine(to: CGPoint(x: -w * 0.8, y: w * 0.9))
            p.closeSubpath()
            outlined(p, fill: gold)
            ctx.setFillColor(accent)
            for x in [-w * 0.45, 0, w * 0.45] {
                ctx.fillEllipse(in: CGRect(x: x - 1.6, y: w * 0.2 - 1.6, width: 3.2, height: 3.2))
            }
        case .beanie:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 1.05, y: 0))
            p.addQuadCurve(to: CGPoint(x: w * 1.05, y: 0), control: CGPoint(x: 0, y: w * 2.1))
            p.closeSubpath()
            outlined(p, fill: accent)
            ctx.setFillColor(pal.accentRGB.darker(0.3).cg)
            ctx.fill(CGRect(x: -w * 1.05 + 1, y: -1, width: w * 2.1 - 2, height: w * 0.35))
            ctx.setStrokeColor(pal.outline)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -w * 1.05 + 1, y: w * 0.35))
            ctx.addLine(to: CGPoint(x: w * 1.05 - 1, y: w * 0.35))
            ctx.strokePath()
            ctx.setFillColor(pal.accentRGB.lighter(0.55).cg)
            ctx.fillEllipse(in: CGRect(x: -3, y: w * 1.02 - 3, width: 6, height: 6))
            ctx.strokeEllipse(in: CGRect(x: -3, y: w * 1.02 - 3, width: 6, height: 6))
        case .flower:
            let c = V2(w * 0.35 * f, w * 0.05)
            ctx.setFillColor(accent)
            for k in 0..<6 {
                let a = CGFloat(k) / 6 * 2 * .pi + 0.3
                let pc = c + V2.angle(a) * (w * 0.36)
                let r = w * 0.24
                ctx.fillEllipse(in: CGRect(x: pc.x - r, y: pc.y - r, width: r * 2, height: r * 2))
                ctx.strokeEllipse(in: CGRect(x: pc.x - r, y: pc.y - r, width: r * 2, height: r * 2))
            }
            ctx.setFillColor(accent)
            for k in 0..<6 {
                let a = CGFloat(k) / 6 * 2 * .pi + 0.3
                let pc = c + V2.angle(a) * (w * 0.36)
                let r = w * 0.24
                ctx.fillEllipse(in: CGRect(x: pc.x - r, y: pc.y - r, width: r * 2, height: r * 2))
            }
            ctx.setFillColor(gold)
            ctx.fillEllipse(in: CGRect(x: c.x - w * 0.2, y: c.y - w * 0.2, width: w * 0.4, height: w * 0.4))
            ctx.strokeEllipse(in: CGRect(x: c.x - w * 0.2, y: c.y - w * 0.2, width: w * 0.4, height: w * 0.4))
        case .bow:
            for side in [CGFloat(-1), 1] {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 0, y: w * 0.2))
                p.addQuadCurve(to: CGPoint(x: side * w * 0.75, y: w * 0.75), control: CGPoint(x: side * w * 0.9, y: -w * 0.1))
                p.addQuadCurve(to: CGPoint(x: 0, y: w * 0.2), control: CGPoint(x: side * w * 0.7, y: w * 1.1))
                p.closeSubpath()
                outlined(p, fill: accent)
            }
            ctx.setFillColor(pal.accentRGB.darker(0.3).cg)
            ctx.fillEllipse(in: CGRect(x: -2.2, y: w * 0.2 - 2.2, width: 4.4, height: 4.4))
            ctx.strokeEllipse(in: CGRect(x: -2.2, y: w * 0.2 - 2.2, width: 4.4, height: 4.4))
        case .cap:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.95, y: 0))
            p.addQuadCurve(to: CGPoint(x: w * 0.95, y: 0), control: CGPoint(x: 0, y: w * 1.6))
            p.closeSubpath()
            outlined(p, fill: accent)
            // Visor points forward; from the front it sticks out toward you,
            // so it shortens to a lip.
            let visor = CGMutablePath()
            visor.move(to: CGPoint(x: w * 0.3, y: 1))
            visor.addQuadCurve(to: CGPoint(x: w * (0.95 + 0.9 * f), y: -1.5), control: CGPoint(x: w * (0.9 + 0.5 * f), y: 2.5))
            visor.addLine(to: CGPoint(x: w * (0.9 + 0.7 * f), y: -3.5))
            visor.addQuadCurve(to: CGPoint(x: w * 0.3, y: -2), control: CGPoint(x: w * 0.7, y: -3.5))
            visor.closeSubpath()
            outlined(visor, fill: pal.accentRGB.darker(0.3).cg)
            ctx.setFillColor(pal.accentRGB.lighter(0.4).cg)
            ctx.fillEllipse(in: CGRect(x: -1.5, y: w * 0.78 - 1.5, width: 3, height: 3))
        case .halo:
            ctx.setStrokeColor(CGColor(red: 1, green: 0.93, blue: 0.55, alpha: 0.55))
            ctx.setLineWidth(4.5)
            ctx.strokeEllipse(in: CGRect(x: -w * 0.85, y: w * 0.55, width: w * 1.7, height: w * 0.42))
            ctx.setStrokeColor(gold)
            ctx.setLineWidth(2.4)
            ctx.strokeEllipse(in: CGRect(x: -w * 0.85, y: w * 0.55, width: w * 1.7, height: w * 0.42))
        case .wizard:
            let brim = CGPath(ellipseIn: CGRect(x: -w * 1.35, y: -2.5, width: w * 2.7, height: 5.5), transform: nil)
            let cone = CGMutablePath()
            cone.move(to: CGPoint(x: -w * 0.75, y: 0))
            cone.addLine(to: CGPoint(x: w * 0.75, y: 0))
            cone.addQuadCurve(to: CGPoint(x: -w * 0.35, y: w * 2.35), control: CGPoint(x: w * 0.35, y: w * 1.3))
            cone.addQuadCurve(to: CGPoint(x: -w * 0.75, y: 0), control: CGPoint(x: -w * 0.5, y: w * 1.2))
            cone.closeSubpath()
            let purple = CGColor(red: 0.36, green: 0.26, blue: 0.62, alpha: 1)
            outlined(brim, fill: purple)
            outlined(cone, fill: purple)
            drawStar(at: CGPoint(x: -w * 0.05, y: w * 0.55), size: w * 0.22, colour: accent, in: ctx)
            drawStar(at: CGPoint(x: -w * 0.3, y: w * 1.35), size: w * 0.15, colour: accent, in: ctx)
        case .propeller:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.95, y: 0))
            p.addQuadCurve(to: CGPoint(x: w * 0.95, y: 0), control: CGPoint(x: 0, y: w * 1.5))
            p.closeSubpath()
            outlined(p, fill: accent)
            // Alternate panels, fanning up from the middle of the brim and
            // kept inside the cap (they used to hang down over the eyes).
            ctx.saveGState()
            ctx.addPath(p); ctx.clip()
            ctx.setFillColor(pal.accentRGB.darker(0.3).cg)
            for k in 0..<3 {
                ctx.beginPath()
                let a0 = CGFloat(2 * k + 1) / 7 * .pi, a1 = a0 + .pi / 7
                ctx.move(to: .zero)
                ctx.addArc(center: .zero, radius: w * 2, startAngle: a0, endAngle: a1, clockwise: false)
                ctx.closePath()
                ctx.fillPath()
            }
            ctx.restoreGState()
            ctx.addPath(p); ctx.strokePath()
            // The blades turn with distance travelled, so they only spin
            // while it is on the move.
            let stem = CGPoint(x: 0, y: w * 0.72)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(2.2)
            ctx.beginPath(); ctx.move(to: stem); ctx.addLine(to: CGPoint(x: 0, y: w * 1.2)); ctx.strokePath()
            let spin = cos(pose.odometer * 0.35)
            let bladeW = w * 1.15 * spin
            let blade = CGPath(roundedRect: CGRect(x: -abs(bladeW), y: w * 1.2 - 1.6, width: abs(bladeW) * 2, height: 3.2),
                               cornerWidth: 1.6, cornerHeight: 1.6, transform: nil)
            outlined(blade, fill: bladeW >= 0 ? gold : pal.accentRGB.lighter(0.4).cg)
        case .cowboy:
            // A wide brim curled up at the sides, a dented crown, a band.
            let tan = CGColor(red: 0.72, green: 0.52, blue: 0.3, alpha: 1)
            let brim = CGMutablePath()
            brim.move(to: CGPoint(x: -w * 1.45, y: 2.5))
            brim.addQuadCurve(to: CGPoint(x: -w * 0.5, y: -1.5), control: CGPoint(x: -w * 1.1, y: -2.5))
            brim.addLine(to: CGPoint(x: w * 0.5, y: -1.5))
            brim.addQuadCurve(to: CGPoint(x: w * 1.45, y: 2.5), control: CGPoint(x: w * 1.1, y: -2.5))
            brim.addQuadCurve(to: CGPoint(x: -w * 1.45, y: 2.5), control: CGPoint(x: 0, y: 1))
            brim.closeSubpath()
            let crown = CGMutablePath()
            crown.move(to: CGPoint(x: -w * 0.72, y: 0))
            crown.addLine(to: CGPoint(x: -w * 0.62, y: w * 1.15))
            crown.addQuadCurve(to: CGPoint(x: 0, y: w * 0.95), control: CGPoint(x: -w * 0.3, y: w * 1.25))
            crown.addQuadCurve(to: CGPoint(x: w * 0.62, y: w * 1.15), control: CGPoint(x: w * 0.3, y: w * 1.25))
            crown.addLine(to: CGPoint(x: w * 0.72, y: 0))
            crown.closeSubpath()
            outlined(crown, fill: tan)
            ctx.setFillColor(pal.accentRGB.darker(0.2).cg)
            ctx.fill(CGRect(x: -w * 0.7, y: 1.5, width: w * 1.4, height: 3.2))
            outlined(brim, fill: tan)
        case .chef:
            // A tall white toque, puffed at the top.
            let white = CGColor(red: 0.98, green: 0.98, blue: 0.96, alpha: 1)
            let band = CGPath(roundedRect: CGRect(x: -w * 0.85, y: -1, width: w * 1.7, height: w * 0.55), cornerWidth: 2, cornerHeight: 2, transform: nil)
            let puff = CGMutablePath()
            puff.move(to: CGPoint(x: -w * 0.8, y: w * 0.45))
            puff.addQuadCurve(to: CGPoint(x: -w * 0.3, y: w * 1.9), control: CGPoint(x: -w * 1.35, y: w * 1.5))
            puff.addQuadCurve(to: CGPoint(x: w * 0.3, y: w * 1.9), control: CGPoint(x: 0, y: w * 2.35))
            puff.addQuadCurve(to: CGPoint(x: w * 0.8, y: w * 0.45), control: CGPoint(x: w * 1.35, y: w * 1.5))
            puff.closeSubpath()
            outlined(puff, fill: white)
            outlined(band, fill: white)
        case .bucket:
            // A soft bucket hat, brim sloping down all round.
            let cloth = pal.accentRGB.darker(0.1).cg
            let brim = CGMutablePath()
            brim.move(to: CGPoint(x: -w * 1.3, y: -4))
            brim.addLine(to: CGPoint(x: -w * 0.85, y: 1))
            brim.addLine(to: CGPoint(x: w * 0.85, y: 1))
            brim.addLine(to: CGPoint(x: w * 1.3, y: -4))
            brim.addQuadCurve(to: CGPoint(x: -w * 1.3, y: -4), control: CGPoint(x: 0, y: -6))
            brim.closeSubpath()
            let crown = CGMutablePath()
            crown.move(to: CGPoint(x: -w * 0.85, y: 0))
            crown.addLine(to: CGPoint(x: -w * 0.7, y: w * 1.05))
            crown.addQuadCurve(to: CGPoint(x: w * 0.7, y: w * 1.05), control: CGPoint(x: 0, y: w * 1.35))
            crown.addLine(to: CGPoint(x: w * 0.85, y: 0))
            crown.closeSubpath()
            outlined(crown, fill: cloth)
            outlined(brim, fill: cloth)
            ctx.setStrokeColor(pal.accentRGB.darker(0.4).cg)
            ctx.setLineWidth(1)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.75, y: w * 0.35)); ctx.addLine(to: CGPoint(x: w * 0.75, y: w * 0.35)); ctx.strokePath()
        case .viking:
            // A rounded helmet with a rim and two horns.
            let iron = CGColor(red: 0.6, green: 0.62, blue: 0.66, alpha: 1)
            let bone = CGColor(red: 0.96, green: 0.93, blue: 0.85, alpha: 1)
            for side in [CGFloat(-1), 1] {
                let horn = CGMutablePath()
                horn.move(to: CGPoint(x: side * w * 0.55, y: w * 0.35))
                horn.addQuadCurve(to: CGPoint(x: side * w * 1.35, y: w * 1.35), control: CGPoint(x: side * w * 1.35, y: w * 0.35))
                horn.addQuadCurve(to: CGPoint(x: side * w * 0.75, y: w * 0.75), control: CGPoint(x: side * w * 1.05, y: w * 0.65))
                horn.closeSubpath()
                outlined(horn, fill: bone)
            }
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: -w * 0.95, y: 0))
            dome.addQuadCurve(to: CGPoint(x: w * 0.95, y: 0), control: CGPoint(x: 0, y: w * 1.9))
            dome.closeSubpath()
            outlined(dome, fill: iron)
            outlined(CGPath(roundedRect: CGRect(x: -w * 1.0, y: -1.5, width: w * 2.0, height: 3.5), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil), fill: gold)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(1.2)
            ctx.beginPath(); ctx.move(to: CGPoint(x: 0, y: 2)); ctx.addLine(to: CGPoint(x: 0, y: w * 0.95)); ctx.strokePath()
        case .tiara:
            // A slim band with three points, jewelled.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.75, y: 0))
            p.addLine(to: CGPoint(x: w * 0.75, y: 0))
            p.addLine(to: CGPoint(x: w * 0.6, y: w * 0.35))
            p.addLine(to: CGPoint(x: w * 0.32, y: w * 0.2))
            p.addLine(to: CGPoint(x: 0, y: w * 0.75))
            p.addLine(to: CGPoint(x: -w * 0.32, y: w * 0.2))
            p.addLine(to: CGPoint(x: -w * 0.6, y: w * 0.35))
            p.closeSubpath()
            ctx.setLineWidth(1.6)
            outlined(p, fill: CGColor(red: 0.85, green: 0.88, blue: 0.95, alpha: 1))
            ctx.setFillColor(accent)
            ctx.fillEllipse(in: CGRect(x: -1.8, y: w * 0.42 - 1.8, width: 3.6, height: 3.6))
            for x in [-w * 0.32, w * 0.32] {
                ctx.fillEllipse(in: CGRect(x: x - 1.1, y: w * 0.12 - 1.1, width: 2.2, height: 2.2))
            }
        case .pirate:
            // A tricorn, brim turned up at the sides, skull and crossbones.
            let black = CGColor(red: 0.13, green: 0.12, blue: 0.14, alpha: 1)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 1.4, y: w * 0.9))
            p.addQuadCurve(to: CGPoint(x: 0, y: w * 0.3), control: CGPoint(x: -w * 0.6, y: -w * 0.2))
            p.addQuadCurve(to: CGPoint(x: w * 1.4, y: w * 0.9), control: CGPoint(x: w * 0.6, y: -w * 0.2))
            p.addQuadCurve(to: CGPoint(x: 0, y: w * 1.35), control: CGPoint(x: w * 0.75, y: w * 1.15))
            p.addQuadCurve(to: CGPoint(x: -w * 1.4, y: w * 0.9), control: CGPoint(x: -w * 0.75, y: w * 1.15))
            p.closeSubpath()
            outlined(p, fill: black)
            ctx.setStrokeColor(gold)
            ctx.setLineWidth(1.2)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -w * 1.3, y: w * 0.85))
            ctx.addQuadCurve(to: CGPoint(x: 0, y: w * 1.2), control: CGPoint(x: -w * 0.7, y: w * 1.05))
            ctx.addQuadCurve(to: CGPoint(x: w * 1.3, y: w * 0.85), control: CGPoint(x: w * 0.7, y: w * 1.05))
            ctx.strokePath()
            let white = CGColor(red: 0.98, green: 0.98, blue: 0.96, alpha: 1)
            ctx.setFillColor(white)
            ctx.fillEllipse(in: CGRect(x: -2.6, y: w * 0.55, width: 5.2, height: 5))
            ctx.setStrokeColor(white)
            ctx.setLineWidth(1.1)
            for sgn in [CGFloat(-1), 1] {
                ctx.beginPath(); ctx.move(to: CGPoint(x: sgn * -3.5, y: w * 0.4)); ctx.addLine(to: CGPoint(x: sgn * 3.5, y: w * 0.5 + 5.5)); ctx.strokePath()
            }
            ctx.setFillColor(black)
            ctx.fillEllipse(in: CGRect(x: -1.8, y: w * 0.55 + 2.2, width: 1.4, height: 1.6))
            ctx.fillEllipse(in: CGRect(x: 0.4, y: w * 0.55 + 2.2, width: 1.4, height: 1.6))
        case .mushroom:
            // A red toadstool cap with white spots.
            let red = CGColor(red: 0.85, green: 0.2, blue: 0.16, alpha: 1)
            let cap = CGMutablePath()
            cap.move(to: CGPoint(x: -w * 1.3, y: 0))
            cap.addQuadCurve(to: CGPoint(x: w * 1.3, y: 0), control: CGPoint(x: 0, y: w * 2.3))
            cap.addQuadCurve(to: CGPoint(x: -w * 1.3, y: 0), control: CGPoint(x: 0, y: -w * 0.25))
            cap.closeSubpath()
            outlined(cap, fill: red)
            ctx.setFillColor(CGColor(red: 0.98, green: 0.96, blue: 0.9, alpha: 1))
            for (x, y, r) in [(-w * 0.6, w * 0.45, 2.4), (w * 0.15, w * 0.85, 3.0), (w * 0.75, w * 0.35, 2.0), (-w * 0.1, w * 0.25, 1.5)] {
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        case .sombrero:
            // A very wide brim curling up at the edge, a tall crown, a
            // patterned band.
            let straw = CGColor(red: 0.90, green: 0.76, blue: 0.42, alpha: 1)
            let brim = CGMutablePath()
            brim.move(to: CGPoint(x: -w * 1.9, y: 3))
            brim.addQuadCurve(to: CGPoint(x: -w * 0.6, y: -1.5), control: CGPoint(x: -w * 1.4, y: -3.5))
            brim.addLine(to: CGPoint(x: w * 0.6, y: -1.5))
            brim.addQuadCurve(to: CGPoint(x: w * 1.9, y: 3), control: CGPoint(x: w * 1.4, y: -3.5))
            brim.addQuadCurve(to: CGPoint(x: -w * 1.9, y: 3), control: CGPoint(x: 0, y: -0.5))
            brim.closeSubpath()
            let crown = CGMutablePath()
            crown.move(to: CGPoint(x: -w * 0.62, y: 0))
            crown.addLine(to: CGPoint(x: -w * 0.42, y: w * 1.45))
            crown.addQuadCurve(to: CGPoint(x: w * 0.42, y: w * 1.45), control: CGPoint(x: 0, y: w * 1.75))
            crown.addLine(to: CGPoint(x: w * 0.62, y: 0))
            crown.closeSubpath()
            outlined(crown, fill: straw)
            outlined(brim, fill: straw)
            ctx.setFillColor(accent)
            ctx.fill(CGRect(x: -w * 0.58, y: 1.5, width: w * 1.16, height: 3.4))
            ctx.setFillColor(pal.accentRGB.darker(0.4).cg)
            for k in 0..<4 {
                ctx.fillEllipse(in: CGRect(x: -w * 0.45 + CGFloat(k) * w * 0.3 - 0.9, y: 2.3, width: 1.8, height: 1.8))
            }
        case .fez:
            let felt = CGColor(red: 0.72, green: 0.14, blue: 0.16, alpha: 1)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.72, y: 0))
            p.addLine(to: CGPoint(x: -w * 0.55, y: w * 1.25))
            p.addLine(to: CGPoint(x: w * 0.55, y: w * 1.25))
            p.addLine(to: CGPoint(x: w * 0.72, y: 0))
            p.closeSubpath()
            outlined(p, fill: felt)
            ctx.setFillColor(CGColor(red: 0.55, green: 0.10, blue: 0.12, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: -w * 0.55, y: w * 1.25 - 1.5, width: w * 1.1, height: 3))
            // The tassel hangs down the back, swinging with the walk.
            let swing = sin(pose.odometer * 0.3) * 2
            ctx.setStrokeColor(dark)
            ctx.setLineWidth(1)
            ctx.beginPath(); ctx.move(to: CGPoint(x: 0, y: w * 1.25))
            ctx.addQuadCurve(to: CGPoint(x: -w * 0.7 + swing, y: w * 0.45), control: CGPoint(x: -w * 0.5, y: w * 1.3)); ctx.strokePath()
            ctx.setFillColor(dark)
            ctx.fillEllipse(in: CGRect(x: -w * 0.7 + swing - 2, y: w * 0.45 - 4, width: 4, height: 5))
        case .beret:
            // Slouched to one side, with a little stalk on top.
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.95, y: 0))
            p.addQuadCurve(to: CGPoint(x: -w * 1.15, y: w * 0.7), control: CGPoint(x: -w * 1.35, y: w * 0.2))
            p.addQuadCurve(to: CGPoint(x: w * 0.7, y: w * 0.9), control: CGPoint(x: -w * 0.3, y: w * 1.5))
            p.addQuadCurve(to: CGPoint(x: w * 0.85, y: 0), control: CGPoint(x: w * 1.1, y: w * 0.5))
            p.closeSubpath()
            outlined(p, fill: accent)
            ctx.setFillColor(pal.accentRGB.darker(0.35).cg)
            ctx.fill(CGRect(x: -w * 0.95 + 1, y: -1, width: w * 1.8 - 2, height: 2.5))
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(1.6)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.25, y: w * 1.15)); ctx.addLine(to: CGPoint(x: -w * 0.2, y: w * 1.45)); ctx.strokePath()
        case .bowler:
            let felt = CGColor(red: 0.22, green: 0.18, blue: 0.16, alpha: 1)
            let brim = CGPath(roundedRect: CGRect(x: -w * 1.25, y: -1.5, width: w * 2.5, height: 3.2), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil)
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: -w * 0.8, y: 0))
            dome.addQuadCurve(to: CGPoint(x: w * 0.8, y: 0), control: CGPoint(x: 0, y: w * 2.0))
            dome.closeSubpath()
            outlined(dome, fill: felt)
            ctx.setFillColor(accent)
            ctx.fill(CGRect(x: -w * 0.76, y: 1.5, width: w * 1.52, height: 2.8))
            outlined(brim, fill: felt)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
            ctx.fillEllipse(in: CGRect(x: -w * 0.5, y: w * 0.6, width: w * 0.5, height: w * 0.4))
        case .santa:
            // A red floppy cap with a white trim and a bobble at the tip.
            let red = CGColor(red: 0.82, green: 0.12, blue: 0.14, alpha: 1)
            let snow = CGColor(red: 0.98, green: 0.98, blue: 0.96, alpha: 1)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: -w * 0.95, y: 1))
            p.addQuadCurve(to: CGPoint(x: -w * 1.55, y: w * 1.1), control: CGPoint(x: -w * 0.4, y: w * 2.3))
            p.addQuadCurve(to: CGPoint(x: w * 0.95, y: 1), control: CGPoint(x: w * 0.2, y: w * 1.6))
            p.closeSubpath()
            outlined(p, fill: red)
            let trim = CGPath(roundedRect: CGRect(x: -w * 1.1, y: -2, width: w * 2.2, height: 4.5), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)
            outlined(trim, fill: snow)
            ctx.setFillColor(snow)
            ctx.fillEllipse(in: CGRect(x: -w * 1.55 - 3, y: w * 1.1 - 3, width: 6, height: 6))
            ctx.strokeEllipse(in: CGRect(x: -w * 1.55 - 3, y: w * 1.1 - 3, width: 6, height: 6))
        case .gradCap:
            // A mortarboard with a tassel.
            let black = CGColor(red: 0.13, green: 0.12, blue: 0.14, alpha: 1)
            let base = CGMutablePath()
            base.move(to: CGPoint(x: -w * 0.7, y: 0))
            base.addQuadCurve(to: CGPoint(x: w * 0.7, y: 0), control: CGPoint(x: 0, y: w * 0.9))
            base.closeSubpath()
            outlined(base, fill: black)
            let board = CGMutablePath()
            board.move(to: CGPoint(x: -w * 1.35, y: w * 0.45))
            board.addLine(to: CGPoint(x: 0, y: w * 0.2))
            board.addLine(to: CGPoint(x: w * 1.35, y: w * 0.45))
            board.addLine(to: CGPoint(x: 0, y: w * 0.72))
            board.closeSubpath()
            outlined(board, fill: black)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
            ctx.addPath(board); ctx.fillPath()
            ctx.setStrokeColor(gold)
            ctx.setLineWidth(1.2)
            ctx.beginPath(); ctx.move(to: CGPoint(x: 0, y: w * 0.45))
            ctx.addQuadCurve(to: CGPoint(x: w * 1.2, y: -w * 0.2), control: CGPoint(x: w * 1.3, y: w * 0.5)); ctx.strokePath()
            ctx.setFillColor(gold)
            ctx.fillEllipse(in: CGRect(x: w * 1.2 - 1.5, y: -w * 0.2 - 3, width: 3, height: 4))
            ctx.fillEllipse(in: CGRect(x: -1.4, y: w * 0.45 - 1.4, width: 2.8, height: 2.8))
        case .bunnyEars:
            // Two long ears on a band, the far one leaning back.
            let fur = CGColor(red: 0.97, green: 0.95, blue: 0.93, alpha: 1)
            let inner = CGColor(red: 0.98, green: 0.72, blue: 0.80, alpha: 1)
            ctx.setStrokeColor(pal.outline); ctx.setLineWidth(2.6)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.95, y: 0)); ctx.addQuadCurve(to: CGPoint(x: w * 0.95, y: 0), control: CGPoint(x: 0, y: w * 0.35)); ctx.strokePath()
            ctx.setStrokeColor(accent); ctx.setLineWidth(1.4)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.95, y: 0)); ctx.addQuadCurve(to: CGPoint(x: w * 0.95, y: 0), control: CGPoint(x: 0, y: w * 0.35)); ctx.strokePath()
            ctx.setLineWidth(2.2)
            for (x, tilt, h) in [(-w * 0.55, CGFloat(-0.35), w * 2.3), (w * 0.15, CGFloat(0.12), w * 2.5)] {
                ctx.saveGState()
                ctx.translateBy(x: x, y: w * 0.1)
                ctx.rotate(by: tilt - sin(pose.odometer * 0.25) * 0.05)
                let ear = CGMutablePath()
                ear.addEllipse(in: CGRect(x: -w * 0.28, y: 0, width: w * 0.56, height: h))
                outlined(ear, fill: fur)
                ctx.setFillColor(inner)
                ctx.fillEllipse(in: CGRect(x: -w * 0.14, y: h * 0.15, width: w * 0.28, height: h * 0.7))
                ctx.restoreGState()
            }
        case .catEars:
            let fur = pal.bodyFill
            let inner = CGColor(red: 0.98, green: 0.72, blue: 0.80, alpha: 1)
            for (x, tilt) in [(-w * 0.55, CGFloat(-0.25)), (w * 0.5, CGFloat(0.2))] {
                ctx.saveGState()
                ctx.translateBy(x: x, y: -w * 0.05)
                ctx.rotate(by: tilt)
                let ear = CGMutablePath()
                ear.move(to: CGPoint(x: -w * 0.42, y: 0))
                ear.addLine(to: CGPoint(x: w * 0.42, y: 0))
                ear.addQuadCurve(to: CGPoint(x: 0, y: w * 0.95), control: CGPoint(x: w * 0.3, y: w * 0.6))
                ear.addQuadCurve(to: CGPoint(x: -w * 0.42, y: 0), control: CGPoint(x: -w * 0.3, y: w * 0.6))
                ear.closeSubpath()
                outlined(ear, fill: fur)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: -w * 0.22, y: 0.5)); ctx.addLine(to: CGPoint(x: w * 0.22, y: 0.5)); ctx.addLine(to: CGPoint(x: 0, y: w * 0.6))
                ctx.closePath(); ctx.setFillColor(inner); ctx.fillPath()
                ctx.restoreGState()
            }
        case .antlers:
            let bone = CGColor(red: 0.62, green: 0.48, blue: 0.34, alpha: 1)
            ctx.setLineCap(.round)
            for (x, sgn) in [(-w * 0.45, CGFloat(-1)), (w * 0.35, CGFloat(1))] {
                for (col, lw) in [(pal.outline, CGFloat(4.2)), (bone, CGFloat(2.4))] {
                    ctx.setStrokeColor(col); ctx.setLineWidth(lw)
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: x, y: 0))
                    ctx.addQuadCurve(to: CGPoint(x: x + sgn * w * 0.9, y: w * 1.9), control: CGPoint(x: x + sgn * w * 0.1, y: w * 1.3))
                    ctx.move(to: CGPoint(x: x + sgn * w * 0.25, y: w * 0.8))
                    ctx.addLine(to: CGPoint(x: x - sgn * w * 0.3, y: w * 1.35))
                    ctx.move(to: CGPoint(x: x + sgn * w * 0.55, y: w * 1.35))
                    ctx.addLine(to: CGPoint(x: x + sgn * w * 0.25, y: w * 1.95))
                    ctx.strokePath()
                }
            }
        case .hardHat:
            let yellow = CGColor(red: 0.98, green: 0.80, blue: 0.16, alpha: 1)
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: -w * 0.9, y: 0))
            dome.addQuadCurve(to: CGPoint(x: w * 0.9, y: 0), control: CGPoint(x: 0, y: w * 1.85))
            dome.closeSubpath()
            outlined(dome, fill: yellow)
            ctx.setStrokeColor(CGColor(red: 0.80, green: 0.62, blue: 0.08, alpha: 1))
            ctx.setLineWidth(1.4)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.15, y: 1)); ctx.addQuadCurve(to: CGPoint(x: w * 0.15, y: 1), control: CGPoint(x: 0, y: w * 1.7)); ctx.strokePath()
            let brim = CGMutablePath()
            brim.move(to: CGPoint(x: -w * 1.0, y: 0))
            brim.addLine(to: CGPoint(x: w * 1.45, y: 0))
            brim.addLine(to: CGPoint(x: w * 1.45, y: -2.6))
            brim.addLine(to: CGPoint(x: -w * 1.0, y: -2.6))
            brim.closeSubpath()
            outlined(brim, fill: yellow)
        case .sailor:
            // A white dixie cup, flat-topped and turned up all round.
            let snow = CGColor(red: 0.98, green: 0.98, blue: 0.97, alpha: 1)
            let cup = CGMutablePath()
            cup.move(to: CGPoint(x: -w * 0.95, y: 0))
            cup.addLine(to: CGPoint(x: -w * 1.05, y: w * 0.8))
            cup.addQuadCurve(to: CGPoint(x: w * 1.05, y: w * 0.8), control: CGPoint(x: 0, y: w * 1.0))
            cup.addLine(to: CGPoint(x: w * 0.95, y: 0))
            cup.closeSubpath()
            outlined(cup, fill: snow)
            ctx.setStrokeColor(pal.outline)
            ctx.setLineWidth(1.2)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 1.0, y: w * 0.4)); ctx.addQuadCurve(to: CGPoint(x: w * 1.0, y: w * 0.4), control: CGPoint(x: 0, y: w * 0.6)); ctx.strokePath()
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(1.6)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.98, y: w * 0.18)); ctx.addQuadCurve(to: CGPoint(x: w * 0.98, y: w * 0.18), control: CGPoint(x: 0, y: w * 0.36)); ctx.strokePath()
        case .jester:
            // Three floppy points with bells, in two colours.
            let a = accent, b = pal.accentShade(darker: 0.5, lighter: 0.5)
            let bob = sin(pose.odometer * 0.3) * 0.08
            for (k, (dx, dy, tilt)) in [(-w * 1.2, w * 1.2, CGFloat(-0.9)), (0, w * 2.0, CGFloat(0)), (w * 1.2, w * 1.2, CGFloat(0.9))].enumerated() {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: -w * 0.5 + CGFloat(k) * w * 0.4, y: 0))
                let tip = CGPoint(x: dx + sin(tilt) * bob * 8, y: dy)
                p.addQuadCurve(to: tip, control: CGPoint(x: dx * 0.3, y: dy * 0.9))
                p.addQuadCurve(to: CGPoint(x: -w * 0.1 + CGFloat(k) * w * 0.4, y: 0), control: CGPoint(x: dx * 0.6, y: dy * 0.4))
                p.closeSubpath()
                outlined(p, fill: k == 1 ? b : a)
                ctx.setFillColor(gold)
                ctx.fillEllipse(in: CGRect(x: tip.x - 2.2, y: tip.y - 2.2, width: 4.4, height: 4.4))
                ctx.strokeEllipse(in: CGRect(x: tip.x - 2.2, y: tip.y - 2.2, width: 4.4, height: 4.4))
            }
            let band = CGPath(roundedRect: CGRect(x: -w * 0.95, y: -1.5, width: w * 1.9, height: 4), cornerWidth: 2, cornerHeight: 2, transform: nil)
            outlined(band, fill: b)
        case .devilHorns:
            let red = CGColor(red: 0.80, green: 0.14, blue: 0.14, alpha: 1)
            for (x, sgn) in [(-w * 0.45, CGFloat(-1)), (w * 0.45, CGFloat(1))] {
                let horn = CGMutablePath()
                horn.move(to: CGPoint(x: x - w * 0.25, y: -1))
                horn.addQuadCurve(to: CGPoint(x: x + sgn * w * 0.55, y: w * 1.15), control: CGPoint(x: x + sgn * w * 0.7, y: w * 0.2))
                horn.addQuadCurve(to: CGPoint(x: x + w * 0.25, y: -1), control: CGPoint(x: x + sgn * w * 0.15, y: w * 0.55))
                horn.closeSubpath()
                outlined(horn, fill: red)
            }
        case .unicorn:
            // A spiralled horn, pearly and faintly rainbow.
            let horn = CGMutablePath()
            horn.move(to: CGPoint(x: -w * 0.3, y: -1))
            horn.addLine(to: CGPoint(x: w * 0.3, y: -1))
            horn.addLine(to: CGPoint(x: w * 0.15, y: w * 2.2))
            horn.closeSubpath()
            outlined(horn, fill: CGColor(red: 0.98, green: 0.94, blue: 0.86, alpha: 1))
            ctx.saveGState()
            ctx.addPath(horn); ctx.clip()
            for k in 0..<6 {
                let y = CGFloat(k) * w * 0.36
                ctx.setStrokeColor(RGB.hue(CGFloat(k) / 6, sat: 0.35, val: 0.98).cg)
                ctx.setLineWidth(1.5)
                ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.4, y: y)); ctx.addLine(to: CGPoint(x: w * 0.4, y: y + w * 0.16)); ctx.strokePath()
            }
            ctx.restoreGState()
            ctx.addPath(horn); ctx.setStrokeColor(pal.outline); ctx.setLineWidth(1.6); ctx.strokePath()
        case .ushanka:
            // A furry hat with the ear flaps down.
            let fur = CGColor(red: 0.42, green: 0.32, blue: 0.24, alpha: 1)
            let cloth = accent
            for x in [-w * 1.15, w * 1.0] {
                let flap = CGPath(roundedRect: CGRect(x: x - w * 0.25, y: -w * 0.75, width: w * 0.5, height: w * 0.9), cornerWidth: w * 0.2, cornerHeight: w * 0.2, transform: nil)
                outlined(flap, fill: fur)
            }
            let crown = CGMutablePath()
            crown.move(to: CGPoint(x: -w * 0.85, y: w * 0.3))
            crown.addQuadCurve(to: CGPoint(x: w * 0.85, y: w * 0.3), control: CGPoint(x: 0, y: w * 1.9))
            crown.closeSubpath()
            outlined(crown, fill: cloth)
            let band = fuzzyEllipse(V2(0, w * 0.15), w * 1.25, w * 0.4, bumps: 14, amp: 0.12)
            outlined(band, fill: fur)
        case .pumpkin:
            // Ridged and orange, with a stalk and a carved grin.
            let orange = CGColor(red: 0.96, green: 0.52, blue: 0.14, alpha: 1)
            let body = CGPath(ellipseIn: CGRect(x: -w * 1.05, y: -1, width: w * 2.1, height: w * 1.75), transform: nil)
            outlined(body, fill: orange)
            ctx.setStrokeColor(CGColor(red: 0.78, green: 0.38, blue: 0.08, alpha: 1))
            ctx.setLineWidth(1.2)
            for x in [-w * 0.45, 0, w * 0.45] {
                ctx.beginPath(); ctx.move(to: CGPoint(x: x, y: 0.5)); ctx.addQuadCurve(to: CGPoint(x: x, y: w * 1.7), control: CGPoint(x: x * 1.5, y: w * 0.85)); ctx.strokePath()
            }
            ctx.setStrokeColor(CGColor(red: 0.30, green: 0.42, blue: 0.16, alpha: 1))
            ctx.setLineWidth(3)
            ctx.beginPath(); ctx.move(to: CGPoint(x: 0, y: w * 1.6)); ctx.addQuadCurve(to: CGPoint(x: w * 0.3, y: w * 2.1), control: CGPoint(x: -w * 0.1, y: w * 2.0)); ctx.strokePath()
            ctx.setFillColor(dark)
            for (x, y) in [(-w * 0.4, w * 1.0), (w * 0.4, w * 1.0)] {
                ctx.beginPath(); ctx.move(to: CGPoint(x: x - 2, y: y)); ctx.addLine(to: CGPoint(x: x + 2, y: y)); ctx.addLine(to: CGPoint(x: x, y: y + 3)); ctx.closePath(); ctx.fillPath()
            }
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -w * 0.5, y: w * 0.55)); ctx.addLine(to: CGPoint(x: -w * 0.25, y: w * 0.35)); ctx.addLine(to: CGPoint(x: -w * 0.1, y: w * 0.55))
            ctx.addLine(to: CGPoint(x: w * 0.1, y: w * 0.35)); ctx.addLine(to: CGPoint(x: w * 0.25, y: w * 0.55)); ctx.addLine(to: CGPoint(x: w * 0.5, y: w * 0.35))
            ctx.addLine(to: CGPoint(x: w * 0.5, y: w * 0.5)); ctx.addLine(to: CGPoint(x: -w * 0.5, y: w * 0.7))
            ctx.closePath(); ctx.fillPath()
        case .strawberry:
            let red = CGColor(red: 0.90, green: 0.18, blue: 0.24, alpha: 1)
            let berry = CGMutablePath()
            berry.move(to: CGPoint(x: -w * 0.95, y: w * 0.9))
            berry.addQuadCurve(to: CGPoint(x: 0, y: -1), control: CGPoint(x: -w * 1.0, y: -w * 0.2))
            berry.addQuadCurve(to: CGPoint(x: w * 0.95, y: w * 0.9), control: CGPoint(x: w * 1.0, y: -w * 0.2))
            berry.addQuadCurve(to: CGPoint(x: -w * 0.95, y: w * 0.9), control: CGPoint(x: 0, y: w * 1.5))
            berry.closeSubpath()
            outlined(berry, fill: red)
            ctx.setFillColor(CGColor(red: 0.98, green: 0.90, blue: 0.62, alpha: 1))
            for (x, y) in [(-w * 0.45, w * 0.55), (w * 0.05, w * 0.7), (w * 0.5, w * 0.5), (-w * 0.2, w * 0.25), (w * 0.3, w * 0.2), (0, w * 1.0)] {
                ctx.fillEllipse(in: CGRect(x: x - 0.9, y: y - 1.2, width: 1.8, height: 2.4))
            }
            let leaf = CGColor(red: 0.30, green: 0.66, blue: 0.24, alpha: 1)
            let leaves = CGMutablePath()
            leaves.move(to: CGPoint(x: 0, y: w * 1.0))
            for k in 0..<5 {
                let a0 = CGFloat(k) / 5 * .pi + 0.1, a1 = a0 + .pi / 5
                leaves.addLine(to: CGPoint(x: cos(a0) * w * 0.9, y: w * 1.0 + sin(a0) * w * 0.5))
                leaves.addLine(to: CGPoint(x: cos((a0 + a1) / 2) * w * 0.45, y: w * 1.0 + sin((a0 + a1) / 2) * w * 0.25))
            }
            leaves.closeSubpath()
            outlined(leaves, fill: leaf)
        case .sweatband:
            let band = CGPath(roundedRect: CGRect(x: -w * 1.05, y: -3, width: w * 2.1, height: 5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
            outlined(band, fill: accent)
            ctx.setStrokeColor(pal.accentShade(darker: 0.4, lighter: 0.5))
            ctx.setLineWidth(1)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.9, y: -0.5)); ctx.addLine(to: CGPoint(x: w * 0.9, y: -0.5)); ctx.strokePath()
        case .flowerCrown:
            // A ring of little flowers on a leafy band.
            ctx.setStrokeColor(CGColor(red: 0.32, green: 0.58, blue: 0.26, alpha: 1))
            ctx.setLineWidth(2.2)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 1.05, y: -1)); ctx.addQuadCurve(to: CGPoint(x: w * 1.05, y: -1), control: CGPoint(x: 0, y: w * 0.3)); ctx.strokePath()
            let cols = [accent, CGColor(red: 1, green: 0.85, blue: 0.4, alpha: 1), pal.accentRGB.lighter(0.5).cg, CGColor(red: 0.98, green: 0.55, blue: 0.7, alpha: 1)]
            ctx.setLineWidth(0.8)
            for k in 0..<6 {
                let u = CGFloat(k) / 5
                let c = CGPoint(x: -w * 0.95 + u * w * 1.9, y: (k % 2 == 0 ? 1.5 : 0.5) + sin(u * .pi) * w * 0.2)
                ctx.setFillColor(cols[k % 4])
                ctx.setStrokeColor(pal.outline)
                for q in 0..<5 {
                    let a = CGFloat(q) / 5 * 2 * .pi + u * 3
                    let pc = CGPoint(x: c.x + cos(a) * 2.2, y: c.y + sin(a) * 2.2)
                    ctx.fillEllipse(in: CGRect(x: pc.x - 1.6, y: pc.y - 1.6, width: 3.2, height: 3.2))
                }
                ctx.setFillColor(CGColor(red: 1, green: 0.95, blue: 0.7, alpha: 1))
                ctx.fillEllipse(in: CGRect(x: c.x - 1.2, y: c.y - 1.2, width: 2.4, height: 2.4))
            }
        case .bird:
            // A small round bird perched on top, bobbing as it walks.
            let bob = abs(sin(pose.odometer * 0.35)) * 1.2
            let feather = accent
            ctx.saveGState()
            ctx.translateBy(x: -w * 0.1, y: bob)
            let body = CGPath(ellipseIn: CGRect(x: -w * 0.55, y: 0, width: w * 1.1, height: w * 0.85), transform: nil)
            outlined(body, fill: feather)
            let headB = CGPath(ellipseIn: CGRect(x: w * 0.15, y: w * 0.45, width: w * 0.65, height: w * 0.65), transform: nil)
            outlined(headB, fill: feather)
            ctx.setFillColor(pal.accentRGB.darker(0.25).cg)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -w * 0.5, y: w * 0.35)); ctx.addLine(to: CGPoint(x: -w * 0.95, y: w * 0.7)); ctx.addLine(to: CGPoint(x: -w * 0.85, y: w * 0.25)); ctx.closePath(); ctx.fillPath()
            ctx.setFillColor(CGColor(red: 0.98, green: 0.72, blue: 0.2, alpha: 1))
            ctx.beginPath(); ctx.move(to: CGPoint(x: w * 0.78, y: w * 0.8)); ctx.addLine(to: CGPoint(x: w * 1.1, y: w * 0.72)); ctx.addLine(to: CGPoint(x: w * 0.78, y: w * 0.64)); ctx.closePath(); ctx.fillPath()
            ctx.setFillColor(dark)
            ctx.fillEllipse(in: CGRect(x: w * 0.5, y: w * 0.82, width: 2, height: 2))
            ctx.setStrokeColor(CGColor(red: 0.98, green: 0.72, blue: 0.2, alpha: 1))
            ctx.setLineWidth(1)
            for x in [-w * 0.15, w * 0.1] {
                ctx.beginPath(); ctx.move(to: CGPoint(x: x, y: 1)); ctx.addLine(to: CGPoint(x: x, y: -1.5)); ctx.strokePath()
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    // MARK: Name tag

    private static func drawNameTag(_ pose: SpiderPose, in ctx: CGContext) {
        guard pose.nameTag > 0.02, !pose.name.isEmpty else { return }
        let s = max(pose.scale, 0.7)
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 10 * s, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedRed: 0.20, green: 0.13, blue: 0.07, alpha: 1),
        ]
        let str = NSAttributedString(string: pose.name, attributes: attrs)
        var line = CTLineCreateWithAttributedString(str)
        let maxW = spriteSide(for: pose.scale) - 14
        if CTLineGetTypographicBounds(line, nil, nil, nil) > Double(maxW) {
            let ell = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            line = CTLineCreateTruncatedLine(line, Double(maxW), .end, ell) ?? line
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let h = ascent + descent
        let a = clamp(pose.nameTag, 0, 1)
        let pad: CGFloat = 5 * s
        let y = -(34 * pose.scale) - h
        let pill = CGRect(x: -width / 2 - pad, y: y - 2.5 * s, width: width + pad * 2, height: h + 5 * s)
        ctx.saveGState()
        ctx.setAlpha(a)
        let p = CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)
        ctx.addPath(p)
        ctx.setFillColor(CGColor(red: 1, green: 0.97, blue: 0.90, alpha: 0.92))
        ctx.fillPath()
        ctx.addPath(p)
        ctx.setStrokeColor(CGColor(red: 0.30, green: 0.18, blue: 0.09, alpha: 0.8))
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.textPosition = CGPoint(x: -width / 2, y: y + descent)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: Emotes

    private static func drawEmote(_ pose: SpiderPose, in ctx: CGContext) {
        guard pose.emote != .none else { return }
        let s = pose.scale
        let t = pose.emoteT
        let fade = t < 0.12 ? t / 0.12 : (t > 0.75 ? (1 - t) / 0.25 : 1)
        let alpha = clamp(fade, 0, 1)
        guard alpha > 0.01 else { return }
        if pose.emote == .charge {
            drawCharge(pose, alpha: alpha, in: ctx)
            return
        }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: 30 * s)
        // The little emotes (hearts, notes, Z's, sparkles, "!" and "?") are
        // drawn half as big again as the sprite's own scale, so they read
        // from across the room; a thought bubble sizes itself.
        let boost: CGFloat = pose.emote == .thought ? 1.45 : 1.55
        ctx.scaleBy(x: s * boost, y: s * boost)

        switch pose.emote {
        case .hearts:
            for i in 0..<3 {
                let ph = CGFloat(i) * 0.33
                let lt = (t * 1.4 + ph).truncatingRemainder(dividingBy: 1)
                let a = alpha * (1 - lt) * 0.95
                let x = CGFloat(i - 1) * 7 + sin(lt * 5 + ph * 6) * 2.5
                let y = lt * 16
                drawHeart(at: CGPoint(x: x, y: y), size: 4.2 * (0.7 + 0.5 * (1 - lt)), alpha: a, in: ctx)
            }
        case .zzz:
            // Z's that rise out of it one after another, drifting to the
            // side, each growing as it goes and fading at the top. They run
            // on the clock, not on the emote's span: a sleep lasts minutes,
            // and a Z takes a second and a half to rise however long that is.
            for i in 0..<3 {
                let ph = CGFloat(i) * 0.33
                let lt = (pose.emoteClock / 1.5 + ph).truncatingRemainder(dividingBy: 1)
                let a = alpha * (1 - lt * lt) * 0.85
                let x = 3 + lt * 13 + sin(lt * 7 + ph * 5) * 2.5
                drawZ(at: CGPoint(x: x, y: 2 + lt * 24), size: 3.2 + lt * 4.5, alpha: a, in: ctx)
            }
        case .surprise:
            let pop = easeOutBack(min(t * 4, 1))
            ctx.saveGState()
            ctx.translateBy(x: 0, y: 2)
            ctx.scaleBy(x: pop, y: pop)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: Double(alpha)))
            ctx.setStrokeColor(CGColor(red: 0.357, green: 0.227, blue: 0.114, alpha: Double(alpha)))
            ctx.setLineWidth(1.1)
            let bar = CGRect(x: -1.5, y: 3.2, width: 3.0, height: 8.0)
            let p = CGPath(roundedRect: bar, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            ctx.addPath(p); ctx.fillPath(); ctx.addPath(p); ctx.strokePath()
            ctx.fillEllipse(in: CGRect(x: -1.6, y: -0.4, width: 3.2, height: 3.2))
            ctx.strokeEllipse(in: CGRect(x: -1.6, y: -0.4, width: 3.2, height: 3.2))
            ctx.restoreGState()
        case .sparkle:
            for i in 0..<4 {
                let a0 = CGFloat(i) * 1.57 + t * 2.2
                let r = 9 + sin(t * 6 + CGFloat(i)) * 2.5
                let p = CGPoint(x: cos(a0) * r, y: 4 + sin(a0) * r * 0.55)
                drawStar(at: p, size: 2.6 + sin(t * 9 + CGFloat(i) * 2) * 0.8,
                         alpha: alpha * 0.9, in: ctx)
            }
        case .question:
            // "?" that pops up, hangs, then drifts off.
            let pop = easeOutBack(min(t * 3.5, 1))
            ctx.saveGState()
            ctx.translateBy(x: 2, y: 2 + t * 4)
            ctx.scaleBy(x: pop, y: pop)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: Double(alpha)))
            ctx.setLineWidth(2.2)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: 0, y: 7), radius: 3.6, startAngle: .pi, endAngle: -0.5, clockwise: true)
            ctx.addLine(to: CGPoint(x: 0, y: 2.2))
            ctx.strokePath()
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: Double(alpha)))
            ctx.fillEllipse(in: CGRect(x: -1.4, y: -2.6, width: 2.8, height: 2.8))
            // dark rim so it reads on light desktops
            ctx.setStrokeColor(CGColor(red: 0.298, green: 0.180, blue: 0.086, alpha: Double(alpha * 0.8)))
            ctx.setLineWidth(0.8)
            ctx.beginPath()
            ctx.addArc(center: CGPoint(x: 0, y: 7), radius: 4.7, startAngle: .pi, endAngle: -0.5, clockwise: true)
            ctx.strokePath()
            ctx.restoreGState()
        case .exclaim:
            // Three little "!" that pop out at angles and drift up and away.
            let pop = easeOutBack(min(t * 4, 1))
            ctx.setFillColor(CGColor(red: 1, green: 0.88, blue: 0.3, alpha: Double(alpha)))
            ctx.setStrokeColor(CGColor(red: 0.357, green: 0.227, blue: 0.114, alpha: Double(alpha)))
            ctx.setLineWidth(1.0)
            for i in 0..<3 {
                let ang = CGFloat(i - 1) * 0.55
                let dist = (6 + t * 10) * pop
                ctx.saveGState()
                ctx.translateBy(x: sin(ang) * dist, y: 2 + cos(ang) * dist)
                ctx.rotate(by: -ang * 0.8)
                let sc = (0.7 + 0.3 * CGFloat(i % 2)) * pop
                ctx.scaleBy(x: sc, y: sc)
                let bar = CGRect(x: -1.4, y: 3, width: 2.8, height: 7.5)
                let p = CGPath(roundedRect: bar, cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)
                ctx.addPath(p); ctx.fillPath(); ctx.addPath(p); ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: -1.5, y: -0.6, width: 3, height: 3))
                ctx.strokeEllipse(in: CGRect(x: -1.5, y: -0.6, width: 3, height: 3))
                ctx.restoreGState()
            }
        case .thought:
            drawThought(pose, alpha: alpha, in: ctx)
        case .note:
            // A couple of music notes bobbing upward.
            for i in 0..<2 {
                let ph = CGFloat(i) * 0.5
                let lt = (t * 1.2 + ph).truncatingRemainder(dividingBy: 1)
                let a = alpha * (1 - lt) * 0.95
                let x = CGFloat(i) * 9 - 4 + sin(lt * 6 + ph * 3) * 2
                let y = lt * 14
                let c = CGColor(red: 0.98, green: 0.88, blue: 0.55, alpha: Double(a))
                ctx.setFillColor(c)
                ctx.setStrokeColor(c)
                ctx.fillEllipse(in: CGRect(x: x - 2.6, y: y - 1.6, width: 5.2, height: 3.6))
                ctx.setLineWidth(1.4)
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x + 2.2, y: y))
                ctx.addLine(to: CGPoint(x: x + 2.2, y: y + 9))
                ctx.addQuadCurve(to: CGPoint(x: x + 6.5, y: y + 6), control: CGPoint(x: x + 5.5, y: y + 9.5))
                ctx.strokePath()
            }
        case .none, .charge:
            break
        }
        ctx.restoreGState()
    }

    /// The charger has gone in: lightning crackles all round it — jagged
    /// arcs flickering out from its body, a fresh set every few frames —
    /// with a bolt either side of its head, so it is plain what set it off.
    private static func drawCharge(_ pose: SpiderPose, alpha: CGFloat, in ctx: CGContext) {
        let clock = pose.emoteClock
        let pop = easeOutBack(min(pose.emoteT * 5, 1))
        func rand(_ n: Int) -> CGFloat {
            let x = sin(CGFloat(n) * 12.9898) * 43758.5453
            return x - x.rounded(.down)
        }
        ctx.saveGState()
        ctx.scaleBy(x: pose.scale, y: pose.scale)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let rim = CGColor(red: 0.298, green: 0.180, blue: 0.086, alpha: Double(alpha * 0.55))
        let glow = CGColor(red: 1, green: 0.86, blue: 0.2, alpha: Double(alpha))
        let core = CGColor(red: 1, green: 1, blue: 0.9, alpha: Double(alpha))

        // The arcs: each one on for most flickers and off for some, from
        // the edge of it (a squat oval: it is wider than it is tall) out to
        // a ragged end, with a fork off the middle.
        let flick = Int(clock / 0.07)
        let arcs = CGMutablePath()
        func at(_ ang: CGFloat, _ r: CGFloat, _ jag: CGFloat) -> CGPoint {
            let d = CGPoint(x: cos(ang), y: sin(ang))
            return CGPoint(x: d.x * r - d.y * jag, y: 3 + (d.y * r + d.x * jag) * 0.8)
        }
        for i in 0..<6 {
            let seed = flick * 17 + i * 131
            guard rand(seed) < 0.7 else { continue }
            let ang = CGFloat(i) * .pi / 3 + (rand(seed + 1) - 0.5) * 0.8
            let r0: CGFloat = 30, r1 = r0 + (12 + rand(seed + 2) * 9) * pop
            let n = 5
            var mid = CGPoint.zero
            for k in 0...n {
                let f = CGFloat(k) / CGFloat(n)
                let p = at(ang, lerp(r0, r1, f), k == 0 ? 0 : (rand(seed + 3 + k) - 0.5) * 9)
                if k == 0 { arcs.move(to: p) } else { arcs.addLine(to: p) }
                if k == 2 { mid = p }
            }
            let side: CGFloat = rand(seed + 11) < 0.5 ? -1 : 1
            arcs.move(to: mid)
            arcs.addLine(to: CGPoint(x: mid.x + cos(ang + side * 0.9) * 5, y: mid.y + sin(ang + side * 0.9) * 5))
            arcs.addLine(to: CGPoint(x: mid.x + cos(ang + side * 0.5) * 9, y: mid.y + sin(ang + side * 0.5) * 9))
        }
        for (colour, width) in [(rim, 3.2), (glow, 2.0), (core, 0.7)] as [(CGColor, CGFloat)] {
            ctx.addPath(arcs)
            ctx.setStrokeColor(colour)
            ctx.setLineWidth(width)
            ctx.strokePath()
        }

        // Two little bolts over its head, jittering with the charge.
        let rimSolid = CGColor(red: 0.357, green: 0.227, blue: 0.114, alpha: Double(alpha))
        for side in [CGFloat(-1), 1] {
            ctx.saveGState()
            let shake = (rand(flick * 5 + (side > 0 ? 1 : 2)) - 0.5) * 2
            ctx.translateBy(x: side * 16 + shake, y: 38 + pose.emoteT * 5)
            ctx.rotate(by: -side * 0.3)
            ctx.scaleBy(x: pop * 1.9, y: pop * 1.9)
            let bolt = CGMutablePath()
            bolt.addLines(between: [CGPoint(x: 1.6, y: 6), CGPoint(x: -2.6, y: -0.4), CGPoint(x: 0, y: -0.4),
                                    CGPoint(x: -1.6, y: -6), CGPoint(x: 2.8, y: 1), CGPoint(x: 0.2, y: 1)])
            bolt.closeSubpath()
            ctx.addPath(bolt)
            ctx.setFillColor(glow)
            ctx.fillPath()
            ctx.addPath(bolt)
            ctx.setStrokeColor(rimSolid)
            ctx.setLineWidth(0.9)
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private static func drawHeart(at c: CGPoint, size: CGFloat, alpha: CGFloat, in ctx: CGContext) {
        drawHeart(at: c, size: size, colour: CGColor(red: 0.941, green: 0.388, blue: 0.451, alpha: Double(alpha)), in: ctx)
    }

    private static func drawHeart(at c: CGPoint, size: CGFloat, colour: CGColor, in ctx: CGContext) {
        let p = CGMutablePath()
        let s = size
        p.move(to: CGPoint(x: c.x, y: c.y - s))
        p.addCurve(to: CGPoint(x: c.x - s * 1.05, y: c.y + s * 0.45),
                   control1: CGPoint(x: c.x - s * 0.7, y: c.y - s * 0.45),
                   control2: CGPoint(x: c.x - s * 1.05, y: c.y - s * 0.1))
        p.addArc(center: CGPoint(x: c.x - s * 0.5, y: c.y + s * 0.5), radius: s * 0.55,
                 startAngle: .pi, endAngle: 0, clockwise: true)
        p.addArc(center: CGPoint(x: c.x + s * 0.5, y: c.y + s * 0.5), radius: s * 0.55,
                 startAngle: .pi, endAngle: 0, clockwise: true)
        p.addCurve(to: CGPoint(x: c.x, y: c.y - s),
                   control1: CGPoint(x: c.x + s * 1.05, y: c.y - s * 0.1),
                   control2: CGPoint(x: c.x + s * 0.7, y: c.y - s * 0.45))
        p.closeSubpath()
        ctx.addPath(p)
        ctx.setFillColor(colour)
        ctx.fillPath()
    }

    /// A thought bubble: a cloud above and a little behind the head, two
    /// small puffs leading up to it, with a picture or some words inside.
    /// Drawn in the emote frame (already scaled by the sprite's scale, origin
    /// 30 units above the body), so it grows with the spider.
    /// The words in a thought, set in lines, and the cloud's size and
    /// middle, in the emote frame.
    private struct ThoughtLayout {
        var lines: [CTLine] = []
        var cw: CGFloat, ch: CGFloat, cx: CGFloat, cy: CGFloat
    }

    /// One layout per thought, kept: the words are set once, not every frame.
    /// (Behind a lock: the tools draw off the main thread.)
    private static var thoughtLayoutCache: (Thought, ThoughtLayout)?
    private static let thoughtLayoutLock = NSLock()

    private static func thoughtLayout(_ thought: Thought) -> ThoughtLayout {
        thoughtLayoutLock.lock()
        defer { thoughtLayoutLock.unlock() }
        if let (th, l) = thoughtLayoutCache, th == thought { return l }
        // Size the cloud to what is in it.
        var textLines: [CTLine] = []
        var textW: CGFloat = 0, textH: CGFloat = 0
        let ink = NSColor(calibratedRed: 0.22, green: 0.14, blue: 0.08, alpha: 1)
        if case .text(let str) = thought {
            let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 8.5, nil)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
            // A long answer gets a wider cloud, and a line or two more.
            let long = str.count > 64
            let maxW: CGFloat = long ? 118 : 96
            let most = long ? 6 : 4
            // Word-wrap by hand: greedy lines up to maxW, at most four (six).
            var lines: [String] = []
            var cur = ""
            func width(_ t: String) -> CGFloat {
                CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: attrs)), nil, nil, nil))
            }
            var words: [String] = []
            for w in str.components(separatedBy: .whitespacesAndNewlines) where !w.isEmpty {
                // A word wider than a line is cut into pieces that fit.
                var rest = Substring(w)
                while width(String(rest)) > maxW, rest.count > 1 {
                    var n = rest.count - 1
                    while n > 1, width(String(rest.prefix(n))) > maxW { n -= 1 }
                    words.append(String(rest.prefix(n)))
                    rest = rest.dropFirst(n)
                }
                words.append(String(rest))
            }
            for word in words {
                let trial = cur.isEmpty ? word : cur + " " + word
                let w = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: trial, attributes: attrs)), nil, nil, nil)
                if w > Double(maxW), !cur.isEmpty { lines.append(cur); cur = word } else { cur = trial }
            }
            if !cur.isEmpty { lines.append(cur) }
            if lines.count > most { lines = Array(lines.prefix(most - 1)) + [lines[most - 1] + "…"] }
            for l in lines {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: l, attributes: attrs))
                textLines.append(line)
                textW = max(textW, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
            }
            textH = CGFloat(lines.count) * 10.5
        }
        let innerW = max(18, textW + 4), innerH = max(16, textH + 2)
        let cw = innerW + 14, ch = innerH + 10
        // The cloud sits up and back over the head.
        let l = ThoughtLayout(lines: textLines, cw: cw, ch: ch, cx: -6, cy: 18 + ch / 2)
        thoughtLayoutCache = (thought, l)
        return l
    }

    /// Where its thought bubble is on the screen (in its world), bumps and
    /// all; nil with none up, or one too faint to click.
    static func thoughtBubbleRect(_ pose: SpiderPose) -> CGRect? {
        guard pose.emote == .thought, pose.emoteT > 0.05, pose.emoteT < 0.9 else { return nil }
        let l = thoughtLayout(pose.thought)
        let k = pose.scale * 1.45
        let r = CGRect(x: l.cx - l.cw / 2 - 6, y: l.cy - l.ch / 2 - 6, width: l.cw + 12, height: l.ch + 12)
        return CGRect(x: pose.pos.x + r.minX * k, y: pose.pos.y + 30 * pose.scale + r.minY * k,
                      width: r.width * k, height: r.height * k)
    }

    /// A thought bubble on its own, fully up, its cloud centred on `centre`
    /// and drawn `size` times its size in the emote frame (the Studio's
    /// pictures of how it thinks).
    /// (`fitting`: no bigger than that, bumps and all.)
    static func drawThoughtBubble(_ thought: Thought, centre: CGPoint, size: CGFloat, fitting: CGSize? = nil,
                                  time: CGFloat = 0, in ctx: CGContext) {
        let l = thoughtLayout(thought)
        var size = size
        if let fit = fitting { size = min(size, fit.width / (l.cw + 12), fit.height / (l.ch + 22)) }
        var pose = SpiderPose()
        pose.emote = .thought
        pose.thought = thought
        pose.emoteT = 0.5
        pose.emoteClock = time
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.scaleBy(x: size, y: size)
        ctx.translateBy(x: -l.cx, y: -l.cy + 4)
        drawThought(pose, alpha: 1, in: ctx)
        ctx.restoreGState()
    }

    private static func drawThought(_ pose: SpiderPose, alpha: CGFloat, in ctx: CGContext) {
        let t = pose.emoteT
        let pop = easeOutBack(min(t * 3, 1))
        let layout = thoughtLayout(pose.thought)
        let textLines = layout.lines
        let cw = layout.cw, ch = layout.ch, cx = layout.cx, cy = layout.cy
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.scaleBy(x: pop, y: pop)
        ctx.translateBy(x: -cx, y: -cy)
        // Drawn solid into a layer that fades as one: the cloud is a heap
        // of overlapping shapes, and faded one by one they showed through
        // each other (the middle of it a card stacked on a paler bubble).
        ctx.setAlpha(alpha * 0.96)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let alpha: CGFloat = 1
        let fill = CGColor(red: 1, green: 0.98, blue: 0.94, alpha: 1)
        let rim = CGColor(red: 0.30, green: 0.18, blue: 0.09, alpha: 0.85)
        ctx.setFillColor(fill)
        ctx.setStrokeColor(rim)
        ctx.setLineWidth(1.1)
        // Trail puffs from the head to the cloud.
        for (i, r) in [(0, CGFloat(1.6)), (1, CGFloat(2.6))] {
            let p = CGPoint(x: 2 - CGFloat(i) * 4, y: 4 + CGFloat(i) * 6)
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        // The cloud: a rounded body with bumps round the rim.
        let body = CGRect(x: cx - cw / 2, y: cy - ch / 2, width: cw, height: ch)
        let cloud = CGMutablePath()
        cloud.addRoundedRect(in: body, cornerWidth: min(9, ch / 2 - 1), cornerHeight: min(9, ch / 2 - 1))
        let bumps = max(6, Int(cw / 9))
        for k in 0..<bumps {
            let u = (CGFloat(k) + 0.5) / CGFloat(bumps)
            let r = 4.0 + CGFloat(k % 2) * 1.5
            cloud.addEllipse(in: CGRect(x: body.minX + u * cw - r, y: body.maxY - r * 0.7, width: r * 2, height: r * 2))
            cloud.addEllipse(in: CGRect(x: body.minX + u * cw - r, y: body.minY - r * 1.3, width: r * 2, height: r * 2))
        }
        for k in 0..<2 {
            let r: CGFloat = 4.5
            let y = body.minY + (CGFloat(k) + 0.5) / 2 * ch
            cloud.addEllipse(in: CGRect(x: body.minX - r * 1.2, y: y - r, width: r * 2, height: r * 2))
            cloud.addEllipse(in: CGRect(x: body.maxX - r * 0.8, y: y - r, width: r * 2, height: r * 2))
        }
        ctx.addPath(cloud); ctx.fillPath()
        // Outline only the outside: stroke, then paint the interior over it.
        ctx.addPath(cloud); ctx.strokePath()
        ctx.addPath(cloud); ctx.setFillColor(fill); ctx.fillPath()

        // What it is thinking.
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        switch pose.thought {
        case .text:
            let total = CGFloat(textLines.count) * 10.5
            for (i, line) in textLines.enumerated() {
                let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                ctx.textPosition = CGPoint(x: -w / 2, y: total / 2 - 8.5 - CGFloat(i) * 10.5)
                ctx.setAlpha(alpha)
                CTLineDraw(line, ctx)
            }
        case .dots:
            // Three dots bobbing one after another, on the clock (a wait can
            // be long, and the bubble's own time is held while it lasts).
            let clock = pose.emoteClock
            ctx.setFillColor(CGColor(red: 0.30, green: 0.18, blue: 0.09, alpha: Double(alpha * 0.85)))
            for k in 0..<3 {
                let ph = clock * 5.5 - CGFloat(k) * 0.9
                let up = max(0, sin(ph)) * 2.2
                let r: CGFloat = 1.7
                ctx.fillEllipse(in: CGRect(x: CGFloat(k - 1) * 5.2 - r, y: -1 + up - r, width: r * 2, height: r * 2))
            }
        case .heart:
            drawHeart(at: CGPoint(x: 0, y: 0), size: 5.5 + sin(t * 12) * 0.5, alpha: alpha, in: ctx)
        case .star:
            drawStar(at: CGPoint(x: 0, y: 0), size: 5, colour: CGColor(red: 1, green: 0.85, blue: 0.3, alpha: Double(alpha)), in: ctx)
        case .music:
            drawNote(at: CGPoint(x: -2, y: -3), size: 5, alpha: alpha, in: ctx)
        case .sun:
            ctx.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.2, alpha: Double(alpha)))
            ctx.setStrokeColor(CGColor(red: 0.85, green: 0.55, blue: 0.1, alpha: Double(alpha)))
            ctx.setLineWidth(1.2)
            for k in 0..<8 {
                let a = CGFloat(k) / 8 * 2 * .pi + t * 0.8
                ctx.beginPath()
                ctx.move(to: CGPoint(x: cos(a) * 5.5, y: sin(a) * 5.5))
                ctx.addLine(to: CGPoint(x: cos(a) * 8, y: sin(a) * 8))
                ctx.strokePath()
            }
            ctx.fillEllipse(in: CGRect(x: -4.5, y: -4.5, width: 9, height: 9))
            ctx.strokeEllipse(in: CGRect(x: -4.5, y: -4.5, width: 9, height: 9))
        case .rain:
            // A grey cloud with drops falling from it.
            ctx.setFillColor(CGColor(red: 0.62, green: 0.66, blue: 0.74, alpha: Double(alpha)))
            ctx.setStrokeColor(CGColor(red: 0.35, green: 0.38, blue: 0.48, alpha: Double(alpha)))
            ctx.setLineWidth(1)
            let cl = CGMutablePath()
            cl.addEllipse(in: CGRect(x: -7, y: 0, width: 8, height: 7))
            cl.addEllipse(in: CGRect(x: -3, y: 2, width: 9, height: 8))
            cl.addEllipse(in: CGRect(x: 1, y: 0, width: 7, height: 6.5))
            cl.addRect(CGRect(x: -6, y: 0, width: 13, height: 3.5))
            ctx.addPath(cl); ctx.fillPath()
            ctx.setStrokeColor(CGColor(red: 0.35, green: 0.55, blue: 0.9, alpha: Double(alpha)))
            ctx.setLineWidth(1.4)
            ctx.setLineCap(.round)
            for k in 0..<3 {
                let fall = (t * 2.5 + CGFloat(k) * 0.33).truncatingRemainder(dividingBy: 1)
                let x = CGFloat(k - 1) * 4.5
                let y = -1 - fall * 7
                ctx.beginPath(); ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x - 0.8, y: y - 2.5)); ctx.strokePath()
            }
        case .moon:
            ctx.setFillColor(CGColor(red: 1, green: 0.92, blue: 0.55, alpha: Double(alpha)))
            ctx.setStrokeColor(CGColor(red: 0.6, green: 0.5, blue: 0.2, alpha: Double(alpha)))
            ctx.setLineWidth(1)
            // A crescent: a disc with a bite taken out of it by the bubble.
            ctx.fillEllipse(in: CGRect(x: -6.5, y: -6.5, width: 13, height: 13))
            ctx.strokeEllipse(in: CGRect(x: -6.5, y: -6.5, width: 13, height: 13))
            ctx.setFillColor(CGColor(red: 1, green: 0.98, blue: 0.94, alpha: Double(alpha)))
            ctx.fillEllipse(in: CGRect(x: -1.5, y: -5, width: 11, height: 11))
            drawStar(at: CGPoint(x: 6, y: 5), size: 1.6, colour: CGColor(red: 1, green: 0.92, blue: 0.55, alpha: Double(alpha)), in: ctx)
        case .hungry:
            // A juicy cricket: what it would like.
            ctx.setFillColor(CGColor(red: 0.55, green: 0.47, blue: 0.24, alpha: Double(alpha)))
            ctx.setStrokeColor(CGColor(red: 0.16, green: 0.12, blue: 0.06, alpha: Double(alpha)))
            ctx.setLineWidth(1)
            ctx.fillEllipse(in: CGRect(x: -7, y: -3, width: 11, height: 5.5)); ctx.strokeEllipse(in: CGRect(x: -7, y: -3, width: 11, height: 5.5))
            ctx.fillEllipse(in: CGRect(x: 2.5, y: -2.5, width: 5, height: 5)); ctx.strokeEllipse(in: CGRect(x: 2.5, y: -2.5, width: 5, height: 5))
            ctx.setLineWidth(1.4)
            ctx.beginPath(); ctx.move(to: CGPoint(x: -3, y: -2)); ctx.addLine(to: CGPoint(x: -7, y: 3)); ctx.addLine(to: CGPoint(x: -5, y: -4)); ctx.strokePath()
            ctx.setLineWidth(0.8)
            for a in [CGFloat(0.5), 1.1] {
                ctx.beginPath(); ctx.move(to: CGPoint(x: 6, y: 1)); ctx.addLine(to: CGPoint(x: 6 + cos(a) * 6, y: 1 + sin(a) * 6)); ctx.strokePath()
            }
            // and a little drool.
            ctx.setFillColor(CGColor(red: 0.6, green: 0.8, blue: 1, alpha: Double(alpha * 0.9)))
            ctx.fillEllipse(in: CGRect(x: 8, y: -7 + sin(t * 6) * 0.5, width: 2.2, height: 3))
        case .bug:
            // A fly buzzing about.
            let a = t * 9
            let c = CGPoint(x: cos(a) * 3, y: sin(a * 1.3) * 2)
            ctx.setFillColor(CGColor(red: 0.85, green: 0.9, blue: 1, alpha: Double(alpha * 0.7)))
            ctx.fillEllipse(in: CGRect(x: c.x - 7, y: c.y + 1, width: 7, height: 3.6))
            ctx.fillEllipse(in: CGRect(x: c.x, y: c.y + 1, width: 7, height: 3.6))
            ctx.setFillColor(CGColor(red: 0.28, green: 0.2, blue: 0.14, alpha: Double(alpha)))
            ctx.fillEllipse(in: CGRect(x: c.x - 5, y: c.y - 2.5, width: 10, height: 5))
            ctx.fillEllipse(in: CGRect(x: c.x + 3.5, y: c.y - 2, width: 4, height: 4))
            ctx.setFillColor(CGColor(red: 0.85, green: 0.15, blue: 0.1, alpha: Double(alpha)))
            ctx.fillEllipse(in: CGRect(x: c.x + 5.2, y: c.y - 0.6, width: 1.8, height: 1.8))
        case .home:
            // Its hammock: a sagging sling with a sleeping shape in it.
            ctx.setStrokeColor(CGColor(red: 0.5, green: 0.5, blue: 0.6, alpha: Double(alpha)))
            ctx.setLineWidth(1)
            for k in 0..<3 {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: -9, y: 5))
                ctx.addQuadCurve(to: CGPoint(x: 9, y: 5), control: CGPoint(x: 0, y: -8 - CGFloat(k) * 2))
                ctx.strokePath()
            }
            ctx.setFillColor(CGColor(red: 0.85, green: 0.6, blue: 0.35, alpha: Double(alpha)))
            ctx.fillEllipse(in: CGRect(x: -4, y: -3.5, width: 8, height: 5))
        case .snow:
            // A snowflake, turning slowly.
            ctx.saveGState()
            ctx.rotate(by: t * 0.6)
            ctx.setStrokeColor(CGColor(red: 0.45, green: 0.62, blue: 0.9, alpha: Double(alpha)))
            ctx.setLineWidth(1.3)
            ctx.setLineCap(.round)
            for k in 0..<3 {
                let a = CGFloat(k) * .pi / 3
                let d = CGPoint(x: cos(a) * 6.5, y: sin(a) * 6.5)
                ctx.beginPath(); ctx.move(to: CGPoint(x: -d.x, y: -d.y)); ctx.addLine(to: d); ctx.strokePath()
                for s in [CGFloat(1), -1] {
                    let tip = CGPoint(x: d.x * 0.62 * s, y: d.y * 0.62 * s)
                    for b in [CGFloat(0.7), -0.7] {
                        let ba = a + (s > 0 ? 0 : .pi) + .pi + b
                        ctx.beginPath(); ctx.move(to: tip)
                        ctx.addLine(to: CGPoint(x: tip.x + cos(ba) * 2.2, y: tip.y + sin(ba) * 2.2)); ctx.strokePath()
                    }
                }
            }
            ctx.restoreGState()
        case .wind:
            // Gusts: three curling lines, blowing across.
            ctx.setStrokeColor(CGColor(red: 0.42, green: 0.55, blue: 0.7, alpha: Double(alpha)))
            ctx.setLineWidth(1.3)
            ctx.setLineCap(.round)
            let drift = sin(t * 5) * 1.2
            for (k, (y, len)) in [(CGFloat(4), CGFloat(13)), (0, 16), (-4, 11)].enumerated() {
                let x0: CGFloat = -8 + drift + CGFloat(k % 2) * 1.5
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x0, y: y))
                ctx.addLine(to: CGPoint(x: x0 + len - 3, y: y))
                ctx.addArc(center: CGPoint(x: x0 + len - 3, y: y + 1.6 * (k == 2 ? -1 : 1)), radius: 1.6,
                           startAngle: k == 2 ? .pi / 2 : -.pi / 2, endAngle: k == 2 ? -.pi : .pi, clockwise: k == 2)
                ctx.strokePath()
            }
        case .storm:
            // A dark cloud with a bolt out of it.
            ctx.setFillColor(CGColor(red: 0.42, green: 0.45, blue: 0.54, alpha: Double(alpha)))
            let cl = CGMutablePath()
            cl.addEllipse(in: CGRect(x: -8, y: 0, width: 9, height: 7.5))
            cl.addEllipse(in: CGRect(x: -3.5, y: 2, width: 10, height: 8.5))
            cl.addEllipse(in: CGRect(x: 1.5, y: 0, width: 7.5, height: 6.5))
            cl.addRect(CGRect(x: -7, y: 0, width: 14, height: 3.5))
            ctx.addPath(cl); ctx.fillPath()
            let flick = sin(t * 23) > -0.3
            let bolt = CGMutablePath()
            bolt.addLines(between: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: -2.4, y: -4.2), CGPoint(x: 0, y: -4.2),
                                    CGPoint(x: -1.8, y: -9), CGPoint(x: 3, y: -2.6), CGPoint(x: 0.6, y: -2.6), CGPoint(x: 2.2, y: 0.5)])
            bolt.closeSubpath()
            ctx.addPath(bolt)
            ctx.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.25, alpha: Double(alpha * (flick ? 1 : 0.55))))
            ctx.fillPath()
        case .rainbow:
            // Bands of colour in an arch.
            ctx.setLineWidth(1.6)
            ctx.setLineCap(.round)
            let bands: [(CGFloat, CGFloat, CGFloat)] = [(0.95, 0.3, 0.3), (0.98, 0.65, 0.2), (0.95, 0.88, 0.25), (0.35, 0.78, 0.4), (0.3, 0.55, 0.95), (0.6, 0.4, 0.85)]
            for (k, col) in bands.enumerated() {
                ctx.setStrokeColor(CGColor(red: col.0, green: col.1, blue: col.2, alpha: Double(alpha)))
                ctx.beginPath()
                ctx.addArc(center: CGPoint(x: 0, y: -5), radius: 9.5 - CGFloat(k) * 1.5, startAngle: 0.15, endAngle: .pi - 0.15, clockwise: false)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private static func drawNote(at c: CGPoint, size: CGFloat, alpha: CGFloat, in ctx: CGContext) {
        let col = CGColor(red: 0.98, green: 0.8, blue: 0.35, alpha: Double(alpha))
        ctx.setFillColor(col); ctx.setStrokeColor(col)
        ctx.fillEllipse(in: CGRect(x: c.x - size * 0.55, y: c.y - size * 0.35, width: size * 1.1, height: size * 0.75))
        ctx.setLineWidth(size * 0.3)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: c.x + size * 0.45, y: c.y))
        ctx.addLine(to: CGPoint(x: c.x + size * 0.45, y: c.y + size * 1.9))
        ctx.addQuadCurve(to: CGPoint(x: c.x + size * 1.35, y: c.y + size * 1.3), control: CGPoint(x: c.x + size * 1.15, y: c.y + size * 2))
        ctx.strokePath()
    }

    private static func drawZ(at c: CGPoint, size: CGFloat, alpha: CGFloat, in ctx: CGContext) {
        let s = size
        ctx.setStrokeColor(CGColor(red: 0.42, green: 0.47, blue: 0.62, alpha: Double(alpha)))
        ctx.setLineWidth(max(1.0, s * 0.32))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: c.x - s / 2, y: c.y + s / 2))
        ctx.addLine(to: CGPoint(x: c.x + s / 2, y: c.y + s / 2))
        ctx.addLine(to: CGPoint(x: c.x - s / 2, y: c.y - s / 2))
        ctx.addLine(to: CGPoint(x: c.x + s / 2, y: c.y - s / 2))
        ctx.strokePath()
    }

    private static func drawStar(at c: CGPoint, size: CGFloat, alpha: CGFloat, in ctx: CGContext) {
        drawStar(at: c, size: size, colour: CGColor(red: 1, green: 0.93, blue: 0.62, alpha: Double(alpha)), in: ctx)
    }

    private static func drawStar(at c: CGPoint, size: CGFloat, colour: CGColor, in ctx: CGContext) {
        let p = CGMutablePath()
        let s = size
        p.move(to: CGPoint(x: c.x, y: c.y + s))
        p.addQuadCurve(to: CGPoint(x: c.x + s, y: c.y), control: CGPoint(x: c.x + s * 0.22, y: c.y + s * 0.22))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - s), control: CGPoint(x: c.x + s * 0.22, y: c.y - s * 0.22))
        p.addQuadCurve(to: CGPoint(x: c.x - s, y: c.y), control: CGPoint(x: c.x - s * 0.22, y: c.y - s * 0.22))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + s), control: CGPoint(x: c.x - s * 0.22, y: c.y + s * 0.22))
        ctx.addPath(p)
        ctx.setFillColor(colour)
        ctx.fillPath()
    }

    // MARK: Menu bar icon

    static func statusItemImage(size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.translateBy(x: rect.midX, y: rect.midY)
            let s = size / 46
            ctx.scaleBy(x: s, y: s)
            AppArt.drawGlyph(in: ctx, colour: NSColor.black.cgColor)
            return true
        }
        img.isTemplate = true
        return img
    }
}
