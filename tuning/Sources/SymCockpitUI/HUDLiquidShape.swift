import SwiftUI
import SymCockpitCore

/// The HUD's silhouette while it is pulled off its edge (#375).
///
/// Draws ``HUDLiquidState``: the body (the HUD's own frame) hangs from a
/// contact with the bezel, and the curve between them runs from the resting
/// concave flare, through a full-width lens and a capsule with a forming neck,
/// to a pear whose neck pinches off. Once free, the body is a capsule whose top
/// comes to a point at the pinch and rounds out (``point`` from 1 to 0).
///
/// Built top-anchored and turned onto the dock's side like ``HUDBezelShape``,
/// so the edge docks drip inward exactly as the notch drips down.
///
/// At ``HUDLiquidState/resting`` the path is the same as ``HUDBezelShape``'s (its quadratic corners are drawn as the equivalent cubics),
/// so picking the HUD up and letting it settle never jumps.
///
/// The contact lies *outside* the shape's rect once the body is pulled away:
/// ``pull`` is where the contact sits relative to the centre of the body's
/// anchored side, in stage coordinates (``HUDDragState/contact``).
/// Fill it rather than clipping a view to it, or the neck is cut off.
struct HUDLiquidShape: Shape {
    /// Hand the shape the body's frame grown by `flareRadius` on both sides,
    /// like ``HUDBezelShape``: the resting flare lives outside the content.
    var anchor: HUDBezelShape.Anchor = .top
    var liquid: HUDLiquidState
    /// Contact relative to the centre of the body's anchored side, in stage
    /// coordinates.
    var pull: CGSize
    /// 1 right at the pinch-off, 0 once the free shape has rounded out.
    var point: CGFloat
    var flareRadius: CGFloat = HUDBezel.cornerRadius
    var innerRadius: CGFloat = HUDBezel.cornerRadius

