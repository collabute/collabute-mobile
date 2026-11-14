import SwiftUI
import DesignSystem

public struct SessionExpiredSheet: View {
    let onDismiss: () -> Void
    let onReauth: () -> Void

    public init(onDismiss: @escaping () -> Void, onReauth: @escaping () -> Void) {
        self.onDismiss = onDismiss
        self.onReauth = onReauth
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(CBColors.fg.opacity(0.2))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .accessibilityHidden(true)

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

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    notNowButton
                    reauthButton.layoutPriority(1.5)
                }
                VStack(spacing: 12) {
                    reauthButton
                    notNowButton
                }
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .background {
            UnevenRoundedRectangle(
                topLeadingRadius: 28, bottomLeadingRadius: 0,
                bottomTrailingRadius: 0, topTrailingRadius: 28
            )
            .fill(CBColors.card)
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 28, bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0, topTrailingRadius: 28
                )
                .strokeBorder(CBColors.hair, lineWidth: 0.5)
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onDismiss)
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
            Text("Sign in again")
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(CBColors.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(CBColors.accent, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.cbPress(scale: 0.98, pressedOpacity: 0.9))
        .accessibilityHint("Opens a secure sign-in page")
    }
}

#Preview("SessionExpired") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        VStack { Spacer(); SessionExpiredSheet(onDismiss: {}, onReauth: {}) }
    }
    .preferredColorScheme(.dark)
}
