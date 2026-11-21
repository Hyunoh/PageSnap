import Foundation

/// 낱말 가운데서 줄이 바뀐 곳("레버 / 리지와")을 책 전체 어휘로 알아본다.
///
/// 이 책은 글자 단위로 줄을 바꿔 "가 / 격의", "증 / 폭시켰다" 같은 줄바꿈이 많다. 줄을 이을 때 공백을 넣으면 "가 격의"가 된다.
/// 책 본문 줄의 안쪽 낱말(줄 첫·끝 낱말은 잘린 조각일 수 있어 뺀다)에서 한글 덩어리를 모아 두고, 줄바꿈 앞뒤 조각을 붙인 글자로
/// 시작하는 낱말이 책 어디엔가 있으면 한 낱말로 본다. 단, "앞 조각 뒷 조각"이 띄어 쓴 이웃 낱말로 책에 나온 적이 있으면
/// ("자산 / 가격을") 붙이지 않는다. 사전 없이 이 책 자신의 낱말만 쓴다 (LLM·네트워크 금지).
struct JoinVocabulary: Sendable {
    /// 안쪽 낱말 앞쪽 한글 덩어리의 모든 접두(2글자 이상)
    private var prefixes: Set<String> = []
    /// 띄어 쓴 이웃 안쪽 낱말 쌍: "앞 덩어리 뒷 덩어리 앞 2글자"
    private var pairs: Set<String> = []

    static let empty = JoinVocabulary()
    private init() {}

    /// - Parameter lines: 책 전체 본문 줄 글자 (그림 글자·지운 줄 제외)
    init(lines: [String]) {
        for line in lines {
            let words = line.split(whereSeparator: \.isWhitespace).dropFirst().dropLast()
            var previous: String?
            for word in words {
                guard let chunk = Self.leadingHangul(String(word)) else { previous = nil; continue }
                let chars = Array(chunk)
                if chars.count >= 2 { for n in 2...chars.count { prefixes.insert(String(chars[0..<n])) } }
                if let previous { pairs.insert(previous + " " + String(chars.prefix(2))) }
                previous = chunk
            }
        }
    }

    /// 받침 규칙: 앞 줄 끝 한글 덩어리의 마지막 음절이 ㅆ받침(했·였·었·있·졌·췄·됐…)이거나 '으'이고 다음 줄이 한글로 시작하면 한 낱말이다.
    /// ㅆ받침이나 '으'로 끝나는 낱말은 없어서(실제 session-20261120-232140 손 판정 101곳 중 ㅆ받침·'으' 줄바꿈은 모두 낱말 중간)
    /// 책 어휘가 없어도 붙인다. 호출하는 쪽이 앞 줄이 꽉 찼는지 먼저 본다.
    static func finalForcesJoin(_ previous: String, _ next: String) -> Bool {
        guard let left = trailingHangul(previous.trimmingCharacters(in: .whitespaces)), let last = left.last,
              leadingHangul(next.trimmingCharacters(in: .whitespaces)) != nil,
              let v = last.unicodeScalars.first?.value, last.unicodeScalars.count == 1 else { return false }
        return last == "으" || (0xAC00...0xD7A3).contains(v) && (v - 0xAC00) % 28 == 20
    }

    static func leadingHangul(_ s: String) -> String? {
        let chunk = String(s.prefix { $0.isHangulSyllable })
        return chunk.isEmpty ? nil : chunk
    }

    static func trailingHangul(_ s: String) -> String? {
        let chunk = String(s.reversed().prefix { $0.isHangulSyllable }.reversed())
        return chunk.isEmpty ? nil : chunk
    }

    /// 앞 줄 끝과 다음 줄 앞이 한 낱말인지 (호출하는 쪽이 앞 줄이 꽉 찼는지 먼저 본다).
    func joins(_ previous: String, _ next: String) -> Bool {
        if Self.finalForcesJoin(previous, next) { return true }
        guard let left = Self.trailingHangul(previous.trimmingCharacters(in: .whitespaces)),
              let right = Self.leadingHangul(next.trimmingCharacters(in: .whitespaces)) else { return false }
        let head = String(right.prefix(2))
        if pairs.contains(left + " " + head) { return false }
        return prefixes.contains(left + head)
    }
}

extension Character {
    var isHangulSyllable: Bool {
        unicodeScalars.count == 1 && (0xAC00...0xD7A3).contains(unicodeScalars.first!.value)
    }
}
