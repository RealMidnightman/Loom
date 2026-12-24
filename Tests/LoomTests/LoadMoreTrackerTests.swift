import LoomCompiler
import LoomCore
import XCTest

final class LoadMoreTrackerTests: XCTestCase {
    func testHiddenSinglePagerKeepsItsInFlightTokenUntilShown() throws {
        for (modifier, id) in [(".loadMore(token: rows)", "list"), (".loadMore(id: \"feed\", token: rows)", "feed")] {
            let document = try LoomCompiler.compile("""
            state rows = 10
            state isHidden = false
            ScrollView {
                VStack { Text("Row") }\(modifier).hidden(isHidden)
            }.frame(height: 200)
            """)
            let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
            let tracker = LoomLoadMoreTracker()
            func pages() -> [String] {
                _ = session.layout(in: CGSize(width: 240, height: 200))
                var requested: [String] = []
                tracker.check(session.runtime) { requested.append($0) }
                return requested
            }
            XCTAssertEqual(pages(), [id])
            XCTAssertEqual(pages(), [])
            session.runtime.set("isHidden", .bool(true))
            XCTAssertEqual(pages(), [])
            session.runtime.set("rows", .int(20))
            XCTAssertEqual(pages(), [])
            session.runtime.set("rows", .int(10))
            XCTAssertEqual(pages(), [])
            session.runtime.set("isHidden", .bool(false))
            XCTAssertEqual(pages(), [], "\(id): reappearing with the same visible token must not rearm")
            session.runtime.set("rows", .int(11))
            XCTAssertEqual(pages(), [id])
            XCTAssertEqual(pages(), [])
            session.runtime.set("isHidden", .bool(true))
            session.runtime.set("rows", .int(12))
            XCTAssertEqual(pages(), [])
            session.runtime.set("isHidden", .bool(false))
            XCTAssertEqual(pages(), [id])
            XCTAssertEqual(pages(), [])
        }
    }

    func testViewsSharingALoadMoreIdDoNotRearmEachOther() throws {
        let document = try LoomCompiler.compile("""
        state rows = 10
        ScrollView {
            VStack { Text("First") }.loadMore(id: "feed", token: rows)
            VStack { Text("Second") }.loadMore(id: "feed", token: 20)
        }.frame(height: 200)
        """)
        let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
        let tracker = LoomLoadMoreTracker()
        func pages() -> [String] {
            _ = session.layout(in: CGSize(width: 240, height: 200))
            var requested: [String] = []
            tracker.check(session.runtime) { requested.append($0) }
            return requested
        }

        XCTAssertEqual(pages(), ["feed"])
        XCTAssertEqual(pages(), [])

        session.runtime.set("rows", .int(20))
        XCTAssertEqual(pages(), ["feed"])
        XCTAssertEqual(pages(), [])
    }

    func testSharedPagingFiresWhenASectionChangesToAnotherSectionsToken() throws {
        let document = try LoomCompiler.compile("""
        state thirdRows = 10
        state loading = false
        state thirdHidden = true
        ScrollView {
            VStack {
                for i in range(10) key i { Text("Строка") }
            }.loadMore(token: 10)
            VStack {
                for i in range(20) key i { Text("Строка") }
            }.loadMore(token: 20)
            VStack {
                for i in range(thirdRows) key i { Text("Строка") }
            }.loadMore(loading: loading, token: thirdRows).hidden(thirdHidden)
        }.frame(height: 200)
        """)
        let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
        let tracker = LoomLoadMoreTracker()
        func pages() -> [String] {
            _ = session.layout(in: CGSize(width: 240, height: 200))
            var requested: [String] = []
            tracker.check(session.runtime) { requested.append($0) }
            return requested
        }

        XCTAssertEqual(pages(), ["list"])
        XCTAssertEqual(pages(), [])

        session.runtime.set("thirdHidden", .bool(false))
        XCTAssertEqual(pages(), [])

        session.runtime.set("thirdRows", .int(20))
        XCTAssertEqual(pages(), ["list"])
        XCTAssertEqual(pages(), [])

        session.runtime.set("thirdHidden", .bool(true))
        session.runtime.set("thirdRows", .int(10))
        XCTAssertEqual(pages(), [])

        session.runtime.set("thirdHidden", .bool(false))
        XCTAssertEqual(pages(), ["list"])
        XCTAssertEqual(pages(), [])

        session.runtime.set("loading", .bool(true))
        session.runtime.set("thirdRows", .int(30))
        XCTAssertEqual(pages(), [])

        session.runtime.set("loading", .bool(false))
        XCTAssertEqual(pages(), ["list"])
        XCTAssertEqual(pages(), [])
    }

