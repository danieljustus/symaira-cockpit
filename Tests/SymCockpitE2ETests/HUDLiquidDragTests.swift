import AppKit
import SwiftUI
import XCTest
import SymCockpitCore
@testable import SymCockpitUI

/// The HUD leaving its edge like a drop (#375), measured on the drawn path
/// rather than on the parameters alone: under the notch what counts is what is
/// visible *below the camera housing*, on a side what holds on to the edge.
///
/// Set `COCKPIT_HUD_RENDER_DIR` to also write the frame sequences as PNGs, for
/// the frame-by-frame comparison with the reference in the issue.
@MainActor
final class HUDLiquidDragTests: XCTestCase {
    private let flare = HUDBezel.cornerRadius

    // MARK: - Notch: a collapsed HUD around a 185 × 32 pt camera housing

    private let stage = CGSize(width: 400, height: 130)
    private let notchWidth: CGFloat = 185
    private let depth: CGFloat = 32
    private var body: CGSize { CGSize(width: notchWidth + 2 * 48, height: depth) }
    private var housing: HUDHousing { HUDHousing(depth: depth, widthFraction: notchWidth / body.width) }
    private var housingRect: CGRect {
        CGRect(x: (stage.width - notchWidth) / 2, y: 0, width: notchWidth, height: depth)
    }

    private func notchState(_ progress: CGFloat) -> HUDDragState {
        HUDDragPhysics.resolve(
            translation: CGSize(width: 0, height: progress * HUDDragPhysics.detachDistance(for: housing)),
            dock: .notch, housing: housing
        )
    }

    private func notchPath(_ progress: CGFloat, point: CGFloat = 0) -> Path {
        let state = notchState(progress)
        let rect = CGRect(
            x: (stage.width - body.width) / 2 - flare + state.offset.width,
            y: state.offset.height,
            width: body.width + 2 * flare,
            height: body.height
        )
        return HUDLiquidShape(liquid: state.liquid, pull: state.contact, point: point).path(in: rect)
    }

    private func filledWidth(_ path: Path, at y: CGFloat) -> CGFloat {
        CGFloat(stride(from: CGFloat(0), through: stage.width, by: 0.5)
            .filter { path.contains(CGPoint(x: $0, y: y)) }.count) * 0.5
    }

    /// At rest the drop is the bezel shape exactly, so picking the HUD up and
    /// letting it settle never jumps.
    func testAtRestTheSilhouetteIsTheBezelShape() {
        let rect = CGRect(x: 50 - flare, y: 0, width: 300 + 2 * flare, height: 32)
        let liquid = HUDLiquidShape(liquid: .resting, pull: .zero, point: 0).path(in: rect)
        let bezel = HUDBezelShape(anchor: .top, flare: flare, innerRadius: HUDBezel.cornerRadius).path(in: rect)
        assertSameFill(liquid, bezel, in: rect)
    }

    /// The neck forms *below* the camera housing, where it can be seen: just
    /// under the housing it narrows to about 40 % and then 20 % of the HUD's
    /// width, and after the pinch a gap opens there.
    func testTheNeckIsVisibleBelowTheHousingAndPinchesOffThere() {
        let below = depth + 0.25
        XCTAssertEqual(filledWidth(notchPath(0.82), at: below) / body.width, 0.40, accuracy: 0.03, "pear: 40 %")
        XCTAssertEqual(filledWidth(notchPath(0.99), at: below) / body.width, 0.20, accuracy: 0.03, "pear: 20 %")
        XCTAssertLessThan(filledWidth(notchPath(0.82), at: below), notchWidth, "neck hidden by the housing")
        XCTAssertEqual(filledWidth(notchPath(1.05), at: below), 0, "pinched off: a gap under the housing")
        // The neck is a visible length, not a sliver: the body hangs well
        // below the housing at the last attached frame.
        XCTAssertGreaterThan(notchPath(0.99).boundingRect.maxY - depth, body.height + 10)
    }

    /// The flat notch HUD does not narrow into a flat cone ending in thin wing
    /// tips (#463): at the last attached frame both ends are full capsule
    /// ends, and the neck below the housing is at least half as long as the
    /// housing is deep.
    func testTheNotchPearKeepsRoundEndsAndATallNeck() {
        let state = notchState(0.99)
        let path = notchPath(0.99)
        let left = (stage.width - body.width) / 2 + state.offset.width
        for x in [left + body.height / 2, left + body.width - body.height / 2] {
            XCTAssertEqual(filledHeight(path, at: x), body.height, accuracy: 1, "round end at x = \(x)")
        }
        XCTAssertGreaterThanOrEqual(state.offset.height - depth, depth / 2, "neck length")
    }

    /// While the contact is wider than the housing the HUD still hangs from
    /// the screen edge beside the camera (lens, half dome).
    func testTheLensHangsFromTheScreenEdgeBesideTheHousing() {
        XCTAssertGreaterThan(filledWidth(notchPath(0.4), at: 0.25), notchWidth, "attached beyond the housing")
        XCTAssertGreaterThan(notchPath(0.4).boundingRect.maxY, depth + 10, "visibly below the housing")
    }

    /// Once free the drop's top comes to a point that rounds out.
    func testTheFreeDropRoundsOut() {
        let state = notchState(1.2)
        let pointed = notchPath(1.2, point: 1)
        let round = notchPath(1.2, point: 0)
        XCTAssertLessThan(pointed.boundingRect.minY, state.offset.height - 10, "the egg's point")
        XCTAssertEqual(round.boundingRect.minY, state.offset.height, accuracy: 0.01, "rounded into a capsule")
        XCTAssertEqual(filledWidth(round, at: state.offset.height + body.height / 2), body.width, accuracy: 1)
    }

