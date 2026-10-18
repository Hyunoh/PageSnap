import Foundation

/// XML/XHTML 텍스트 이스케이프.
public enum XMLText {
    public static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                // XML 1.0에서 허용되지 않는 제어 문자는 버린다 (OCR 결과에 섞일 수 있음)
                let v = scalar.value
                if v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D { continue }
                if v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

/// EPUB 3 파일 묶음을 만든다 (Kindle 호환을 위해 toc.ncx와 cover 메타도 포함).
public struct EPUBBuilder: Sendable {
    public struct Image: Sendable, Equatable {
        /// 캡처 번호
        public var page: Int
        /// JPEG 데이터
        public var data: Data

        public init(page: Int, data: Data) {
            self.page = page
            self.data = data
        }
    }

    public var document: BookDocument
    /// 이미지 블록에 쓸 쪽 이미지 (JPEG)
    public var images: [Int: Data]
    /// 표지 이미지 (JPEG). 첫 블록이 같은 쪽 이미지면 본문에서는 빼고 표지로만 쓴다.
    public var cover: Image?
    public var identifier: String
    public var language: String
    public var modified: Date
    public var pagesPerChunk: Int

    public init(document: BookDocument, images: [Int: Data], cover: Image?, identifier: String = UUID().uuidString,
                language: String = "ko", modified: Date = Date(), pagesPerChunk: Int = 30) {
        self.document = document
        self.images = images
        self.cover = cover
        self.identifier = identifier
        self.language = language
        self.modified = modified
        self.pagesPerChunk = pagesPerChunk
    }

    static func imagePath(page: Int) -> String { String(format: "images/page-%04d.jpg", page) }
    static func chapterPath(_ i: Int) -> String { String(format: "chapter-%03d.xhtml", i) }

