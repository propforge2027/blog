import SwiftUI

/// 全局轻提示 + 错误弹窗，挂在每个 Tab 的根视图上。
struct StoreFeedback: ViewModifier {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let toast = store.toast {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.text(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Theme.surface(scheme), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.divider(scheme), lineWidth: 0.8))
                        .shadow(color: .black.opacity(0.08), radius: 14, y: 5)
                        .padding(.top, 8)
                        .padding(.horizontal, 24)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task(id: toast) {
                            try? await Task.sleep(nanoseconds: 2_400_000_000)
                            if store.toast == toast {
                                withAnimation(.easeInOut(duration: 0.2)) { store.toast = nil }
                            }
                        }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.toast)
            .alert("出错了", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
    }
}

extension View {
    func storeFeedback() -> some View {
        modifier(StoreFeedback())
    }
}

struct EmptyStateView: View {
    @Environment(\.colorScheme) private var scheme
    let icon: String
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.accent)
                .frame(width: 64, height: 64)
                .background(Color.accent.opacity(0.08), in: Circle())
            Text(title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Theme.text(scheme))
            Text(subtitle)
                .font(.footnote)
                .foregroundStyle(Theme.secondary(scheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct BusyOverlay: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ProgressView()
            .padding(18)
            .background(Theme.surface(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.divider(scheme), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
    }
}
