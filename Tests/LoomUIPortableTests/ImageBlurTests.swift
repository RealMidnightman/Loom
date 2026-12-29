import XCTest
@testable import LoomUI

final class ImageBlurTests: XCTestCase {
    func testKernelSizeMatchesFormulaAndRejectsNonFinite() {
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: -5), 3)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 0), 3)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 1), 3)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 2), 5)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 4), 9)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 10), 19)
        XCTAssertNil(LoomImageBlur.kernelSize(radius: .nan))
        XCTAssertNil(LoomImageBlur.kernelSize(radius: .infinity))
        XCTAssertNil(LoomImageBlur.kernelSize(radius: -.infinity))
    }

    func testInvalidInputLeavesPixelsUnchanged() {
        let original = (0 ..< 4 * 3 * 4).map { UInt8($0) }
        let invalid: [(width: Int, height: Int, bytesPerRow: Int, kernel: Int, passes: Int)] = [
            (0, 3, 16, 5, 3), (-1, 3, 16, 5, 3), (4, 0, 16, 5, 3), (4, -1, 16, 5, 3), (4, 3, 15, 5, 3), (4, 3, 16, 2, 3), (4, 3, 16, -7, 3), (4, 3, 16, 5, 0), (4, 3, 16, 5, -1), (4, 4, 16, 5, 3), (3, 3, 17, 5, 3),
        ]
        for input in invalid {
            var pixels = original
            LoomImageBlur.boxBlurARGB8888(&pixels, width: input.width, height: input.height, bytesPerRow: input.bytesPerRow, kernel: input.kernel, passes: input.passes)
            XCTAssertEqual(pixels, original, "\(input)")
        }
        var empty: [UInt8] = []
        LoomImageBlur.boxBlurARGB8888(&empty, width: 1, height: 1, bytesPerRow: 4, kernel: 3)
        XCTAssertEqual(empty, [])
    }
}
