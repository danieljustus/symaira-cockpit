import XCTest
@testable import SymCockpitCore

/// How the HUD comes off the edge it is parked against.
///
/// This is the one part of the HUD that cannot be judged from a screenshot: it
/// is a feel, and a feel is made of arithmetic. The properties below are the
/// ones that decide whether the gesture reads as peeling something off a
/// surface or as a window with a lazy drag handle — so they are asserted rather
/// than eyeballed.
final class HUDDragPhysicsTests: XCTestCase {

    private func translation(_ width: CGFloat, _ height: CGFloat) -> CGSize {
        CGSize(width: width, height: height)
    }

    // MARK: - The rubber band

    func testRubberBandStartsAtZeroAndRisesMonotonically() {
        XCTAssertEqual(HUDDragPhysics.rubberBand(0), 0)

        var previous: CGFloat = 0
        for distance in stride(from: CGFloat(1), through: 400, by: 7) {
            let value = HUDDragPhysics.rubberBand(distance)
            XCTAssertGreaterThan(value, previous, "band went backwards at \(distance)")
            previous = value
        }
    }

    /// The whole reason for a band rather than a constant fraction: it resists
    /// harder the further it is pulled, and it never lets go entirely.
    ///
    /// The asymptote is the limit itself, so an attached HUD can never be more
    /// than ``HUDDragPhysics/detachDistance`` from its dock however hard it is
    /// pulled — and in practice never gets close, because it detaches first.
    func testRubberBandIsBoundedNoMatterHowHardItIsPulled() {
        XCTAssertLessThan(HUDDragPhysics.rubberBand(10_000), HUDDragPhysics.detachDistance)
        XCTAssertLessThan(
            HUDDragPhysics.rubberBand(HUDDragPhysics.detachDistance),
            HUDDragPhysics.detachDistance / 2,
            "the band barely resisted at the point it lets go"
        )
    }

    func testRubberBandAlwaysLagsThePointer() {
        for distance in stride(from: CGFloat(1), through: 200, by: 3) {
            XCTAssertLessThan(
                HUDDragPhysics.rubberBand(distance),
                distance,
                "the HUD outran the pointer at \(distance)"
            )
        }
    }

    // MARK: - Attached

    func testAtRestTheHUDHasNotMovedAndIsNotDeformed() {
        let state = HUDDragPhysics.resolve(translation: .zero, dock: .notch)
        XCTAssertEqual(state.offset, .zero)
        XCTAssertEqual(state.liquid, .resting)
        XCTAssertEqual(state.contact, .zero)
        XCTAssertFalse(state.isDetached)
        // The gesture exists even at zero translation; the view needs to know
        // that so it tracks rather than springs.
        XCTAssertTrue(state.isActive)
    }

    func testASmallPullMovesTheHUDLessThanThePointer() {
        let state = HUDDragPhysics.resolve(translation: translation(0, 20), dock: .notch)
        XCTAssertFalse(state.isDetached)
        XCTAssertGreaterThan(state.offset.height, 0)
        XCTAssertLessThan(state.offset.height, 20)
    }

    /// Pulling the notch HUD down does not scale it (#375): it stays attached
    /// to the bezel and its silhouette necks instead.
    func testPullingTheNotchDownNecksItInsteadOfScalingIt() {
        let state = HUDDragPhysics.resolve(
            translation: translation(0, HUDDragPhysics.detachDistance - 1),
            dock: .notch
        )
        XCTAssertLessThan(state.liquid.neckWidth, 0.4)
        XCTAssertFalse(state.liquid.isPinchedOff)
        XCTAssertFalse(state.isDetached)
    }

    /// An edge dock drips inward the way the notch drips down (#375): the
    /// same stages, with the contact on the screen edge it is parked against.
    func testPullingAnEdgeDockInwardTurnsItIntoADrop() {
        for (dock, pull) in [(HUDDock.right(.center), translation(-30, 0)), (.left(.center), translation(30, 0))] {
            let state = HUDDragPhysics.resolve(translation: pull, dock: dock)
            XCTAssertFalse(state.isDetached)
            XCTAssertLessThan(state.liquid.neckWidth, 0.7, "\(dock.storageKey): no neck")
            // The contact stays on the screen edge: the offset, negated.
            XCTAssertEqual(state.contact.width, -state.offset.width, accuracy: 0.001)
            XCTAssertEqual(state.contact.height, 0, accuracy: 0.001)
            XCTAssertGreaterThan(state.offset.width * dock.inward.width, 0, "moved away from the edge")
        }
    }

