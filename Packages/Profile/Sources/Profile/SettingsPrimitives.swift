import SwiftUI
import AuthenticationServices
import UIKit
import DesignSystem
import Networking

/// Matches `auth-profile.jsx:Row` — icon square + title + optional detail + trailing content.
struct SettingsRow<Trailing: View, Leading: View>: View {
    let systemImage: String?
    let title: String
    let detail: String?
    let danger: Bool
    let action: (() -> Void)?
    let trailing: Trailing
    let leading: Leading

    init(
        systemImage: String? = nil,
        title: String,
        detail: String? = nil,
        danger: Bool = false,
        action: (() -> Void)? = nil,
        @ViewBuilder leading: () -> Leading = { EmptyView() },
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self.danger = danger
        self.action = action
        self.trailing = trailing()
        self.leading = leading()
    }

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.cbPress(scale: 0.985, pressedOpacity: 0.9))
        } else {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.cb(size: 15))
                    .foregroundStyle(danger ? CBColors.destructive : CBColors.fgSoft)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(danger ? CBColors.record.opacity(0.12) : CBColors.fg.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(CBColors.hair, lineWidth: 0.5)
                            )
                    )
            } else if !(leading is EmptyView) {
                leading
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.cb(size: 15, weight: .medium))
                    .foregroundStyle(danger ? CBColors.destructive : CBColors.fg)
                if let detail {
                    Text(detail)
                        .font(.cb(size: 12))
                        .foregroundStyle(CBColors.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}

/// Matches `auth-profile.jsx:Group` — label above a glass card of rows, with optional footer.
struct SettingsGroup<Content: View>: View {
    let label: String?
    let footer: String?
    let content: Content

    init(
        label: String? = nil,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.label = label
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let label {
                Text(label.uppercased())
                    .font(.cb(size: 11, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(CBColors.mutedStrong)
                    .padding(.horizontal, 24)
            }
            // Plain rounded container. We previously wrapped this in
            // GlassSurface — `.glassEffect` on iOS 26 silently ate the
            // tap-target registration on Buttons inside. Reverting to a
            // straight RoundedRectangle keeps rows interactive. The visual
            // delta is minor (no liquid-glass shimmer on settings cards),
            // and the meeting list still uses GlassSurface where it works.
            VStack(spacing: 0) { content }
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(CBColors.card.opacity(0.55))
                )
                .overlay(
                    // .allowsHitTesting(false) is critical — without it, the
                    // overlay shape's bounding rect covers the whole rounded
                    // card and absorbs every tap inside, making Buttons
                    // visually present but completely non-interactive.
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(CBColors.fg.opacity(0.06), lineWidth: 0.5)
                        .allowsHitTesting(false)
                )
                .padding(.horizontal, 16)
            if let footer {
                Text(footer)
                    .font(.cb(size: 11))
                    .foregroundStyle(CBColors.muted)
                    .lineSpacing(3)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
            }
        }
        .padding(.bottom, 24)
    }
}

/// Checkmark-only trailing for selected rows.
struct SettingsCheckmark: View {
    let selected: Bool
    var body: some View {
        Image(systemName: "checkmark")
            .font(.cb(size: 14, weight: .semibold))
            .foregroundStyle(selected ? CBColors.accent : .clear)
    }
}

/// Horizontal padding-only chevron trailing (glass-bar-style screens).
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.cb(size: 12, weight: .semibold))
            .foregroundStyle(CBColors.muted)
    }
}

