import PageSnapCore
import SwiftUI

/// 글자 인식 미리보기: 원본 쪽과 재구성한 텍스트를 나란히 보여 주고, 쪽마다 "이미지로 넣기"·"이 쪽 빼기"를 고른다.
struct OCRPreviewView: View {
    @Environment(AppModel.self) private var model
    @Bindable var review: OCRReview
    let session: CaptureSession

    @State private var original: NSImage?

    private var isBusy: Bool {
        if case .exporting = session.state { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            // 칸 사이 경계를 끌어 너비를 바꿀 수 있다
            HSplitView {
                pageList
                    .frame(minWidth: 150, idealWidth: 190, maxWidth: 320)
                originalPane
                    .frame(minWidth: 260, idealWidth: 460, maxWidth: .infinity)
                textPane
                    .frame(minWidth: 360, idealWidth: 560, maxWidth: .infinity)
            }
            Divider()
            bottomBar
        }
        .frame(minWidth: 900, idealWidth: 1280, maxWidth: .infinity, minHeight: 600, idealHeight: 840, maxHeight: .infinity)
        // SwiftUI 시트는 크기 조절이 꺼져 있고 최소 크기로 뜬다. 창 크기 조절을 켜고 화면에 맞게 크게 연다.
        .background(WindowAccessor { window in
            // 닫기 뒤에도 시트가 남았는지 확인할 때 쓴다 (AppModel.closeOCRPreview)
            if let window, model.previewWindow !== window { model.previewWindow = window }
            guard let window, !window.styleMask.contains(.resizable) else { return }
            window.styleMask.insert(.resizable)
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
            window.setContentSize(CGSize(width: min(1600, visible.width * 0.9), height: min(1000, visible.height * 0.9)))
        })
        .task(id: review.selectedPage) {
            original = nil
            if let url = review.frames[review.selectedPage] {
                original = ImageCodec.thumbnail(at: url, maxPixel: 1100)
            }
        }
    }

