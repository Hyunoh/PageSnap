import XCTest
@testable import PageSnapCore

/// 실제 캡처에서 두 판독(여백 붙인 판독 / 원본 판독)이 갈린 사례로 검증한다.
final class ReadingArbiterTests: XCTestCase {
    func testWordDiffsFindsChangedWords() {
        let diffs = ReadingArbiter.wordDiffs(primary: "받고 순국할 때까지 루순(旅順)", alternate: "받고 순국할 때까지 뤼순(旅順)")
        XCTAssertEqual(diffs.count, 1)
        XCTAssertEqual(diffs[0].primary, "루순(旅順)")
        XCTAssertEqual(diffs[0].alternate, "뤼순(旅順)")
        XCTAssertEqual(diffs[0].primaryRange, 11..<17)
    }

    func testSpacingOnlyAndMissingWordsAreSkipped() {
        XCTAssertEqual(ReadingArbiter.wordDiffs(primary: "말했다.에서 괴테가", alternate: "말했다. 에서 괴테가"), [])
        // 한쪽에만 있는 낱말은 위치를 비교할 수 없어 뺀다
        XCTAssertEqual(ReadingArbiter.wordDiffs(primary: "이 상황이 됐을 때", alternate: "이 상황이 됐을"), [])
    }

    func testCoreStripsHanjaParenthesis() {
        let diff = ReadingArbiter.WordDiff(primaryRange: 11..<17, primary: "루순(旅順)", alternate: "뤼순(旅順)")
        let core = ReadingArbiter.core(of: diff)
        XCTAssertEqual(core?.primary, "루순")
        XCTAssertEqual(core?.alternate, "뤼순")
        XCTAssertEqual(core?.primaryRange, 11..<13)
    }

    func testBracketAndLatinOnlyDifferencesAreUndecidable() {
        // 낱말만 잘라 읽으면 겹낫표를 홑낫표로, I를 l로 잘못 읽는다
        XCTAssertNil(ReadingArbiter.core(of: .init(primaryRange: 0..<4, primary: "『흙』은", alternate: "「흙」은")))
        XCTAssertNil(ReadingArbiter.core(of: .init(primaryRange: 0..<2, primary: "AI", alternate: "Al")))
        // 따옴표는 판정한다 ("아!'" / "'아!'")
        XCTAssertNotNil(ReadingArbiter.core(of: .init(primaryRange: 0..<3, primary: "아!'", alternate: "'아!'")))
    }

    func testPrefersReadingCloserToIsolatedReread() {
        XCTAssertTrue(ReadingArbiter.prefersAlternate(reread: "뤼순(66.", primary: "루순", alternate: "뤼순"))
        XCTAssertTrue(ReadingArbiter.prefersAlternate(reread: "천상천하유아독존은 그", primary: "천상천하유아독촌은", alternate: "천상천하유아독존은"))
        XCTAssertFalse(ReadingArbiter.prefersAlternate(reread: ": 것과", primary: "것과", alternate: "것고"))
        XCTAssertFalse(ReadingArbiter.prefersAlternate(reread: ", 이", primary: "이", alternate: "0"))
        // 같으면 첫 번째 판독 유지
        XCTAssertFalse(ReadingArbiter.prefersAlternate(reread: "", primary: "루순", alternate: "뤼순"))
    }
}