/// Toggle row — a plain `SettingsRow` with the trailing view fixed to a
/// clearly-sized iOS switch. Bypasses the generic-trailing inference that
/// caused toggles to vanish when nested inside `_VariadicRows`.
struct SettingsToggleRow: View {
    let systemImage: String?
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    init(systemImage: String? = nil, title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.cb(size: 15))
                    .foregroundStyle(CBColors.fgSoft)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(CBColors.fg.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(CBColors.hair, lineWidth: 0.5)
                            )
                    )
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.cb(size: 15, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                if let detail {
                    Text(detail)
                        .font(.cb(size: 12))
                        .foregroundStyle(CBColors.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(CBColors.accent)
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
    }
}

/// Small settings screen header: back button + center title.
struct SettingsTopBar: View {
    let title: String
    let onBack: () -> Void
    var body: some View {
        HStack {
            GlassPillButton(systemImage: "chevron.left", action: onBack)
                .accessibilityLabel("Back")
            Spacer()
            Text(title)
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Spacer()
            Color.clear.frame(width: 38, height: 38)  // balance
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }
}

// MARK: - Pill action button

/// The accent-tinted capsule button reused for "Connect", "Enable", "Retry"
/// and similar primary actions across the Profile package. Consolidates four
/// near-identical inline definitions so the visual treatment can't drift.
struct PillActionButton: View {
    let title: String
    let busy: Bool
    let action: () -> Void

    init(_ title: String, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.busy = busy
        self.action = action
    }

    var body: some View {
        CBAsyncActionButton(
            title,
            loadingTitle: "Working",
            successTitle: "Done",
            phase: busy ? .loading : .idle,
            compact: true,
            action: action
        )
    }
}

// MARK: - Error card

/// Standard "couldn't load X" state with an icon, title, message, and a Retry
/// pill. Used by Team Members, Billing, and any future async screen.
struct SettingsErrorCard: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.cb(size: 22))
                .foregroundStyle(CBColors.warning)
            Text(title)
                .font(.cb(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Text(message)
                .font(.cb(size: 12))
                .foregroundStyle(CBColors.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            PillActionButton("Retry", action: retry)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 40)
    }
}

// MARK: - Screen notice

struct SettingsNotice: Identifiable, Equatable {
    enum Kind { case success, warning }

    let id = UUID()
    let title: String
    let message: String
    let kind: Kind
}

struct SettingsNoticeBanner: View {
    let notice: SettingsNotice

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: notice.kind == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.cb(size: 14, weight: .semibold))
                .foregroundStyle(notice.kind == .success ? CBColors.success : CBColors.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.cb(size: 12, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                Text(notice.message)
                    .font(.cb(size: 12))
                    .foregroundStyle(CBColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(CBColors.card.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(CBColors.hair, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

@MainActor
func presentNotice(
    title: String,
    message: String,
    kind: SettingsNotice.Kind,
    binding: Binding<SettingsNotice?>,
    duration: TimeInterval = 2.5
) {
    withAnimation(CBMotion.notice) {
        binding.wrappedValue = SettingsNotice(title: title, message: message, kind: kind)
    }
    Task {
        try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
        withAnimation(CBMotion.fast) {
            binding.wrappedValue = nil
        }
    }
}

func userFacingMessage(for error: Error) -> String {
    UserFacingError.message(for: error)
}

// MARK: - OAuth web-auth presentation

/// Shared presentation anchor for `ASWebAuthenticationSession`. Used by every
/// OAuth-triggered web flow in this package (Integrations connect, Billing
/// portal). Stateless — the delegate callback is main-actor-isolated.
final class OAuthPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthPresentationAnchor()
    private override init() { super.init() }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Preferred path: the active foreground window from the connected scene.
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
           let window = scene.keyWindow ?? scene.windows.first {
            return window
        }
        // Fallback: any connected window. ASWebAuthenticationSession will
        // still present correctly as long as some window is attached.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.lazy.compactMap({ $0.windows.first }).first {
            return window
        }
        guard let scene = scenes.first else {
            preconditionFailure("Web sign-in presented with no window scene")
        }
        return ASPresentationAnchor(windowScene: scene)
    }
}

/// Opens `url` in `ASWebAuthenticationSession` and suspends until the user
/// closes the sheet (cancel ⇒ `CancellationError`) or the OAuth callback fires
/// against `callbackURLScheme`. Replaces the two near-identical inline copies
/// in Integrations and Billing.
@MainActor
@discardableResult
func presentWebAuth(
    url: URL,
    callbackURLScheme: String = "collabute-mobile"
) async throws -> URL {
    // Hold the session for the duration of the call so it isn't deallocated
    // mid-flight. The continuation wrapper means we don't need a `@State`
    // property to retain it.
    var session: ASWebAuthenticationSession?
    let callbackURL = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
        let s = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: callbackURLScheme
        ) { callbackURL, error in
            if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                cont.resume(throwing: CancellationError())
            } else if let error {
                cont.resume(throwing: error)
            } else if let callbackURL {
                cont.resume(returning: callbackURL)
            } else {
                cont.resume(throwing: NSError(
                    domain: "collabute.oauth", code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Authentication finished without a callback URL"]
                ))
            }
        }
        s.prefersEphemeralWebBrowserSession = false
        s.presentationContextProvider = OAuthPresentationAnchor.shared
        session = s
        if !s.start() {
            cont.resume(throwing: NSError(
                domain: "collabute.oauth", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Couldn't start authentication session"]
            ))
        }
    }
    _ = session   // keep alive until completion fires
    return callbackURL
}
