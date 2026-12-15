import AppKit
import SwiftUI
import SymCockpitCore
import XCTest
@testable import SymCockpitUI

/// Dragging a HUD that is docked at a screen side (#465).
///
/// The SwiftUI gesture itself cannot be driven headlessly, so these tests
/// exercise the rules and the controller path the gesture calls into: what the
/// HUD draws when a drag starts, and where the drop lands. The owner's
/// real-display drag remains the end-to-end acceptance.
final class HUDDockDragTests: XCTestCase {
    @MainActor
    private func makeController(
        dock: HUDDock,
        detail: @escaping (Bool) -> Void = { _ in }
    ) throws -> (HUDDockController, HUDDockPreferences, NSHostingView<HUDDockView>) {
        _ = NSApplication.shared
        guard let screen = HUDDockController.hostScreen() else {
            throw XCTSkip("Needs a window server")
        }
        let metrics = HUDDockController.screenMetrics(screen)
        guard HUDDockLayout.supports(dock, on: metrics) else {
            throw XCTSkip("The host display cannot show \(dock.storageKey)")
        }
        let preferences = HUDDockPreferences(defaults: nil)
        preferences.dock = dock
        let controller = HUDDockController(
            dockPreferences: preferences,
            itemPreferences: HUDItemPreferences(defaults: nil),
            resolveItems: { _ in [] },
            onDetailVisibility: detail
        )
        controller.setEnabled(true)
        let host = try XCTUnwrap(controller.panelAnchor()?.view as? NSHostingView<HUDDockView>)
        return (controller, preferences, host)
    }