    // MARK: - Detaching

    func testItDetachesOnceThePointerPassesTheThreshold() {
        let attached = HUDDragPhysics.resolve(
            translation: translation(0, HUDDragPhysics.detachDistance - 0.5),
            dock: .notch
        )
        let detached = HUDDragPhysics.resolve(
            translation: translation(0, HUDDragPhysics.detachDistance + 0.5),
            dock: .notch
        )
        XCTAssertFalse(attached.isDetached)
        XCTAssertTrue(detached.isDetached)
    }

    /// The property the whole design hangs on: at the moment it lets go, the
    /// HUD must not jump. Both branches have to agree at the threshold, or the
    /// shape teleports forward by everything the resistance had swallowed.
    func testTheHUDDoesNotJumpAtTheMomentItLetsGo() {
        let epsilon: CGFloat = 0.0001
        let before = HUDDragPhysics.resolve(
            translation: translation(0, HUDDragPhysics.detachDistance - epsilon),
            dock: .notch
        )
        let after = HUDDragPhysics.resolve(
            translation: translation(0, HUDDragPhysics.detachDistance + epsilon),
            dock: .notch
        )
        XCTAssertEqual(before.offset.height, after.offset.height, accuracy: 0.01)
    }

    func testOnceDetachedItTracksThePointerOneToOne() {
        let near = HUDDragPhysics.resolve(translation: translation(0, 200), dock: .notch)
        let far = HUDDragPhysics.resolve(translation: translation(0, 300), dock: .notch)
        XCTAssertEqual(far.offset.height - near.offset.height, 100, accuracy: 0.001)
    }

    /// Free of the bezel the drop has nothing to hold on to.
    func testADetachedHUDIsAFreeDrop() {
        let state = HUDDragPhysics.resolve(translation: translation(120, 90), dock: .notch)
        XCTAssertTrue(state.isDetached)
        XCTAssertEqual(state.liquid, .pinchedOff)
    }

    /// Whatever direction it is pulled, the HUD ends up on the line between
    /// the dock and the pointer — never off to one side of it.
    func testTheHUDMovesAlongThePullNoMatterTheDirection() {
        for angle in stride(from: 0.0, to: 2 * Double.pi, by: 0.3) {
            for distance in [CGFloat(12), 37, 39, 240] {
                let pull = translation(distance * CGFloat(cos(angle)), distance * CGFloat(sin(angle)))
                let state = HUDDragPhysics.resolve(translation: pull, dock: .notch)
                // Cross product of pull and offset is zero when they are
                // parallel, and both point the same way.
                let cross = pull.width * state.offset.height - pull.height * state.offset.width
                XCTAssertEqual(cross, 0, accuracy: 0.01, "offset left the pull's axis")
                let dot = pull.width * state.offset.width + pull.height * state.offset.height
                XCTAssertGreaterThan(dot, 0, "the HUD moved against the pull")
            }
        }
    }

    // MARK: - Which way is away from each dock's edge

    func testEachDockPullsAwayFromItsOwnEdge() {
        XCTAssertEqual(HUDDock.notch.inward, translation(0, 1))
        for dock in HUDDock.edgeCases {
            XCTAssertEqual(dock.inward, translation(dock.isRightEdge ? -1 : 1, 0), dock.storageKey)
        }
    }

    // MARK: - The drop leaving the bezel (#375)

    private func liquid(_ progress: CGFloat) -> HUDLiquidState {
        HUDDragPhysics.resolve(
            translation: translation(0, progress * HUDDragPhysics.detachDistance),
            dock: .notch
        ).liquid
    }

    /// The stages run in the reference's order as the pull grows.
    func testTheStagesFollowTheReferenceInOrder() {
        let stages = stride(from: CGFloat(0), through: 1.2, by: 0.01).map(HUDLiquidState.stage(progress:))
        XCTAssertEqual(stages, stages.sorted(), "a stage came back after a later one")
        XCTAssertEqual(
            Set(stages),
            [.resting, .lens, .halfDome, .capsule, .pear, .pinchedOff]
        )
    }

