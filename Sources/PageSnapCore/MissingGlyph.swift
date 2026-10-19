import Foundation

/// 빠진 한글 글자 복구 규칙. 한국어 인식 모델은 "뤼", "퀭"처럼 드물게 쓰이는 글자를 건너뛰기도 한다.
/// 이때 바로 옆 글자의 상자가 두 글자 폭으로 넓어지므로(예: "뤼순" → "순" 상자가 2배 폭),
/// 넓은 글자를 찾아 그 자리를 다시 읽거나 다른 인식 후보에서 빠진 글자를 찾아 끼워 넣는다.
public enum MissingGlyph {
    /// 낱말 안 글자: 같은 종류 중앙값의 이 배수 이상이면 글자가 빠진 자리로 본다
    public static let innerRatio = 1.6
    /// 낱말 첫 글자: 인식 상자가 앞 공백 폭을 품어 원래 넓으므로, 낱말 첫 글자끼리 비교한다
    public static let wordStartRatio = 1.35

    public static func isHangulSyllable(_ c: Character) -> Bool {
        guard let s = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        return (0xAC00...0xD7A3).contains(s.value)
    }

    /// 폭이 넓은 한글 글자의 위치. 글자 상자 폭은 앞 글자에 따라 기준이 달라서
    /// 낱말 안 글자(앞이 한글)와 낱말 첫 글자(앞이 공백)를 따로 비교한다.
    /// 줄 첫 글자, 문장부호·숫자 뒤 글자는 상자가 불규칙해 보지 않는다.
    /// - Parameter glyphs: (글자 위치, 글자, 앞 글자, 상자 폭)
    public static func wideGlyphOffsets(_ glyphs: [(offset: Int, char: Character, previous: Character?, width: Double)]) -> [Int] {
        let hangul = glyphs.filter { isHangulSyllable($0.char) && $0.width > 0 }
        let inner = hangul.filter { $0.previous.map(isHangulSyllable) ?? false }
        let wordStart = hangul.filter { $0.previous == " " }
        func wide(_ group: [(offset: Int, char: Character, previous: Character?, width: Double)], ratio: Double, minCount: Int) -> [Int] {
            guard group.count >= minCount else { return [] }
            let widths = group.map(\.width).sorted()
            let median = widths[widths.count / 2]
            return group.filter { $0.width >= ratio * median }.map(\.offset)
        }
        return (wide(inner, ratio: innerRatio, minCount: 5) + wide(wordStart, ratio: wordStartRatio, minCount: 3)).sorted()
    }

    public enum Side: Equatable, Sendable {
        case before
        case after
    }

    /// 넓은 글자 자리를 잘라 다시 읽은 결과에서 빠진 글자를 찾는다.
    /// 원래 글자가 들어 있는 연속된 한글 덩어리가 정확히 2자일 때만 받아들인다.
    /// 괄호·기호 너머의 조각(옆 한자를 한글로 잘못 읽은 "뤼순(※효"의 "효" 등)은 보지 않는다.
    /// 옆 글자를 한 번 더 읽은 경우("까" 자리에서 "까지")는 거른다.
    /// - Parameters:
    ///   - reread: 잘라 낸 자리를 다시 읽은 글자
    ///   - char: 원래 인식된 (넓은) 글자
    ///   - previous: 원문에서 바로 앞 글자
    ///   - next: 원문에서 바로 뒤 글자
    public static func recover(reread: String, char: Character, previous: Character?, next: Character?)
        -> (text: String, side: Side)? {
        let runs = reread.split { !isHangulSyllable($0) }.filter { $0.contains(char) }
        guard runs.count == 1, let run = runs.first, run.count == 2 else { return nil }
        let a = run[run.startIndex], b = run[run.index(after: run.startIndex)]
        if b == char, a != char, a != previous { return (String(a), .before) }
        if a == char, b != char, b != next { return (String(b), .after) }
        return nil
    }

    /// 다른 인식 후보에서 빠진 글자를 찾는다. 후보에 (앞 문맥 + X + 글자 + 뒤 문맥)이 있으면 X.
    /// - Parameters:
    ///   - alternative: 다른 후보 문자열
    ///   - top: 1순위 후보
    ///   - offset: 넓은 글자의 위치 (`top` 안)
    public static func recover(alternative: String, top: String, offset: Int) -> String? {
        let chars = Array(top)
        guard chars.indices.contains(offset) else { return nil }
        let left = String(chars[max(0, offset - 3)..<offset])
        let right = String(chars[offset..<min(chars.count, offset + 2)])
        var search = alternative.startIndex
        while let found = alternative.range(of: left, range: search..<alternative.endIndex) {
            let x = found.upperBound
            if x < alternative.endIndex, isHangulSyllable(alternative[x]),
               alternative[alternative.index(after: x)...].hasPrefix(right) {
                return String(alternative[x])
            }
            search = alternative.index(after: found.lowerBound)
        }
        return nil
    }
}

/// 다른 문자로 잘못 읽힌 한글 글자. 한국어·영어를 함께 인식하면 "이"를 숫자 "0"으로 읽는 것처럼
/// 한글 낱말 안에 숫자·영문 한 글자가 끼어든다 ("말이" → "말0"). 그 자리만 한국어 모델로 다시 읽어 바꾼다.
extension MissingGlyph {
    static func isASCIIAlphanumeric(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber)
    }

    /// 한글 바로 뒤에 홀로 끼어든 숫자·영문 한 글자의 위치.
    /// 숫자·영문이 이어진 경우("2026년", "AI", "7가지")는 진짜 숫자·영문이므로 보지 않는다.
    public static func misreadOffsets(in text: String) -> [Int] {
        let chars = Array(text)
        return chars.indices.filter { i in
            guard isASCIIAlphanumeric(chars[i]), i > 0, isHangulSyllable(chars[i - 1]) else { return false }
            if i + 1 < chars.count, isASCIIAlphanumeric(chars[i + 1]) { return false }
            return true
        }
    }

    /// 그 자리를 한국어 모델로 다시 읽은 결과에서 바꿔 넣을 한글.
    /// 앞 글자와 함께 읽혔으면("말이") 앞 글자 바로 뒤 글자, 한 글자만 읽혔으면("이") 그 글자.
    /// - Parameters:
    ///   - reread: 잘못 읽힌 글자 자리를 다시 읽은 글자
    ///   - previous: 원문에서 바로 앞 한글
    public static func replacement(reread: String, previous: Character) -> Character? {
        let runs = reread.split { !isHangulSyllable($0) }
        for run in runs {
            let chars = Array(run)
            if let i = chars.firstIndex(of: previous), i + 1 < chars.count { return chars[i + 1] }
        }
        if runs.count == 1, let run = runs.first, run.count == 1, run.first != previous { return run.first }
        return nil
    }
}
