import PageSnapCore
import SwiftUI

/// 메인(설정) 화면.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showAdvanced = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Form {
                Section("캡처 대상") {
                    Picker("디스플레이", selection: Binding(
                        get: { model.settings.displayUUID ?? "" },
                        set: { model.selectDisplay(uuid: $0) }
                    )) {
                        ForEach(model.displays) { display in
                            Text(display.menuTitle).tag(display.uuid)
                        }
                    }
                    LabeledContent {
                        Picker("책 유형", selection: $model.settings.bookKind) {
                            ForEach(BookKind.allCases, id: \.self) { kind in
                                Text(kind.label).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    } label: {
                        Text("책 유형")
                        Text("완료 후 기본 출력: " + (model.settings.bookKind == .text ? "텍스트 EPUB (글자 인식)" : "Kindle 최적화 PDF"))
                    }
                    RegionRow()
                }

                Section("페이지 넘김") {
                    LabeledContent("넘김 키") {
                        HStack(spacing: 8) {
                            Picker("넘김 키", selection: $model.settings.nextKey) {
                                ForEach(nextKeyOptions, id: \.self) { key in
                                    Text(key.displayString).tag(key)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            KeyRecorderButton(title: "직접 입력") { combo in
                                model.settings.nextKey = combo
                            }
                        }
                    }
                    LabeledContent {
                        Button("고급 설정…") { showAdvanced = true }
                    } label: {
                        Text("넘김 후 대기")
                        Text("화면 안정화 감지 · 최소 \(format(model.settings.minWait))초 / 최대 \(format(model.settings.maxWait))초")
                    }
                }

                Section("출력") {
                    LabeledContent("저장 위치") {
                        HStack(spacing: 8) {
                            Text(abbreviatedPath(model.outputFolder))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("변경…") { model.chooseOutputFolder() }
                        }
                    }
                    LabeledContent {
                        Picker("Kindle 모델", selection: $model.settings.kindleProfileID) {
                            ForEach(KindleProfile.presets) { profile in
                                Text(profile.name).tag(profile.id)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    } label: {
                        Text("Kindle 모델")
                        Text(model.settings.kindleProfile.summary)
                    }
                    LabeledContent("중지 단축키") {
                        HStack(spacing: 8) {
                            Text(model.settings.stopHotKey.displayString)
                                .font(.body.weight(.semibold))
                            KeyRecorderButton(title: "변경", requiresModifier: true) { combo in
                                model.settings.stopHotKey = combo
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(minHeight: 540)

            HStack {
                PermissionStatusLine()
                Spacer()
                Button("기존 PDF 변환…") { model.chooseAndImportPDF() }
                    .controlSize(.large)
                    .disabled(model.isCapturing || model.isWorking)
                    .help("PageSnap으로 만든 PDF를 Kindle용 EPUB·PDF로 다시 만듭니다. PDF를 이 창에 끌어다 놓아도 됩니다.")
                Button {
                    model.startCapture()
                } label: {
                    Text("캡처 시작").padding(.horizontal, 8)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(!model.permissions.allGranted || model.selectedDisplay == nil || model.isCapturing)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .sheet(isPresented: $showAdvanced) {
            AdvancedSettingsSheet()
        }
        .overlay {
            if let progress = model.importProgress {
                ImportProgressOverlay(done: progress.done, total: progress.total) { model.cancelWork() }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let pdf = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return false }
            model.importPDF(pdf)
            return true
        }
        .onAppear {
            model.permissions.refresh()
            model.refreshDisplays()
            model.refreshPreview()
        }
    }

    private var nextKeyOptions: [KeyCombo] {
        var keys = KeyCombo.nextPagePresets
        if !keys.contains(model.settings.nextKey) { keys.append(model.settings.nextKey) }
        return keys
    }

    private func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func abbreviatedPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}

/// 캡처 영역 설명 + 미리보기 + 버튼.
private struct RegionRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("캡처 영역")
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if model.selectedRegion != nil {
                    Text("지정한 영역은 PageSnap 창이 앞에 있을 때 화면에 회색 테두리로 표시됩니다 (캡처에는 찍히지 않음).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 300, alignment: .leading)
                }
                if let height = capturePixelHeight, height < 1400 {
                    Text("⚠ 캡처 높이 \(height)px — 글자 인식과 Kindle 선명도가 떨어집니다. 뷰어를 확대하거나 영역을 크게 지정하세요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 300, alignment: .leading)
                }
                HStack(spacing: 6) {
                    Button("영역 지정…") { model.beginRegionSelection() }
                    Button("전체화면") { model.useFullScreen() }
                        .disabled(model.selectedRegion == nil)
                }
                .padding(.top, 2)
            }
            Spacer()
            RegionPreview()
                .frame(width: 160, height: 100)
        }
        .padding(.vertical, 4)
    }

    private var capturePixelHeight: Int? {
        guard let display = model.selectedDisplay else { return nil }
        let ptH = model.selectedRegion?.height ?? Double(display.size.height)
        return Int((ptH * display.scale).rounded())
    }

    private var description: String {
        guard let display = model.selectedDisplay else { return "디스플레이 없음" }
        let ptW: Double, ptH: Double
        if let r = model.selectedRegion {
            ptW = r.width
            ptH = r.height
        } else {
            ptW = display.size.width
            ptH = display.size.height
        }
        let pxW = Int((ptW * display.scale).rounded())
        let pxH = Int((ptH * display.scale).rounded())
        let prefix = model.selectedRegion == nil ? "전체화면 · " : ""
        return "\(prefix)\(Int(ptW))×\(Int(ptH)) pt · \(pxW)×\(pxH) px"
    }
}

/// 선택 디스플레이 축소 화면 위에 캡처 영역을 표시한다.
private struct RegionPreview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { geo in
            let display = model.selectedDisplay
            let aspect = display.map { $0.size.width / max($0.size.height, 1) } ?? 1.6
            let fit = fitSize(container: geo.size, aspect: aspect)
            ZStack(alignment: .topLeading) {
                Group {
                    if let image = model.displayPreview {
                        Image(decorative: image, scale: 1)
                            .resizable()
                    } else {
                        LinearGradient(colors: [.gray.opacity(0.5), .gray.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .frame(width: fit.width, height: fit.height)

                if let display, let r = model.selectedRegion {
                    let k = fit.width / display.size.width
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.2))
                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1.5))
                        .frame(width: r.width * k, height: r.height * k)
                        .offset(x: r.x * k, y: r.y * k)
                }
            }
            .frame(width: fit.width, height: fit.height)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
        }
    }

    private func fitSize(container: CGSize, aspect: CGFloat) -> CGSize {
        if container.width / container.height > aspect {
            return CGSize(width: container.height * aspect, height: container.height)
        }
        return CGSize(width: container.width, height: container.width / aspect)
    }
}

private struct PermissionStatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            status("화면 기록", model.permissions.screenRecording)
            status("손쉬운 사용", model.permissions.accessibility)
        }
        .font(.caption)
    }

    private func status(_ title: String, _ ok: Bool) -> some View {
        Label(ok ? "\(title) 허용됨" : "\(title) 필요", systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(ok ? .green : .orange)
    }
}

/// 고급 설정 시트.
private struct AdvancedSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CaptureSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("고급 설정").font(.headline)
            Form {
                LabeledContent("최소 대기") {
                    numberField(value: $draft.minWait, unit: "초")
                }
                LabeledContent("최대 대기") {
                    numberField(value: $draft.maxWait, unit: "초")
                }
                LabeledContent("로딩 화면 최대 대기") {
                    numberField(value: $draft.loadingMaxWait, unit: "초")
                }
                LabeledContent("마지막 페이지 확인 재시도") {
                    Stepper("\(draft.endRetryCount)회", value: $draft.endRetryCount, in: 0...10)
                }
                LabeledContent("최대 캡처 장수") {
                    HStack(spacing: 4) {
                        TextField("", value: $draft.maxPages, format: .number)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                        Text("장")
                    }
                }
                LabeledContent("시작 카운트다운") {
                    Stepper("\(draft.countdownSeconds)초", value: $draft.countdownSeconds, in: 3...15)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(minHeight: 310)

            Text("넘긴 뒤 화면이 \(draft.sampleInterval.formatted())초 간격으로 \(draft.requiredStableSamples)회 연속 변하지 않으면 캡처합니다. 최대 대기를 넘기면 그 시점 화면을 캡처합니다. 넘긴 뒤 화면이 비어 있으면(뷰어의 로딩 화면) 내용이 나타날 때까지 로딩 화면 최대 대기만큼 기다리고, 그래도 비어 있으면 빈 쪽으로 저장합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("기본값") { draft.resetAdvanced() }
                Spacer()
                Button("취소") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("완료") {
                    var s = model.settings
                    s.minWait = draft.minWait
                    s.maxWait = draft.maxWait
                    s.loadingMaxWait = draft.loadingMaxWait
                    s.endRetryCount = draft.endRetryCount
                    s.maxPages = draft.maxPages
                    s.countdownSeconds = draft.countdownSeconds
                    s.clamp()
                    model.settings = s
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { draft = model.settings }
    }

    private func numberField(value: Binding<Double>, unit: String) -> some View {
        HStack(spacing: 4) {
            TextField("", value: value, format: .number.precision(.fractionLength(0...2)))
                .frame(width: 70)
                .multilineTextAlignment(.trailing)
            Text(unit)
        }
    }
}

/// 기존 PDF에서 쪽 이미지를 꺼내는 동안 표시한다.
private struct ImportProgressOverlay: View {
    let done: Int
    let total: Int
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.15)
            VStack(alignment: .leading, spacing: 10) {
                Text("PDF 가져오는 중").font(.headline)
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                HStack {
                    Text("쪽 이미지 추출 중 \(done) / \(total)")
                        .font(.caption)
                        .monospacedDigit()
                    Spacer()
                    Button("취소", action: onCancel)
                }
            }
            .padding(18)
            .frame(width: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(radius: 12)
        }
    }
}