    var animatableData: AnimatablePair<
        AnimatablePair<CGFloat, CGFloat>,
        AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>>
    > {
        get {
            AnimatablePair(
                AnimatablePair(liquid.neckWidth, liquid.flare),
                AnimatablePair(
                    AnimatablePair(liquid.shoulder, liquid.bottomRounding),
                    AnimatablePair(AnimatablePair(pull.width, pull.height), point)
                )
            )
        }
        set {
            liquid.neckWidth = newValue.first.first
            liquid.flare = newValue.first.second
            liquid.shoulder = newValue.second.first.first
            liquid.bottomRounding = newValue.second.first.second
            pull = CGSize(width: newValue.second.second.first.first, height: newValue.second.second.first.second)
            point = newValue.second.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        HUDBezelShape.oriented(anchor, in: rect) { local in
            topAnchoredPath(in: local, pull: HUDBezelShape.local(pull, for: anchor))
        }
    }

    private func topAnchoredPath(in rect: CGRect, pull: CGSize) -> Path {
        let f = max(0, min(flareRadius, rect.width / 4))
        let body = rect.insetBy(dx: f, dy: 0)
        guard body.width > 0, body.height > 0 else { return Path() }
        let height = body.height
        let capsule = min(height / 2, body.width / 2)
        let rb = innerRadius + (capsule - innerRadius) * clamp(liquid.bottomRounding)
        return liquid.isPinchedOff
            ? freeBody(body, bottomRadius: rb, topRadius: capsule)
            : attachedBody(body, flare: f, bottomRadius: rb, pull: pull)
    }

    /// Body plus neck up to the bezel contact.
    private func attachedBody(_ body: CGRect, flare f: CGFloat, bottomRadius rb: CGFloat, pull: CGSize) -> Path {
        let height = body.height
        let cx = body.midX + pull.width
        let contactY = body.minY + min(0, pull.height)
        // Half the contact: the neck's share of the body plus what is left of
        // the flare, which is what makes the resting contact body + 2 flares.
        let contactHalf = clamp(liquid.neckWidth) * body.width / 2 + clamp(liquid.flare) * f
        // Where the curve meets the straight side.
        let joinY = body.minY + min(
            max(clamp(liquid.flare) * f, clamp(liquid.shoulder) * height / 2),
            max(0, height - rb)
        )

        var path = Path()
        let leftA = CGPoint(x: cx - contactHalf, y: contactY)
        let rightA = CGPoint(x: cx + contactHalf, y: contactY)
        path.move(to: leftA)
        path.addLine(to: rightA)
        addNeck(to: &path, from: rightA, to: CGPoint(x: body.maxX, y: joinY), side: 1)
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - rb))
        path.addQuadCurve(to: CGPoint(x: body.maxX - rb, y: body.maxY), control: CGPoint(x: body.maxX, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX + rb, y: body.maxY))
        path.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - rb), control: CGPoint(x: body.minX, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX, y: joinY))
        addNeck(to: &path, from: CGPoint(x: body.minX, y: joinY), to: leftA, side: -1, reversed: true)
        path.closeSubpath()
        return path
    }

    /// One side's curve between the bezel contact `a` and the body side `b`.
    ///
    /// Where the contact is wider than the body the curve leaves the bezel
    /// horizontally, inward: the concave flare (exactly the resting quadratic
    /// as a cubic). Where it is narrower it leaves vertically, downward, and
    /// swings out to the side: a neck. The start direction blends between the
    /// two across one flare radius, so there is no seam between the regimes.
    private func addNeck(to path: inout Path, from start: CGPoint, to end: CGPoint, side: CGFloat, reversed: Bool = false) {
        let a = reversed ? end : start
        let b = reversed ? start : end
        let overhang = (a.x - b.x) * side
        let flareMode = smoothstep(clamp((overhang / max(flareRadius, 1) + 1) / 2))
        let drop = max(0, b.y - a.y)
        let flareLength = (2.0 / 3.0) * abs(a.x - b.x)
        let neckLength = 0.5 * drop
        let c1 = CGPoint(
            x: a.x - side * flareMode * flareLength,
            y: a.y + (1 - flareMode) * neckLength
        )
        let c2 = CGPoint(x: b.x, y: b.y - (flareMode * (2.0 / 3.0) * drop + (1 - flareMode) * neckLength))
        if reversed {
            path.addCurve(to: a, control1: c2, control2: c1)
        } else {
            path.addCurve(to: b, control1: c1, control2: c2)
        }
    }

    /// The free drop: a capsule whose top comes to a point at the pinch.
    private func freeBody(_ body: CGRect, bottomRadius rb: CGFloat, topRadius rt: CGFloat) -> Path {
        let peak = clamp(point) * body.height * 0.5
        var path = Path()
        path.move(to: CGPoint(x: body.midX, y: body.minY - peak))
        path.addQuadCurve(
            to: CGPoint(x: body.maxX - rt, y: body.minY),
            control: CGPoint(x: body.midX + (body.width / 2 - rt) * 0.5, y: body.minY - peak * 0.15)
        )
        path.addQuadCurve(to: CGPoint(x: body.maxX, y: body.minY + rt), control: CGPoint(x: body.maxX, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - rb))
        path.addQuadCurve(to: CGPoint(x: body.maxX - rb, y: body.maxY), control: CGPoint(x: body.maxX, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX + rb, y: body.maxY))
        path.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - rb), control: CGPoint(x: body.minX, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + rt))
        path.addQuadCurve(to: CGPoint(x: body.minX + rt, y: body.minY), control: CGPoint(x: body.minX, y: body.minY))
        path.addQuadCurve(
            to: CGPoint(x: body.midX, y: body.minY - peak),
            control: CGPoint(x: body.midX - (body.width / 2 - rt) * 0.5, y: body.minY - peak * 0.15)
        )
        path.closeSubpath()
        return path
    }

    private func clamp(_ x: CGFloat) -> CGFloat { min(1, max(0, x)) }
    private func smoothstep(_ x: CGFloat) -> CGFloat { x * x * (3 - 2 * x) }
}
