import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let permissions = model.permissions
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("두 가지 권한이 필요합니다")
                    .font(.title2.weight(.bold))
                Text("권한은 시스템 설정 › 개인정보 보호 및 보안에서 허용합니다. 모든 처리는 이 Mac 안에서만 이루어집니다.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            GroupBox {
                VStack(spacing: 0) {
                    PermissionRow(
                        symbol: "rectangle.dashed.badge.record",
                        title: "화면 및 시스템 오디오 기록",
                        detail: "책 페이지를 캡처하는 데 사용합니다.",
                        granted: permissions.screenRecording,
                        requested: permissions.screenRequested,
                        action: { permissions.requestScreenRecording() }
                    )
                    Divider().padding(.vertical, 8)
                    PermissionRow(
                        symbol: "keyboard",
                        title: "손쉬운 사용",
                        detail: "브라우저에 다음 페이지 키를 보내는 데 사용합니다.",
                        granted: permissions.accessibility,
                        requested: permissions.accessibilityRequested,
                        action: { permissions.requestAccessibility() }
                    )
                }
                .padding(6)
            }

            Text("화면 기록 권한은 허용한 뒤 앱을 다시 시작해야 적용될 수 있습니다. 알림 권한은 선택 사항입니다.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("시스템 설정에서 켜져 있는데도 여기서 인식되지 않나요?")
                    .font(.callout.weight(.semibold))
                Text("앱을 새로 빌드해 서명이 바뀌면, macOS가 예전 앱의 권한으로 기억하고 있어 새 앱을 인식하지 못합니다. 아래 버튼으로 예전 권한 기록을 지우고 다시 시작한 뒤, 두 권한을 한 번 더 허용하세요. 빌드 스크립트가 같은 인증서로 서명하므로 그 뒤로는 다시 빌드해도 유지됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("권한 기록 초기화 후 다시 시작") { permissions.resetAndRelaunch() }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack {
                Button("앱 다시 시작") { permissions.relaunch() }
                Spacer()
                Button("계속") {
                    model.onboardingDone = true
                    model.refreshPreview()
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .disabled(!permissions.allGranted)
            }
        }
        .padding(20)
        .onAppear { permissions.startPolling() }
        .onDisappear { permissions.stopPolling() }
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let detail: String
    let granted: Bool
    let requested: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 34, height: 34)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("허용됨", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout.weight(.semibold))
            } else {
                Button(requested ? "시스템 설정에서 허용 대기…" : "시스템 설정 열기", action: action)
            }
        }
    }
}
