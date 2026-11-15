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
            if geo.size.width > geo.size.height {
                // Wide (landscape, iPhone Duo open): the field beside the sign-in.
                HStack(spacing: 0) {
                    CBLandscape(phase: phase, fade: false)
                        .frame(width: geo.size.width * 0.5)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                    ScrollView {
                        content(titleInk: CBColors.fg)
                            .frame(maxWidth: 440)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .background(CBColors.bg.ignoresSafeArea())
            } else {
                ZStack(alignment: .top) {
                    CBColors.bg.ignoresSafeArea()

                    // The field: the same time-of-day landscape as desktop Home.
                    CBLandscape(phase: phase)
                        .frame(height: (geo.size.height + geo.safeAreaInsets.top) * 0.58)
                        .ignoresSafeArea(edges: [.top, .horizontal])
                        .accessibilityHidden(true)

                    ScrollView {
                        content(titleInk: phase.ink)
                            .frame(maxWidth: CBLayout.formWidth)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .onChange(of: auth.lastError) { _, error in
            guard let error else { return }
            AccessibilityNotification.Announcement(error.userMessage).post()
        }
    }

    private func content(titleInk: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Collabute")
                .font(.cbDisplay(size: 24, weight: .medium))
                .tracking(-0.3)
                .foregroundStyle(titleInk)
                .padding(.top, CBSpacing.s)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: CBSpacing.xl)

            Text("Your proactive AI teammate, on the go.")
                .font(.cbDisplay(size: 34, weight: .regular))
                .tracking(-0.6)
                .foregroundStyle(CBColors.fg)
                .fixedSize(horizontal: false, vertical: true)

            Text("Sign in with any email to create or access your Collabute account. Meetings, chat and Obvee follow you from your desktop.")
                .font(CBTypography.body)
                .foregroundStyle(CBColors.muted)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, CBSpacing.m)

            if let error = auth.lastError {
                errorBanner(message: error.userMessage)
                    .padding(.top, CBSpacing.l)
            }

            primaryButton
                .padding(.top, CBSpacing.xl)

            Text(.init("By continuing you agree to our [Terms](https://collabute.ai/terms-and-conditions) and [Privacy Policy](https://collabute.ai/privacy-policy)."))
                .font(CBTypography.caption)
                .foregroundStyle(CBColors.muted)
                .tint(CBColors.fg)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, CBSpacing.l)
                .padding(.bottom, CBSpacing.s)
        }
        .padding(.horizontal, CBSpacing.xl)
    }

    // MARK: - Buttons

    private var isPending: Bool {
        if case .signingIn = auth.state { return true }
        return false
    }

    /// AuthKit's hosted page lists every sign-in method the workspace has
    /// enabled (email, Google, SSO), so one entry point covers them all.
    private var primaryButton: some View {
        CBAsyncActionButton(
            "Sign in with Collabute",
            loadingTitle: "Opening browser",
            systemImage: "arrow.right.circle.fill",
            phase: isPending ? .loading : .idle
        ) {
            Task { await auth.login(provider: nil) }
        }
        .accessibilityHint("Opens a secure sign-in page")
    }

    private func errorBanner(message: String) -> some View {
        Label {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
        }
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }
}

#Preview("Login") {
    LoginScreen(auth: AuthService())
        .preferredColorScheme(.dark)
}