    @MainActor
    private func center(of dock: HUDDock, presentation: HUDPresentation = .collapsed) throws -> CGPoint {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(HUDDockController.hostScreen())
        let metrics = HUDDockController.screenMetrics(screen)
        let frame = try XCTUnwrap(HUDDockLayout.frame(dock, on: metrics, presentation: presentation))
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Starting a drag must not collapse a side-docked HUD to the parked 7 pt
    /// clear sliver: that shrinks the gesture's view and tears its content down
    /// mid-drag, so the HUD never visibly follows the pointer.
    @MainActor
    func testStartingADragOnAPeekingSideDockKeepsItsVisiblePeekBody() throws {
        let (controller, _, host) = try makeController(dock: .left(.center))
        defer { controller.setEnabled(false) }
        host.rootView.onToggle()
        host.rootView.onToggle()
        XCTAssertEqual(host.rootView.presentation, .peek)
        let start = try center(of: .left(.center), presentation: .peek)

        host.rootView.onDragChanged(start)

        XCTAssertEqual(
            host.rootView.presentation, .peek,
            "dragging a side HUD must keep its visible peek body instead of collapsing to the 7 pt parked sliver"
        )
    }

    /// An expanded side dock folds to its visible peek drag body while moving,
    /// and parks only when the drag ends.
    @MainActor
    func testDraggingAnExpandedSideDockFoldsToThePeekBodyAndParksOnRelease() throws {
        var detail: [Bool] = []
        let (controller, preferences, host) = try makeController(dock: .right(.center)) {
            detail.append($0)
        }
        defer { controller.setEnabled(false) }
        host.rootView.onToggle()
        XCTAssertEqual(host.rootView.presentation, .expanded)
        let start = try center(of: .right(.center), presentation: .expanded)

        host.rootView.onDragChanged(start)

        XCTAssertEqual(host.rootView.presentation, .expanded, "the controller must not rebuild the HUD mid-drag")
        XCTAssertEqual(
            HUDDockView.drawnPresentation(.expanded, dragging: true, dock: .right(.center)),
            .peek,
            "an edge dock travels as its peek drop body"
        )

        host.rootView.onDragEnded(start)

        XCTAssertEqual(host.rootView.presentation, .collapsed)
        XCTAssertEqual(preferences.dock, .right(.center))
        XCTAssertEqual(detail, [true, false])
    }

    /// Releasing a side-docked HUD over the opposite edge re-docks it there.
    @MainActor
    func testDraggingASideDockToTheOppositeSideReDocksIt() async throws {
        let (controller, preferences, host) = try makeController(dock: .left(.center))
        defer { controller.setEnabled(false) }
        host.rootView.onToggle()
        host.rootView.onToggle()
        host.rootView.onDragChanged(try center(of: .left(.center), presentation: .peek))

        host.rootView.onDragEnded(try center(of: .right(.center)))

        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(preferences.dock, .right(.center))
        XCTAssertEqual(host.rootView.dock, .right(.center))
        XCTAssertEqual(host.rootView.presentation, .collapsed)
    }

    /// Releasing a side-docked HUD near the notch re-docks it at the notch
    /// when the host display has a cutout.
    @MainActor
    func testDraggingASideDockToTheNotchReDocksIt() async throws {
        let (controller, preferences, host) = try makeController(dock: .left(.center))
        defer { controller.setEnabled(false) }
        guard let screen = HUDDockController.hostScreen(),
              HUDDockLayout.supports(.notch, on: HUDDockController.screenMetrics(screen))
        else { throw XCTSkip("The host display has no notch") }
        host.rootView.onToggle()
        host.rootView.onToggle()
        host.rootView.onDragChanged(try center(of: .left(.center), presentation: .peek))

        host.rootView.onDragEnded(try center(of: .notch))

        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(preferences.dock, .notch)
        XCTAssertEqual(host.rootView.dock, .notch)
        XCTAssertEqual(host.rootView.presentation, .collapsed)
    }

    /// Releasing where no dock is near springs back to the original dock.
    @MainActor
    func testReleasingASideDockAwayFromEveryDockSpringsBack() throws {
        let (controller, preferences, host) = try makeController(dock: .left(.center))
        defer { controller.setEnabled(false) }
        host.rootView.onToggle()
        host.rootView.onToggle()
        host.rootView.onDragChanged(try center(of: .left(.center), presentation: .peek))
        let screen = try XCTUnwrap(HUDDockController.hostScreen())
        let metrics = HUDDockController.screenMetrics(screen)
        let emptySpace = CGPoint(x: metrics.frame.midX, y: metrics.frame.midY)
        XCTAssertNil(HUDDockLayout.nearestDock(to: emptySpace, on: metrics), "test point must not be near a dock")

        host.rootView.onDragEnded(emptySpace)

        XCTAssertEqual(preferences.dock, .left(.center))
        XCTAssertEqual(host.rootView.dock, .left(.center))
        XCTAssertEqual(host.rootView.presentation, .collapsed)
    }

    /// The notch path still behaves: it travels as its parked strip and a drop
    /// near a side re-docks there.
    @MainActor
    func testDraggingTheNotchHudTravelsParkedAndReDocksAtASide() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(HUDDockController.hostScreen())
        guard HUDDockLayout.supports(.notch, on: HUDDockController.screenMetrics(screen)) else {
            throw XCTSkip("The host display has no notch")
        }
        let (controller, preferences, host) = try makeController(dock: .notch)
        defer { controller.setEnabled(false) }
        host.rootView.onToggle()
        host.rootView.onToggle()
        XCTAssertEqual(host.rootView.presentation, .peek)

        host.rootView.onDragChanged(try center(of: .notch, presentation: .peek))

        XCTAssertEqual(host.rootView.presentation, .peek, "the controller must not rebuild the HUD mid-drag")
        XCTAssertEqual(
            HUDDockView.drawnPresentation(.peek, dragging: true, dock: .notch),
            .collapsed,
            "the notch keeps its wide parked strip while travelling"
        )

        host.rootView.onDragEnded(try center(of: .left(.center)))

        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(preferences.dock, .left(.center))
        XCTAssertEqual(host.rootView.dock, .left(.center))
        XCTAssertEqual(host.rootView.presentation, .collapsed)
    }

    /// The drawn presentation rule: while dragging, edges show the peek drop
    /// body and the notch shows its wide parked strip; when released the
    /// incoming presentation wins.
    @MainActor
    func testDragTravelPresentationRule() {
        for dock in HUDDock.edgeCases {
            for presentation in HUDPresentation.allCases {
                XCTAssertEqual(HUDDockView.drawnPresentation(presentation, dragging: true, dock: dock), .peek, dock.storageKey)
                XCTAssertEqual(HUDDockView.drawnPresentation(presentation, dragging: false, dock: dock), presentation)
            }
        }
        for presentation in HUDPresentation.allCases {
            XCTAssertEqual(HUDDockView.drawnPresentation(presentation, dragging: true, dock: .notch), .collapsed)
            XCTAssertEqual(HUDDockView.drawnPresentation(presentation, dragging: false, dock: .notch), presentation)
        }
    }
}
