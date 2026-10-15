import XCTest
@testable import PageSnapCore

final class StabilityDetectorTests: XCTestCase {
    private func frame(_ v: UInt8) -> GrayFrame { .filled(width: 16, height: 16, value: v) }

    func testBecomesStableAfterRequiredSamples() {
        var d = StabilityDetector(requiredStableSamples: 2)
        XCTAssertFalse(d.feed(frame(0)))    // 첫 샘플: 비교 대상 없음
        XCTAssertFalse(d.feed(frame(120)))  // 변화 중
        XCTAssertFalse(d.feed(frame(200)))  // 변화 중
        XCTAssertFalse(d.feed(frame(200)))  // 1회 동일
        XCTAssertTrue(d.feed(frame(200)))   // 2회 연속 동일 → 안정
        XCTAssertTrue(d.isStable)
    }

    func testChangeResetsStableCount() {
        var d = StabilityDetector(requiredStableSamples: 2)
        d.feed(frame(10))
        d.feed(frame(10))
        XCTAssertEqual(d.stableCount, 1)
        d.feed(frame(250))
        XCTAssertEqual(d.stableCount, 0)
        XCTAssertFalse(d.isStable)
    }

    func testResetForgetsPreviousFrame() {
        var d = StabilityDetector(requiredStableSamples: 1)
        d.feed(frame(10))
        d.reset()
        XCTAssertFalse(d.feed(frame(10)))
        XCTAssertTrue(d.feed(frame(10)))
    }
}

final class PageTurnPolicyTests: XCTestCase {
    func testNewPageIsSaved() {
        let p = PageTurnPolicy(maxRetries: 2)
        XCTAssertEqual(p.decide(sameAsLastSaved: false, retriesSoFar: 0), .save)
        XCTAssertEqual(p.decide(sameAsLastSaved: false, retriesSoFar: 2), .save)
    }

    func testRetriesThenFinishes() {
        let p = PageTurnPolicy(maxRetries: 2)
        XCTAssertEqual(p.decide(sameAsLastSaved: true, retriesSoFar: 0), .retry(attempt: 1))
        XCTAssertEqual(p.decide(sameAsLastSaved: true, retriesSoFar: 1), .retry(attempt: 2))
        XCTAssertEqual(p.decide(sameAsLastSaved: true, retriesSoFar: 2), .finish)
    }

    func testZeroRetriesFinishesImmediately() {
        let p = PageTurnPolicy(maxRetries: 0)
        XCTAssertEqual(p.decide(sameAsLastSaved: true, retriesSoFar: 0), .finish)
    }
}