    func testSharedPagingKeepsItsRequestWhenDuplicateTargetsChange() throws {
        let document = try LoomCompiler.compile("""
        state second = true
        state alternate = false
        state replacement = false
        ScrollView {
            VStack { Text("Первая секция") }.loadMore(token: 10)
            VStack { Text("Вторая секция") }.loadMore(enabled: second, token: 10)
            if alternate {
                VStack { Text("Дополнительная секция") }.loadMore(token: 10)
                VStack { Text("Последняя секция") }.loadMore(token: 10)
            } else if replacement {
                VStack { Text("Замена") }.loadMore(token: 10)
            }
        }.frame(height: 200)
        """)
        let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
        let tracker = LoomLoadMoreTracker()
        func pages() -> [String] {
            _ = session.layout(in: CGSize(width: 240, height: 200))
            var requested: [String] = []
            tracker.check(session.runtime) { requested.append($0) }
            return requested
        }

        XCTAssertEqual(pages(), ["list"])
        session.runtime.set("second", .bool(false))
        XCTAssertEqual(pages(), [])
        session.runtime.set("second", .bool(true))
        XCTAssertEqual(pages(), [])
        session.runtime.set("alternate", .bool(true))
        XCTAssertEqual(pages(), [])
        session.runtime.set("alternate", .bool(false))
        session.runtime.set("replacement", .bool(true))
        XCTAssertEqual(pages(), [])
        session.runtime.set("replacement", .bool(false))
        XCTAssertEqual(pages(), [])
    }

    func testHorizontalScrollViewPagesForAVerticalStackInside() throws {
        let document = try LoomCompiler.compile("""
        ScrollView(axis: .horizontal) {
            VStack { Text("Row") }.loadMore()
        }.frame(height: 100)
        """)
        let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
        let tracker = LoomLoadMoreTracker()
        _ = session.layout(in: CGSize(width: 240, height: 100))
        var requested: [String] = []
        tracker.check(session.runtime) { requested.append($0) }

        XCTAssertEqual(requested, ["list"])
    }

    func testOnlyTheShownViewThatFitsAlternativeLoadsPages() throws {
        let document = try LoomCompiler.compile("""
        state rows = 2
        ViewThatFits {
            HStack(spacing: 0) {
                ScrollView {
                    VStack { for i in range(rows) key i { Text("Row") } }
                }.frame(width: 300).loadMore(token: rows)
                Text("Details")
            }
            ScrollView {
                VStack { for i in range(rows) key i { Text("Row") } }
            }.loadMore(token: rows)
        }
        """)
        for width in [240, 500] {
            let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
            let tracker = LoomLoadMoreTracker()
            for rows in 2...4 {
                session.runtime.set("rows", .int(rows))
                _ = session.layout(in: CGSize(width: width, height: 200))
                var requested: [String] = []
                tracker.check(session.runtime) { requested.append($0) }
                XCTAssertEqual(requested, ["list"], "width \(width), rows \(rows)")
            }
        }
    }

    func testScrollViewModifierPagesAgainForANewTokenWhileThereIsMore() throws {
        let document = try LoomCompiler.compile("""
        state rows = 2
        state more = true
        ScrollView {
            VStack {
                for i in range(rows) key i { Text("Row") }
            }
        }.frame(height: 120).loadMore(id: "items", threshold: 60, hasMore: more, token: rows)
        """)
        let session = LoomLayoutSession(document: document, measurer: FixedMeasurer())
        let tracker = LoomLoadMoreTracker()
        func pages() -> [String] {
            _ = session.layout(in: CGSize(width: 240, height: 200))
            var requested: [String] = []
            tracker.check(session.runtime) { requested.append($0) }
            return requested
        }

        XCTAssertEqual(pages(), ["items"])
        XCTAssertEqual(pages(), [])

        session.runtime.set("rows", .int(3))
        XCTAssertEqual(pages(), ["items"])

        session.runtime.set("more", .bool(false))
        session.runtime.set("rows", .int(4))
        XCTAssertEqual(pages(), [])
    }
}
