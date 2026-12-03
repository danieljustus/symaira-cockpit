import CoreGraphics
import Foundation

/// What a drag is currently doing to the HUD's shape and position.
///
/// Returned by ``HUDDragPhysics/resolve(translation:dock:housing:)`` and
/// applied by the view as an offset and a silhouette. Keeping it a value type
/// with no AppKit in it is what lets the interesting half of the gesture — the
/// part where the HUD is resisting — be checked in tests rather than by eye.
public struct HUDDragState: Equatable, Sendable {
    /// Where the HUD has actually moved to, which is **not** the pointer's
    /// translation while the HUD is still attached.
    public var offset: CGSize
    /// Whether the HUD has come off the edge and now follows the pointer
    /// one-to-one.
    public var isDetached: Bool
    /// Whether a drag is in progress at all. The view reads this to choose
    /// between following the pointer and springing home.
    public var isActive: Bool
    /// The silhouette while the HUD is pulled off its edge (#375).
    public var liquid: HUDLiquidState
    /// Where the neck holds on, relative to the centre of the HUD's anchored
    /// side *where it is now*, in stage coordinates (y down). On a bare screen
    /// edge that is the edge itself; under the notch it slides down the
    /// housing to its bottom edge, so the neck is drawn where it can be seen.
    public var contact: CGSize

    public init(
        offset: CGSize = .zero,
        isDetached: Bool = false,
        isActive: Bool = false,
        liquid: HUDLiquidState = .resting,
        contact: CGSize = .zero
    ) {
        self.offset = offset
        self.isDetached = isDetached
        self.isActive = isActive
        self.liquid = liquid
        self.contact = contact
    }

    /// The HUD sitting in its dock, untouched.
    public static let resting = HUDDragState()
}

/// The hardware a docked HUD has to come out from behind.
///
/// The notch HUD sits around the camera housing, which is as black as the HUD
/// and has no pixels. A drop that leaves the screen edge *inside* the housing
/// is invisible: its neck, pear and pinch all happen behind the camera. So the
/// HUD is pulled out past the housing first, and the neck holds on to the
/// housing's bottom edge, where the eye can follow it.
public struct HUDHousing: Equatable, Sendable {
    /// How far the housing reaches into the screen from the anchored edge.
    public var depth: CGFloat
    /// Its extent along the edge, as a fraction of the HUD body's.
    public var widthFraction: CGFloat

    public init(depth: CGFloat, widthFraction: CGFloat) {
        self.depth = max(0, depth)
        self.widthFraction = max(0, widthFraction)
    }

    /// A bare screen edge: the edge docks.
    public static let none = HUDHousing(depth: 0, widthFraction: 0)
}

/// How the HUD comes off the edge it is parked against.
///
/// A HUD that starts following the pointer on the first pixel of movement is a
/// window with a drag handle. This one is stuck to the machine: up to the
/// detach distance it *resists* — it moves a fraction of the distance the
/// pointer has, while its silhouette runs through the stages of a drop leaving
/// an edge (``HUDLiquidState``). Past that distance it pinches off and from
/// there tracks the pointer exactly.
///
/// The two halves have to meet without a jump, which is the one constraint that
/// decides the arithmetic: at the moment of release the resisted distance is
/// carried forward as a constant lag, so the HUD is behind the pointer by
/// exactly the amount the resistance ate and never teleports to catch up.
///
/// All of it is pure. The gesture is the one part of this feature that cannot
/// be judged from a screenshot, so it is the part that gets tests.
public enum HUDDragPhysics {
    /// How far the pointer travels before the HUD lets go of a bare edge.
    ///
    /// Long enough that a twitch on a trackpad does not unmoor the HUD, short
    /// enough that a deliberate pull is not a wrestling match. A housing adds
    /// to it: see ``detachDistance(for:)``.
    public static let detachDistance: CGFloat = 38

    /// How much of the pointer's travel the HUD gives up on a bare edge.
    ///
    /// Feeds the rubber band below rather than being a plain multiplier: a flat
    /// fraction resists evenly, which reads as a heavy object, while the band
    /// resists *more* the further it is pulled, which reads as a stuck one.
    public static let resistance: CGFloat = 0.55

    /// The classic rubber band: linear at the start, asymptotic at the limit.
    ///
    /// `f(0) = 0`, `f'(0) = resistance`, and `f(d)` never reaches
    /// `resistance × limit` however hard the band is pulled. That last property
    /// is the one that matters — it means no amount of overshoot can drag the
    /// attached HUD an unbounded distance from its dock.
    public static func rubberBand(
        _ distance: CGFloat,
        limit: CGFloat = detachDistance,
        resistance: CGFloat = resistance
    ) -> CGFloat {
        guard distance > 0, limit > 0, resistance > 0 else { return 0 }
        return (distance * resistance * limit) / (limit + resistance * distance)
    }

    /// The lag the HUD keeps once it has detached from a bare edge.
    public static var detachLag: CGFloat {
        detachDistance - rubberBand(detachDistance)
    }

    /// How far the HUD itself has moved from a bare edge when it pinches off:
    /// the length of the visible neck.
    public static var neckTravel: CGFloat { rubberBand(detachDistance) }

    /// The neck's length under a housing (#463).
    ///
    /// The notch HUD is very wide and flat (about 281 × 32 pt), so a neck as
    /// short as a bare edge's spreads the whole narrowing over a few points of
    /// height and reads as a flat cone. Half the housing's depth on top gives
    /// the neck the height to flare into the body like a stem. A bare edge
    /// keeps ``neckTravel``.
    public static func neckTravel(for housing: HUDHousing) -> CGFloat {
        neckTravel + housing.depth / 2
    }

