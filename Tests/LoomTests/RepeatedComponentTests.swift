import LoomCompiler
import LoomCore
import XCTest

final class RepeatedComponentTests: XCTestCase {
    private func assertSameAsSeparate(_ component: String, _ view: String, state: String = "", others: String = "", line: UInt = #line) throws {
        let name = try XCTUnwrap(component.split(separator: " ").dropFirst().first?.split(separator: "(").first.map(String.init))
        let parts = view.components(separatedBy: name + "(")
        let twins = (1..<parts.count).map { number in component.replacingOccurrences(of: "component \(name)(", with: "component \(name)\(number)(") }
        let source = "\(state)\n\(others)\n\(component)\n\(twins.joined(separator: "\n"))\n"
        let separateView = parts.dropFirst().enumerated().reduce(parts[0]) { text, part in "\(text)\(name)\(part.offset + 1)(\(part.element)" }
        let repeated = try LoomCompiler.compile(source + view), separate = try LoomCompiler.compile(source + separateView)
        XCTAssertGreaterThan(parts.count, 2, line: line)
        XCTAssertEqual(repeated.nodes, separate.nodes, line: line)
        XCTAssertEqual(repeated.exprs, separate.exprs, line: line)
        XCTAssertEqual(repeated.actions, separate.actions, line: line)
        XCTAssertEqual(repeated.root, separate.root, line: line)
        XCTAssertEqual(repeated.meta, separate.meta, line: line)
    }

    private let card = """
    component Card(title, note = "", open = false) {
      VStack(spacing: 4) {
        HStack { Image("star") Text(title).bold() }
        if open { Text(note) } else { Rect().frame(height: 1) }
        Text(title + note)
      }
    }
    """

    func testASecondUseGivesTheSameNodes() throws {
        try assertSameAsSeparate(card, "VStack { Card(\"a\") Card(\"a\") Card(\"a\", note: \"b\") Card(\"a\", note: \"b\", open: true) }")
    }

    func testModifiersOfTheFirstUseStayThere() throws {
        try assertSameAsSeparate(card, "VStack { Card(\"a\").padding(8).opacity(0.5) Card(\"a\") Card(\"a\").margin(3) }")
        try assertSameAsSeparate("component Outer(title) { Card(title).padding(2) }",
                                 "VStack { Outer(\"a\").opacity(0.5) Outer(\"a\") Card(\"a\") Outer(\"a\") }", others: card)
    }

    func testModifiersThatNeedAStackOfTheirOwn() throws {
        let pair = """
        component Pair(value) {
          let sum = value + count
          Text(sum)
          Text(sum * 2)
          Text("end")
          Text("more")
        }
        """
        try assertSameAsSeparate(pair, """
        VStack {
          Pair(count).padding(8) Pair(count) Pair(count).padding(2)
          for item in [1, count] { VStack { Pair(count) Pair(item) for other in [2, count] { Pair(count) Pair(item) } } }
        }
        """, state: "state count = 1")
    }

    func testAnEventForTheFieldOfTheFirstUse() throws {
        let field = """
        component Named(title) {
          VStack { Text(title) Text("label") TextField(text: $name) }
        }
        """
        try assertSameAsSeparate(field, "VStack { Named(\"a\").onChange { count += 1 } Named(\"a\") Named(\"a\").onFocus { count = 0 } }",
                                 state: "state name = \"\"\nstate count = 0")
    }

    func testRowsOfALoopAndTheirLocals() throws {
        try assertSameAsSeparate(card, """
        VStack {
          for item in items { VStack { Card(item.title) Card(item.title) } }
          for item in items { let note = item.note Card(item.title, note: note) }
          for other in items { for item in items { Card(item.title) } }
          for row, item in items { Card(item.title) }
        }
        """, state: "state items = [[\"title\": \"a\", \"note\": \"b\"]]")
    }

    func testANameThatComesFromTheLoopAroundTheComponent() throws {
        let reader = "component Reader(title) { VStack { Text(title) Text(item) Text(\"end\") Text(\"more\") } }"
        try assertSameAsSeparate(reader, """
        VStack {
          for item in items { VStack { Reader("a") Reader("a") } }
          for first, second in items { let item = second VStack { Reader("a") } }
          for item in items { let first = item + "b" VStack { Reader("a") Text(first) } }
          Reader("a")
        }
        """, state: "state items = [\"a\"]\nstate item = \"state\"")
    }