    // MARK: Sections

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("제목")
            TextField("제목", text: $review.title)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
            Text("저자")
            TextField("저자 (선택)", text: $review.author)
                .textFieldStyle(.roundedBorder)
                .frame(width: 140)
            Spacer()
            let blank = review.blankPages.filter { !review.isExcluded($0) }
            if !blank.isEmpty {
                Button("빈 쪽 모두 빼기 (\(blank.count))") { review.excludeBlankPages() }
                    .help("글자가 하나도 인식되지 않은 쪽(로딩 화면, 빈 쪽 등)을 EPUB에서 뺍니다")
            }
            let doc = review.document
            Text("\(review.pages.count)쪽 · 문단 \(doc.paragraphCount) · 제목 \(doc.headingCount) · 그림 \(doc.figureCount) · ⚠ \(review.suggestedCount)쪽 · 이미지 \(review.imagePages.subtracting(review.excludedPages).count)쪽 · 빠짐 \(review.excludedPages.count)쪽")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .disabled(isBusy)
    }

    private var pageList: some View {
        List(selection: Binding<Int?>(
            get: { review.selectedPage },
            set: { if let page = $0 { review.selectedPage = page } }
        )) {
            ForEach(review.pages, id: \.index) { page in
                let excluded = review.isExcluded(page.index)
                HStack {
                    Text("\(page.index)쪽")
                        .monospacedDigit()
                        .strikethrough(excluded)
                    if let heading = review.headingLabel(page) {
                        Text(heading)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                            .strikethrough(excluded)
                    }
                    Spacer()
                    if excluded {
                        Text("빠짐").font(.caption2).foregroundStyle(.red)
                    } else if review.isImage(page.index) {
                        Text("이미지").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        if !page.figures.isEmpty {
                            Text("▣\(page.figures.count)").font(.caption2).foregroundStyle(.blue)
                                .help("본문 사이에 잘라 넣을 그림·표 \(page.figures.count)개")
                        }
                        if page.suggestsImage {
                            Text("⚠").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                .tag(page.index)
                .opacity(excluded ? 0.55 : 1)
                .contextMenu {
                    Button(excluded ? "이 쪽 되살리기" : "이 쪽 빼기") { review.setExcluded(page.index, !excluded) }
                }
            }
        }
        .listStyle(.sidebar)
        // Delete 키로 고른 쪽을 빼거나 되살린다
        .onDeleteCommand {
            guard !isBusy else { return }
            review.setExcluded(review.selectedPage, !review.isExcluded(review.selectedPage))
        }
    }

    private var originalPane: some View {
        VStack(spacing: 8) {
            Group {
                if let original {
                    Image(nsImage: original)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .overlay { figureBoxes }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
            if let page = review.selected {
                Text("원본 \(page.index)쪽 · 인식 신뢰도 \(page.meanConfidence, format: .number.precision(.fractionLength(2)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    /// 찾은 그림 영역을 원본 위에 박스로 겹쳐 그린다 (쪽을 이미지로 넣거나 뺀 경우는 쓰이지 않으므로 그리지 않는다).
    @ViewBuilder
    private var figureBoxes: some View {
        if let page = review.selected, !review.isImage(page.index), !review.isExcluded(page.index), !page.figures.isEmpty {
            GeometryReader { geo in
                ForEach(Array(page.figures.enumerated()), id: \.offset) { _, f in
                    Rectangle()
                        .strokeBorder(Color.red, lineWidth: 2)
                        .background(Color.red.opacity(0.08))
                        .frame(width: f.width * geo.size.width, height: f.height * geo.size.height)
                        .offset(x: f.x * geo.size.width, y: f.y * geo.size.height)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private var textPane: some View {
        ScrollView {
            if let page = review.selected {
                VStack(alignment: .leading, spacing: 12) {
                    flagBox(page)
                    if review.isExcluded(page.index) {
                        VStack(spacing: 4) {
                            Text("이 쪽은 EPUB에서 빠집니다")
                            Text("되살리려면 \"이 쪽 빼기\"를 끄거나, 목록에서 Delete 키를 다시 누르세요")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.red.opacity(0.6)))
                    } else if review.isImage(page.index) {
                        let p = model.settings.kindleProfile
                        VStack(spacing: 4) {
                            Text("이 쪽은 \(p.isColor ? "컬러" : "흑백") 이미지로 EPUB에 들어갑니다")
                            Text("\(p.width)×\(p.height)에 맞춤 · 여백 제거 · 선명도 보정\(page.index == review.coverPage ? " · 표지로 사용" : "")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary))
                    } else {
                        PageTextView(page: page, original: original,
                                     references: TitleCorrection.references(title: review.title, author: review.author))
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func flagBox(_ page: PageAnalysis) -> some View {
        HStack {
            if let reason = page.imageSuggestion {
                Text("⚠ \(reason) — 이미지로 넣기를 권합니다")
            } else {
                Text("✓ 본문으로 인식됨 · \(page.charCount)자")
            }
            Spacer()
            Toggle("이미지로 넣기", isOn: Binding(
                get: { review.isImage(page.index) },
                set: { review.setImage(page.index, $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isBusy || review.isExcluded(page.index))
            Toggle("이 쪽 빼기", isOn: Binding(
                get: { review.isExcluded(page.index) },
                set: { review.setExcluded(page.index, $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(.red)
            .disabled(isBusy)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .foregroundStyle(page.suggestsImage ? Color.orange : Color.green)
        .background((page.suggestsImage ? Color.orange : Color.green).opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if isBusy {
                let progress = session.exportProgress ?? (0, 1)
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .frame(width: 220)
                Text(session.progressLabel ?? "처리 중")
                    .font(.caption)
                Spacer()
                Button("취소") { model.cancelWork() }
            } else {
                Text("목차: " + review.chapterTitles.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Button("닫기") { model.closeOCRPreview(reason: "닫기 버튼·Esc") }
                    .keyboardShortcut(.cancelAction)
                Button {
                    model.buildEPUB()
                } label: {
                    Text("EPUB 생성").padding(.horizontal, 8)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(review.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// 한 쪽의 재구성 결과: 지운 줄은 취소선, 감지한 편집 효과(인용문·정렬·빈 줄·각주 등)는 태그와 모양으로 보여 준다.
private struct PageTextView: View {
    let page: PageAnalysis
    /// 원본 쪽 썸네일 (그림 블록 자리에 잘라 보여 준다)
    var original: NSImage?
    /// 제목·저자 (잘못 읽힌 글자를 바로잡아 EPUB과 같게 보여 준다)
    var references: [String] = []

    private var removedTop: [AnalyzedLine] { page.lines.filter { $0.role.isRemoved && $0.box.midY < 0.5 } }
    private var removedBottom: [AnalyzedLine] { page.lines.filter { $0.role.isRemoved && $0.box.midY >= 0.5 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(removedTop.enumerated()), id: \.offset) { _, line in
                removed(line)
            }
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                let fixed = corrected(block)
                BlockPreview(block: fixed, correctedFromTitle: fixed.text != block.text,
                             figureImage: block.region.flatMap { crop(original, $0) },
                             figureTextLines: block.region.map { r in page.lines.filter { $0.role.isFigureText && r.containsCenter(of: $0.box) }.count } ?? 0)
            }
            ForEach(Array(removedBottom.enumerated()), id: \.offset) { _, line in
                removed(line)
            }
            if page.blocks.isEmpty && page.lines.isEmpty {
                Text("인식된 글자가 없습니다.").foregroundStyle(.secondary)
            }
        }
    }

    /// 원본 썸네일에서 그림 영역만 잘라 낸다.
    private func crop(_ image: NSImage?, _ region: PageSnapCore.NormalizedRect) -> NSImage? {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let part = cg.cropped(to: region) else { return nil }
        return NSImage(cgImage: part, size: NSSize(width: part.width, height: part.height))
    }

    private func corrected(_ block: PageBlock) -> PageBlock {
        var b = block
        b.text = TitleCorrection.correct(block.text, references: references)
        return b
    }

    private func removed(_ line: AnalyzedLine) -> some View {
        Text("\(line.text) (\(line.role == .pageNumber ? "쪽 번호" : (line.role == .decoration ? "장식" : "반복 머리글")) · 제거됨)")
            .font(.caption)
            .strikethrough()
            .foregroundStyle(.tertiary)
    }
}

/// 블록 하나: 태그 줄 + 원문 편집을 흉내 낸 본문.
private struct BlockPreview: View {
    let block: PageBlock
    var correctedFromTitle = false
    /// 그림 블록: 원본에서 잘라 낸 조각 (아직 못 읽었으면 nil)
    var figureImage: NSImage?
    /// 그림 블록: 영역 안에 들어 본문에서 빠진 글자 줄 수
    var figureTextLines = 0

    var body: some View {
        VStack(alignment: horizontal, spacing: 3) {
            if !tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(tags, id: \.self) { marker($0) }
                    if let color = block.style.color {
                        Circle().fill(swatch(color)).frame(width: 9, height: 9)
                    }
                }
            }
            content
        }
        .padding(.leading, block.style.inset * 300)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .padding(.top, block.style.spaceBefore ? 14 : 0)
    }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .heading:
            text(block.text, font: .system(size: block.headingLevel >= 4 ? 14 : (block.headingLevel == 3 ? 16 : 19), weight: .semibold))
        case .epigraph, .blockquote:
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 3)
                text(block.text, font: .system(size: 14, design: .serif))
            }
            .padding(.leading, 14)
        case .scene:
            text(block.text, font: .system(size: 14))
        case .footnote:
            VStack(alignment: .leading, spacing: 4) {
                Divider().frame(width: 80)
                text(block.text, font: .system(size: 11.5, design: .serif))
            }
        case .figure:
            VStack(alignment: .leading, spacing: 3) {
                if let figureImage {
                    Image(nsImage: figureImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 320, alignment: .leading)
                        .overlay(Rectangle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1))
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.12)).frame(height: 80)
                }
                if figureTextLines > 0 {
                    Text("영역 안 글자 \(figureTextLines)줄은 본문에서 빠지고 그림에만 남습니다")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        case .listItem, .paragraph:
            text((block.style.indented ? "\u{3000}" : "") + block.text, font: .system(size: bodySize, design: .serif))
        }
    }

    private func text(_ string: String, font: Font) -> some View {
        Text(string)
            .font(font)
            .lineSpacing(5)
            .multilineTextAlignment(textAlignment)
            .foregroundStyle(block.style.color.map(swatch) ?? Color.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var bodySize: CGFloat {
        switch block.style.size {
        case .normal: return 14
        case .small: return 12.5
        case .smaller: return 11
        }
    }

    private var tags: [String] {
        var t: [String] = []
        switch block.kind {
        case .heading: t.append(block.headingLevel >= 4 ? "항목 제목 (목차 제외)" : (block.headingLevel == 3 ? "절 제목 → 목차" : "장 제목 → 목차"))
        case .epigraph: t.append("인용문")
        case .blockquote: t.append("블록 인용")
        case .scene: t.append("장면 전환")
        case .footnote: t.append("각주")
        case .listItem: t.append("목록")
        case .figure: t.append("그림")
        case .paragraph: break
        }
        if block.continuesFromPrevious { t.append("↩ 앞 쪽에서 이어짐") }
        if correctedFromTitle { t.append("제목·저자로 고침") }
        if block.style.spaceBefore { t.append("빈 줄") }
        if block.kind == .paragraph, !block.style.indented, block.style.alignment == .start { t.append("들여쓰기 없음") }
        if block.kind != .scene {
            switch block.style.alignment {
            case .center: t.append("가운데")
            case .end: t.append("오른쪽")
            case .start: break
            }
        }
        switch block.style.size {
        case .small: t.append("작은 글씨")
        case .smaller: t.append("더 작은 글씨")
        case .normal: break
        }
        if block.style.inset > 0 { t.append("왼쪽 여백 \(Int((block.style.inset * 100).rounded()))%") }
        if block.text.contains("\n"), block.kind != .epigraph { t.append("줄바꿈 유지") }
        if block.continuesToNext { t.append("↪ 다음 쪽과 이어 붙임") }
        return t
    }

    private var horizontal: HorizontalAlignment {
        switch effectiveAlignment {
        case .center: return .center
        case .end: return .trailing
        case .start: return .leading
        }
    }

    private var frameAlignment: Alignment {
        switch effectiveAlignment {
        case .center: return .center
        case .end: return .trailing
        case .start: return .leading
        }
    }

    private var textAlignment: TextAlignment {
        switch effectiveAlignment {
        case .center: return .center
        case .end: return .trailing
        case .start: return .leading
        }
    }

    private var effectiveAlignment: BlockAlignment {
        block.kind == .scene ? .center : block.style.alignment
    }

    private func swatch(_ c: ColorRGB) -> Color {
        Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }

    private func marker(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.blue)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }
}
