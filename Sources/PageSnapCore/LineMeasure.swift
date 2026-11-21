import Foundation

/// 줄 하나의 획 굵기를 원본 회색조 화소에서 잰다.
///
/// 굵은 고딕 소제목은 본문보다 작은 크기로 조판되어 크기만으로는 "작은 글씨"와 구별되지 않는다. 획 굵기는 글자 크기와 별개라서
/// 굵은 글씨를 알아보는 흔적이 된다. 잉크 화소 수 ÷ 잉크 경계 수(오른쪽·아래 이웃이 잉크가 아닌 화소)로 재면 대략 획의
/// 두께(px)가 된다.
///
/// 실측(session-20261120-232140, 46쪽 Retina 1084×1610): 이 측정 방식(상자 둘레 배경, 최대 대비의 절반 기준)으로 본문 줄 965개의
/// 획 굵기 중앙값은 1.79px, 굵지 않은 줄의 90%가 1.86px 이하이고 최대는 2.27px이다(짧은 인용 `"이번에는 다르다."` 2.27, 그림 속
/// 글자·"자료:" 줄 2.0~2.4). 굵은 고딕 소제목·항목 제목·장 제목은 본문에서 모두 2.56px 이상이다. 그래서 책 본문 줄 중앙값의 1.35배
/// (1.79 × 1.35 ≈ 2.42)를 굵음의 기준으로 삼는다 (`boldRatio`): 굵지 않은 최대(2.27)와 굵은 최소(2.56) 사이다.
/// 이 간격은 좁은 편이라 다른 책에서는 다시 확인해야 한다.
public enum StrokeMeter {
    /// 책 본문 줄 획 굵기 중앙값의 이 배수 이상이면 굵은 줄
    public static let boldRatio = 1.35

    /// - Parameters:
    ///   - gray: 8bit 회색조 화소, 윗줄부터 (`width × height`)
    ///   - rect: 줄 상자 (화소 좌표, 좌상단 원점, 끝은 포함하지 않음)
    /// - Returns: 획 굵기(px). 잉크가 없거나 대비가 너무 약하면 nil.
    ///
    /// 잉크 판정: 흰 배경을 가정하지 않고 상자 둘레(위·아래 3px 띠)의 밝기 중앙값을 배경으로 본다. 상자 안에서 배경과 가장 크게 다른
    /// 쪽(어두운 글자/밝은 글자)을 글자로 보고, 그 최대 차이의 절반 이상 같은 방향으로 다른 화소를 잉크로 센다.
    /// 어두운 배경의 흰 글자, 연한 색 글자도 같은 방식으로 잰다.
    public static func strokeWidth(gray: [UInt8], width: Int, height: Int, x0: Int, y0: Int, x1: Int, y1: Int) -> Double? {
        let ax0 = max(0, x0), ax1 = min(width, x1), ay0 = max(0, y0), ay1 = min(height, y1)
        guard ax1 - ax0 >= 4, ay1 - ay0 >= 4, gray.count >= width * height else { return nil }
        // 배경: 위·아래 3px 띠의 밝기 중앙값 (이미지 밖이면 상자 안쪽 가장자리 행으로 대신한다)
        var ring: [UInt8] = []
        for (a, b) in [(ay0 - 3, ay0), (ay1, ay1 + 3)] {
            for yy in max(0, a)..<max(0, min(height, b)) {
                for xx in ax0..<ax1 { ring.append(gray[yy * width + xx]) }
            }
        }
        if ring.isEmpty { for xx in ax0..<ax1 { ring.append(gray[ay0 * width + xx]) } }
        ring.sort()
        let bg = Int(ring[ring.count / 2])
        var maxDark = 0, maxLight = 0
        for yy in ay0..<ay1 {
            for xx in ax0..<ax1 {
                let d = bg - Int(gray[yy * width + xx])
                if d > maxDark { maxDark = d } else if -d > maxLight { maxLight = -d }
            }
        }
        let dark = maxDark >= maxLight
        let extreme = dark ? maxDark : maxLight
        guard extreme >= 40 else { return nil }
        let threshold = extreme / 2
        func isInk(_ xx: Int, _ yy: Int) -> Bool {
            guard xx >= 0, yy >= 0, xx < width, yy < height else { return false }
            let d = dark ? bg - Int(gray[yy * width + xx]) : Int(gray[yy * width + xx]) - bg
            return d >= threshold
        }
        var ink = 0, edge = 0
        for yy in ay0..<ay1 {
            for xx in ax0..<ax1 where isInk(xx, yy) {
                ink += 1
                if !isInk(xx + 1, yy) { edge += 1 }
                if !isInk(xx, yy + 1) { edge += 1 }
            }
        }
        return edge > 0 ? Double(ink) / Double(edge) : nil
    }

    /// 굵은 줄인지. 책 본문 획 굵기 중앙값(`reference`)이 없으면 판정하지 않는다.
    public static func isBold(stroke: Double?, reference: Double?) -> Bool {
        guard let stroke, let reference, reference > 0 else { return false }
        return stroke >= boldRatio * reference
    }
}

