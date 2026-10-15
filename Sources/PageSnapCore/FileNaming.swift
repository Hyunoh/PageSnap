import Foundation

/// 파일 이름 관련 순수 함수들.
public enum FileNaming {
    /// 캡처 프레임 파일 이름 (0001.png).
    public static func frameFileName(index: Int) -> String {
        String(format: "%04d.png", index)
    }

    /// 프레임 파일 이름에서 번호를 읽는다. 형식이 다르면 nil.
    public static func frameIndex(fromFileName name: String) -> Int? {
        guard name.hasSuffix(".png") else { return nil }
        return Int(name.dropLast(4))
    }

    /// 브라우저 창 제목에서 PDF 기본 파일 이름을 만든다.
    /// " - Google Chrome" 같은 브라우저 접미사와 파일 이름에 쓸 수 없는 문자를 제거한다.
    public static func suggestedTitle(fromWindowTitle title: String?) -> String? {
        guard var t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        let suffixes = [" - Google Chrome", " — Google Chrome", " - Chrome", " - Microsoft Edge", " — Microsoft Edge",
                        " — Mozilla Firefox", " - Mozilla Firefox", " - Whale", " - Naver Whale", " - Arc", " - Safari"]
        for s in suffixes where t.hasSuffix(s) {
            t = String(t.dropLast(s.count))
        }
        let cleaned = sanitize(t)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 파일 이름에 쓸 수 없는 문자(/ :)와 앞뒤 공백·점을 정리하고 길이를 제한한다.
    public static func sanitize(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        s = s.components(separatedBy: .newlines).joined(separator: " ")
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        if s.count > 120 { s = String(s.prefix(120)) }
        return s
    }

    /// `exists`가 true를 돌려주는 동안 " (2)", " (3)"…을 붙여 겹치지 않는 이름을 찾는다.
    public static func uniqueName(base: String, ext: String, exists: (String) -> Bool) -> String {
        let first = "\(base).\(ext)"
        if !exists(first) { return first }
        var n = 2
        while exists("\(base) (\(n)).\(ext)") { n += 1 }
        return "\(base) (\(n)).\(ext)"
    }
}
