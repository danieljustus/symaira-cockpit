import AppKit
import SwiftUI
import XCTest
import SymCockpitCore
@testable import SymCockpitUI

/// The notch HUD leaving the bezel like a drop (#375), measured on the drawn
/// path rather than on the parameters alone.
///
/// Set `COCKPIT_HUD_RENDER_DIR` to also write the frame sequence as PNGs, for
/// the frame-by-frame comparison with the reference in the issue.
@MainActor
final class HUDLiquidDragTests: XCTestCase {
    /// A notch HUD body of typical size; the shape's rect adds the flares.
    private let body = CGSize(width: 300, height: 32)
    private let flare = HUDBezel.cornerRadius

    private func shapeRect(travel: CGFloat) -> CGRect {
        CGRect(x: 50 - flare, y: travel, width: body.width + 2 * flare, height: body.height)
    }

    private func path(progress: CGFloat, point: CGFloat = 0) -> Path {
        let state = HUDDragPhysics.resolve(
            translation: CGSize(width: 0, height: progress * HUDDragPhysics.detachDistance),
            dock: .notch
        )
        return HUDLiquidShape(liquid: state.liquid, pull: CGSize(width: 0, height: -state.offset.height), point: point)
            .path(in: shapeRect(travel: state.offset.height))
    }

    /// Filled width of `path` along the horizontal line at `y`.
    private func filledWidth(_ path: Path, at y: CGFloat) -> CGFloat {
        stride(from: CGFloat(0), through: 400, by: 0.5).filter { path.contains(CGPoint(x: $0, y: y)) }
            .count.cgFloat * 0.5
    }

    /// At rest the drop is the bezel shape exactly, so picking the HUD up and
    /// letting it settle never jumps.
    func testAtRestTheSilhouetteIsTheBezelShape() {
        let rect = shapeRect(travel: 0)
        let liquid = HUDLiquidShape(liquid: .resting, pull: .zero, point: 0).path(in: rect)
        let bezel = HUDBezelShape(anchor: .top, flare: flare, innerRadius: HUDBezel.cornerRadius).path(in: rect)
        XCTAssertEqual(liquid.boundingRect.minX, bezel.boundingRect.minX, accuracy: 0.01)
        XCTAssertEqual(liquid.boundingRect.maxY, bezel.boundingRect.maxY, accuracy: 0.01)
        for x in stride(from: rect.minX, through: rect.maxX, by: 1.5) {
            for y in stride(from: rect.minY, through: rect.maxY, by: 1.5) {
                let p = CGPoint(x: x + 0.25, y: y + 0.25)
                XCTAssertEqual(liquid.contains(p), bezel.contains(p), "differs at \(p)")
            }
        }
    }

    /// The contact with the bezel stays as wide as the drop through the lens
    /// and half dome, then narrows into a neck of about 40 % and 20 %.
    func testTheContactNarrowsOnlyLateAndPinchesOff() {
        let contact = { (progress: CGFloat) -> CGFloat in
            self.filledWidth(self.path(progress: progress), at: 0.25)
        }
        XCTAssertGreaterThanOrEqual(contact(0.2), body.width, "lens: attached over the full width")
        XCTAssertGreaterThanOrEqual(contact(0.4), body.width, "half dome: still full width")
        XCTAssertEqual(contact(0.82) / body.width, 0.40, accuracy: 0.03, "pear: neck about 40 %")
        XCTAssertEqual(contact(0.99) / body.width, 0.20, accuracy: 0.03, "pear: neck about 20 %")
        XCTAssertEqual(contact(1.05), 0, "pinched off: a gap opens at the bezel")
    }

    /// Once free the drop's top comes to a point that rounds out.
    func testTheFreeDropRoundsOut() {
        let travel = HUDDragPhysics.resolve(translation: CGSize(width: 0, height: 60), dock: .notch).offset.height
        let pointed = path(progress: 60 / HUDDragPhysics.detachDistance, point: 1)
        let round = path(progress: 60 / HUDDragPhysics.detachDistance, point: 0)
        XCTAssertLessThan(pointed.boundingRect.minY, travel - 10, "the egg's point")
        XCTAssertEqual(round.boundingRect.minY, travel, accuracy: 0.01, "rounded into a capsule")
        XCTAssertEqual(filledWidth(round, at: travel + body.height / 2), body.width, accuracy: 1)
    }

    /// The frame sequence, for the comparison with the reference table.
    func testRenderTheFrameSequenceWhenAsked() throws {
        guard let directory = ProcessInfo.processInfo.environment["COCKPIT_HUD_RENDER_DIR"] else {
            throw XCTSkip("set COCKPIT_HUD_RENDER_DIR to write the frames")
        }
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let frames: [(String, CGFloat, CGFloat)] = [
            ("00-rest", 0, 0), ("01-lens", 0.2, 0), ("02-half-dome", 0.4, 0), ("03-capsule", 0.62, 0),
            ("04-pear-40", 0.82, 0), ("05-pear-20", 0.99, 0), ("06-pinch", 1.05, 1),
            ("07-rounding", 1.1, 0.5), ("08-round", 1.2, 0),
        ]
        for (name, progress, point) in frames {
            let shape = path(progress: progress, point: point)
            let view = ZStack(alignment: .topLeading) {
                Color.white
                Rectangle().fill(Color.black).frame(height: 1)
                shape.fill(Color.black)
            }
            .frame(width: 400, height: 110)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage, name)
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent("\(name).png"))
        }
    }
}

private extension Int {
    var cgFloat: CGFloat { CGFloat(self) }
}