/// 영문 글자가 섞인 줄에서 글자 크기를 재는 데 쓸 한글 구간.
///
/// 본문 줄에 작게 조판된 영문 괄호("(global savings glut)")가 끼면 줄 너비 ÷ 글자 수로 잰 글자 크기가 0.91배로 나와
/// "작은 글씨" 기준(0.93)에 걸린다. 영문 글자(ASCII letter)가 없는 가장 긴 구간만 재면 본문 크기가 나온다.
public enum KoreanRun {
    /// 구간의 한글이 이보다 적으면 쓰지 않는다 (짧은 구간은 폭 오차가 크다)
    public static let minHangul = 5

    /// 영문 글자가 없는 가장 긴 구간 (앞뒤는 한글로 다듬는다). 줄에 영문 글자가 없거나 구간이 짧으면 nil.
    public static func longestRun(in text: String) -> Range<String.Index>? {
        guard text.contains(where: { $0.isASCII && $0.isLetter }) else { return nil }
        var best: Range<String.Index>?
        var bestCount = 0
        var start = text.startIndex
        func consider(_ end: String.Index) {
            guard let trimmed = trimmed(text, start..<end) else { return }
            let hangul = text[trimmed].filter(\.isHangulSyllable).count
            if hangul >= minHangul, text[trimmed].count > bestCount {
                best = trimmed
                bestCount = text[trimmed].count
            }
        }
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isASCII && text[i].isLetter {
                consider(i)
                start = text.index(after: i)
            }
            i = text.index(after: i)
        }
        consider(text.endIndex)
        return best
    }

    private static func trimmed(_ text: String, _ range: Range<String.Index>) -> Range<String.Index>? {
        var lo = range.lowerBound, hi = range.upperBound
        while lo < hi, !text[lo].isHangulSyllable { lo = text.index(after: lo) }
        while lo < hi, !text[text.index(before: hi)].isHangulSyllable { hi = text.index(before: hi) }
        return lo < hi ? lo..<hi : nil
    }
}

/// 빠진 목록 기호 다시 읽기 판정. Vision이 "② 투기 금융(…)"의 "②"를 빠뜨리는 경우가 있다
/// (session-20261120-232140 4쪽: 줄 상자가 x 0.140, 같은 목록의 ①·③ 줄은 x 0.107~0.109).
public enum MarkerRecovery {
    public enum Family: Equatable, Sendable { case circled, bullet }

    static let bullets: Set<Character> = ["•", "▪", "◦", "‣", "●", "○", "■", "□", "▶", "►", "✓", "✔"]

    public static func family(of text: String) -> Family? {
        guard let c = text.trimmingCharacters(in: .whitespaces).first else { return nil }
        if let v = c.unicodeScalars.first?.value, (0x2460...0x2473).contains(v) { return .circled }
        if bullets.contains(c) { return .bullet }
        return nil
    }

    /// 기호가 빠졌을 것으로 보이는 줄과 다시 읽을 때 자를 왼쪽 끝.
    /// 같은 쪽에 기호 줄이 있고, 이 줄은 기호 없이 시작하며, 높이가 기호 줄들과 ±20% 이내이고, 왼쪽 끝이 기호 줄들의
    /// 왼쪽 끝보다 0.5~3em 오른쪽이다 (em = 기호 줄 높이 × 쪽 높이/너비).
    public static func candidates(lines: [OCRLine], heightToWidth: Double) -> [(index: Int, cropLeft: Double, markerLeft: Double, families: [Family])] {
        let markers = lines.filter { family(of: $0.text) != nil }
        guard !markers.isEmpty else { return [] }
        let heights = markers.map(\.box.height).sorted()
        let height = heights[heights.count / 2]
        let left = markers.map(\.box.x).min()!
        let em = height * heightToWidth
        let families = Array(Set(markers.compactMap { family(of: $0.text) }.map { $0 == .circled ? 0 : 1 })).sorted()
            .map { $0 == 0 ? Family.circled : Family.bullet }
        var result: [(index: Int, cropLeft: Double, markerLeft: Double, families: [Family])] = []
        for (i, line) in lines.enumerated() where family(of: line.text) == nil {
            guard abs(line.box.height - height) <= 0.2 * height else { continue }
            let offset = (line.box.x - left) / max(em, 0.0001)
            guard offset >= 0.5, offset <= 3 else { continue }
            result.append((i, max(0, left - 0.6 * em), left, families))
        }
        return result
    }

    /// 다시 읽은 결과가 "같은 계열 기호 + 원래 글자"(공백 무시)일 때만 기호를 붙인 글자, 아니면 nil.
    public static func accepted(original: String, reread: String, families: [Family]) -> String? {
        let r = reread.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let marker = r.first, let fam = family(of: String(marker)), families.contains(fam) else { return nil }
        let strip: (String) -> String = { $0.filter { !$0.isWhitespace } }
        guard strip(String(r.dropFirst())) == strip(original) else { return nil }
        return String(marker) + " " + original.trimmingCharacters(in: .whitespaces)
    }
}
