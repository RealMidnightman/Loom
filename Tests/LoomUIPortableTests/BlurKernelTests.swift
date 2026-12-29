import XCTest
@testable import LoomUI

final class BlurKernelTests: XCTestCase {
    func testOrdinaryBlurKeepsThePairedOffsetsAndNormalizedWeights() {
        let taps = LoomBlurKernel.taps(sigma: 1)
        let expected: [Float] = [0, 0.39905028, 1.1824255, 0.29604182, 3, 0.004433048]
        XCTAssertEqual(taps.count, expected.count)
        for (actual, expected) in zip(taps, expected) {
            XCTAssertEqual(actual, expected, accuracy: 1e-6)
        }

        let wide = LoomBlurKernel.taps(sigma: 100)
        XCTAssertEqual(wide.count, 128)
        XCTAssertTrue(wide.allSatisfy(\.isFinite))
        let total = stride(from: 3, to: wide.count, by: 2).reduce(wide[1]) { $0 + 2 * wide[$1] }
        XCTAssertEqual(total, 1, accuracy: 1e-6)
    }
}