    func testAComponentOfAModuleAtAnotherDepthOfALoop() throws {
        let module = "export component Pair(value) { let next = value + count(\"a\") let sum = str(value) + \"b\" VStack { Text(next) Text(sum) Text(\"c\") } }"
        let source = """
        import "./pair.loom"
        state number = 1
        VStack { Pair(number) for item in [number, 2] { VStack { Pair(number) for other in [number] { Pair(number) } } } }
        """
        let document = try LoomCompiler.compile(source, modules: { path, _ in LoomModuleSource(id: path, text: module) })
        let depths = document.nodes.filter { (node: Node) in node.kind == .bind }.map(\.locals)
        XCTAssertEqual(depths, [0, 2, 4])
        XCTAssertEqual(Set(document.nodes.filter { $0.kind == .text }.compactMap { $0.prop(.text) }).count, 7)
    }

    func testAHiddenBranchThatOnlyHoldsACopyStillReportsItsArguments() throws {
        for argument in ["title", "[title]", "str(title)", "title == \"b\"", "count([title])"] {
            let source = """
            component Card(title) { VStack { Text(str(title)) Text("b") Text("c") } }
            component Row(isOpen, title) { VStack { if isOpen { Card(\(argument)) } else { Text("closed") } } }
            """
            let first = argument.replacingOccurrences(of: "title", with: "\"a\"")
            XCTAssertNoThrow(try LoomCompiler.compile(source + "VStack { Card(\(first)) Row(true, \"a\") Row(false, \"b\") }"), argument)
            XCTAssertThrowsError(try LoomCompiler.compile(source + "VStack { Card(\(first)) Row(true, \"a\") Row(false, missing) }"), argument) {
                XCTAssertTrue("\($0)".contains("missing"), "\($0)")
            }
        }
    }

    func testValuesThatOnlyLookEqual() throws {
        try assertSameAsSeparate(card, "VStack { Card(1) Card(\"1\") Card(1.0) Card(true) Card(null) Card(\"e\\u{301}\") Card(\"\\u{e9}\") }")
    }

    func testLongArgumentsThatDifferAtTheEnd() throws {
        func list(_ last: Int) -> String { "[" + ((0..<1200).map(String.init) + ["\(last) + count"]).joined(separator: ", ") + "]" }
        let numbers = "component Numbers(items) { VStack { Text(items[1200]) Text(\"b\") Text(\"c\") Text(count(items)) } }"
        try assertSameAsSeparate(numbers, "VStack { Numbers(\(list(1))) Numbers(\(list(2))) Numbers(\(list(1))) }", state: "state count = 1")
        let document = try LoomCompiler.compile("""
        state count = 1
        \(numbers)
        component Outer(items) { VStack { Numbers(items) Numbers(items) } }
        VStack { Outer(\(list(1))) Outer(\(list(2))) }
        """)
        let last = document.nodes.indices.filter { $0 % 5 == 0 && $0 < 10 || $0 % 5 == 1 && $0 > 10 }.prefix(4).map { document.nodes[$0].prop(.text) }
        XCTAssertEqual(last[0], last[1])
        XCTAssertEqual(last[2], last[3])
        XCTAssertNotEqual(last[0], last[2])
    }

    func testClosuresAndBindings() throws {
        let list = """
        component Picker(value, label) {
          VStack { Toggle(value: $value) Text(label(1)) Text(label(2)) Rect().frame(height: 1) }
        }
        """
        try assertSameAsSeparate(list, """
        VStack {
          Picker($first, label: x => x + count)
          Picker($first, label: y => y + count)
          Picker($second, label: y => y + count)
          Picker($first, label: y => y + y)
        }
        """, state: "state first = false\nstate second = true\nstate count = 1")
    }

    func testUsesInsideAnInlineLoop() throws {
        try assertSameAsSeparate(card, "VStack { Card(\"a\") inline for item in [\"a\", \"b\", \"a\"] { Card(item) } Card(\"b\") }")
    }

    func testAUseWithContentShowsItsOwnContent() throws {
        let frame = "component Frame(title) { VStack { Text(title) Text(\"line\") content Text(\"end\") } }"
        try assertSameAsSeparate(frame, "VStack { Frame(\"a\") { Text(\"b\") } Frame(\"a\") { Text(\"c\") } Frame(\"a\") Frame(\"a\") }")
    }

    func testActionsWithLoopsOrThatRunAlone() throws {
        let counter = """
        component Counter(title) {
          VStack { Text(title) Text("b") Text("tap").onTap(exclusive: true) { count += 1 } Text("loop").onTap { for step in [1, count] { count += step } } }
        }
        """
        try assertSameAsSeparate(counter, "VStack { Counter(\"a\") Counter(\"a\") Counter(\"a\") }", state: "state count = 0")
    }

