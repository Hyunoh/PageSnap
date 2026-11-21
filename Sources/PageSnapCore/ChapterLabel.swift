import Foundation

/// 장 번호 띠("제3장")의 다시 읽기 판정.
///
/// 어두운 둥근 상자 위의 흰 글자인 장 번호 띠는 쪽 전체 판독에서 "제장장", "제잠"처럼 읽힌다. 줄 상자만 잘라 다시 읽으면
/// "제3장"으로 바르게 나온다 (실제 session-20261117-205438 1·8·15쪽). 다시 읽을 줄을 좁게 고르고,
/// 결과는 "제N장/부" 꼴일 때만 받아들인다.
public enum ChapterLabel {
    /// 다시 읽을 후보: 앞뒤 공백을 뺀 글자가 "제"로 시작하고 6자 이하이며 숫자가 없는 줄.
    /// 꼬리글 "제3 | 1929년, …"처럼 긴 줄이나 숫자가 읽힌 줄은 후보가 아니다.
    public static func isRereadCandidate(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("제") && t.count <= 6 && !t.contains(where: \.isNumber)
    }

    /// 다시 읽은 결과가 "제3장"·"제 3 부" 꼴이면 공백을 정리한 "제3장", 아니면 nil.
    public static func accepted(_ reread: String) -> String? {
        let t = reread.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.range(of: #"^제\s?\d{1,3}\s?[장부]$"#, options: .regularExpression) != nil else { return nil }
        return "제" + t.dropFirst().filter { !$0.isWhitespace }
    }
}