    /// The pointer distance at which the HUD lets go.
    ///
    /// Behind a housing the HUD has to travel the housing's depth *plus* a
    /// longer neck before anything pinches; the pointer gets twice that extra
    /// travel on top of the bare distance, which keeps the band softer than
    /// one-to-one.
    public static func detachDistance(for housing: HUDHousing) -> CGFloat {
        detachDistance + 2 * (attachedTravel(for: housing) - neckTravel)
    }

    /// The HUD's own travel at the pinch: past the housing, then the neck.
    public static func attachedTravel(for housing: HUDHousing) -> CGFloat {
        housing.depth + neckTravel(for: housing)
    }

    /// The lag kept after detaching. At the threshold both branches of
    /// ``resolve(translation:dock:housing:)`` return the same travel.
    public static func detachLag(for housing: HUDHousing) -> CGFloat {
        detachDistance(for: housing) - attachedTravel(for: housing)
    }

    /// The band's resistance that lands exactly on ``attachedTravel(for:)`` at
    /// the detach distance. Equals ``resistance`` on a bare edge and stays
    /// below 1 for any housing, so the HUD never outruns the pointer.
    public static func resistance(for housing: HUDHousing) -> CGFloat {
        attachedTravel(for: housing) / detachLag(for: housing)
    }

    /// Turn a gesture translation into the HUD's offset and silhouette.
    ///
    /// - Parameters:
    ///   - translation: the drag's translation, in points.
    ///   - dock: where the HUD is parked, which decides which way is *away*
    ///     from the edge it holds on to.
    ///   - housing: hardware the HUD has to come out from behind; the camera
    ///     housing for the notch dock, ``HUDHousing/none`` for an edge.
    public static func resolve(translation: CGSize, dock: HUDDock, housing: HUDHousing = .none) -> HUDDragState {
        let distance = hypot(translation.width, translation.height)
        guard distance > 0 else {
            return HUDDragState(isActive: true)
        }

        let unitX = translation.width / distance
        let unitY = translation.height / distance
        let limit = detachDistance(for: housing)

        let detached = distance >= limit
        let travel = detached
            ? distance - detachLag(for: housing)
            : rubberBand(distance, limit: limit, resistance: resistance(for: housing))

        let offset = CGSize(width: unitX * travel, height: unitY * travel)

        // Free of the edge the drop has nothing to hold on to; the view's
        // timed rounding takes the pinch's point out of it.
        guard !detached else {
            return HUDDragState(
                offset: offset, isDetached: true, isActive: true,
                liquid: .pinchedOff, contact: CGSize(width: -offset.width, height: -offset.height)
            )
        }

        let progress = distance / limit
        let inward = dock.inward
        // The contact slides down the housing only as far as the body has
        // actually come away from the edge: a sideways pull leaves it at the top.
        let away = max(0, offset.width * inward.width + offset.height * inward.height)
        let depth = min(away, housing.depth * HUDLiquidState.contactDepth(progress: progress, housingWidth: housing.widthFraction))
        return HUDDragState(
            offset: offset, isActive: true,
            liquid: HUDLiquidState.attached(progress: progress),
            contact: CGSize(
                width: inward.width * depth - offset.width,
                height: inward.height * depth - offset.height
            )
        )
    }
}

// MARK: - Release

/// What letting go of the HUD does, judged from the pointer's momentum.
public struct HUDDragRelease: Equatable, Sendable {
    /// Whether the HUD leaves its dock. False springs it straight home.
    public var detaches: Bool
    /// Where the drop lands, relative to where the drag started: the projected
    /// end of a flick, not the last pointer sample. Zero when snapping back.
    public var dropTranslation: CGSize

    public init(detaches: Bool, dropTranslation: CGSize) {
        self.detaches = detaches
        self.dropTranslation = dropTranslation
    }
}

public extension HUDDragPhysics {
    /// Decide the release from the pointer's velocity as well as its position.
    ///
    /// `predictedEndTranslation` is where the gesture would come to rest with
    /// its current momentum (SwiftUI's `DragGesture.Value`). A fast flick that
    /// has not yet reached the detach distance still carries the HUD off, toward
    /// where the flick was heading; a slow release short of it settles back
    /// into the dock, running the drop's stages in reverse.
    static func release(
        translation: CGSize,
        predictedEndTranslation: CGSize,
        housing: HUDHousing = .none
    ) -> HUDDragRelease {
        let limit = detachDistance(for: housing)
        let reached = hypot(translation.width, translation.height) >= limit
        let projected = hypot(predictedEndTranslation.width, predictedEndTranslation.height)
        guard reached || projected >= limit else {
            return HUDDragRelease(detaches: false, dropTranslation: .zero)
        }
        // Momentum only ever carries the drop further along, never back.
        let drop = projected > hypot(translation.width, translation.height)
            ? predictedEndTranslation : translation
        return HUDDragRelease(detaches: true, dropTranslation: drop)
    }
}

public extension HUDDock {
    /// The unit direction *away* from the edge this dock holds on to, in stage
    /// coordinates (y down): down from the top edge, inward from a side.
    var inward: CGSize {
        switch self {
        case .notch: CGSize(width: 0, height: 1)
        case .left: CGSize(width: 1, height: 0)
        case .right: CGSize(width: -1, height: 0)
        }
    }
}
