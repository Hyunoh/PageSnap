// 앱 없이 실제 캡처로 글자 인식·재구성 결과를 확인하는 도구. scripts/ocr_check.sh가 컴파일·실행한다.
// 앱의 TextRecognizer.swift·ImageUtils.swift와 PageSnapCore를 그대로 함께 컴파일하므로 앱과 같은 결과가 나온다.
//
// 사용: ocr-check <캡처 폴더> [--pages 13,14] [--cache 결과.json] [--raw] [--title 제목] [--author 저자] [--figures 출력 폴더]
//   --cache    인식 결과를 저장·재사용 (규칙만 바꿔 재구성을 다시 볼 때 인식을 건너뛴다)
//   --raw      재구성 전 줄 좌표·글자를 함께 출력 (그림 영역 안 글자 줄은 [그림 안] 표시)
//   --figures  그림·표 영역 확인. 쪽마다 영역 수·좌표·글자 상자 밖 잉크 비율·영역 안 글자 줄 수를 한 줄씩 찍고,
//              끝에 영역 있는/없는 쪽의 잉크 비율 분포를 요약한다. 출력 폴더에는 박스를 그린 쪽 이미지
//              (NNNN-boxes.png: 그림 영역 빨강, 글자 상자 가는 파랑)와 영역별로 잘라 낸 NNNN-fig-K.png를 저장한다.
//              --cache에서 읽은 쪽도 캡처 폴더의 원본 PNG로 영역을 다시 계산한다 (FigureDetector.Options를 바꿔 가며
//              인식 없이 다시 보기 위해). 줄 높이 기준은 --pages와 상관없이 모든 쪽 글자 상자 높이의 중앙값(앱과 같음)이며
//              사용한 값을 한 줄 찍는다. 기준값 중 일부만 실측했다 (FigureDetector.Options).
//              --figures 없이 돌리면 앱처럼 영역 감지가 꺼져 있고, 환경변수 PAGESNAP_FIGURES=1일 때만 인식 중에 감지한다.
import CoreGraphics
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
let figuresFolder = option("--figures")
guard let folder = args.first else {
    FileHandle.standardError.write("사용: ocr-check <캡처 폴더> [--pages 13,14] [--cache 결과.json] [--raw] [--title 제목] [--author 저자] [--figures 출력 폴더] [--doc]\n".data(using: .utf8)!)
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
    // 환경변수 PAGESNAP_FIGURES=1이고 --figures가 없을 때만 앱처럼 인식 뒤 책 전체 줄 높이로 감지한다
    // (--figures가 있으면 아래에서 계산한다)
    if figuresFolder == nil, TextRecognizer.figureDetectionEnabled {
        var urls: [Int: URL] = [:]
        for (i, file) in files.enumerated() { urls[Int(file.deletingPathExtension().lastPathComponent) ?? i + 1] = file }
        pages = try TextRecognizer.detectFigures(in: pages, urls: urls)
    }
    if let cachePath { try JSONEncoder().encode(pages).write(to: URL(fileURLWithPath: cachePath)) }
}

// --figures: 원본 PNG로 그림 영역을 (다시) 계산한다. 인식 결과(--cache)는 건드리지 않고 영역만 바꾼다.
var figureResults: [Int: FigureDetector.Result] = [:]
var bookLineHeight: Double?
var pageImages: [Int: CGImage] = [:]
if let figuresFolder {
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: figuresFolder), withIntermediateDirectories: true)
    let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension.lowercased() == "png" }
    var fileByIndex: [Int: URL] = [:]
    for (i, file) in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).enumerated() {
        fileByIndex[Int(file.deletingPathExtension().lastPathComponent) ?? i + 1] = file
    }
    // 줄 높이 기준은 --pages와 상관없이 모든 쪽의 글자 상자로 구한다 (앱과 같음)
    bookLineHeight = TextRecognizer.bookLineHeight(pages)
    for i in pages.indices {
        guard let url = fileByIndex[pages[i].index] else {
            print("⚠ \(pages[i].index)쪽 원본 PNG가 없어 그림 영역을 다시 계산하지 못했습니다")
            continue
        }
        let image = try ImageCodec.readImage(at: url)
        guard let result = TextRecognizer.figureResult(image: image, page: pages[i], lineHeight: bookLineHeight) else { continue }
        pages[i].figures = result.regions
        pages[i].inkRegions = result.inkRegions
        figureResults[pages[i].index] = result
        if pagesOption?.contains(pages[i].index) ?? true { pageImages[pages[i].index] = image }
    }
}

