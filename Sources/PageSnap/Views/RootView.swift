import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            if let toast = model.toast {
                ToastBanner(toast: toast)
                    .padding([.horizontal, .top], 16)
            }
            switch model.screen {
            case .onboarding:
                OnboardingView()
            case .settings:
                SettingsView()
            case .completion:
                if let session = model.session {
                    CompletionView(session: session)
                        .id(ObjectIdentifier(session))
                }
            }
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .background(WindowAccessor { window in
            if let window, model.mainWindow !== window {
                model.mainWindow = window
            }
        })
        .task {
            if model.openMainWindowAction == nil {
                model.openMainWindowAction = { openWindow(id: "main") }
            }
            model.checkForLeftoverSessions()
        }
    }
}

struct ToastBanner: View {
    @Environment(AppModel.self) private var model
    let toast: Toast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(toast.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if toast.sendToKindle {
                Button("Send to Kindle 열기") { model.openSendToKindle() }
                    .controlSize(.small)
            }
            if let url = toast.revealURL {
                Button("Finder에서 보기") { model.revealInFinder(url) }
                    .controlSize(.small)
            }
            Button {
                model.toast = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("닫기")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var icon: String {
        switch toast.style {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch toast.style {
        case .info: return .blue
        case .success: return .green
        case .warning: return .orange
        }
    }
}