    /// ZIP에 넣을 항목 목록. `mimetype`이 첫 항목이다.
    public func entries() -> [ZipEntry] {
        var doc = document
        if let cover, let first = doc.blocks.first, first.kind == .image, first.page == cover.page {
            doc.blocks.removeFirst()
        }
        let chapters = doc.chapters(pagesPerChunk: pagesPerChunk)
        let title = doc.title.isEmpty ? "제목 없음" : doc.title

        var entries: [ZipEntry] = [
            ZipEntry(path: "mimetype", text: "application/epub+zip"),
            ZipEntry(path: "META-INF/container.xml", text: containerXML)
        ]
        var manifest: [String] = []
        var spine: [String] = []

        if let cover {
            entries.append(ZipEntry(path: "OEBPS/images/cover.jpg", data: cover.data))
            entries.append(ZipEntry(path: "OEBPS/cover.xhtml", text: xhtml(title: title, body:
                #"<div class="cover"><img src="images/cover.jpg" alt="\#(XMLText.escape(title))"/></div>"#)))
            manifest.append(#"<item id="cover-image" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>"#)
            manifest.append(#"<item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>"#)
            spine.append(#"<itemref idref="cover" linear="yes"/>"#)
        }

        var usedImages: [Int] = []
        for (i, chapter) in chapters.enumerated() {
            let path = Self.chapterPath(i + 1)
            var body = ""
            for block in chapter.blocks {
                switch block.kind {
                case .heading:
                    body += "<h2>\(XMLText.escape(block.text))</h2>\n"
                case .paragraph:
                    body += "<p>\(XMLText.escape(block.text))</p>\n"
                case .image:
                    guard images[block.page] != nil else { continue }
                    usedImages.append(block.page)
                    body += #"<div class="page-image"><img src="\#(Self.imagePath(page: block.page))" alt="\#(block.page)쪽"/></div>"# + "\n"
                }
            }
            entries.append(ZipEntry(path: "OEBPS/" + path, text: xhtml(title: chapter.title, body: body)))
            manifest.append(#"<item id="ch\#(i + 1)" href="\#(path)" media-type="application/xhtml+xml"/>"#)
            spine.append(#"<itemref idref="ch\#(i + 1)"/>"#)
        }

        for page in usedImages {
            entries.append(ZipEntry(path: "OEBPS/" + Self.imagePath(page: page), data: images[page]!))
            manifest.append(#"<item id="img\#(page)" href="\#(Self.imagePath(page: page))" media-type="image/jpeg"/>"#)
        }

        entries.append(ZipEntry(path: "OEBPS/style.css", text: styleCSS))
        entries.append(ZipEntry(path: "OEBPS/nav.xhtml", text: navXHTML(title: title, chapters: chapters)))
        entries.append(ZipEntry(path: "OEBPS/toc.ncx", text: tocNCX(title: title, chapters: chapters)))
        manifest.append(#"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#)
        manifest.append(#"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#)
        manifest.append(#"<item id="css" href="style.css" media-type="text/css"/>"#)
        entries.append(ZipEntry(path: "OEBPS/content.opf", text: contentOPF(title: title, manifest: manifest, spine: spine)))
        return entries
    }

    public func archive() throws -> Data {
        try ZipWriter.archive(entries(), date: modified)
    }

    // MARK: - 파일 내용

    private var containerXML: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
    }

    private var styleCSS: String {
        """
        body { margin: 0; padding: 0; }
        p { margin: 0; text-indent: 1em; line-height: 1.6; text-align: justify; }
        h2 { margin: 2em 0 1em; font-size: 1.3em; font-weight: bold; text-align: left; page-break-after: avoid; }
        .page-image { margin: 1em 0; text-align: center; page-break-inside: avoid; }
        .page-image img { max-width: 100%; max-height: 95vh; }
        .cover { margin: 0; padding: 0; text-align: center; }
        .cover img { max-width: 100%; max-height: 100vh; }
        """
    }

    private var modifiedString: String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: modified)
    }

    private func xhtml(title: String, body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(language)" lang="\(language)">
        <head>
        <meta charset="UTF-8"/>
        <title>\(XMLText.escape(title))</title>
        <link rel="stylesheet" type="text/css" href="style.css"/>
        </head>
        <body>
        \(body)</body>
        </html>
        """
    }

    private func navXHTML(title: String, chapters: [BookChapter]) -> String {
        var items = ""
        for (i, ch) in chapters.enumerated() {
            items += #"<li><a href="\#(Self.chapterPath(i + 1))">\#(XMLText.escape(ch.title))</a></li>"# + "\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="\(language)" lang="\(language)">
        <head>
        <meta charset="UTF-8"/>
        <title>\(XMLText.escape(title))</title>
        </head>
        <body>
        <nav epub:type="toc" id="toc">
        <h1>목차</h1>
        <ol>
        \(items)</ol>
        </nav>
        </body>
        </html>
        """
    }

    private func tocNCX(title: String, chapters: [BookChapter]) -> String {
        var points = ""
        for (i, ch) in chapters.enumerated() {
            points += """
            <navPoint id="np\(i + 1)" playOrder="\(i + 1)"><navLabel><text>\(XMLText.escape(ch.title))</text></navLabel><content src="\(Self.chapterPath(i + 1))"/></navPoint>

            """
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
        <head>
        <meta name="dtb:uid" content="urn:uuid:\(identifier)"/>
        <meta name="dtb:depth" content="1"/>
        <meta name="dtb:totalPageCount" content="0"/>
        <meta name="dtb:maxPageNumber" content="0"/>
        </head>
        <docTitle><text>\(XMLText.escape(title))</text></docTitle>
        <navMap>
        \(points)</navMap>
        </ncx>
        """
    }

    private func contentOPF(title: String, manifest: [String], spine: [String]) -> String {
        let author = document.author.trimmingCharacters(in: .whitespaces)
        let creator = author.isEmpty ? "" : "<dc:creator>\(XMLText.escape(author))</dc:creator>\n"
        let coverMeta = cover == nil ? "" : #"<meta name="cover" content="cover-image"/>"# + "\n"
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="\(language)">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="bookid">urn:uuid:\(identifier)</dc:identifier>
        <dc:title>\(XMLText.escape(title))</dc:title>
        \(creator)<dc:language>\(language)</dc:language>
        <meta property="dcterms:modified">\(modifiedString)</meta>
        \(coverMeta)</metadata>
        <manifest>
        \(manifest.joined(separator: "\n"))
        </manifest>
        <spine toc="ncx">
        \(spine.joined(separator: "\n"))
        </spine>
        </package>
        """
    }
}
