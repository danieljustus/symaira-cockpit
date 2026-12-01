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

    func testAtRestTheHUDHasNotMovedAndIsNotStretched() {
        let state = HUDDragPhysics.resolve(translation: .zero, dock: .notch)
        XCTAssertEqual(state.offset, .zero)
        XCTAssertEqual(state.stretch, CGSize(width: 1, height: 1))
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
        XCTAssertEqual(state.stretch, CGSize(width: 1, height: 1))
        XCTAssertLessThan(state.liquid.neckWidth, 0.4)
        XCTAssertFalse(state.liquid.isPinchedOff)
        XCTAssertFalse(state.isDetached)
    }

    /// An edge dock is anchored on a side, so the axes swap: pulling it inward
    /// is what stretches it.
    func testPullingAnEdgeDockInwardStretchesItHorizontally() {
        let state = HUDDragPhysics.resolve(
            translation: translation(-(HUDDragPhysics.detachDistance - 1), 0),
            dock: .right(.center)
        )
        XCTAssertGreaterThan(state.stretch.width, 1)
        XCTAssertLessThan(state.stretch.height, 1)
    }

    func testStretchNeverExceedsTheDeclaredMaximum() {
        for distance in stride(from: CGFloat(0), through: HUDDragPhysics.detachDistance, by: 0.5) {
            let state = HUDDragPhysics.resolve(translation: translation(-distance, 0), dock: .right(.center))
            XCTAssertLessThanOrEqual(
                state.stretch.width,
                1 + HUDDragPhysics.maxStretch + 0.0001
            )
            XCTAssertGreaterThan(state.stretch.height, 0, "the HUD collapsed to nothing")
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

    /// Free of the bezel there is nothing left to stretch against, so the
    /// tension is gone and the view's spring takes the shape back to square.
    func testADetachedHUDCarriesNoTension() {
        let state = HUDDragPhysics.resolve(translation: translation(120, 90), dock: .notch)
        XCTAssertTrue(state.isDetached)
        XCTAssertEqual(state.stretch, CGSize(width: 1, height: 1))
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

    // MARK: - Which way each dock stretches

    func testOnlyTheNotchIsAnchoredAlongItsHorizontalEdge() {
        XCTAssertTrue(HUDDock.notch.stretchesVertically)
        for dock in HUDDock.edgeCases {
            XCTAssertFalse(dock.stretchesVertically, "\(dock.storageKey) stretched the wrong way")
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

    /// The edge docks keep their plain stretch; the drop is the notch's.
    func testTheEdgeDocksKeepTheirShape() {
        let state = HUDDragPhysics.resolve(translation: translation(-20, 0), dock: .left(.center))
        XCTAssertEqual(state.liquid, .resting)
        let detached = HUDDragPhysics.resolve(translation: translation(80, 0), dock: .left(.center))
        XCTAssertEqual(detached.liquid, .resting)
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
