import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class PureFunctionIfTests: XCTestCase {
    private let grade = """
    func grade(score) {
        let passed = score >= 50
        if !passed {
            return "fail"
        }
        if score >= 90 {
            return "top"
        } else if score >= 70 {
            return "good"
        } else {
            return "pass"
        }
    }
    """

    func testIfReturnsMakeAPureFunctionUsableInViews() throws {
        let doc = try LoomCompiler.compile(grade + "\nText(join(map([10, 95, 75, 60], s => grade(s)), \",\"))")
        XCTAssertEqual(LoomTestPage(document: doc).root.style.text, "fail,top,good,pass")
    }

    func testIfReturnsInAModuleFunctionAreCallableFromTheImporter() throws {
        let source = "import rules from \"./rules.loom\"\nstate out = \"\"\non run(v) {\n    out = rules.grade(v)\n}\nText(rules.grade(75))"
        let doc = try LoomCompiler.compile(source, modules: { path, _ in LoomModuleSource(id: path, text: self.grade) })
        let runtime = LoomTestPage(document: doc)
        XCTAssertEqual(runtime.root.style.text, "good")
        _ = runtime.handle("run", [.int(20)])
        XCTAssertEqual(runtime.value(of: "out"), .string("fail"))
    }

    func testRecursionStopsAtTheGuard() throws {
        let doc = try LoomCompiler.compile("func sumTo(n) {\n    if n <= 0 {\n        return 0\n    }\n    return n + sumTo(n - 1)\n}\nText(str(sumTo(10)))")
        XCTAssertEqual(LoomTestPage(document: doc).root.style.text, "55")
    }

    func testAnIfWithoutAReturnOnEveryPathStaysAnActionFunction() throws {
        let runtime = try testPage("state n = 0\nfunc bump(v) {\n    if v > 0 {\n        n = v\n    }\n}\non run(v) {\n    bump(v)\n}\nText(str(n))")
        _ = runtime.handle("run", [.int(3)])
        XCTAssertEqual(runtime.value(of: "n"), .int(3))
    }
}
