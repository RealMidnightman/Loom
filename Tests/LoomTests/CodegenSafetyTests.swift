import XCTest
import LoomCompiler
@testable import LoomCore

final class CodegenSafetyTests: XCTestCase {
    private func collectText(_ runtime: LoomTestPage) -> [String] { texts(runtime.root) }

    func testModuleConstantsUserFunctionsAndClosuresCompileAndEvaluate() throws {
        let modules: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: """
            let base = 10
            let doubled = base * 2
            func addBase(x: int) -> int = x + doubled
            """)
        }
        let source = """
        import math from "./math.loom"
        state input = 5
        func applyTwice(x: int, f: fn) -> int = f(f(x))
        VStack {
            let bump = n => n + 1
            Text(str(math.addBase(input)))
            Text(str(applyTwice(input, bump)))
            Text(str(reduce([1, 2, 3], 0, (acc, n) => acc + n)))
            Text(str(bump(10)))
        }
        """
        let document = try LoomCompiler.compile(source, modules: modules)
        let runtime = LoomTestPage(document: document)
        XCTAssertEqual(collectText(runtime), ["25", "7", "6", "11"])
    }

    func testEnumConstructorsMatchAndJsonSchemaCompileAndEvaluate() throws {
        let source = """
        enum Status { idle, busy(string) }
        type Entry { id: int, status: Status, tags: [string], meta: [string: int]? }
        state raw = "{\\"id\\": 7, \\"status\\": {\\"$enum\\": \\"Status\\", \\"$case\\": \\"busy\\", \\"$payload\\": \\"sync\\"}, \\"tags\\": [\\"a\\"], \\"meta\\": {\\"n\\": 2}}"
        state parsed = "idle"
        VStack {
            let direct = Status.busy("work")
            let fromIdle = Status.from(parsed)
            let fromBad = Status.from("other")
            let decoded = jsonDecode(raw, Entry)
            Text(match(direct, Status.busy, msg => msg, "none"))
            Text(fromIdle ?? "nil")
            Text(fromBad ?? "nil")
            Text(decoded == nil ? "bad" : str(decoded.id))
        }
        """
        let runtime = try testPage(source)
        XCTAssertEqual(collectText(runtime), ["work", "idle", "nil", "7"])
    }

    func testModuleTypeRemappingIncludesModifierViews() throws {
        let modules: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: """
            type Box { x: int }
            component MaskedBox() {
                Rectangle().frame(width: 20, height: 20).mask {
                    let b: Box = ["x": 1]
                    Rectangle().frame(width: b.x, height: 10)
                }
            }
            """)
        }
        let source = """
        import m from "./box.loom"
        m.MaskedBox()
        """
        XCTAssertNoThrow(try LoomCompiler.compile(source, modules: modules))
    }
}