    /// Small pull: attached over the full width, no translation of a rigid
    /// shape; the neck narrows only late, to about a fifth before pinch-off.
    func testTheAttachmentStaysFullWidthAndNarrowsOnlyLate() {
        XCTAssertEqual(liquid(0), .resting)
        XCTAssertEqual(liquid(0.2).neckWidth, 1, accuracy: 0.001, "lens: full-width contact")
        XCTAssertEqual(liquid(0.4).neckWidth, 1, accuracy: 0.001, "half dome: still full width")
        XCTAssertLessThan(liquid(0.62).neckWidth, 1, "capsule: the neck starts")
        XCTAssertEqual(liquid(0.82).neckWidth, 0.4, accuracy: 0.001, "pear: about 40 %")
        XCTAssertEqual(liquid(0.999).neckWidth, HUDLiquidState.pinchNeck, accuracy: 0.01, "pear: about 20 %")
        XCTAssertTrue(liquid(1).isPinchedOff)
        XCTAssertFalse(liquid(0.999).isPinchedOff)
    }

    /// Every parameter moves one way only while attached: narrower, less flare,
    /// further down the side, rounder at the bottom.
    func testTheSilhouetteChangesMonotonicallyWhileAttached() {
        var previous = liquid(0)
        for progress in stride(from: CGFloat(0.005), to: 1, by: 0.005) {
            let state = liquid(progress)
            XCTAssertLessThanOrEqual(state.neckWidth, previous.neckWidth + 1e-9)
            XCTAssertLessThanOrEqual(state.flare, previous.flare + 1e-9)
            XCTAssertGreaterThanOrEqual(state.shoulder, previous.shoulder - 1e-9)
            XCTAssertGreaterThanOrEqual(state.bottomRounding, previous.bottomRounding - 1e-9)
            previous = state
        }
    }

    /// No jumps while attached: a quarter point of pointer travel never moves
    /// any parameter by more than a few percent, and the offset stays
    /// continuous across the detach threshold.
    func testTheSilhouetteAndOffsetAreContinuousUpToThePinch() {
        let step: CGFloat = 0.25 / HUDDragPhysics.detachDistance
        var previous = liquid(0)
        for progress in stride(from: step, to: 1, by: step) {
            let state = liquid(progress)
            for (a, b) in [(state.neckWidth, previous.neckWidth), (state.flare, previous.flare),
                           (state.shoulder, previous.shoulder), (state.bottomRounding, previous.bottomRounding)] {
                XCTAssertLessThan(abs(a - b), 0.05, "jump at progress \(progress)")
            }
            previous = state
        }
        let before = HUDDragPhysics.resolve(translation: translation(0, HUDDragPhysics.detachDistance - 0.001), dock: .notch)
        let after = HUDDragPhysics.resolve(translation: translation(0, HUDDragPhysics.detachDistance), dock: .notch)
        XCTAssertEqual(before.offset.height, after.offset.height, accuracy: 0.01)
        XCTAssertTrue(after.isDetached)
        XCTAssertEqual(after.liquid, .pinchedOff)
    }

    // MARK: - Coming out from behind the camera housing (#375)

    /// A collapsed notch HUD: menu bar 32 pt deep, cutout 185 of 281 pt.
    private let notch = HUDHousing(depth: 32, widthFraction: 185.0 / 281.0)

    private func notchState(_ progress: CGFloat) -> HUDDragState {
        HUDDragPhysics.resolve(
            translation: translation(0, progress * HUDDragPhysics.detachDistance(for: notch)),
            dock: .notch, housing: notch
        )
    }

