import Foundation
@testable import LoomTools
import XCTest

final class CodeBufferTests: XCTestCase {
    private func buffer(_ text: String, at offset: Int, syntax: CodeTyping.Syntax = .loom) -> CodeBuffer {
        var buffer = CodeBuffer(text, syntax: syntax)
        buffer.select(NSRange(location: offset, length: 0))
        return buffer
    }

    func testEveryEditIsUndoneAndRedoneExactly() {
        let words = ["a", "e\u{301}", "\u{301}", "👍", "🏽", "\u{200D}", "🇫", "\u{FE0F}", " ", "\n", "\r\n", "क", "\u{94D}", "word"]
        for _ in 0 ..< 60 {
            let start = words.shuffled().joined()
            var code = CodeBuffer(start), texts = [Array(start.utf16)]
            for _ in 0 ..< 25 {
                code.select(NSRange(location: .random(in: 0 ... code.length), length: .random(in: 0 ... 3)))
                switch Int.random(in: 0 ... 3) {
                case 0: code.delete([.left, .right, .wordLeft, .wordRight].randomElement() ?? .left)
                default: code.insert(words.randomElement() ?? "")
                }
                XCTAssertEqual(code.length, code.text.utf16.count)
                if Array(code.text.utf16) != texts.last { texts.append(Array(code.text.utf16)) }
            }
            var back = [Array(code.text.utf16)]
            while code.canUndo {
                code.undo()
                if Array(code.text.utf16) != back.last { back.append(Array(code.text.utf16)) }
            }
            XCTAssertEqual(back, texts.reversed())
            while code.canRedo { code.redo() }
            XCTAssertEqual(Array(code.text.utf16), texts.last)
        }
    }

    func testACopyIsEditedOnItsOwn() {
        let first = buffer("one two", at: 3)
        var second = first
        second.type("s")
        second.move(.end, extending: true)
        XCTAssertEqual(first.text, "one two")
        XCTAssertEqual(first.selection, NSRange(location: 3, length: 0))
        XCTAssertFalse(first.canUndo)
        XCTAssertEqual(second.selectedText, " two")
        second.undo()
        XCTAssertEqual(second.text, first.text)
    }
}
