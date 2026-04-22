import SwiftUI
import DesignSystem

public struct LoginScreen: View {
    let auth: AuthService

    public init(auth: AuthService) {
        self.auth = auth
    }

    public var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                SplashHero()
                    .frame(height: geo.size.height * 0.42)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 0) {
                    Text("COLLABUTE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(CBColors.mutedStrong)
                        .padding(.bottom, 10)

                    Text("Your proactive AI teammate, on the go.")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(CBColors.fg)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Sign in with any email to create or access your Collabute account. Calendars, meetings and tasks follow your desktop.")
                        .font(.system(size: 14))
                        .foregroundStyle(CBColors.muted)
                        .lineSpacing(4)
                        .padding(.top, 12)

                    if let error = auth.lastError {
                        errorBanner(message: error.userMessage)
                            .padding(.top, 18)
                    }

                    Spacer(minLength: 24)

                    primaryButton
                        .padding(.bottom, 10)
                    googleButton
                        .padding(.bottom, 18)

                    Text(.init("By continuing you agree to our **Terms** and **Privacy Policy**."))
                        .font(.system(size: 11))
                        .foregroundStyle(CBColors.muted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 40)

                }
                .padding(.horizontal, 28)
                .padding(.top, 32)
            }
        }
        .background(CBColors.bg.ignoresSafeArea())
    }

    // MARK: - Buttons

    private var isPending: Bool {
        if case .signingIn = auth.state { return true }
        return false
    }

    private var primaryButton: some View {
        Button {
            Task { await auth.login(provider: nil) }
        } label: {
            HStack(spacing: 8) {
                if isPending {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .controlSize(.small)
                    Text("Opening browser…")
                } else {
                    Text("Sign in with Collabute")
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(CBColors.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .foregroundStyle(.white)
            .shadow(color: CBColors.accent.opacity(0.33), radius: 14, y: 8)
            .opacity(isPending ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isPending)
    }

    private var googleButton: some View {
        Button {
            Task { await auth.login(provider: "google") }
        } label: {
            HStack(spacing: 10) {
                GoogleGlyph()
                Text("Continue with Google")
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(CBColors.fg)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(CBColors.hair, lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(isPending)
    }

    private func errorBanner(message: String) -> some View {
        Text(message)
            .font(.system(size: 13))
            .foregroundStyle(Color(hex: 0xfca5a5))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(CBColors.record.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(CBColors.record.opacity(0.3), lineWidth: 0.5)
                    )
            )
    }
}

// MARK: - Splash hero (gradient + wave + glass logo)

private struct SplashHero: View {
    var body: some View {
        ZStack {
            // Base gradient — mirrors auth-profile.jsx radial stack
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0x0f1d32),
                            Color(hex: 0x1a1330),
                            Color(hex: 0x231124),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [CBColors.accent.opacity(0.38), .clear],
                                center: .init(x: 0.15, y: 0.2),
                                startRadius: 10, endRadius: 320
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [CBColors.purple.opacity(0.4), .clear],
                                center: .init(x: 0.9, y: 1.1),
                                startRadius: 10, endRadius: 300
                            )
                        )
                )
                .overlay(WaveLines().opacity(0.35))

            // Glass logo mark
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 64, height: 64)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                )
                .overlay {
                    LogoGlyph()
                }
                .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

private struct WaveLines: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                ForEach(0..<6, id: \.self) { i in
                    Path { p in
                        let y = h * 0.45 + CGFloat(i) * 8
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addQuadCurve(
                            to: CGPoint(x: w / 2, y: y),
                            control: CGPoint(x: w / 4, y: y - 18 + sin(Double(i)) * 10)
                        )
                        p.addQuadCurve(
                            to: CGPoint(x: w, y: y),
                            control: CGPoint(x: 3 * w / 4, y: y + 18)
                        )
                    }
                    .stroke(
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.5), .clear],
                            startPoint: .leading, endPoint: .trailing
                        ),
                        lineWidth: 1
                    )
                }
            }
        }
    }
}

private struct LogoGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            var path = Path()
            path.move(to: CGPoint(x: w * 0.2, y: h * 0.5))
            path.addQuadCurve(
                to: CGPoint(x: w * 0.5, y: h * 0.5),
                control: CGPoint(x: w * 0.35, y: h * 0.2)
            )
            path.addQuadCurve(
                to: CGPoint(x: w * 0.8, y: h * 0.5),
                control: CGPoint(x: w * 0.65, y: h * 0.85)
            )
            ctx.stroke(path, with: .color(.white), lineWidth: 2.2)
            ctx.fill(
                Path(ellipseIn: CGRect(x: w * 0.46, y: h * 0.46, width: w * 0.08, height: h * 0.08)),
                with: .color(.white)
            )
        }
        .frame(width: 30, height: 30)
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
