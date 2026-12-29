import XCTest
import LoomCompiler
import LoomCore

final class InlineForTests: XCTestCase {
    private let prelude = #"""
    type KitRow { kind: string, id: string, title: string?, on: bool?, value: any?, hidden: bool? }
    component Rows(rows: [KitRow]) {
        VStack(spacing: 0) {
            inline for r, i in rows {
                if r.hidden != true {
                    if any(slice(rows, 0, i), x => x.hidden != true) { Divider() }
                    if r.kind == "switch" {
                        if r.value == nil { Toggle(value: r.on ?? false).id(r.id) } else { BoundSwitch(value: r.value, id: r.id) }
                    } else if r.kind == "text" {
                        Text(r.title).id(r.id)
                    } else {
                        slot row(r) { }
                    }
                }
            }
        }
    }
    component BoundSwitch(value, id) { HStack { Toggle(value: value) }.onTap { value = !value }.id(id) }
    """#

    private let plainPrelude = #"""
    component Inset() { VStack(spacing: 0) { content } }
    """#

    func testUnrolledRowsCompileToTheSameDocumentAsRowsWrittenOut() throws {
        let kit = try LoomCompiler.compile(#"""
        state flag = true
        Rows(rows: [["kind": "switch", "id": "a", "on": flag], ["kind": "text", "id": "b", "title": "B"], ["kind": "text", "id": "c", "title": "C"]])
        """#, prelude: prelude)
        let written = try LoomCompiler.compile(#"""
        state flag = true
        VStack(spacing: 0) {
            Toggle(value: flag ?? false).id("a")
            Divider()
            Text("B").id("b")
            Divider()
            Text("C").id("c")
        }
        """#, prelude: prelude)
        XCTAssertEqual(kit.nodes.count, written.nodes.count)
        XCTAssertEqual(kit.exprs.count, written.exprs.count)
        XCTAssertEqual(kit.encoded(), written.encoded())
    }

    func testRecordFieldsCarryBindingsAndActionsWriteThroughThem() throws {
        let doc = try LoomCompiler.compile(#"""
        state flag = true
        Rows(rows: [["kind": "switch", "id": "a", "value": $flag]])
        """#, prelude: prelude)
        let runtime = LoomTestPage(document: doc)
        let row = try XCTUnwrap(runtime.element("a"))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(runtime.value(of: "flag"), .bool(false))
    }

    func testLocalsOfAFoldedBranchEndWithTheBranch() throws {
        let doc = try LoomCompiler.compile(#"""
        state total = 0
        VStack {
            inline for item in [["big": true]] {
                Button("Go") {
                    if item.big {
                        let step = 10
                        total += step
                    }
                    let extra = 1
                    total += extra
                }.id("go")
            }
        }
        """#)
        let runtime = LoomTestPage(document: doc)
        let button = try XCTUnwrap(runtime.element("go"))
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(runtime.value(of: "total"), .int(11))
    }

    func testAFoldedBranchMayCallAnActionFunction() throws {
        let runtime = LoomTestPage(document: try LoomCompiler.compile(#"""
        state flag = false
        state log = []
        func note(text) { log.append(text) }
        component Row(value, id) {
            Button("Go") {
                if value != nil {
                    let before = value
                    value = !value
                    note("\(id) was \(before)")
                } else {
                    note("\(id) has no value")
                }
                let last = "after \(id)"
                log.append(last)
            }.id(id)
        }
        VStack {
            inline for r in [["id": "a", "value": $flag], ["id": "b"]] { Row(value: r.value, id: r.id) }
        }
        """#))
        for id in ["a", "b"] {
            let button = try XCTUnwrap(runtime.element(id))
            runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        }
        XCTAssertEqual(runtime.value(of: "flag"), .bool(true))
        XCTAssertEqual(runtime.value(of: "log")?.text, "[a was false, after a, b has no value, after b]")
    }

    func testSeparatorsFollowRowsHiddenAtRunTime() throws {
        let doc = try LoomCompiler.compile(#"""
        state showFirst = false
        Rows(rows: [["kind": "text", "id": "a", "title": "A", "hidden": !showFirst], ["kind": "text", "id": "b", "title": "B"], ["kind": "text", "id": "c", "title": "C"]])
        """#, prelude: prelude)
        let runtime = LoomTestPage(document: doc)
        XCTAssertEqual(kinds(runtime), [.text, .divider, .text])
        runtime.set("showFirst", .bool(true))
        XCTAssertEqual(kinds(runtime), [.text, .divider, .text, .divider, .text])
    }

    func testCustomRowsReachTheCallersSlotAndFoldItsConditions() throws {
        let doc = try LoomCompiler.compile(#"""
        Rows(rows: [["kind": "text", "id": "a", "title": "A"], ["kind": "custom", "id": "b"]]) {
            slot row(r) { if r.id == "b" { Text("custom").id("custom") } }
        }
        """#, prelude: prelude)
        let runtime = LoomTestPage(document: doc)
        XCTAssertNotNil(runtime.element("custom"))
        XCTAssertEqual(kinds(runtime), [.text, .divider, .text])
    }

    func testAnOptionalFieldTakesATernaryWithNil() throws {
        let doc = try LoomCompiler.compile(#"""
        state named = false
        Rows(rows: [["kind": "text", "id": "a", "title": named ? "Named" : nil]])
        """#, prelude: prelude)
        let runtime = LoomTestPage(document: doc)
        XCTAssertNotNil(runtime.element("a"))
    }

    func testPreludeTypesLeaveOtherDocumentsUnchanged() throws {
        let source = #"""
        state count = 2
        component Pair(a, b) { HStack { Text(a); Text(b.title) } }
        Inset { Pair(a: "x", b: ["title": "y"]); Text(count > 1 ? "many" : "one") }
        """#
        let typed = try LoomCompiler.compile(source, prelude: prelude + "\n" + plainPrelude)
        let untyped = try LoomCompiler.compile(source, prelude: plainPrelude)
        XCTAssertEqual(typed.encoded(), untyped.encoded())
    }

    private func kinds(_ runtime: LoomTestPage) -> [NodeKind] {
        var leaves: [NodeKind] = []
        runtime.root.forEachDescendant { if $0.children.isEmpty && $0.kind != .conditional { leaves.append($0.kind) } }
        return leaves
    }
}
