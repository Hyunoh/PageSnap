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

    func testExtractReread() {
        // 괄호까지 넉넉히 읽은 결과에서 괄호 사이만
        XCTAssertEqual(HanjaSupport.extractReread("：（旅順）")?.text, "旅順")
        XCTAssertEqual(HanjaSupport.extractReread("号（遺墨）OH")?.enclosed, true)
        // 一을 하이픈으로 읽은 경우
        XCTAssertEqual(HanjaSupport.extractReread("（-日不讀書 口中生荊棘）.")?.text, "一日不讀書 口中生荊棘")
        // 괄호가 없으면 앞뒤 조각을 잘라 냄
        let partial = HanjaSupport.extractReread("E上天下唯我獨尊）OICI")
        XCTAssertEqual(partial?.text, "上天下唯我獨尊")
        XCTAssertEqual(partial?.enclosed, false)
        XCTAssertNil(HanjaSupport.extractReread("()"))
    }
}