let analyses = TextReconstructor().analyze(pages)
let references = TitleCorrection.references(title: title, author: author)

func percent(_ v: Double) -> String { String(format: "%.3f%%", v * 100) }
func stats(_ values: [Double]) -> String {
    guard !values.isEmpty else { return "쪽 없음" }
    let s = values.sorted()
    func pick(_ p: Double) -> Double { s[min(s.count - 1, Int((Double(s.count - 1) * p).rounded()))] }
    return "\(s.count)쪽 · 최소 \(percent(s[0])) · 중앙값 \(percent(pick(0.5))) · 90% \(percent(pick(0.9))) · 최대 \(percent(s[s.count - 1]))"
}

if let figuresFolder {
    print("\n=== 그림 영역 (\(figuresFolder))")
    if let h = bookLineHeight, let any = figureResults.values.first {
        print(String(format: "줄 높이 기준(책 전체 글자 상자 높이 중앙값): %.4f (프레임 %.1fpx)", h, any.lineHeight))
    } else {
        print("줄 높이 기준: 글자 상자가 없어 쪽마다 기본값")
    }
    var withRegions: [Double] = [], withoutRegions: [Double] = []
    var regionPages = 0, shown = 0
    for (page, analysis) in zip(pages, analyses) where pagesOption?.contains(page.index) ?? true {
        guard let result = figureResults[page.index] else { continue }
        shown += 1
        // 감지 결과에 캡션을 더해 넓힌 영역(재구성기의 `analysis.figures`)이 앱·EPUB과 같은 유일한 기준이다
        let regions = analysis.figures
        var line = String(format: "%4d쪽  영역 %d개  글자 상자 밖 잉크 %@  영역 안 글자 %d줄", page.index, regions.count,
                          percent(result.residualInkRatio), analysis.figureTextLineCount)
        for (k, r) in regions.enumerated() {
            line += String(format: "\n        #%d x=%.3f y=%.3f w=%.3f h=%.3f", k + 1, r.x, r.y, r.width, r.height)
        }
        print(line)
        if regions.isEmpty { withoutRegions.append(result.residualInkRatio) } else {
            withRegions.append(result.residualInkRatio)
            regionPages += 1
        }
        if let image = pageImages[page.index] {
            let base = URL(fileURLWithPath: figuresFolder)
            let boxes = drawBoxes(on: image, lines: page.lines.map(\.box), regions: regions)
            try ImageCodec.writePNG(boxes, to: base.appendingPathComponent(String(format: "%04d-boxes.png", page.index)))
            for (k, r) in regions.enumerated() {
                if let crop = image.cropped(to: r) {
                    try ImageCodec.writePNG(crop, to: base.appendingPathComponent(String(format: "%04d-fig-%d.png", page.index, k + 1)))
                }
            }
        }
    }
    print("\n요약: 영역 있는 쪽 \(regionPages)/\(shown)")
    print("  글자 상자 밖 잉크 비율 — 영역 없는 쪽: " + stats(withoutRegions))
    print("  글자 상자 밖 잉크 비율 — 영역 있는 쪽: " + stats(withRegions))
}

