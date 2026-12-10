import Foundation
import Observation
#if os(iOS)
import SwiftUI
import UIKit
import DesignSystem
#endif

/// Whether an account agreed to the voice disclosure, kept in UserDefaults
/// per account.
public struct VoiceConsentStore {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func key(account: String) -> String { "voiceConsent.v1.\(account)" }

    public func isGranted(account: String) -> Bool {
        defaults.object(forKey: Self.key(account: account)) != nil
    }

    public func grant(account: String, at date: Date = .now) {
        defaults.set(date, forKey: Self.key(account: account))
    }

    public func clear(account: String) {
        defaults.removeObject(forKey: Self.key(account: account))
    }

    /// The signed-in account, kept so a launch in the background (an intent)
    /// knows whose answer to read before the login is restored.
    public var signedInAccount: String? {
        get { defaults.string(forKey: "voiceConsent.account") }
        nonmutating set { defaults.set(newValue, forKey: "voiceConsent.account") }
    }
}

/// The one-time disclosure every voice feature (meeting recording, Flow,
/// Obvee) asks for before it first opens the microphone: what is sent, to
/// whom and why (App Review 5.1.2(i)). Per signed-in account, cleared on
/// sign-out.
@MainActor
@Observable
public final class VoiceConsent {
    public enum Answer: Sendable, Equatable {
        case granted, declined
        /// The app is in the background, where no sheet can show: open it
        /// (intents) and ask again.
        case needsForeground
    }

    public static let shared = VoiceConsent()
    public static let privacyPolicyURL = URL(string: "https://collabute.ai/privacy-policy")!

    public private(set) var isGranted: Bool

    @ObservationIgnored private let store: VoiceConsentStore
    @ObservationIgnored private var account = "default"
    @ObservationIgnored private var waiters: [CheckedContinuation<Answer, Never>] = []
    #if os(iOS)
    @ObservationIgnored private weak var sheet: UIViewController?
    #endif

    init(store: VoiceConsentStore = VoiceConsentStore()) {
        self.store = store
        isGranted = false
        account = store.signedInAccount ?? "default"
        isGranted = loadGranted()
    }

    /// Call at launch once signed in, and on every sign-in.
    public func signedIn(accountId: String) {
        account = accountId
        store.signedInAccount = accountId
        isGranted = loadGranted()
    }

    /// Records consent granted from a SwiftUI sheet (e.g. watchOS) or synced
    /// from the paired iPhone companion.
    public func grant() {
        store.grant(account: account)
        isGranted = true
        finish(.granted)
    }

    /// Call on sign-out: the answer is forgotten and the next sign-in is
    /// asked again.
    public func signedOut() {
        store.clear(account: account)
        store.signedInAccount = nil
        account = "default"
        isGranted = loadGranted()
        #if os(iOS)
        sheet?.dismiss(animated: false)
        sheet = nil
        #endif
        finish(.declined)
    }

    /// Returns at once when already agreed; otherwise shows the disclosure
    /// and waits for the answer.
    public func request() async -> Answer {
        if isGranted { return .granted }
        #if os(iOS)
        guard UIApplication.shared.applicationState != .background else { return .needsForeground }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
            if sheet == nil { Task { await present() } }
        }
        #else
        return .needsForeground
        #endif
    }

    private func loadGranted() -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CB_DEV_VOICE_CONSENT"] == "granted" { return true }
        #endif
        return store.isGranted(account: account)
    }

    #if os(iOS)
    private func present() async {
        let host = UIHostingController(rootView: VoiceConsentSheet { [weak self] allowed in
            self?.answer(allowed)
        })
        host.isModalInPresentation = true
        host.overrideUserInterfaceStyle = .dark
        sheet = host
        // A screen may still be animating in (the recording cover): wait for
        // a settled one, and present again if iOS dropped the request.
        for _ in 0..<40 {
            guard sheet === host, !waiters.isEmpty else { return }
            if host.presentingViewController != nil { return }
            if let presenter = Self.settledTopController() {
                presenter.present(host, animated: true)
                try? await Task.sleep(for: .milliseconds(600))
            } else {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        guard sheet === host, host.presentingViewController == nil else { return }
        sheet = nil
        finish(.needsForeground)
    }

    private static func settledTopController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard !top.isBeingPresented, !top.isBeingDismissed, top.transitionCoordinator == nil else { return nil }
        return top
    }

    private func answer(_ allowed: Bool) {
        if allowed {
            store.grant(account: account)
            isGranted = true
        }
        sheet?.dismiss(animated: true)
        sheet = nil
        finish(allowed ? .granted : .declined)
    }
    #endif

    private func finish(_ answer: Answer) {
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(returning: answer) }
    }
}

#if os(iOS)
struct VoiceConsentSheet: View {
    let onAnswer: (Bool) -> Void

    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15
    @ScaledMetric(relativeTo: .headline) private var headSize: CGFloat = 15
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 18

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Before you use your voice")
                        .font(.cbDisplay(size: titleSize, weight: .medium))
                        .foregroundStyle(CBColors.fg)
                        .accessibilityAddTraits(.isHeader)
                    Text("Recording a meeting, Flow and Obvee work by sending what you say from your phone to be turned into text.")
                        .font(.cb(size: bodySize))
                        .foregroundStyle(CBColors.fgSoft)
                    row("waveform", "What is sent", "Your voice audio, and the transcript and text made from it.")
                    row("server.rack", "Who receives it", "Collabute's servers, and the AI and transcription providers Collabute works with.")
                    row("text.bubble", "Why", "To transcribe and summarise your meetings, turn Flow dictation into clean text, and let Obvee hear you and reply.")
                    Link(destination: VoiceConsent.privacyPolicyURL) {
                        Label("Privacy Policy", systemImage: "arrow.up.right")
                            .labelStyle(.titleAndIcon)
                            .font(.cb(size: bodySize, weight: .semibold))
                            .foregroundStyle(CBColors.accent)
                            .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 8) {
                Button { onAnswer(true) } label: {
                    Text("Allow")
                        .font(.cb(size: bodySize, weight: .semibold))
                        .foregroundStyle(CBColors.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(CBColors.accent, in: RoundedRectangle(cornerRadius: CBRadius.m))
                }
                Button { onAnswer(false) } label: {
                    Text("Not now")
                        .font(.cb(size: bodySize, weight: .semibold))
                        .foregroundStyle(CBColors.muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .background(CBColors.bg.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    private func row(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: iconSize))
                .foregroundStyle(CBColors.accent)
                .frame(width: iconSize * 1.6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.cb(size: headSize, weight: .semibold))
                    .foregroundStyle(CBColors.fg)
                Text(detail)
                    .font(.cb(size: bodySize))
                    .foregroundStyle(CBColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
