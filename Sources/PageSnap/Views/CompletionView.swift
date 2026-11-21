import PageSnapCore
import SwiftUI

/// 완료 화면: 출력 형식(텍스트 EPUB / Kindle PDF / 원본 PDF)을 골라 저장한다.
/// 저장한 뒤에도 남아 있어 다른 형식을 더 만들 수 있고, [완료]를 눌러야 임시 캡처가 지워진다.
struct CompletionView: View {
    @Environment(AppModel.self) private var model
    let session: CaptureSession

    @State private var excludeFront = 0
    @State private var excludeBack = 0
    @State private var fileName = ""
    @State private var format: OutputFormat = .textEPUB
    @State private var quality: PDFQuality = .high
    @State private var confirmDiscard = false
    @State private var estimatedBytes: Int64?
    @State private var firstThumb: NSImage?
    @State private var lastThumb: NSImage?

    private var frames: [URL] { session.frames }
    private var total: Int { frames.count }
    private var included: Int { max(0, total - excludeFront - excludeBack) }
    private var isBusy: Bool {
        if case .exporting = session.state { return true }
        return model.isWorking
    }
    private var profile: KindleProfile { model.settings.kindleProfile }
    private var defaultFormat: OutputFormat { model.settings.bookKind.defaultFormat }
    private var isImported: Bool { session.state == .finished(.imported) || session.state == .exporting(.imported) }

