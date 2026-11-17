// 앱 없이 실제 캡처로 글자 인식·재구성 결과를 확인하는 도구. scripts/ocr_check.sh가 컴파일·실행한다.
// 앱의 TextRecognizer.swift·ImageUtils.swift와 PageSnapCore를 그대로 함께 컴파일하므로 앱과 같은 결과가 나온다.
//
// 사용: ocr-check <캡처 폴더> [--pages 13,14] [--cache 결과.json] [--raw] [--title 제목] [--author 저자]
//   --cache  인식 결과를 저장·재사용 (규칙만 바꿔 재구성을 다시 볼 때 인식을 건너뛴다)
//   --raw    재구성 전 줄 좌표·글자를 함께 출력
import Foundation

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}
let pagesOption = option("--pages").map { Set($0.split(separator: ",").compactMap { Int($0) }) }
let cachePath = option("--cache")
let title = option("--title") ?? ""
let author = option("--author") ?? ""
let raw = flag("--raw")
guard let folder = args.first else {
    FileHandle.standardError.write("사용: ocr-check <캡처 폴더> [--pages 13,14] [--cache 결과.json] [--raw] [--title 제목] [--author 저자]\n".data(using: .utf8)!)
    exit(2)
}
setvbuf(stdout, nil, _IONBF, 0)

var pages: [OCRPage]
if let cachePath, let data = try? Data(contentsOf: URL(fileURLWithPath: cachePath)) {
    pages = try JSONDecoder().decode([OCRPage].self, from: data)
    print("캐시에서 \(pages.count)쪽을 읽었습니다: \(cachePath)")
} else {
    let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension.lowercased() == "png" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let start = Date()
    pages = []
    for (i, file) in files.enumerated() {
        let index = Int(file.deletingPathExtension().lastPathComponent) ?? i + 1
        // 재구성은 책 전체 기준값(본문 글자 크기 등)을 쓰므로 --pages가 있어도 모든 쪽을 인식한다
        pages.append(try TextRecognizer.recognize(url: file, index: index))
        FileHandle.standardError.write("\r인식 \(i + 1)/\(files.count)".data(using: .utf8)!)
    }
    FileHandle.standardError.write("\n".data(using: .utf8)!)
    print(String(format: "%d쪽 인식 %.0f초", pages.count, Date().timeIntervalSince(start)))
    if let cachePath { try JSONEncoder().encode(pages).write(to: URL(fileURLWithPath: cachePath)) }
}

let analyses = TextReconstructor().analyze(pages)
let references = TitleCorrection.references(title: title, author: author)
for (page, analysis) in zip(pages, analyses) where pagesOption?.contains(page.index) ?? true {
    print("\n=== \(page.index)쪽" + (analysis.imageSuggestion.map { "  ⚠ \($0)" } ?? ""))
    if raw {
        for l in page.lines {
            print(String(format: "  y=%.3f x=%.3f w=%.3f h=%.4f %@ ", l.box.y, l.box.x, l.box.width, l.box.height, l.color?.hex ?? "-") + l.text)
        }
        print("  ---")
    }
    for b in analysis.blocks {
        let s = b.style
        var tags = ["\(b.kind)" + (b.kind == .heading ? "\(b.headingLevel)" : "")]
        if s.indented { tags.append("들여씀") }
        if s.spaceBefore { tags.append("빈줄") }
        if s.alignment != .start { tags.append("\(s.alignment)") }
        if s.size != .normal { tags.append("\(s.size)") }
        if let c = s.color { tags.append(c.hex) }
        if s.inset > 0 { tags.append(String(format: "여백%.0f%%", s.inset * 100)) }
        let text = TitleCorrection.correct(b.text, references: references).replacingOccurrences(of: "\n", with: "⏎")
        print("  [\(tags.joined(separator: " "))] \(text)")
    }
}
let doc = BookDocument.assemble(title: title.isEmpty ? "확인" : title, author: author, pages: analyses,
                                imagePages: Set(analyses.filter(\.suggestsImage).map(\.index)))
print("\n목차: " + doc.chapters().map(\.title).joined(separator: " · "))
