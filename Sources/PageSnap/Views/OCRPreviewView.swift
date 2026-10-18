import PageSnapCore
import SwiftUI

/// 글자 인식 미리보기: 원본 쪽과 재구성한 텍스트를 나란히 보여 주고, 쪽마다 "이미지로 넣기"를 고른다.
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
            HStack(spacing: 0) {
                pageList
                    .frame(width: 160)
                Divider()
                originalPane
                    .frame(width: 320)
                Divider()
                textPane
                    .frame(maxWidth: .infinity)
            }
            Divider()
            bottomBar
        }
        .frame(width: 1000, height: 680)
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
            let doc = review.document
            Text("\(review.pages.count)쪽 · 문단 \(doc.paragraphCount) · 제목 \(doc.headingCount) · ⚠ \(review.suggestedCount)쪽 · 이미지 \(review.imagePages.count)쪽")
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
                HStack {
                    Text("\(page.index)쪽")
                        .monospacedDigit()
                    if let heading = page.blocks.first(where: { $0.kind == .heading }) {
                        Text(heading.text)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if review.isImage(page.index) {
                        Text("이미지").font(.caption2).foregroundStyle(.secondary)
                    } else if page.suggestsImage {
                        Text("⚠").font(.caption).foregroundStyle(.orange)
                    }
                }
                .tag(page.index)
            }
        }
        .listStyle(.sidebar)
    }

    private var originalPane: some View {
        VStack(spacing: 8) {
            Group {
                if let original {
                    Image(nsImage: original)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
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

    private var textPane: some View {
        ScrollView {
            if let page = review.selected {
                VStack(alignment: .leading, spacing: 12) {
                    flagBox(page)
                    if review.isImage(page.index) {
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
                        PageTextView(page: page)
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
                Button("닫기") { model.showOCRPreview = false }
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

/// 한 쪽의 재구성 결과: 지운 줄은 취소선, 제목·이어 붙임은 태그로 표시한다.
private struct PageTextView: View {
    let page: PageAnalysis

    private var removedTop: [AnalyzedLine] { page.lines.filter { $0.role.isRemoved && $0.box.midY < 0.5 } }
    private var removedBottom: [AnalyzedLine] { page.lines.filter { $0.role.isRemoved && $0.box.midY >= 0.5 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(removedTop.enumerated()), id: \.offset) { _, line in
                removed(line)
            }
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                switch block.kind {
                case .heading:
                    HStack(spacing: 6) {
                        Text(block.text).font(.title3.weight(.semibold))
                        marker("제목 → 목차")
                    }
                case .paragraph:
                    VStack(alignment: .leading, spacing: 3) {
                        if block.continuesFromPrevious { marker("↩ 앞 쪽에서 이어짐") }
                        Text(block.text)
                            .font(.system(size: 14, design: .serif))
                            .lineSpacing(5)
                            .textSelection(.enabled)
                        if block.continuesToNext { marker("↪ 다음 쪽과 이어 붙임") }
                    }
                }
            }
            ForEach(Array(removedBottom.enumerated()), id: \.offset) { _, line in
                removed(line)
            }
            if page.blocks.isEmpty && page.lines.isEmpty {
                Text("인식된 글자가 없습니다.").foregroundStyle(.secondary)
            }
        }
    }

    private func removed(_ line: AnalyzedLine) -> some View {
        Text("\(line.text) (\(line.role == .pageNumber ? "쪽 번호" : "반복 머리글") · 제거됨)")
            .font(.caption)
            .strikethrough()
            .foregroundStyle(.tertiary)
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
