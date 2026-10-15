import PageSnapCore
import SwiftUI

/// 캡처 완료 화면: 확인 후 PDF 생성 또는 폐기.
struct CompletionView: View {
    @Environment(AppModel.self) private var model
    let session: CaptureSession

    @State private var excludeFront = 0
    @State private var excludeBack = 0
    @State private var fileName = ""
    @State private var quality: PDFQuality = .high
    @State private var confirmDiscard = false
    @State private var estimatedBytes: Int64?
    @State private var firstThumb: NSImage?
    @State private var lastThumb: NSImage?

    private var frames: [URL] { session.frames }
    private var total: Int { frames.count }
    private var included: Int { max(0, total - excludeFront - excludeBack) }
    private var isExporting: Bool { session.state == .exporting }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            thumbnails
            options
            footer
        }
        .padding(20)
        .onAppear {
            quality = model.settings.quality
            fileName = session.suggestedTitle ?? defaultFileName()
            loadThumbnails()
        }
        // 장수 변화는 estimateText에서 비례 계산하므로 다시 인코딩하지 않는다.
        .onChange(of: excludeFront) { loadThumbnails() }
        .onChange(of: excludeBack) { loadThumbnails() }
        .task(id: quality) { await estimate() }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(total)장 캡처됨")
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
            .padding(.vertical, 6)
        }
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
                            .frame(width: 260)
                        Text(".pdf").foregroundStyle(.secondary)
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
                Divider()
                HStack {
                    Text(included > 0 ? "PDF에 포함: \(excludeFront + 1)–\(total - excludeBack)번 캡처 (\(included)페이지)" : "포함할 페이지가 없습니다")
                    Spacer()
                    Text(estimateText)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(6)
        }
        .disabled(isExporting)
    }

    @ViewBuilder
    private var footer: some View {
        if isExporting {
            let progress = session.exportProgress ?? (0, max(included, 1))
            HStack(spacing: 12) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Text("PDF 생성 중 \(progress.done) / \(progress.total)")
                    .font(.caption)
                    .monospacedDigit()
                    .frame(minWidth: 120, alignment: .trailing)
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
                Button("폐기", role: .destructive) { confirmDiscard = true }
                Spacer()
                Button {
                    model.settings.quality = quality
                    Task {
                        await model.exportPDF(
                            fileName: fileName,
                            quality: quality,
                            excludeFront: excludeFront,
                            excludeBack: excludeBack
                        )
                    }
                } label: {
                    Text("PDF 생성").padding(.horizontal, 8)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(included == 0)
            }
        }
    }

    // MARK: Helpers

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
            Spacer()
            content()
        }
    }

    private var metaText: String {
        var parts: [String] = []
        if let start = session.startedAt, let end = session.endedAt {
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
        guard included > 0, let bytes = estimatedBytes, total > 0 else { return "예상 용량 계산 중…" }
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
        let first = frames[excludeFront]
        let last = frames[total - 1 - excludeBack]
        firstThumb = ImageCodec.thumbnail(at: first)
        lastThumb = ImageCodec.thumbnail(at: last)
    }

    private func estimate() async {
        estimatedBytes = nil
        estimatedBytes = await PDFBuilder.estimateSize(frames: frames, quality: quality)
    }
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
            .frame(width: 120, height: 150)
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

    private var content: (text: String, color: Color)? {
        switch state {
        case .finished(.lastPageDetected): return ("마지막 페이지 감지", .green)
        case .finished(.userStopped): return ("사용자 중지", .orange)
        case .finished(.limitReached): return ("최대 장수 도달", .orange)
        case .finished(.error): return ("오류로 중단됨", .red)
        case .finished(.recovered): return ("이전 캡처 복구", .blue)
        default: return nil
        }
    }
}
