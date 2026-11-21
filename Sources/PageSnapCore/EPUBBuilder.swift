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
    /// 그림 블록에 쓸 잘라 낸 그림 (JPEG). 쪽 번호 + 쪽 안 순번이 키다. 데이터가 없는 그림 블록은 건너뛴다.
    public var figures: [FigureKey: Data]
    /// 표지 이미지 (JPEG). 첫 블록이 같은 쪽 이미지면 본문에서는 빼고 표지로만 쓴다.
    public var cover: Image?
    public var identifier: String
    public var language: String
    public var modified: Date
    public var pagesPerChunk: Int

    public init(document: BookDocument, images: [Int: Data], cover: Image?, figures: [FigureKey: Data] = [:],
                identifier: String = UUID().uuidString,
                language: String = "ko", modified: Date = Date(), pagesPerChunk: Int = 30) {
        self.document = document
        self.images = images
        self.figures = figures
        self.cover = cover
        self.identifier = identifier
        self.language = language
        self.modified = modified
        self.pagesPerChunk = pagesPerChunk
    }

    static func imagePath(page: Int) -> String { String(format: "images/page-%04d.jpg", page) }
    static func figurePath(_ key: FigureKey) -> String { String(format: "images/fig-%04d-%d.jpg", key.page, key.index) }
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
        var usedFigures: [FigureKey] = []
        for (i, chapter) in chapters.enumerated() {
            let path = Self.chapterPath(i + 1)
            var body = ""
            var sectionNumber = 0
            for block in chapter.blocks {
                if block.kind == .image {
                    guard images[block.page] != nil else { continue }
                    usedImages.append(block.page)
                    body += #"<div class="page-image"><img src="\#(Self.imagePath(page: block.page))" alt="\#(block.page)쪽"/></div>"# + "\n"
                    continue
                }
                if block.kind == .figure {
                    guard let key = block.figureKey, figures[key] != nil else { continue }
                    usedFigures.append(key)
                    body += #"<div class="figure"><img src="\#(Self.figurePath(key))" alt="\#(key.page)쪽 그림"/></div>"# + "\n"
                    continue
                }
                if block.kind == .heading, block.headingLevel == 3 { sectionNumber += 1 }
                body += Self.render(block, sectionID: Self.sectionID(chapter: i + 1, number: sectionNumber)) + "\n"
            }
            entries.append(ZipEntry(path: "OEBPS/" + path, text: xhtml(title: chapter.title, body: body)))
            manifest.append(#"<item id="ch\#(i + 1)" href="\#(path)" media-type="application/xhtml+xml"/>"#)
            spine.append(#"<itemref idref="ch\#(i + 1)"/>"#)
        }

        for page in usedImages {
            entries.append(ZipEntry(path: "OEBPS/" + Self.imagePath(page: page), data: images[page]!))
            manifest.append(#"<item id="img\#(page)" href="\#(Self.imagePath(page: page))" media-type="image/jpeg"/>"#)
        }

        for key in usedFigures {
            entries.append(ZipEntry(path: "OEBPS/" + Self.figurePath(key), data: figures[key]!))
            manifest.append(#"<item id="fig\#(key.page)-\#(key.index)" href="\#(Self.figurePath(key))" media-type="image/jpeg"/>"#)
        }

        // 그림이 없는 책은 CSS도 지금과 똑같다
        entries.append(ZipEntry(path: "OEBPS/style.css", text: styleCSS + (usedFigures.isEmpty ? "" : figureCSS)))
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

    /// 0.5 단위 em을 CSS 숫자로 (1 → "1", 1.5 → "1.5")
    static func cssEm(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    private var styleCSS: String {
        """
        body { margin: 0; padding: 0; word-break: keep-all; overflow-wrap: break-word; }
        p { margin: 0; text-indent: \(Self.cssEm(document.indentEm))em; line-height: 1.6; text-align: justify; }
        h2 { margin: 2em 0 1em; font-size: 1.3em; font-weight: bold; line-height: 1.5; text-align: left; page-break-before: always; page-break-after: avoid; }
        h3 { margin: 1.5em 0 0.7em; font-size: 1.1em; font-weight: bold; line-height: 1.5; text-align: left; page-break-after: avoid; }
        h4 { margin: 1.2em 0 0.5em; font-size: 1em; font-weight: bold; line-height: 1.5; text-align: left; page-break-after: avoid; }
        .bold { font-weight: bold; }
        .noindent, .center, .right, .scene, blockquote p, .footnote p { text-indent: 0; }
        .space { margin-top: 1em; }
        .center { text-align: center; }
        .right { text-align: right; }
        .small { font-size: 0.88em; }
        .smaller { font-size: 0.75em; }
        .scene { text-align: center; margin: 1em 0; }
        p.list { padding-left: 1.5em; text-indent: -1.5em; }
        blockquote { margin: 1em 1.5em; }
        blockquote.epigraph { margin: 1.5em 2em; }
        blockquote.epigraph p { margin: 0 0 0.8em; text-align: left; font-size: 1.2em; line-height: 1.7; }
        blockquote.epigraph.center p { text-align: center; }
        .footnote { margin-top: 1em; padding-top: 0.3em; border-top: 1px solid #999999; font-size: 0.85em; }
        .page-image { margin: 1em 0; text-align: center; page-break-inside: avoid; }
        .page-image img { max-width: 100%; max-height: 95vh; }
        .cover { margin: 0; padding: 0; text-align: center; }
        .cover img { max-width: 100%; max-height: 100vh; }
        """
    }

    /// 그림이 든 책에만 덧붙는 CSS
    private var figureCSS: String {
        """

        .figure { margin: 1em 0; text-align: center; page-break-inside: avoid; }
        .figure img { max-width: 100%; }
        """
    }

    // MARK: - 블록 → XHTML

    static func sectionID(chapter: Int, number: Int) -> String { "sec-\(chapter)-\(number)" }

    /// 편집 효과를 CSS 클래스로.
    static func classes(for style: BlockStyle, includeIndent: Bool) -> [String] {
        var c: [String] = []
        if includeIndent, !style.indented, style.alignment == .start { c.append("noindent") }
        if style.spaceBefore { c.append("space") }
        if style.bold { c.append("bold") }
        switch style.alignment {
        case .center: c.append("center")
        case .end: c.append("right")
        case .start: break
        }
        switch style.size {
        case .small: c.append("small")
        case .smaller: c.append("smaller")
        case .normal: break
        }
        return c
    }

    static func attributes(classes: [String], color: ColorRGB?, inset: Double = 0, hangingIndent: Double = 0) -> String {
        var a = ""
        if !classes.isEmpty { a += #" class="\#(classes.joined(separator: " "))""# }
        var css: [String] = []
        if let color { css.append("color: \(color.hex)") }
        // 왼쪽 들여쓰기는 화면 너비 비율로 (Kindle의 좁은 화면에서도 원문과 같은 비례)
        let percent = Int((inset * 100).rounded())
        if percent > 0 { css.append("margin-left: \(percent)%") }
        // 내어쓰기: 첫 줄만 왼쪽으로 내민다 (대화문). 둘째 줄부터 안쪽으로 들어간 폭이 padding-left
        if hangingIndent > 0 {
            let em = String(format: "%.1f", hangingIndent)
            css.append("padding-left: \(em)em")
            css.append("text-indent: -\(em)em")
        }
        if !css.isEmpty { a += #" style="\#(css.joined(separator: "; "))""# }
        return a
    }

    /// 줄바꿈(\n)은 <br/>로, 연(\n\n)은 문단으로.
    static func inline(_ text: String) -> String {
        XMLText.escape(text).replacingOccurrences(of: "\n", with: "<br/>")
    }

    static func render(_ block: BookBlock, sectionID: String) -> String {
        let style = block.style
        switch block.kind {
        case .heading:
            let level = block.headingLevel >= 4 ? 4 : (block.headingLevel == 3 ? 3 : 2)
            let id = level == 3 ? #" id="\#(sectionID)""# : ""
            let cls = classes(for: style, includeIndent: false).filter { $0 != "space" }
            return "<h\(level)\(id)\(attributes(classes: cls, color: style.color, inset: style.inset))>\(inline(block.text))</h\(level)>"
        case .paragraph:
            return "<p\(attributes(classes: classes(for: style, includeIndent: true), color: style.color, inset: style.inset, hangingIndent: style.hangingIndent))>\(inline(block.text))</p>"
        case .listItem:
            return "<p\(attributes(classes: ["list"] + classes(for: style, includeIndent: false), color: style.color))>\(inline(block.text))</p>"
        case .scene:
            return "<p\(attributes(classes: ["scene"] + classes(for: style, includeIndent: false).filter { $0 != "center" }, color: style.color))>\(inline(block.text))</p>"
        case .blockquote:
            let p = "<p\(attributes(classes: style.indented ? [] : ["noindent"], color: nil))>\(inline(block.text))</p>"
            return "<blockquote\(attributes(classes: classes(for: style, includeIndent: false), color: style.color, inset: style.inset))>\(p)</blockquote>"
        case .epigraph:
            let stanzas = block.text.components(separatedBy: "\n\n").map { "<p>\(inline($0))</p>" }.joined()
            let cls = ["epigraph"] + classes(for: style, includeIndent: false)
            return "<blockquote\(attributes(classes: cls, color: style.color, inset: style.inset))>\(stanzas)</blockquote>"
        case .footnote:
            return "<div class=\"footnote\"><p\(attributes(classes: [], color: style.color))>\(inline(block.text))</p></div>"
        case .image, .figure:
            return ""
        }
    }

    /// 장 안의 절 제목들 (목차 하위 항목).
    static func sections(of chapter: BookChapter, chapterNumber: Int) -> [(id: String, title: String)] {
        var result: [(id: String, title: String)] = []
        for block in chapter.blocks where block.kind == .heading && block.headingLevel == 3 {
            result.append((sectionID(chapter: chapterNumber, number: result.count + 1), BookDocument.oneLine(block.text)))
        }
        return result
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
            let path = Self.chapterPath(i + 1)
            let sections = Self.sections(of: ch, chapterNumber: i + 1)
            var sub = ""
            if !sections.isEmpty {
                sub = "<ol>" + sections.map { #"<li><a href="\#(path)#\#($0.id)">\#(XMLText.escape($0.title))</a></li>"# }.joined() + "</ol>"
            }
            items += #"<li><a href="\#(path)">\#(XMLText.escape(ch.title))</a>"# + sub + "</li>\n"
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
        var order = 0
        for (i, ch) in chapters.enumerated() {
            let path = Self.chapterPath(i + 1)
            order += 1
            var sub = ""
            for section in Self.sections(of: ch, chapterNumber: i + 1) {
                order += 1
                sub += #"<navPoint id="np\#(order)" playOrder="\#(order)"><navLabel><text>\#(XMLText.escape(section.title))</text></navLabel><content src="\#(path)#\#(section.id)"/></navPoint>"#
            }
            let chapterOrder = order - Self.sections(of: ch, chapterNumber: i + 1).count
            points += #"<navPoint id="np\#(chapterOrder)" playOrder="\#(chapterOrder)"><navLabel><text>\#(XMLText.escape(ch.title))</text></navLabel><content src="\#(path)"/>"#
                + sub + "</navPoint>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
        <head>
        <meta name="dtb:uid" content="urn:uuid:\(identifier)"/>
        <meta name="dtb:depth" content="2"/>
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
