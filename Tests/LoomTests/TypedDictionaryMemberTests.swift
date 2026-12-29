import LoomCompiler
import LoomCore
import XCTest

final class TypedDictionaryMemberTests: XCTestCase {
    private func texts(_ source: String) throws -> [String?] {
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        return LoomTestPage(document: document).root.children.map(\.style.text)
    }

    func testKeysNamedLikeListMembersKeepTheirValues() throws {
        XCTAssertEqual(try texts("""
        state person: [string: string] = ["first": "Ada", "last": "Lovelace", "count": "two", "isEmpty": "no"]
        func shout(s: string) -> string = upper(s)
        VStack {
            Text(shout(person.first)); Text(shout(person.last)); Text(shout(person.count)); Text(shout(person.isEmpty))
        }
        """), ["ADA", "LOVELACE", "TWO", "NO"])
    }

    func testMembersOfAnOptionalDictionaryAreOptional() throws {
        for member in ["first", "last", "count", "isEmpty"] {
            XCTAssertThrowsError(try LoomCompiler.compile("""
            state data: [string: string]? = nil
            func read(d: [string: string]?) -> string = d.\(member)
            Text(read(data))
            """)) { XCTAssertTrue("\($0)".contains("expected string, got string?"), "\($0)") }
        }
        XCTAssertEqual(try texts("""
        state data: [string: string]? = nil
        func read(d: [string: string]?) -> string? = d.first
        VStack { Text(read(data) ?? "none") }
        """), ["none"])
    }

}
