import Foundation

/// 책 제목·저자로 잘못 읽힌 글자를 바로잡는다.
///
/// 표지·속표지의 장식 글꼴은 문자 인식이 체계적으로 틀려("독서의" → "독설의") 두 번 읽어도 가릴 수 없다.
/// 사용자가 확인한 제목·저자와 한두 글자만 다른 구간을 찾아, 다른 글자가 모양이 비슷한 한글
/// (초성·중성·종성 중 하나만 다름: 서↔설, 루↔뤼)일 때만 그 글자를 바꾼다.
/// "독서의 기쁨"처럼 전혀 다른 글자가 섞인 구간은 건드리지 않는다. 원문의 줄바꿈·띄어쓰기는 유지한다.
public enum TitleCorrection {
    /// 공백을 뺀 기준 글자 수가 이보다 짧으면 쓰지 않는다 (짧은 이름은 우연히 비슷한 낱말이 많다)
    public static let minLength = 3

    /// 고칠 수 있는 글자 수: 6자 미만은 1자, 그 이상은 2자
    static func maxMismatches(forLength n: Int) -> Int { n < 6 ? 1 : 2 }

    /// 한글 음절 두 개의 자모 차이 (초성·중성·종성 중 다른 개수, 0~3). 한글이 아니면 nil.
    public static func jamoDistance(_ a: Character, _ b: Character) -> Int? {
        guard let x = syllable(a), let y = syllable(b) else { return nil }
        return (x.0 != y.0 ? 1 : 0) + (x.1 != y.1 ? 1 : 0) + (x.2 != y.2 ? 1 : 0)
    }

    private static func syllable(_ c: Character) -> (Int, Int, Int)? {
        guard c.unicodeScalars.count == 1, let s = c.unicodeScalars.first, (0xAC00...0xD7A3).contains(s.value) else { return nil }
        let code = Int(s.value) - 0xAC00
        return (code / 588, (code % 588) / 28, code % 28)
    }

    /// `text` 안에서 기준 문자열들(제목, 저자)과 거의 같은 구간의 틀린 글자를 바꾼다.
    /// 표지처럼 제목이 낱말별로 흩어져 놓인 경우를 위해, 한 줄 전체가 제목의 한 낱말(3자 이상)과
    /// 거의 같을 때도 고친다 (긴 본문 줄 속의 낱말은 건드리지 않는다).
    public static func correct(_ text: String, references: [String]) -> String {
        var chars = Array(text)
        for reference in references {
            let ref = Array(reference.filter { !$0.isWhitespace })
            guard ref.count >= minLength else { continue }
            let positions = chars.indices.filter { !chars[$0].isWhitespace }
            var start = 0
            while start + ref.count <= positions.count {
                if let fixes = lookalike(positions[start..<(start + ref.count)].map { chars[$0] }, ref) {
                    for (k, c) in fixes { chars[positions[start + k]] = c }
                    start += ref.count
                } else {
                    start += 1
                }
            }
        }
        // 한 줄 전체가 제목·저자의 한 낱말인 경우
        let words = references.flatMap { $0.split(whereSeparator: \.isWhitespace).map(Array.init) }.filter { $0.count >= minLength }
        var lineStart = 0
        while lineStart < chars.count {
            let lineEnd = chars[lineStart...].firstIndex(of: "\n") ?? chars.count
            let positions = (lineStart..<lineEnd).filter { !chars[$0].isWhitespace }
            for word in words where positions.count == word.count {
                if let fixes = lookalike(positions.map { chars[$0] }, word) {
                    for (k, c) in fixes { chars[positions[k]] = c }
                    break
                }
            }
            lineStart = lineEnd + 1
        }
        return String(chars)
    }

    /// 같은 길이의 두 글자열이 모양이 비슷한 한글 몇 자만 다르면 고칠 글자들 (위치, 기준 글자). 같거나 다르면 nil.
    private static func lookalike(_ window: [Character], _ ref: [Character]) -> [(Int, Character)]? {
        let limit = maxMismatches(forLength: ref.count)
        var fixes: [(Int, Character)] = []
        for k in ref.indices where window[k] != ref[k] {
            // 모양이 비슷한 한글끼리만 (자모 하나 차이)
            guard let d = jamoDistance(window[k], ref[k]), d <= 1, fixes.count < limit else { return nil }
            fixes.append((k, ref[k]))
        }
        return fixes.isEmpty || fixes.count == ref.count ? nil : fixes
    }

    /// 제목·저자 목록 (비어 있는 것은 뺀다)
    public static func references(title: String, author: String) -> [String] {
        [title, author].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
