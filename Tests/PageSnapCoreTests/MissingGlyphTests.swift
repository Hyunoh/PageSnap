import XCTest
@testable import PageSnapCore

final class MissingGlyphTests: XCTestCase {
    /// 실제 인식값(13쪽 "…때까지 뤼순(旅順)"): "뤼"가 빠지고 "순" 상자가 두 글자 폭
    func testWideGlyphAfterSpace() {
        let text = Array("체포된 뒤, 사형 선고를 받고 순국할 때까지 순(Hk E)")
        let missing = text.lastIndex(of: "순")!
        // 실측 비율: 낱말 안 글자 1배(0.013), 낱말 첫 글자는 공백 폭이 섞여 약 1.5배, 빠진 자리는 2.2배
        var glyphs: [(offset: Int, char: Character, previous: Character?, width: Double)] = []
        for (i, c) in text.enumerated() where MissingGlyph.isHangulSyllable(c) {
            let previous: Character? = i > 0 ? text[i - 1] : nil
            let w = i == missing ? 0.0287 : (previous == " " ? 0.0195 : 0.013)
            glyphs.append((i, c, previous, w))
        }
        XCTAssertEqual(MissingGlyph.wideGlyphOffsets(glyphs), [missing])
    }

    func testLineStartAndOrdinaryWordStartsAreNotWide() {
        let glyphs: [(offset: Int, char: Character, previous: Character?, width: Double)] = [
            (0, "자", nil, 0.026),  // 줄 첫 글자는 원래 넓다
            (1, "본", "자", 0.013), (2, "주", "본", 0.013), (3, "의", "주", 0.013),
            (5, "는", " ", 0.020), (6, "끊", "는", 0.013), (8, "임", " ", 0.023),
            (9, "없", "임", 0.013), (11, "이", " ", 0.019), (12, "소", "이", 0.012)
        ]
        XCTAssertEqual(MissingGlyph.wideGlyphOffsets(glyphs), [])
    }

    func testRecoverFromReread() {
        XCTAssertEqual(MissingGlyph.recover(reread: "뤼순(#", char: "순", previous: " ", next: "(")?.text, "뤼")
        XCTAssertEqual(MissingGlyph.recover(reread: "뤼순(#", char: "순", previous: " ", next: "(")?.side, .before)
        XCTAssertEqual(MissingGlyph.recover(reread: "퀭하", char: "퀭", previous: " ", next: "니")?.side, .after)
        // 옆 글자를 한 번 더 읽은 경우는 거름
        XCTAssertNil(MissingGlyph.recover(reread: "까지", char: "까", previous: "때", next: "지"))
        XCTAssertNil(MissingGlyph.recover(reread: "4순(1", char: "순", previous: " ", next: "("))
        XCTAssertNil(MissingGlyph.recover(reread: "뤼순국", char: "순", previous: " ", next: "국"))
    }

    func testRecoverFromAlternativeCandidate() {
        let top = "선고를 받고 순국할 때까지 순(Hk E)"
        let offset = Array(top).firstIndex(of: "(")! - 1
        XCTAssertEqual(MissingGlyph.recover(alternative: "선고를 받고 순국할 때까지 뤼순(HE)", top: top, offset: offset), "뤼")
        XCTAssertNil(MissingGlyph.recover(alternative: "선고를 받고 순국할 때까지 순(H E)", top: top, offset: offset))
    }

    func testInsertionAppliedWithHanjaReplacement() {
        let text = "때까지 순(Hk E) 감옥"
        let s = text.firstIndex(of: "순")!
        let open = text.index(after: text.firstIndex(of: "(")!)
        let close = text.firstIndex(of: ")")!
        let result = HanjaSupport.apply([(range: open..<close, text: "旅順"), (range: s..<s, text: "뤼")], to: text)
        XCTAssertEqual(result, "때까지 뤼순(旅順) 감옥")
    }
}