    // MARK: - Edge: a peeking HUD on the left side

    private let edgeBody = CGSize(width: HUDDockLayout.edgePeekWidth, height: HUDDockLayout.edgePeekHeight)
    private let edgeRadius: CGFloat = 8

    private func edgePath(_ progress: CGFloat, point: CGFloat = 0) -> (Path, HUDDragState) {
        let state = HUDDragPhysics.resolve(
            translation: CGSize(width: progress * HUDDragPhysics.detachDistance, height: 0),
            dock: .left(.center)
        )
        let rect = CGRect(
            x: state.offset.width, y: 20 - flare + state.offset.height,
            width: edgeBody.width, height: edgeBody.height + 2 * flare
        )
        let shape = HUDLiquidShape(anchor: .leading, liquid: state.liquid, pull: state.contact, point: point,
                                   innerRadius: edgeRadius)
        return (shape.path(in: rect), state)
    }

    private func filledHeight(_ path: Path, at x: CGFloat) -> CGFloat {
        CGFloat(stride(from: CGFloat(0), through: 200, by: 0.5)
            .filter { path.contains(CGPoint(x: x, y: $0)) }.count) * 0.5
    }

    /// At rest the edge drop is the edge's bezel shape exactly.
    func testAtRestTheEdgeSilhouetteIsTheEdgeBezelShape() {
        for anchor in [HUDBezelShape.Anchor.leading, .trailing] {
            let rect = CGRect(x: 0, y: 10, width: edgeBody.width, height: edgeBody.height + 2 * flare)
            let liquid = HUDLiquidShape(anchor: anchor, liquid: .resting, pull: .zero, point: 0,
                                        innerRadius: edgeRadius).path(in: rect)
            let bezel = HUDBezelShape(anchor: anchor, flare: flare, innerRadius: edgeRadius).path(in: rect)
            assertSameFill(liquid, bezel, in: rect)
        }
    }

    /// Pulled inward, the side HUD holds on to the screen edge with a neck that
    /// narrows like the notch's, then lets go of the edge.
    func testTheEdgeHUDDripsInwardAndLetsGoOfTheEdge() {
        let (lens, _) = edgePath(0.2)
        XCTAssertGreaterThanOrEqual(filledHeight(lens, at: 0.25), edgeBody.height, "lens: full contact")
        let (pear, state) = edgePath(0.99)
        XCTAssertGreaterThan(state.offset.width, 10, "moved inward")
        XCTAssertEqual(filledHeight(pear, at: 0.25) / edgeBody.height, 0.20, accuracy: 0.03, "pear: 20 %")
        let (free, _) = edgePath(1.05)
        XCTAssertEqual(filledHeight(free, at: 0.25), 0, "pinched off: a gap at the screen edge")
    }

    // MARK: - Frames

    /// Both frame sequences, for the comparison with the reference table. The
    /// camera housing is drawn black like the real one, outlined in red so the
    /// frames show what it hides.
    func testRenderTheFrameSequencesWhenAsked() throws {
        guard let directory = ProcessInfo.processInfo.environment["COCKPIT_HUD_RENDER_DIR"] else {
            throw XCTSkip("set COCKPIT_HUD_RENDER_DIR to write the frames")
        }
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let frames: [(String, CGFloat, CGFloat)] = [
            ("00-rest", 0, 0), ("01-lens", 0.2, 0), ("02-half-dome", 0.4, 0), ("03-capsule", 0.62, 0),
            ("04-neck", 0.72, 0), ("05-pear-40", 0.82, 0), ("06-pear-20", 0.99, 0), ("07-pinch", 1.05, 1),
            ("08-rounding", 1.1, 0.5), ("09-round", 1.2, 0),
        ]
        let housingShape = UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
        for (name, progress, point) in frames {
            let notch = ZStack(alignment: .topLeading) {
                Color.white
                Rectangle().fill(Color.black).frame(height: 1)
                notchPath(progress, point: point).fill(Color.black)
                housingShape.fill(Color.black)
                    .frame(width: housingRect.width, height: housingRect.height)
                    .offset(x: housingRect.minX)
                housingShape.stroke(Color.red, lineWidth: 0.5)
                    .frame(width: housingRect.width, height: housingRect.height)
                    .offset(x: housingRect.minX)
            }
            .frame(width: stage.width, height: stage.height)
            try write(notch, to: output.appendingPathComponent("notch-\(name).png"))

            let edge = ZStack(alignment: .topLeading) {
                Color.white
                Rectangle().fill(Color.black).frame(width: 1)
                edgePath(progress, point: point).0.fill(Color.black)
            }
            .frame(width: 160, height: 200)
            try write(edge, to: output.appendingPathComponent("edge-\(name).png"))
        }
    }

    // MARK: - Helpers

    private func assertSameFill(_ a: Path, _ b: Path, in rect: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        for x in stride(from: rect.minX, through: rect.maxX, by: 1.5) {
            for y in stride(from: rect.minY, through: rect.maxY, by: 1.5) {
                let p = CGPoint(x: x + 0.25, y: y + 0.25)
                XCTAssertEqual(a.contains(p), b.contains(p), "differs at \(p)", file: file, line: line)
            }
        }
    }

    private func write(_ view: some View, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, url.lastPathComponent)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: url)
    }
}