    /// Before it pinches off the HUD has come out past the housing by the
    /// neck's length: neck, pear and pinch are below the camera, not behind it.
    func testTheNotchHUDComesOutBelowTheHousingBeforeItPinches() {
        let lastAttached = notchState(0.999)
        XCTAssertFalse(lastAttached.isDetached)
        XCTAssertGreaterThan(lastAttached.offset.height, notch.depth + HUDDragPhysics.neckTravel(for: notch) - 0.1)
        XCTAssertGreaterThan(HUDDragPhysics.neckTravel(for: notch), HUDDragPhysics.neckTravel,
                             "the flat notch HUD gets a longer neck than a bare edge (#463)")
        XCTAssertEqual(HUDDragPhysics.neckTravel(for: .none), HUDDragPhysics.neckTravel)
        XCTAssertEqual(lastAttached.contact.height + lastAttached.offset.height, notch.depth, accuracy: 0.01,
                       "the neck holds on to the housing's bottom edge")
        XCTAssertTrue(notchState(1).isDetached)
    }

    /// Wider than the housing, the contact holds on to the screen edge beside
    /// it; only once it has narrowed to the housing does it slide down, and it
    /// never runs ahead of the body.
    func testTheContactSlidesDownTheHousingOnlyOnceItIsNarrowEnough() {
        var previousDepth: CGFloat = 0
        for progress in stride(from: CGFloat(0.005), to: 1, by: 0.005) {
            let state = notchState(progress)
            let depth = state.contact.height + state.offset.height
            if state.liquid.neckWidth > notch.widthFraction + 0.001 {
                XCTAssertEqual(depth, 0, accuracy: 0.001, "left the screen edge too early at \(progress)")
            }
            XCTAssertGreaterThanOrEqual(depth, previousDepth - 1e-9, "contact went back up at \(progress)")
            XCTAssertLessThanOrEqual(depth, state.offset.height + 1e-9, "contact below the body at \(progress)")
            XCTAssertLessThan(depth - previousDepth, 2, "contact jumped at \(progress)")
            previousDepth = depth
        }
    }

    /// Behind a housing the band is softer but still never outruns the
    /// pointer, the travel stays continuous across the pinch, and a bare edge
    /// keeps exactly the old band.
    func testTheHousingBandLagsThePointerAndMeetsTheFreeDrop() {
        XCTAssertEqual(HUDDragPhysics.resistance(for: .none), HUDDragPhysics.resistance, accuracy: 1e-9)
        XCTAssertEqual(HUDDragPhysics.detachDistance(for: .none), HUDDragPhysics.detachDistance)
        for depth in [CGFloat(24), 32, 38, 60] {
            XCTAssertLessThan(HUDDragPhysics.resistance(for: HUDHousing(depth: depth, widthFraction: 0.6)), 1)
        }
        let limit = HUDDragPhysics.detachDistance(for: notch)
        let before = HUDDragPhysics.resolve(translation: translation(0, limit - 0.001), dock: .notch, housing: notch)
        let after = HUDDragPhysics.resolve(translation: translation(0, limit), dock: .notch, housing: notch)
        XCTAssertEqual(before.offset.height, after.offset.height, accuracy: 0.01)
        XCTAssertFalse(HUDDragPhysics.release(translation: translation(0, 60), predictedEndTranslation: translation(0, 62),
                                              housing: notch).detaches, "a bare edge would have let go here")
    }

    // MARK: - Release uses the pointer's velocity

    func testASlowReleaseShortOfTheThresholdSettlesBackIntoTheDock() {
        let release = HUDDragPhysics.release(translation: translation(0, 20), predictedEndTranslation: translation(0, 22))
        XCTAssertEqual(release, HUDDragRelease(detaches: false, dropTranslation: .zero))
    }

    func testAFastFlickDetachesBeforeTheThresholdAndLandsWhereItWasHeading() {
        let release = HUDDragPhysics.release(translation: translation(0, 20), predictedEndTranslation: translation(-300, 400))
        XCTAssertTrue(release.detaches)
        XCTAssertEqual(release.dropTranslation, translation(-300, 400))
    }

    func testADetachedReleaseLandsAtThePointerWhenItIsNotMovingOn() {
        let release = HUDDragPhysics.release(translation: translation(0, 120), predictedEndTranslation: translation(0, 121))
        XCTAssertEqual(release.dropTranslation, translation(0, 121))
        let stopped = HUDDragPhysics.release(translation: translation(0, 120), predictedEndTranslation: translation(0, 60))
        XCTAssertTrue(stopped.detaches)
        XCTAssertEqual(stopped.dropTranslation, translation(0, 120), "momentum never pulls the drop back")
    }
}