let strokeReference: Double? = {
    let v = pages.flatMap { $0.lines.compactMap(\.stroke) }.sorted()
    return v.isEmpty ? nil : v[v.count / 2]
}()
for (page, analysis) in zip(pages, analyses) where pagesOption?.contains(page.index) ?? true {
    print("\n=== \(page.index)쪽" + (analysis.imageSuggestion.map { "  ⚠ \($0)" } ?? ""))
    if raw {
        for l in page.lines {
            let inFigure = analysis.figures.contains { $0.containsCenter(of: l.box) }
            // 획 굵기(px)와 굵음 표시 (책 전체 줄 획 굵기 중앙값의 1.35배 이상이면 B)
            let strokeText = l.stroke.map { String(format: "s=%.2f%@", $0, StrokeMeter.isBold(stroke: $0, reference: strokeReference) ? "B" : "") } ?? "s=-"
            print(String(format: "  y=%.3f x=%.3f w=%.3f h=%.4f %@ ", l.box.y, l.box.x, l.box.width, l.box.height, l.color?.hex ?? "-")
                  + strokeText + " " + (inFigure ? "[그림 안] " : "") + l.text)
        }
        print("  ---")
    }
    for b in analysis.blocks {
        let s = b.style
        var tags = ["\(b.kind)" + (b.kind == .heading ? "\(b.headingLevel)" : "")]
        if s.indented { tags.append("들여씀") }
        if s.bold { tags.append("굵음") }
        if s.spaceBefore { tags.append("빈줄") }
        if s.alignment != .start { tags.append("\(s.alignment)") }
        if s.size != .normal { tags.append("\(s.size)") }
        if let c = s.color { tags.append(c.hex) }
        if s.inset > 0 { tags.append(String(format: "여백%.0f%%", s.inset * 100)) }
        if let r = b.region {
            print(String(format: "  [figure x=%.3f y=%.3f w=%.3f h=%.3f]", r.x, r.y, r.width, r.height))
            continue
        }
        let text = TitleCorrection.correct(b.text, references: references).replacingOccurrences(of: "\n", with: "⏎")
        print("  [\(tags.joined(separator: " "))] \(text)")
    }
}
let doc = BookDocument.assemble(title: title.isEmpty ? "확인" : title, author: author, pages: analyses,
                                imagePages: Set(analyses.filter(\.suggestsImage).map(\.index)))
let docFull = flag("--doc-full")
if flag("--doc") {
    // 조립된 책의 블록 순서 (쪽 경계 잇기·그림 위치 확인용)
    print("\n=== 조립한 책")
    for b in doc.blocks {
        let head = b.kind == .figure ? "figure#\(b.figureIndex)" : "\(b.kind)" + (b.style.indented ? " 들여씀" : " noindent")
        print("  p\(b.page) [\(head)] \((docFull ? b.text[...] : b.text.prefix(24)).replacingOccurrences(of: "\n", with: "⏎"))")
    }
}
do {
    // 첫 줄 들여쓰기 폭 분포 (EPUB 본문 들여쓰기 em 결정용)
    let v = analyses.flatMap(\.blocks).filter { $0.kind == .paragraph && $0.style.indented }.map(\.indentEm).sorted()
    if let lo = v.first, let hi = v.last {
        print(String(format: "\n들여쓰기 em: %d문단, 중앙값 %.2f, 최소 %.2f, 최대 %.2f → EPUB %.1fem", v.count, v[v.count / 2], lo, hi, doc.indentEm))
    }
}
print("\n그림 \(doc.figureCount)개 · 목차: " + doc.chapters().map(\.title).joined(separator: " · "))

/// 쪽 이미지에 글자 상자(가는 파랑)와 그림 영역(빨강)을 그린다.
func drawBoxes(on image: CGImage, lines: [NormalizedRect], regions: [NormalizedRect]) -> CGImage {
    let w = image.width, h = image.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    func rect(_ r: NormalizedRect) -> CGRect {  // 좌상단 원점 → CGContext의 좌하단 원점
        CGRect(x: r.x * Double(w), y: (1 - r.maxY) * Double(h), width: r.width * Double(w), height: r.height * Double(h))
    }
    ctx.setStrokeColor(CGColor(red: 0, green: 0.3, blue: 1, alpha: 0.9))
    ctx.setLineWidth(max(1, Double(w) / 1000))
    for l in lines { ctx.stroke(rect(l)) }
    ctx.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.setLineWidth(max(3, Double(w) / 300))
    for r in regions { ctx.stroke(rect(r)) }
    return ctx.makeImage() ?? image
}
