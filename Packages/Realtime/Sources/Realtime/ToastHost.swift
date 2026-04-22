import SwiftUI
import DesignSystem

/// Top-anchored stack of auto-dismissing glass toasts.
/// Attach once near the app root via `.overlay(alignment: .top) { ToastHost(...) }`.
public struct ToastHost: View {
    @Bindable var center: CBNotificationCenter

    public init(center: CBNotificationCenter) {
        self.center = center
    }

    public var body: some View {
        VStack(spacing: 8) {
            ForEach(center.toasts) { toast in
                ToastPill(toast: toast) { center.handleTap(toast) }
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .move(edge: .top).combined(with: .opacity)
                        )
                    )
                    .gesture(dismissGesture(for: toast))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: center.toasts.map(\.id))
    }

    private func dismissGesture(for toast: ToastMessage) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onEnded { value in
                if value.translation.height < -20 {
                    center.dismiss(toast.id)
                }
            }
    }
}

private struct ToastPill: View {
    let toast: ToastMessage
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(toast.tint.accent.opacity(0.2))
                    Image(systemName: toast.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(toast.tint.accent)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text(toast.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .lineLimit(1)
                    if let subtitle = toast.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(CBColors.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CBColors.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(white: 0.1))
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.4), radius: 20, y: 12)
    }
}
