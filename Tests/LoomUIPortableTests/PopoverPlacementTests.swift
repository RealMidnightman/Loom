import LoomCompiler
import LoomCore
import LoomLayoutPlans
@testable import LoomUI
import XCTest

final class PopoverPlacementTests: XCTestCase {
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
