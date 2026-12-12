import SwiftUI
import DesignSystem

/// Content of the system sheet shown when the session ends. Swiping it
/// down is the same as "Not now".
public struct SessionExpiredSheet: View {
    let isSigningIn: Bool
    let errorMessage: String?
    let onDismiss: () -> Void
    let onReauth: () -> Void

    public init(
        isSigningIn: Bool = false,
        errorMessage: String? = nil,
        onDismiss: @escaping () -> Void,
        onReauth: @escaping () -> Void
    ) {
        self.isSigningIn = isSigningIn
        self.errorMessage = errorMessage
        self.onDismiss = onDismiss
        self.onReauth = onReauth
    }

    public var body: some View {
        ScrollView {
            content
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(CBColors.warning.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(CBColors.warning.opacity(0.3), lineWidth: 0.5)
                    )
                    .frame(width: 52, height: 52)
                Image(systemName: "clock")
                    .font(.cb(size: 22, weight: .medium))
                    .foregroundStyle(CBColors.warning)
            }
            .padding(.bottom, 16)
            .accessibilityHidden(true)

            Text("Session expired")
                .font(.cb(size: 22, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(CBColors.fg)
                .accessibilityAddTraits(.isHeader)

            Text("For your security, your session has ended. Sign in again to pick up where you left off.")
                .font(.cb(size: 14))
                .foregroundStyle(CBColors.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.cb(size: 13))
                    .foregroundStyle(CBColors.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    notNowButton
                    reauthButton
                }
                VStack(spacing: 12) {
                    reauthButton
                    notNowButton
                }
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 24)
        .padding(.top, 32)
        .padding(.bottom, 24)
    }

    private var notNowButton: some View {
        Button(action: onDismiss) {
            Text("Not now")
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(CBColors.fg.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(CBColors.hair, lineWidth: 0.5)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.cbPress(scale: 0.98, pressedOpacity: 0.9))
    }

    private var reauthButton: some View {
        Button(action: onReauth) {
            Group {
                if isSigningIn {
                    ProgressView().tint(CBColors.onAccent)
                } else {
                    Text("Sign in again")
                }
            }
            .font(.cb(size: 14, weight: .semibold))
            .foregroundStyle(CBColors.onAccent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(CBColors.accent, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.cbPress(scale: 0.98, pressedOpacity: 0.9))
        .disabled(isSigningIn)
        .accessibilityLabel(isSigningIn ? "Signing in" : "Sign in again")
        .accessibilityHint("Opens a secure sign-in page")
    }
}

#Preview("SessionExpired") {
    CBColors.bg.ignoresSafeArea()
        .sheet(isPresented: .constant(true)) {
            SessionExpiredSheet(onDismiss: {}, onReauth: {})
        }
        .preferredColorScheme(.dark)
}
