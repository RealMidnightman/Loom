import LoomCore
@testable import LoomUI
import XCTest

final class LensPlanTests: XCTestCase {
    private let lens = CGRect(x: 10, y: 20, width: 40, height: 30)
    private let moved = CGRect(x: 60, y: 20, width: 40, height: 30)

    private func state(_ frame: CGRect? = nil, progress: CGFloat = 0, scale: CGFloat = 2, tint: LoomColor? = nil,
                       sources: [CGRect] = []) throws -> LoomLensState {
        try XCTUnwrap(LoomLensState(frame: frame ?? lens, progress: progress, size: CGSize(width: 200, height: 40), scale: scale,
                                    restingTint: tint, sources: sources))
    }

    func testBrokenGeometryIsRefused() {
        let good: [CGFloat] = [10, 20, 40, 30, 0.5, 2]
        for index in good.indices {
            for broken in [CGFloat.nan, .infinity, -.infinity] {
                var v = good
                v[index] = broken
                XCTAssertNil(LoomLensState(frame: CGRect(x: v[0], y: v[1], width: v[2], height: v[3]), progress: v[4], size: .zero, scale: v[5],
                                           restingTint: nil, sources: []), "\(index) \(broken)")
            }
        }
    }

    func testOnlyARealChangeAdvances() throws {
        var stage = LoomLensStage()
        let source = CGRect(x: 0, y: 0, width: 20, height: 20)
        XCTAssertNil(try XCTUnwrap(stage.advance(to: state(sources: [source]))).previous)
        XCTAssertNil(stage.advance(to: try state(sources: [source])))
        XCTAssertNil(stage.advance(to: try state(progress: -1, sources: [source])))
        XCTAssertEqual(stage.generation, 1)
        let white = LoomColor(red: 1, green: 1, blue: 1, alpha: 1)
        for next in [try state(progress: 1, sources: [source]), try state(moved, sources: [source]), try state(scale: 1, sources: [source]),
                     try state(tint: white, sources: [source]), try state(sources: [])] {
            let previous = stage.state
            let change = try XCTUnwrap(stage.advance(to: next))
            XCTAssertEqual(change.previous, previous)
            XCTAssertEqual(change.next, next)
            XCTAssertEqual(stage.state, next)
        }
        XCTAssertEqual(stage.generation, 6)
    }

    func testANewLensOpensWhereTheLastOneStood() throws {
        var stage = LoomLensStage()
        let first = try XCTUnwrap(stage.advance(to: state(progress: 0.25)))
        XCTAssertEqual(first.openingFrame, lens)
        XCTAssertEqual(first.openingProgress, 0)
        XCTAssertEqual(first.openingRestingOpacity, 0.75)
        let second = try XCTUnwrap(stage.advance(to: state(moved, progress: 1)))
        XCTAssertEqual(second.openingFrame, lens)
        XCTAssertEqual(second.openingProgress, 0.25)
        XCTAssertEqual(second.openingRestingOpacity, 0.75)
        XCTAssertEqual(second.restingOpacity, 0)
    }

    func testSurfaceAndRestingBackdropNeedAnArea() throws {
        XCTAssertTrue(try state(progress: 0.01).needsSurface)
        XCTAssertFalse(try state(progress: 0).needsSurface)
        XCTAssertTrue(try state().showsRestingBackdrop(blurRadius: 4))
        XCTAssertFalse(try state().showsRestingBackdrop(blurRadius: 0))
        for empty in [CGRect(x: 0, y: 0, width: 0, height: 30), CGRect(x: 0, y: 0, width: 40, height: 0)] {
            XCTAssertFalse(try state(empty, progress: 1).needsSurface)
            XCTAssertFalse(try state(empty).showsRestingBackdrop(blurRadius: 4))
        }
    }

    func testRenderBoundsAndMaskCoverTheCanvasAndTheLens() throws {
        let canvas = CGRect(x: 0, y: 0, width: 80, height: 40)
        XCTAssertEqual(try state().renderBounds(in: canvas, outset: 32), CGRect(x: -32, y: -32, width: 144, height: 114))
        XCTAssertEqual(try state(moved).renderBounds(in: canvas, outset: 32), CGRect(x: -32, y: -32, width: 164, height: 114))
        let mask = LoomLensMask(bounds: canvas, frame: moved)
        XCTAssertEqual(mask.outer, CGRect(x: -128, y: -128, width: 356, height: 306))
        XCTAssertEqual(mask.hole, moved)
        XCTAssertEqual(mask.cornerRadius, 15)
    }

    func testPortalGrowsAwayFromItsCenter() {
        let source = CGRect(x: 100, y: 10, width: 20, height: 10)
        let resting = LoomLensPortalPlacement(source: source, center: CGPoint(x: 90, y: 15), lens: lens, progress: 0)
        XCTAssertEqual(resting.magnification, 1)
        XCTAssertEqual(resting.position, CGPoint(x: 100, y: -5))
        let lifted = LoomLensPortalPlacement(source: source, center: CGPoint(x: 90, y: 15), lens: lens, progress: 1)
        XCTAssertEqual(lifted.magnification, 1.1)
        XCTAssertEqual(lifted.position.x, 102, accuracy: 1e-9)
        XCTAssertEqual(lifted.position.y, -5, accuracy: 1e-9)
        let centered = LoomLensPortalPlacement(source: source, center: CGPoint(x: source.midX, y: source.midY), lens: lens, progress: 1)
        XCTAssertEqual(centered.position, CGPoint(x: 100, y: -5))
    }

    func testSurfaceLeavesAfterTheClosingAnimation() throws {
        var stage = LoomLensStage()
        XCTAssertEqual(stage.surfaceRemoval(duration: 0.3, hasSurface: true), .keep)
        _ = stage.advance(to: try state(progress: 1))
        XCTAssertEqual(stage.surfaceRemoval(duration: 0.3, hasSurface: true), .keep)
        _ = stage.advance(to: try state())
        XCTAssertEqual(stage.surfaceRemoval(duration: 0.3, hasSurface: true), .after(0.3))
        XCTAssertEqual(stage.surfaceRemoval(duration: 0.3, hasSurface: false), .now)
        XCTAssertEqual(stage.surfaceRemoval(duration: 0, hasSurface: true), .now)
    }

    func testALaterChangeOrResetCancelsTheRemoval() throws {
        var stage = LoomLensStage()
        _ = stage.advance(to: try state())
        let closing = stage.generation
        XCTAssertTrue(stage.removesSurface(scheduledIn: closing))
        _ = stage.advance(to: try state(moved))
        XCTAssertFalse(stage.removesSurface(scheduledIn: closing))
        XCTAssertTrue(stage.removesSurface(scheduledIn: stage.generation))
        _ = stage.advance(to: try state(moved, progress: 0.5))
        XCTAssertFalse(stage.removesSurface(scheduledIn: stage.generation))
        let open = stage.generation
        stage.reset()
        XCTAssertNil(stage.state)
        XCTAssertEqual(stage.generation, open + 1)
        XCTAssertFalse(stage.removesSurface(scheduledIn: stage.generation))
    }
}