    var body: some View {
        @Bindable var model = model
        // 미리보기 시트가 값과 어긋나 남았을 때 다시 그려 내리기 위해 읽는다 (AppModel.closeOCRPreview)
        let _ = model.previewRefresh
        VStack(alignment: .leading, spacing: 12) {
            header
            thumbnails
            formatPicker
            options
            if !session.exportedFiles.isEmpty { savedFiles }
            footer
        }
        .padding(20)
        .onAppear {
            quality = model.settings.quality
            format = defaultFormat
            fileName = session.suggestedTitle ?? defaultFileName()
            loadThumbnails()
        }
        .onChange(of: excludeFront) { loadThumbnails() }
        .onChange(of: excludeBack) { loadThumbnails() }
        .task(id: EstimateKey(format: format, quality: quality, profile: profile.id)) { await estimate() }
        .sheet(isPresented: $model.showOCRPreview) {
            if let review = model.ocrReview {
                OCRPreviewView(review: review, session: session)
                    .environment(model)
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isImported ? "\(total)쪽 가져옴" : "\(total)장 캡처됨")
                    .font(.title2.weight(.bold))
                Text(metaText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            ReasonChip(state: session.state, errorMessage: session.errorMessage)
        }
    }

    private var thumbnails: some View {
        GroupBox {
            HStack(spacing: 18) {
                Thumbnail(image: firstThumb, caption: included > 0 ? "#\(excludeFront + 1) 첫 페이지" : "—")
                Text("…").font(.title2).foregroundStyle(.tertiary)
                Thumbnail(image: lastThumb, caption: included > 0 ? "#\(total - excludeBack) 마지막 페이지" : "—")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
    }

    private var formatPicker: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("출력 형식")
                    Spacer()
                    Picker("출력 형식", selection: $format) {
                        ForEach(OutputFormat.allCases, id: \.self) { f in
                            Text(f == defaultFormat ? "\(f.label) ★" : f.label).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Text(formatDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
        .disabled(isBusy)
    }

    private var options: some View {
        GroupBox {
            VStack(spacing: 10) {
                row("제외할 캡처") {
                    HStack(spacing: 14) {
                        Stepper("앞 \(excludeFront)장", value: $excludeFront, in: 0...max(0, total - excludeBack - 1))
                        Stepper("뒤 \(excludeBack)장", value: $excludeBack, in: 0...max(0, total - excludeFront - 1))
                    }
                    .monospacedDigit()
                }
                Divider()
                row("파일 이름") {
                    HStack(spacing: 4) {
                        TextField("파일 이름", text: $fileName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                        Text(format.fileNameSuffix + "." + format.fileExtension).foregroundStyle(.secondary)
                    }
                }
                Divider()
                row("저장 위치") {
                    HStack(spacing: 8) {
                        Text((model.outputFolder.path as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("변경…") { model.chooseOutputFolder() }
                            .controlSize(.small)
                    }
                }
                Divider()
                if format == .originalPDF {
                    row("PDF 화질") {
                        Picker("PDF 화질", selection: $quality) {
                            ForEach(PDFQuality.allCases, id: \.self) { q in
                                Text(q.label).tag(q)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                } else {
                    row("Kindle 모델") {
                        Text("\(profile.name) · \(profile.summary) (메인 설정에서 변경)")
                            .foregroundStyle(.secondary)
                    }
                }
                Divider()
                HStack {
                    Text(included > 0 ? "포함: \(excludeFront + 1)–\(total - excludeBack)번 (\(included)페이지)" : "포함할 페이지가 없습니다")
                    Spacer()
                    Text(estimateText)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(6)
        }
        .disabled(isBusy)
    }

    private var savedFiles: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(session.exportedFiles) { file in
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("\(file.url.lastPathComponent) (\(file.sizeText))")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Finder에서 보기") { model.revealInFinder(file.url) }
                        .buttonStyle(.link)
                }
            }
            Text("다른 형식도 만들 수 있습니다. 다 끝났으면 [완료]를 눌러 임시 캡처를 정리하세요.")
                .font(.caption)
        }
        .font(.callout)
        .foregroundStyle(.green)
        .padding(10)
        .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var footer: some View {
        if isBusy {
            let progress = session.exportProgress ?? (0, max(included, 1))
            HStack(spacing: 12) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Text("\(session.progressLabel ?? "처리 중") \(progress.done) / \(progress.total)")
                    .font(.caption)
                    .monospacedDigit()
                    .frame(minWidth: 150, alignment: .trailing)
                Button("취소") { model.cancelWork() }
            }
        } else if confirmDiscard {
            HStack {
                Text("캡처한 \(total)장을 삭제할까요? 되돌릴 수 없습니다.")
                Spacer()
                Button("취소") { confirmDiscard = false }
                    .keyboardShortcut(.cancelAction)
                Button("삭제", role: .destructive) { model.discardCapture() }
            }
        } else {
            HStack {
                if session.exportedFiles.isEmpty {
                    Button("폐기", role: .destructive) { confirmDiscard = true }
                }
                Spacer()
                if !session.exportedFiles.isEmpty {
                    Button("완료") { model.finishSession() }
                        .controlSize(.large)
                }
                Button {
                    model.export(format: format, fileName: fileName, quality: quality,
                                 excludeFront: excludeFront, excludeBack: excludeBack)
                } label: {
                    Text(primaryLabel).padding(.horizontal, 8)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(included == 0)
            }
        }
    }

    // MARK: Helpers

    private var primaryLabel: String {
        switch format {
        case .textEPUB:
            if let review = model.ocrReview, review.excludeFront == excludeFront, review.excludeBack == excludeBack {
                return "인식 결과 다시 보기"
            }
            return "글자 인식 시작"
        case .kindlePDF: return "Kindle PDF 생성"
        case .originalPDF: return "PDF 생성"
        }
    }

    private var formatDescription: String {
        switch format {
        case .textEPUB:
            return "글자를 인식해 Kindle 글꼴로 다시 짠 전자책입니다. 글자 크기 조절·검색·목차가 됩니다. 인식 결과를 미리 확인한 뒤 만듭니다. Send to Kindle로 보내세요."
        case .kindlePDF:
            return "Kindle \(profile.name) 화면(\(profile.width)×\(profile.height))에 맞춘 \(profile.isColor ? "컬러" : "흑백") 이미지 PDF입니다. 여백을 자르고 대비·선명도를 보정합니다. 그림·표가 많은 책에 맞습니다."
        case .originalPDF:
            return "캡처 원본 그대로의 PDF입니다. 컴퓨터·태블릿 보관용입니다."
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
            Spacer()
            content()
        }
    }

    private var metaText: String {
        var parts: [String] = []
        if !isImported, let start = session.startedAt, let end = session.endedAt, end > start {
            let seconds = Int(end.timeIntervalSince(start))
            parts.append("소요 시간 \(seconds / 60):\(String(format: "%02d", seconds % 60))")
        }
        let px = session.pixelSize
        if px.width > 0 {
            parts.append("\(Int(px.width))×\(Int(px.height)) px")
        }
        return parts.joined(separator: " · ")
    }

    private var estimateText: String {
        guard included > 0 else { return "" }
        if format == .textEPUB { return "예상 용량: 글자 인식 후 확정" }
        guard let bytes = estimatedBytes, total > 0 else { return "예상 용량 계산 중…" }
        let scaled = bytes / Int64(total) * Int64(included)
        return "예상 용량 약 " + ByteCountFormatter.string(fromByteCount: scaled, countStyle: .file)
    }

    private func defaultFileName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HHmm"
        return "PageSnap \(f.string(from: session.startedAt ?? Date()))"
    }

    private func loadThumbnails() {
        guard included > 0 else {
            firstThumb = nil
            lastThumb = nil
            return
        }
        firstThumb = ImageCodec.thumbnail(at: frames[excludeFront])
        lastThumb = ImageCodec.thumbnail(at: frames[total - 1 - excludeBack])
    }

    private func estimate() async {
        estimatedBytes = nil
        estimatedBytes = await PDFBuilder.estimateSize(frames: frames, format: format, quality: quality, profile: profile)
    }
}

private struct EstimateKey: Hashable {
    let format: OutputFormat
    let quality: PDFQuality
    let profile: String
}

private struct Thumbnail: View {
    let image: NSImage?
    let caption: String

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: 100, height: 130)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ReasonChip: View {
    let state: CaptureState
    let errorMessage: String?

    var body: some View {
        if let content {
            Text(content.text)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .foregroundStyle(content.color)
                .background(content.color.opacity(0.14), in: Capsule())
                .help(errorMessage ?? "")
        }
    }

    private var reason: FinishReason? {
        switch state {
        case .finished(let r), .exporting(let r): return r
        default: return nil
        }
    }

    private var content: (text: String, color: Color)? {
        switch reason {
        case .lastPageDetected: return ("마지막 페이지 감지", .green)
        case .userStopped: return ("사용자 중지", .orange)
        case .limitReached: return ("최대 장수 도달", .orange)
        case .error: return ("오류로 중단됨", .red)
        case .recovered: return ("이전 캡처 복구", .blue)
        case .imported: return ("가져온 PDF", .blue)
        case nil: return nil
        }
    }
}