    func testPlacesInTheSourceNameTheirOwnUse() throws {
        let source = """
        component Title(text) { Text(text) }
        component Card(title) {
          VStack { Title(title) Text("b") Text("c") Text("d") }
        }
        VStack {
          Card("a")
          Card("a")
        }
        """
        let (document, map) = try LoomCompiler.compileWithSourceMap(source)
        let symbols = try XCTUnwrap(document.symbols)
        XCTAssertEqual(document.nodes.count, 11)
        let titles = document.nodes.indices.filter { document.nodes[$0].props.contains { $0.value == .constant(.string("a")) } }
        XCTAssertEqual(titles.map { symbols.componentChain(ofNode: Int32($0)).map(\.site?.line) }, [[3, 6], [3, 7]])
        XCTAssertEqual(titles.map { symbols.nodeSites[Int32($0)]?.line }, [1, 1])
        XCTAssertEqual(Set(map.keys), Set(document.nodes.indices.map(Int32.init)))
        XCTAssertEqual(map[Int32(titles[0])], map[Int32(titles[1])])
    }

    func testPlacesOfAComponentOfThePreludeAreItsUses() throws {
        let prelude = """
        component Title(text) { Text(text) }
        component Card(title) { VStack { Title(title) Text("b") Text("c") Text("d") } }
        """
        let source = "VStack {\n  Card(\"a\")\n  Card(\"a\")\n}"
        let (document, map) = try LoomCompiler.compileWithSourceMap(source, prelude: prelude)
        let bytes = Array(source.utf8)
        XCTAssertEqual(document.nodes.count, 11)
        let starts = document.nodes.indices.dropLast().map { map[Int32($0)]?.lowerBound ?? -1 }
        XCTAssertEqual(starts, [Int](repeating: 11, count: 5) + [Int](repeating: 23, count: 5))
        XCTAssertTrue(String(decoding: bytes[23...], as: UTF8.self).hasPrefix("Card("))
    }

    func testAWarningThatDependsOnThePlaceOfTheUse() throws {
        let source = """
        component Rows(items) { for item in items { VStack { Text(item) Text("b") Text("c") } } }
        state names = ["a"]
        on add(name) { names.append(name) }
        VStack { ScrollView { List { Rows(names) } } VStack { Rows(names) } }
        """
        var warnings: [String] = []
        _ = try LoomCompiler.compile(source, warnings: { warnings.append($0.message) })
        XCTAssertEqual(warnings.filter { $0.contains("builds every row at once") }.count, 1, "\(warnings)")
    }

    func testTheSameComponentManyTimesStaysWithinTheLimit() throws {
        let rows = (0..<18).reduce("component Row0(title) { VStack { Text(title) Text(\"b\") Text(\"c\") } }\n") { source, level in
            source + "component Row\(level + 1)(title) { VStack { Row\(level)(title) Row\(level)(title) } }\n"
        }
        XCTAssertThrowsError(try LoomCompiler.compile(rows + "Row18(\"a\")")) { XCTAssertTrue("\($0)".contains("expands the document to more than"), "\($0)") }
        XCTAssertEqual(try LoomCompiler.compile(rows + "Row10(\"a\")").nodes.count, 1024 * 4 + 1023)
    }

    func testACopiedComponentPassesItsNamesOnToTheBranchAroundIt() throws {
        let components = """
        component Label(name) { VStack { Text(name).id(name) Text("1") Text("2") Text("3") } }
        component Quiet(name, shown = false) { VStack { if shown { Text("0").id(name) } else { Text(name) } Text("1") Text("2") Text("3") } }
        component Inner(name) { VStack { Label(name) Quiet(name) } }
        component Deep(name) { VStack { Inner(name) } }
        component Row(name, shown = false) { VStack { if shown { Label(name) } else { Text(name) } } }
        component Line(name, shown = false) { VStack { if shown { Quiet(name) } else { Text(name) } } }
        component Page(name, shown = false) { VStack { if shown { Inner(name) } else { Text(name) } } }

        """
        for use in ["Row", "Line", "Page"] {
            for first in ["Deep(\"a\")", "Deep(\"a\") Deep(\"b\")", "Deep(\"a\") Label(\"b\") Quiet(\"b\")"] {
                let document = try LoomCompiler.compile(components + "VStack { \(first) \(use)(\"a\") \(use)(\"b\") \(use)(\"c\") }")
                XCTAssertEqual(LoomScreenContract(document).ids, ["a", "b", "c"], "\(first) \(use)")
            }
        }
    }
}
