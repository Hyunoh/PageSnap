import Foundation
import XCTest
@testable import PageSnapCore

final class ZipWriterTests: XCTestCase {
    func testCRC32KnownValue() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.checksum(Data()), 0)
    }

    func testArchiveStructure() throws {
        let data = try ZipWriter.archive([
            ZipEntry(path: "mimetype", text: "application/epub+zip"),
            ZipEntry(path: "a/b.txt", text: "안녕")
        ])
        let bytes = [UInt8](data)
        XCTAssertEqual(Array(bytes[0..<4]), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(bytes[8], 0)  // stored
        XCTAssertEqual(String(decoding: bytes[30..<38], as: UTF8.self), "mimetype")
        XCTAssertEqual(String(decoding: bytes[38..<58], as: UTF8.self), "application/epub+zip")
        // End of central directory: 항목 수 2
        let eocd = bytes.count - 22
        XCTAssertEqual(Array(bytes[eocd..<eocd + 4]), [0x50, 0x4B, 0x05, 0x06])
        XCTAssertEqual(Int(bytes[eocd + 10]) | Int(bytes[eocd + 11]) << 8, 2)
    }

    #if os(macOS)
    func testSystemUnzipAcceptsArchive() throws {
        let data = try ZipWriter.archive([
            ZipEntry(path: "mimetype", text: "application/epub+zip"),
            ZipEntry(path: "OEBPS/text.xhtml", text: "<p>본문</p>"),
            ZipEntry(path: "OEBPS/bin.dat", data: Data((0..<5000).map { UInt8($0 % 251) }))
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-tq", url.path]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
    #endif
}

final class EPUBBuilderTests: XCTestCase {
    private func sampleDocument() -> BookDocument {
        BookDocument(title: "바다를 건너는 법 & <기록>", author: "한서윤", blocks: [
            BookBlock(kind: .image, text: "", page: 1),
            BookBlock(kind: .heading, text: "1장 출항 준비", page: 2),
            BookBlock(kind: .paragraph, text: "항구의 새벽은 \"소금\" 냄새로 시작되었다.\u{0007}", page: 2),
            BookBlock(kind: .image, text: "", page: 8),
            BookBlock(kind: .heading, text: "2장 긴 밤의 항로", page: 9),
            BookBlock(kind: .paragraph, text: "밤의 바다에서는 소리가 멀리 간다.", page: 9)
        ])
    }

    private func builder() -> EPUBBuilder {
        EPUBBuilder(
            document: sampleDocument(),
            images: [1: Data([0xFF, 0xD8, 0x01]), 8: Data([0xFF, 0xD8, 0x08])],
            cover: EPUBBuilder.Image(page: 1, data: Data([0xFF, 0xD8, 0x01])),
            identifier: "00000000-0000-0000-0000-000000000001",
            modified: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    func testEntryLayout() {
        let entries = builder().entries()
        XCTAssertEqual(entries.first?.path, "mimetype")
        XCTAssertEqual(String(decoding: entries.first!.data, as: UTF8.self), "application/epub+zip")
        let paths = Set(entries.map(\.path))
        for required in ["META-INF/container.xml", "OEBPS/content.opf", "OEBPS/nav.xhtml", "OEBPS/toc.ncx",
                         "OEBPS/style.css", "OEBPS/cover.xhtml", "OEBPS/images/cover.jpg",
                         "OEBPS/chapter-001.xhtml", "OEBPS/chapter-002.xhtml", "OEBPS/images/page-0008.jpg"] {
            XCTAssertTrue(paths.contains(required), "missing \(required)")
        }
        // 1쪽 이미지는 표지로만 쓰이고 본문에는 들어가지 않는다
        XCTAssertFalse(paths.contains("OEBPS/images/page-0001.jpg"))
        XCTAssertFalse(paths.contains("OEBPS/chapter-003.xhtml"))
    }

    func testAllXMLIsWellFormed() {
        for entry in builder().entries() where [".xhtml", ".opf", ".ncx", ".xml"].contains(where: { entry.path.hasSuffix($0) }) {
            let parser = XMLParser(data: entry.data)
            XCTAssertTrue(parser.parse(), "\(entry.path): \(parser.parserError?.localizedDescription ?? "")")
        }
    }

    func testContentIsEscapedAndCleaned() {
        let entries = builder().entries()
        let chapter = String(decoding: entries.first { $0.path == "OEBPS/chapter-001.xhtml" }!.data, as: UTF8.self)
        XCTAssertTrue(chapter.contains("<h2>1장 출항 준비</h2>"))
        XCTAssertTrue(chapter.contains("&quot;소금&quot;"))
        XCTAssertFalse(chapter.contains("\u{0007}"))
        let opf = String(decoding: entries.first { $0.path == "OEBPS/content.opf" }!.data, as: UTF8.self)
        XCTAssertTrue(opf.contains("바다를 건너는 법 &amp; &lt;기록&gt;"))
        XCTAssertTrue(opf.contains("<dc:creator>한서윤</dc:creator>"))
        XCTAssertTrue(opf.contains("properties=\"cover-image\""))
        XCTAssertTrue(opf.contains("<dc:language>ko</dc:language>"))
    }

    func testArchiveBuilds() throws {
        let data = try builder().archive()
        XCTAssertGreaterThan(data.count, 500)
    }
}

final class ContentBoundsTests: XCTestCase {
    private func frame(_ w: Int, _ h: Int, bg: UInt8, draw: (inout [UInt8]) -> Void) -> GrayFrame {
        var px = [UInt8](repeating: bg, count: w * h)
        draw(&px)
        return GrayFrame(width: w, height: h, pixels: px)
    }

    func testFindsTextBlockOnWhitePage() {
        let f = frame(100, 100, bg: 255) { px in
            for y in 20..<80 { for x in 30..<70 { px[y * 100 + x] = 0 } }
        }
        XCTAssertEqual(ContentBounds.detect(in: f), PixelRect(x: 28, y: 18, width: 44, height: 64))
    }

    func testBlankPageIsNotCropped() {
        XCTAssertNil(ContentBounds.detect(in: frame(100, 100, bg: 250) { _ in }))
    }

    func testPageOnDarkViewerBackground() {
        let f = frame(100, 100, bg: 60) { px in
            for y in 10..<90 { for x in 10..<90 { px[y * 100 + x] = 250 } }
            for y in 30..<40 { for x in 20..<80 { px[y * 100 + x] = 20 } }
        }
        XCTAssertEqual(ContentBounds.detect(in: f), PixelRect(x: 8, y: 8, width: 84, height: 84))
    }
}

final class KindleProfileTests: XCTestCase {
    func testFittedSizeKeepsAspect() {
        let fit = KindleProfile.oasis.fittedSize(width: 2000, height: 2000)
        XCTAssertEqual(fit.width, 1264)
        XCTAssertEqual(fit.height, 1264)
        let tall = KindleProfile.oasis.fittedSize(width: 1000, height: 3000)
        XCTAssertEqual(tall.height, 1680)
        XCTAssertEqual(tall.width, 560)
    }

    func testUnknownProfileFallsBackToDefault() {
        XCTAssertEqual(KindleProfile.profile(id: "nope"), .oasis)
        XCTAssertEqual(KindleProfile.profile(id: "colorsoft").isColor, true)
    }

    func testSettingsDecodeNewFields() throws {
        let json = #"{"bookKind":"visual","kindleProfileID":"scribe"}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(CaptureSettings.self, from: json)
        XCTAssertEqual(s.bookKind, .visual)
        XCTAssertEqual(s.kindleProfile, .scribe)
        XCTAssertEqual(s.bookKind.defaultFormat, .kindlePDF)
        let old = try JSONDecoder().decode(CaptureSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.bookKind, .text)
        XCTAssertEqual(old.kindleProfile, .oasis)
    }
}
