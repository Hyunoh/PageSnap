import CoreGraphics
import Foundation
import PageSnapCore

enum PDFImportError: LocalizedError {
    case unreadable
    case locked
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable: return "PDF 파일을 열 수 없습니다."
        case .locked: return "암호가 걸린 PDF는 가져올 수 없습니다."
        case .empty: return "PDF에 쪽이 없습니다."
        }
    }
}

/// 기존 PDF(주로 PageSnap으로 만든 이미지 PDF)의 각 쪽을 원래 해상도의 이미지로 꺼낸다.
enum PDFImporter {
    struct Result: Sendable {
        let pageCount: Int
        /// 첫 쪽 렌더링 배율 (픽셀 / pt)
        let scale: Double
        let pixelWidth: Int
        let pixelHeight: Int
    }

    private static let maxSide = 6000.0

    static func pageCount(of url: URL) -> Int? {
        CGPDFDocument(url as CFURL)?.numberOfPages
    }

    /// 쪽 이미지를 `directory`에 0001.png, 0002.png …로 저장한다.
    static func renderPages(
        from url: URL,
        into directory: URL,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            guard let document = CGPDFDocument(url as CFURL) else { throw PDFImportError.unreadable }
            if document.isEncrypted && !document.isUnlocked { throw PDFImportError.locked }
            let count = document.numberOfPages
            guard count > 0 else { throw PDFImportError.empty }

            var first = Result(pageCount: count, scale: 2, pixelWidth: 0, pixelHeight: 0)
            for i in 1...count {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let page = document.page(at: i) else { return }
                    let box = page.getBoxRect(.mediaBox)
                    guard box.width > 0, box.height > 0 else { return }
                    var scale = PDFImporter.embeddedImageWidth(page).map { Double($0) / Double(box.width) } ?? 2
                    scale = min(max(scale, 1), 4, PDFImporter.maxSide / Double(max(box.width, box.height)))
                    let w = Int((Double(box.width) * scale).rounded())
                    let h = Int((Double(box.height) * scale).rounded())
                    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
                    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.interpolationQuality = .high
                    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                    ctx.translateBy(x: -box.minX, y: -box.minY)
                    ctx.drawPDFPage(page)
                    guard let image = ctx.makeImage() else { return }
                    try ImageCodec.writePNG(image, to: directory.appendingPathComponent(FileNaming.frameFileName(index: i)))
                    if i == 1 {
                        first = Result(pageCount: count, scale: scale, pixelWidth: w, pixelHeight: h)
                    }
                }
                progress(i, count)
            }
            return first
        }.value
    }

    /// 쪽에 들어 있는 가장 큰 이미지의 픽셀 폭. PageSnap PDF는 쪽마다 이미지 하나가 꽉 차 있다.
    static func embeddedImageWidth(_ page: CGPDFPage) -> Int? {
        guard let pageDict = page.dictionary else { return nil }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(pageDict, "Resources", &resources), let resources else { return nil }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xobjects else { return nil }

        var best = 0
        CGPDFDictionaryApplyBlock(xobjects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream) else { return true }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype,
                  String(cString: subtype) == "Image" else { return true }
            var width: CGPDFInteger = 0
            if CGPDFDictionaryGetInteger(dict, "Width", &width) {
                best = max(best, Int(width))
            }
            return true
        }, nil)
        return best > 0 ? best : nil
    }
}
