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
            // Grabber
            Capsule()
                .fill(Color.white.opacity(0.2))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 18)

            // Clock warning glyph
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(CBColors.warning.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(CBColors.warning.opacity(0.3), lineWidth: 0.5)
                    )
                    .frame(width: 52, height: 52)
                Image(systemName: "clock")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color(hex: 0xfbbf24))
            }
            .padding(.bottom, 14)

            Text("Session expired")
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(CBColors.fg)

            Text("For your security we signed you out after 30 days of inactivity. Re-authenticate to continue where you left off — your drafts are saved.")
                .font(.system(size: 14))
                .foregroundStyle(CBColors.muted)
                .lineSpacing(3)
                .padding(.top, 6)

            HStack(spacing: 10) {
                Button(action: onDismiss) {
                    Text("Not now")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CBColors.fg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(CBColors.hair, lineWidth: 0.5)
                                )
                        )
                }
                .buttonStyle(.cbPress(scale: 0.98, pressedOpacity: 0.9))

                Button(action: onReauth) {
                    Text("Sign in again")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(CBColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.cbPress(scale: 0.98, pressedOpacity: 0.9))
                .layoutPriority(1.5)
            }
            .padding(.top, 22)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 30)
        .background(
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
        )
    }
}

#Preview("SessionExpired") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        VStack { Spacer(); SessionExpiredSheet(onDismiss: {}, onReauth: {}) }
    }
    .preferredColorScheme(.dark)
}
