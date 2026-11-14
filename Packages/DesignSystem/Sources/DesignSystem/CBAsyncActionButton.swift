import SwiftUI

public enum CBActionPhase: Equatable, Sendable {
    case idle
    case loading
    case success
    case failure
}

public struct CBAsyncActionButton: View {
    private let title: String
    private let loadingTitle: String
    private let successTitle: String
    private let failureTitle: String
    private let systemImage: String?
    private let phase: CBActionPhase
    private let compact: Bool
    private let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    public init(
        _ title: String,
        loadingTitle: String = "Working",
        successTitle: String = "Done",
        failureTitle: String = "Try again",
        systemImage: String? = nil,
        phase: CBActionPhase = .idle,
        compact: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.loadingTitle = loadingTitle
        self.successTitle = successTitle
        self.failureTitle = failureTitle
        self.systemImage = systemImage
        self.phase = phase
        self.compact = compact
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 6 : 8) {
                icon
                Text(currentTitle)
                    .font(.cb(size: compact ? 12 : 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(CBColors.bg)
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6 : 14)
            .background(tint, in: RoundedRectangle(cornerRadius: compact ? CBRadius.pill : CBRadius.s, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: compact ? CBRadius.pill : CBRadius.s, style: .continuous)
                    .strokeBorder(tint.opacity(phase == .idle ? 0.35 : 0.5), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled || phase == .loading ? 1 : 0.45)
            .frame(minHeight: compact ? nil : 44)
            .padding(.vertical, compact ? 9 : 0)
            .contentShape(Rectangle())
            .padding(.vertical, compact ? -9 : 0)
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .animation(reduceMotion ? .linear(duration: 0.01) : CBMotion.fast, value: phase)
        }
        .buttonStyle(.cbPress(scale: compact ? 0.96 : 0.98, pressedOpacity: 0.88))
        .disabled(phase == .loading)
        .accessibilityLabel(currentTitle)
        .accessibilityAddTraits(phase == .loading ? .updatesFrequently : [])
    }

    @ViewBuilder
    private var icon: some View {
        switch phase {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .tint(CBColors.bg)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.cb(size: compact ? 13 : 15, weight: .semibold))
        case .failure:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.cb(size: compact ? 13 : 15, weight: .semibold))
        case .idle:
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.cb(size: compact ? 13 : 15, weight: .semibold))
            }
        }
    }

    private var currentTitle: String {
        switch phase {
        case .idle: return title
        case .loading: return loadingTitle
        case .success: return successTitle
        case .failure: return failureTitle
        }
    }

    private var tint: Color {
        switch phase {
        case .idle, .loading: return CBColors.fg
        case .success: return CBColors.success
        case .failure: return CBColors.warning
        }
    }
}
