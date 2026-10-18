import XCTest
@testable import PageSnapCore

final class HanjaSupportTests: XCTestCase {
    func testIdeographRatio() {
        XCTAssertEqual(HanjaSupport.ideographRatio("旅順"), 1)
        XCTAssertEqual(HanjaSupport.ideographRatio("一日不讀書 口中生荊棘"), 1)
        XCTAssertEqual(HanjaSupport.ideographRatio("트"), 0)
        XCTAssertEqual(HanjaSupport.ideographRatio("1k, E"), 0)
        XCTAssertEqual(HanjaSupport.ideographRatio(""), 0)
    }

    func testParentheticalRanges() {
        let text = "뤼순(1k, E) 감옥에 수감되어 쓴 유묵(트)에서 (    ) 비롯된 말이다（遺墨）."
        let segments = HanjaSupport.parentheticalRanges(in: text).map { String(text[$0]) }
        XCTAssertEqual(segments, ["1k, E", "트", "遺墨"])
    }

    func testLongParenthesisIsSkipped() {
        let text = "(이 괄호 안의 문장은 한자 병기가 아니라 긴 설명이므로 다시 읽지 않는다)"
        XCTAssertTrue(HanjaSupport.parentheticalRanges(in: text).isEmpty)
    }

    func testShouldReplace() {
        XCTAssertTrue(HanjaSupport.shouldReplace(original: "1k, E", candidate: "旅順"))
        XCTAssertTrue(HanjaSupport.shouldReplace(original: "트", candidate: "遺墨"))
        XCTAssertTrue(HanjaSupport.shouldReplace(original: "-ET 콤 7소변제", candidate: "一日不讀書 口中生荊棘"))
        // 이미 한자로 읽은 구간
        XCTAssertFalse(HanjaSupport.shouldReplace(original: "旅順", candidate: "旅顺"))
        // 한자가 아닌 결과
        XCTAssertFalse(HanjaSupport.shouldReplace(original: "주석", candidate: "주석"))
        XCTAssertFalse(HanjaSupport.shouldReplace(original: "2026", candidate: ""))
        // 길이가 너무 다름
        XCTAssertFalse(HanjaSupport.shouldReplace(original: "트", candidate: "一日不讀書口中生荊棘"))
    }

    func testApplyReplacementsFromEnd() {
        let text = "뤼순(1k, E) 유묵(트)"
        let ranges = HanjaSupport.parentheticalRanges(in: text)
        let fixed = HanjaSupport.apply([(ranges[0], "旅順"), (ranges[1], "遺墨")], to: text)
        XCTAssertEqual(fixed, "뤼순(旅順) 유묵(遺墨)")
    }
}
