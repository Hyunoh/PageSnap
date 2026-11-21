import Foundation

/// 연도 사이 가운데점 다시 읽기 판정.
///
/// 원본 "1929·2000·2008"(가운데점)을 Vision이 언어 보정 때문에 "19292000•2008", "1929•20002008", "192920002008"처럼 붙여 읽는다
/// (실제 session-20261120-232140 10쪽 색 소제목, 12쪽 장 제목, 6장 꼬리글). 같은 줄 상자를 잘라 언어 보정을 끄고 ko-KR로 다시
/// 읽으면 "1929•2000•2008"이 나온다. 다시 읽기는 흔적(숫자가 붙었거나 숫자•숫자)이 있는 줄에만 하고, 숫자와 다른 글자가
/// 원래와 같을 때만 받아들인다.
public enum YearDots {
    /// 다시 읽을 후보: 8자리 이상 연속한 숫자가 1000~2099 범위 4자리 연도 둘 이상으로 나뉘거나, 숫자-"•"-숫자 패턴이 있다.
    public static func isCandidate(_ text: String) -> Bool {
        if text.range(of: #"\d•\d"#, options: .regularExpression) != nil { return true }
        var run = ""
        for c in text + " " {
            if c.isASCII, c.isNumber { run.append(c); continue }
            if run.count >= 8, run.count % 4 == 0, years(run) { return true }
            run = ""
        }
        return false
    }

    private static func years(_ digits: String) -> Bool {
        let chars = Array(digits)
        return stride(from: 0, to: chars.count, by: 4).allSatisfy {
            guard let y = Int(String(chars[$0..<$0 + 4])) else { return false }
            return (1000...2099).contains(y)
        }
    }

    /// 다시 읽은 결과를 받아들일 수 있으면 정리한 글자(줄 전체), 아니면 nil.
    /// - 구분 기호(· • . - 공백)를 뺀 숫자 순서와 숫자 아닌 글자가 원래와 같아야 한다 (구분 기호·공백 차이만 허용).
    /// - 정리: 연도 4자리 사이의 구분("•", 다시 읽기로 들어온 ".", "-", 공백)을 "·"로 바꾼다. 연도 4자리–구분–연도 4자리 꼴만
    ///   대상이라 원래 줄의 소수점("2.5")은 건드리지 않는다.
    /// - 정리한 결과에도 연도가 붙어 있으면(8자리 이상 숫자) 나아진 것이 없으므로 받아들이지 않는다.
    public static func accepted(original: String, reread: String) -> String? {
        let separators: Set<Character> = ["·", "•", ".", "-"]
        func digits(_ s: String) -> String { s.filter { $0.isASCII && $0.isNumber } }
        func others(_ s: String) -> String { s.filter { !($0.isASCII && $0.isNumber) && !$0.isWhitespace && !separators.contains($0) } }
        let r = reread.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty, digits(r) == digits(original), others(r) == others(original) else { return nil }
        var cleaned = r
        // 가운데점이 연달아 있는 "1929•2000•2008"은 겹치는 쌍이 있어 앞에서부터 반복해서 바꾼다
        while let range = cleaned.range(of: #"(?<=\d{4})\s*[•·.\-]\s*(?=\d{4})"#, options: .regularExpression) {
            cleaned.replaceSubrange(range, with: "\u{0}")
        }
        cleaned = cleaned.replacingOccurrences(of: "\u{0}", with: "·")
        guard !hasGluedYears(cleaned) else { return nil }
        return cleaned
    }

    private static func hasGluedYears(_ text: String) -> Bool {
        var run = ""
        for c in text + " " {
            if c.isASCII, c.isNumber { run.append(c); continue }
            if run.count >= 8, years(String(run.prefix(run.count / 4 * 4))) { return true }
            run = ""
        }
        return false
    }
}
