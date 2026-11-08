import SwiftUI
import DesignSystem

public struct LoginScreen: View {
    let auth: AuthService

    public init(auth: AuthService) {
        self.auth = auth
    }

    public var body: some View {
        let phase = CBDayPhase.current()
        GeometryReader { geo in
            ZStack(alignment: .top) {
                CBColors.bg.ignoresSafeArea()

                // The field: the same time-of-day landscape as desktop Home.
                CBLandscape(phase: phase)
                    .frame(height: (geo.size.height + geo.safeAreaInsets.top) * 0.58)
                    .ignoresSafeArea(edges: .top)

                VStack(alignment: .leading, spacing: 0) {
                    Text("Collabute")
                        .font(.cbDisplay(size: 24, weight: .medium))
                        .tracking(-0.3)
                        .foregroundStyle(phase.ink)
                        .padding(.top, CBSpacing.s)

                    Spacer(minLength: CBSpacing.xl)

                    Text("Your proactive AI teammate, on the go.")
                        .font(.cbDisplay(size: 34, weight: .regular))
                        .tracking(-0.6)
                        .foregroundStyle(CBColors.fg)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Sign in with any email to create or access your Collabute account. Meetings, tasks and Obvee follow you from your desktop.")
                        .font(CBTypography.body)
                        .foregroundStyle(CBColors.muted)
                        .lineSpacing(4)
                        .padding(.top, CBSpacing.m)

                    if let error = auth.lastError {
                        errorBanner(message: error.userMessage)
                            .padding(.top, CBSpacing.l)
                    }

                    primaryButton
                        .padding(.top, CBSpacing.xl)
                    googleButton
                        .padding(.top, CBSpacing.s)

                    Text(.init("By continuing you agree to our **Terms** and **Privacy Policy**."))
                        .font(CBTypography.caption)
                        .foregroundStyle(CBColors.muted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity)
                        .padding(.top, CBSpacing.l)
                        .padding(.bottom, CBSpacing.s)
                }
                .padding(.horizontal, CBSpacing.xl)
            }
        }
    }

    // MARK: - Buttons

    private var isPending: Bool {
        if case .signingIn = auth.state { return true }
        return false
    }

    private var primaryButton: some View {
        CBAsyncActionButton(
            "Sign in with Collabute",
            loadingTitle: "Opening browser",
            systemImage: "arrow.right.circle.fill",
            phase: isPending ? .loading : .idle
        ) {
            Task { await auth.login(provider: nil) }
        }
    }

    private var googleButton: some View {
        Button {
            Task { await auth.login(provider: "google") }
        } label: {
            HStack(spacing: 12) {
                GoogleGlyph()
                Text("Continue with Google")
            }
            .font(.cb(size: 14, weight: .medium))
            .foregroundStyle(CBColors.fg)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous)
                    .fill(CBColors.fg.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous)
                            .strokeBorder(CBColors.hair, lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(.cbPress(scale: 0.98, pressedOpacity: 0.9))
        .disabled(isPending)
    }

    private func errorBanner(message: String) -> some View {
        Text(message)
            .font(.cb(size: 13))
            .foregroundStyle(CBColors.destructive)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(CBColors.record.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(CBColors.record.opacity(0.3), lineWidth: 0.5)
                    )
            )
    }
}

private struct GoogleGlyph: View {
    var body: some View {
        Canvas { ctx, _ in
            // Simplified Google G — use a system symbol to stay out of the legal weeds
            let symbol = Image(systemName: "g.circle.fill")
            ctx.draw(symbol, in: CGRect(origin: .zero, size: CGSize(width: 16, height: 16)))
        }
        .frame(width: 16, height: 16)
        .foregroundStyle(CBColors.fg)
    }
}

#Preview("Login") {
    LoginScreen(auth: AuthService())
        .preferredColorScheme(.dark)
}
