import Foundation

/// 한자 보정 규칙. 한국어 인식 모델은 한자를 읽지 못해 엉뚱한 글자로 바꾸므로,
/// 괄호 안의 짧은 구간(한국어 책에서 한자를 병기하는 위치)을 한자 모델로 다시 읽어 바꿔 넣는다.
public enum HanjaSupport {
    /// 다시 읽을 괄호 안 구간의 최대 길이
    public static let maxSegmentLength = 20

    /// 한자(CJK 통합 한자, 확장 A, 호환 한자) 여부.
    public static func isIdeograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF, 0x20000...0x2A6DF: return true
        default: return false
        }
    }

    /// 공백·문장부호를 뺀 글자 중 한자 비율 (0~1).
    public static func ideographRatio(_ text: String) -> Double {
        let scalars = text.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.punctuationCharacters.contains($0)
        }
        guard !scalars.isEmpty else { return 0 }
        return Double(scalars.filter(isIdeograph).count) / Double(scalars.count)
    }

    /// 괄호 `( )`, `（ ）` 안의 구간(괄호 제외). 비어 있거나 너무 긴 구간은 뺀다.
    public static func parentheticalRanges(in text: String) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        var openIndex: String.Index?
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c == "(" || c == "（" {
                openIndex = text.index(after: i)
            } else if (c == ")" || c == "）"), let start = openIndex {
                let range = start..<i
                let length = text[range].count
                if length > 0, length <= maxSegmentLength,
                   !text[range].trimmingCharacters(in: .whitespaces).isEmpty {
                    result.append(range)
                }
                openIndex = nil
            }
            i = text.index(after: i)
        }
        return result
    }

    /// 한자 모델로 다시 읽은 결과로 바꿀지 판단한다.
    /// - Parameters:
    ///   - original: 한국어 모델이 읽은 괄호 안 글자
    ///   - candidate: 한자 모델이 같은 위치를 다시 읽은 글자
    public static func shouldReplace(original: String, candidate: String) -> Bool {
        let cand = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cand.isEmpty else { return false }
        // 이미 한자로 잘 읽었으면 그대로 둔다
        if ideographRatio(original) >= 0.6 { return false }
        // 다시 읽은 결과가 대부분 한자여야 한다 (한글 구간을 한자 모델이 억지로 읽은 경우를 거른다)
        guard ideographRatio(cand) >= 0.6 else { return false }
        // 길이가 터무니없이 다르면 다른 구간을 읽은 것
        let originalCount = original.filter { !$0.isWhitespace }.count
        let candidateCount = cand.filter { !$0.isWhitespace }.count
        return candidateCount <= max(originalCount * 2, originalCount + 4)
    }

    /// 한자 모델이 다시 읽은 글자에서 괄호 안 한자만 꺼낸다.
    /// - Returns: `enclosed`는 괄호가 양쪽 다 찍혀 구간 전체를 읽었다고 볼 수 있는지.
    ///   괄호가 없으면 앞뒤의 한자 아닌 글자(여백에 걸린 조각)를 잘라 낸다.
    public static func extractReread(_ text: String) -> (text: String, enclosed: Bool)? {
        let opens: Set<Character> = ["(", "（"], closes: Set<Character> = [")", "）"]
        var body = Substring(text)
        var enclosed = false
        if let open = text.firstIndex(where: { opens.contains($0) }),
           let close = text[text.index(after: open)...].firstIndex(where: { closes.contains($0) }) {
            body = text[text.index(after: open)..<close]
            enclosed = true
        }
        // 한자 모델은 一(한 일)을 하이픈·장음 기호로 읽기도 한다
        var scalars = Array(body.unicodeScalars)
        for i in scalars.indices where "-‐–—ー－".unicodeScalars.contains(scalars[i]) {
            let neighbors = [i > 0 ? scalars[i - 1] : nil, i + 1 < scalars.count ? scalars[i + 1] : nil].compactMap { $0 }
            if neighbors.contains(where: isIdeograph) { scalars[i] = "一" }
        }
        if !enclosed {
            while let f = scalars.first, !isIdeograph(f) { scalars.removeFirst() }
            while let l = scalars.last, !isIdeograph(l) { scalars.removeLast() }
        }
        let result = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : (result, enclosed)
    }

    /// 원문의 구간들을 바꿔 새 문자열을 만든다. 빈 구간은 그 위치에 끼워 넣는다. 겹치는 구간은 앞의 것만 적용한다.
    public static func apply(_ replacements: [(range: Range<String.Index>, text: String)], to text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        // 같은 위치면 끼워 넣기(빈 구간)를 먼저
        let ordered = replacements.sorted {
            $0.range.lowerBound != $1.range.lowerBound ? $0.range.lowerBound < $1.range.lowerBound : $0.range.isEmpty && !$1.range.isEmpty
        }
        for item in ordered {
            guard item.range.lowerBound >= cursor else { continue }
            result += text[cursor..<item.range.lowerBound]
            result += item.text
            cursor = item.range.upperBound
        }
        result += text[cursor...]
        return result
    }
}
