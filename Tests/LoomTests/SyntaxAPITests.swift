import XCTest
@testable import LoomCompiler

final class SyntaxAPITests: XCTestCase {
    func testPartialLexingKeepsLineNumbers() throws {
        let source = "state total = 0\nstate q = \"open\nstate rows = [] from db.rows()"
        let tokens = try XCTUnwrap(CompilerReply.request(["operation": "syntax", "source": source]).tokens)
        XCTAssertEqual(Set(tokens.map { $0.start[0] }), [1, 2, 3])
    }

    func testRecoveredInterpolationsKeepTheirUTF16Ranges() {
        for newline in ["\n", "\r\n"] {
            let first = "\"🌙\" ¿" + newline
            let second = #""\(n)" // tail"# + newline
            let tokens = LoomSyntax.tokens(first + second + "\"\u{1}\"")
            let start = first.utf16.count
            XCTAssertEqual(tokens.map(\.kind), [.string, .interpolation, .comment, .interpolation])
            XCTAssertEqual(tokens.map(\.range), [
                NSRange(location: 0, length: 4), NSRange(location: start, length: 6),
                NSRange(location: start + 7, length: 7), NSRange(location: start + second.utf16.count, length: 3)
            ])
        }
    }

    func testComponentsParsesDeclarationsAndParameters() {
        let source = """
        component Header
        component Card(title, subtitle = "none", count: Int = 0) {
            VStack { Text(title) }
        }
        component Empty() {
            Spacer()
        }
        component   Spaced_Name2   (  first : String ,  second = 1 , , = ignored , : alsoIgnored , third ) {
            Text(first)
        }
        component Multiline
        (
            alpha,
            beta = 2
        ) {
            Text(alpha)
        }
        """

        XCTAssertEqual(LoomSyntax.components(source), [
            LoomComponentInfo(name: "Header", parameters: []),
            LoomComponentInfo(name: "Card", parameters: ["title", "subtitle", "count"]),
            LoomComponentInfo(name: "Empty", parameters: []),
            LoomComponentInfo(name: "Spaced_Name2", parameters: ["first", "second", "third"]),
            LoomComponentInfo(name: "Multiline", parameters: ["\n    alpha", "\n    beta"])
        ])
    }

    func testDiagnosticsFindNamesAfterStringsThatBeginWithAModifier() throws {
        for line in [#"Text(join(["🏻", "🏼", "🏽"], missing))"#, "Text(\"\\(1)\u{FE0F}\u{20E3}\").id(missing)"] {
            let source = "VStack {\n\(line)\n}"
            let diagnostic = try XCTUnwrap(LoomSyntax.diagnose(source, prelude: nil))
            let expected = (source as NSString).range(of: "missing")
            XCTAssertEqual(diagnostic.range, expected, line)
            XCTAssertEqual(LoomSyntax.diagnosticRanges(source, locations: [(1, 1), (diagnostic.line, diagnostic.column)]).last, expected, line)
            let excerpt = try XCTUnwrap(CompileError.excerpt(source, line: diagnostic.line, column: diagnostic.column))
            XCTAssertEqual(excerpt, "2 | \(line)\n  | " + String(repeating: " ", count: diagnostic.column - 1) + "^", line)
        }
    }
}
