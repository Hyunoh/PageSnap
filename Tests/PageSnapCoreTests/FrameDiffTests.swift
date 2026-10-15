import XCTest
@testable import PageSnapCore

final class FrameDiffTests: XCTestCase {
    private let comparator = FrameComparator()

    func testIdenticalFramesAreSame() {
        let a = GrayFrame.filled(width: 64, height: 40, value: 200)
        let result = comparator.compare(a, a)
        XCTAssertEqual(result.meanDifference, 0)
        XCTAssertEqual(result.changedRatio, 0)
        XCTAssertTrue(comparator.isSame(a, a))
    }

    func testInvertedFramesAreDifferent() {
        let a = GrayFrame.filled(width: 64, height: 40, value: 0)
        let b = GrayFrame.filled(width: 64, height: 40, value: 255)
        let result = comparator.compare(a, b)
        XCTAssertEqual(result.meanDifference, 1, accuracy: 1e-9)
        XCTAssertEqual(result.changedRatio, 1, accuracy: 1e-9)
        XCTAssertFalse(comparator.isSame(a, b))
    }

    func testDifferentSizesAreIncomparable() {
        let a = GrayFrame.filled(width: 10, height: 10, value: 0)
        let b = GrayFrame.filled(width: 11, height: 10, value: 0)
        XCTAssertEqual(comparator.compare(a, b), .incomparable)
        XCTAssertFalse(comparator.isSame(a, b))
    }

    func testTinyLocalChangeIsIgnored() {
        // 256x160 프레임에서 커서 크기(2x2) 정도의 변화는 같은 화면으로 본다.
        let w = 256, h = 160
        let a = GrayFrame.filled(width: w, height: h, value: 240)
        var px = a.pixels
        for y in 10..<12 { for x in 10..<12 { px[y * w + x] = 0 } }
        let b = GrayFrame(width: w, height: h, pixels: px)
        XCTAssertTrue(comparator.isSame(a, b))
    }

    func testPageTextChangeIsDetected() {
        // 텍스트 줄이 바뀐 것처럼 넓은 영역(약 10%)이 바뀌면 다른 화면이다.
        let w = 256, h = 160
        let a = GrayFrame.filled(width: w, height: h, value: 240)
        var px = a.pixels
        for y in stride(from: 20, to: 140, by: 8) { for x in 20..<236 { px[y * w + x] = 40 } }
        let b = GrayFrame(width: w, height: h, pixels: px)
        XCTAssertFalse(comparator.isSame(a, b))
    }

    func testSubtleGlobalShiftWithinThresholdIsSame() {
        // 화면 전체 밝기가 1 단계 바뀌는 수준(압축 노이즈 등)은 같은 화면이다.
        let a = GrayFrame.filled(width: 32, height: 32, value: 100)
        let b = GrayFrame.filled(width: 32, height: 32, value: 101)
        XCTAssertTrue(comparator.isSame(a, b))
    }
}
