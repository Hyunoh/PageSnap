import Foundation

/// 같은 쪽을 두 번 읽은 결과(여백 붙인 판독 / 원본 판독)가 다른 낱말을 가려낸다.
///
/// Vision의 줄 인식기는 줄 전체를 한 글자 순서로 해석하므로, 긴 문맥 속에서 드문 글자("뤼")를 흔한 글자("루")로
/// 바꾸거나 경계선에 걸린 글자를 입력의 작은 차이에 따라 다르게 읽는다. 두 판독이 다른 낱말만 따로 잘라
/// 문맥 없이 다시 읽으면 글자 모양 그대로 읽히므로, 그 결과에 더 가까운 쪽을 고른다.
public enum ReadingArbiter {
    public struct WordDiff: Equatable, Sendable {
        /// `primary` 안의 글자 위치 (Character 단위)
        public var primaryRange: Range<Int>
        public var primary: String
        public var alternate: String
    }

    private struct Word {
        var text: String
        var range: Range<Int>
    }

    private static func words(_ text: String) -> [Word] {
        var result: [Word] = []
        var start: Int?
        var current = ""
        for (i, c) in zip(0..., text) {
            if c == " " {
                if let s = start { result.append(Word(text: current, range: s..<i)) }
                start = nil
                current = ""
            } else {
                if start == nil { start = i }
                current.append(c)
            }
        }
        if let s = start { result.append(Word(text: current, range: s..<text.count)) }
        return result
    }

    /// 두 판독에서 서로 다른 낱말 묶음. 한쪽에만 있는 낱말(끼어들거나 빠진 낱말)과
    /// 띄어쓰기만 다른 경우는 판정할 수 없어 뺀다.
    public static func wordDiffs(primary: String, alternate: String) -> [WordDiff] {
        let a = words(primary), b = words(alternate)
        guard !a.isEmpty, !b.isEmpty else { return [] }
        // 낱말 단위 최장 공통 부분열
        var lcs = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lcs[i][j] = a[i].text == b[j].text ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var diffs: [WordDiff] = []
        var i = 0, j = 0
        var groupA: [Word] = [], groupB: [Word] = []
        func flush() {
            defer { groupA = []; groupB = [] }
            guard let first = groupA.first, let last = groupA.last, !groupB.isEmpty else { return }
            let p = groupA.map(\.text).joined(separator: " ")
            let q = groupB.map(\.text).joined(separator: " ")
            guard p.filter({ !$0.isWhitespace }) != q.filter({ !$0.isWhitespace }) else { return }
            diffs.append(WordDiff(primaryRange: first.range.lowerBound..<last.range.upperBound, primary: p, alternate: q))
        }
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i].text == b[j].text {
                flush()
                i += 1
                j += 1
            } else if j >= b.count || (i < a.count && lcs[i + 1][j] >= lcs[i][j + 1]) {
                groupA.append(a[i])
                i += 1
            } else {
                groupB.append(b[j])
                j += 1
            }
        }
        flush()
        return diffs
    }

    /// 낱말만 따로 읽어도 가릴 수 없는 차이: 겹낫표·홑낫표 종류(『』「」), 영문 글자(I/l, 대소문자).
    /// 낱말만 잘라 읽으면 오히려 이 부분이 덜 정확하므로 첫 번째 판독을 유지한다.
    static let undecidable = CharacterSet(charactersIn: "「」『』").union(CharacterSet(charactersIn: "A"..."Z")).union(CharacterSet(charactersIn: "a"..."z"))

    /// 두 낱말 묶음에서 실제로 다른 부분을, 공백·괄호로 끊기는 글자 덩어리까지 넓혀 돌려준다.
    /// "루순(旅順)" / "뤼순(旅順)" → "루순" / "뤼순" (괄호 안 한자는 따로 보정하므로 떼어 낸다).
    /// 판정할 수 없는 차이뿐이면 nil.
    public static func core(of diff: WordDiff) -> WordDiff? {
        let p = Array(diff.primary), q = Array(diff.alternate)
        var prefix = 0
        while prefix < min(p.count, q.count), p[prefix] == q[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(p.count, q.count) - prefix, p[p.count - 1 - suffix] == q[q.count - 1 - suffix] { suffix += 1 }
        let changed = unmatched(Array(p[prefix..<(p.count - suffix)]), Array(q[prefix..<(q.count - suffix)]))
        guard !changed.isEmpty,
              !changed.allSatisfy({ $0.unicodeScalars.allSatisfy(undecidable.contains) }) else { return nil }
        // 덩어리 경계: 공백과 괄호
        func isBoundary(_ c: Character) -> Bool { c == " " || "()（）".contains(c) }
        var start = prefix
        while start > 0, !isBoundary(p[start - 1]) { start -= 1 }
        var endP = p.count - suffix, endQ = q.count - suffix
        while endP < p.count, !isBoundary(p[endP]) { endP += 1; endQ += 1 }
        let coreP = String(p[start..<endP]), coreQ = String(q[start..<max(start, endQ)])
        guard !coreP.isEmpty, coreP != coreQ else { return nil }
        let lower = diff.primaryRange.lowerBound + start
        return WordDiff(primaryRange: lower..<(lower + coreP.count), primary: coreP, alternate: coreQ)
    }

    /// 글자 단위 최장 공통 부분열에 들지 않는 글자들 (양쪽 모두). "『흙』" / "「흙」" → 『』「」
    static func unmatched(_ a: [Character], _ b: [Character]) -> [Character] {
        var lcs = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var result: [Character] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] { i += 1; j += 1 }
            else if j >= b.count || (i < a.count && lcs[i + 1][j] >= lcs[i][j + 1]) { result.append(a[i]); i += 1 }
            else { result.append(b[j]); j += 1 }
        }
        return result
    }

    /// 문맥 없이 다시 읽은 결과가 두 번째 판독에 더 가까우면 true. 같으면 첫 번째 판독을 유지한다.
    public static func prefersAlternate(reread: String, primary: String, alternate: String) -> Bool {
        let r = Array(reread.filter { !$0.isWhitespace })
        guard !r.isEmpty else { return false }
        let p = Array(primary.filter { !$0.isWhitespace }), q = Array(alternate.filter { !$0.isWhitespace })
        return editDistance(r, q) < editDistance(r, p)
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
