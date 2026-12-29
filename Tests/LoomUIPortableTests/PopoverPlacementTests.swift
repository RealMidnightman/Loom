import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class PopoverPlacementTests: XCTestCase {
    private let window = CGSize(width: 320, height: 240)

    private func place(_ size: CGSize, at anchor: CGRect, _ edge: LoomPopoverEdge, arrow: Bool = true) -> PopoverPlacement? {
        PopoverPlacement(size, at: anchor, in: window, edge: edge, arrow: arrow, cornerRadius: 10)
    }

    func testThePopoverFlipsToTheSideWithRoomAndPointsAtItsAnchor() throws {
        let size = CGSize(width: 112, height: 80)
        let low = try XCTUnwrap(place(size, at: CGRect(x: 10, y: 200, width: 20, height: 20), .below))
        XCTAssertEqual(low.body, CGRect(x: 0, y: 112, width: 112, height: 80))
        XCTAssertEqual(low.side, "above")
        XCTAssertEqual(low.arrow.size, CGSize(width: 16, height: 8))
        XCTAssertEqual(low.arrowOrigin, CGPoint(x: 12, y: 80))
        let high = try XCTUnwrap(place(size, at: CGRect(x: 150, y: 10, width: 20, height: 20), .above))
        XCTAssertEqual(high.side, "below")
        XCTAssertEqual(high.arrowOrigin, CGPoint(x: 48, y: -8))
        let beside = try XCTUnwrap(place(size, at: CGRect(x: 150, y: 100, width: 20, height: 20), .right))
        XCTAssertEqual(beside.arrowOrigin, CGPoint(x: -8, y: 32))
    }

    func testWithoutAnArrowThePopoverTouchesItsAnchor() throws {
        let placement = try XCTUnwrap(place(CGSize(width: 500, height: 200), at: CGRect(x: 0, y: 0, width: 20, height: 20), .left, arrow: false))
        XCTAssertEqual(placement.arrow.size, .zero)
    }

    func testThePopoverIsRefusedWithoutAnAnchorOrRoom() {
        let size = CGSize(width: 112, height: 80)
        XCTAssertNil(place(size, at: CGRect(x: 10, y: 10, width: 0, height: 20), .below))
        XCTAssertNil(place(CGSize(width: 1, height: 80), at: CGRect(x: 10, y: 10, width: 20, height: 20), .below))
    }

    func testOnlyThePartInsideEveryClippingParentCounts() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state targetHidden = false
        state scrollHidden = false
        state clipWidth = 50
        ZStack(alignment: .topLeading) {
            ScrollView {
                Group {
                    if true {
                        ZStack(alignment: .topLeading) {
                            Rect().frame(width: 60, height: 60).offset(x: 10, y: 10).hidden(targetHidden).id("target")
                        }.frame(width: clipWidth, height: 90).clip().offset(x: -20)
                    }
                }
            }.frame(width: 90, height: 40).offset(x: 20).hidden(scrollHidden)
        }.fillWidth().fillHeight()
        """), trust: .app)
        func anchor(_ width: Int = 200, _ height: Int = 200) -> CGRect? {
            view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            view.updateNow()
            return view.visiblePopoverAnchor("target")
        }
        XCTAssertEqual(anchor(), CGRect(x: 20, y: 10, width: 30, height: 30))
        XCTAssertEqual(anchor(25, 15), CGRect(x: 20, y: 10, width: 5, height: 5))
        view.set("clipWidth", .int(20))
        XCTAssertNil(anchor())
        view.set("clipWidth", .int(50))
        for state in ["targetHidden", "scrollHidden"] {
            view.set(state, .bool(true))
            XCTAssertNil(anchor(), state)
            view.set(state, .bool(false))
            XCTAssertNotNil(anchor(), state)
        }
    }
}
