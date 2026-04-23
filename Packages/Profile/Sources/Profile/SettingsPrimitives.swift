import SwiftUI
import DesignSystem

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
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 15))
                    .foregroundStyle(danger ? Color(hex: 0xfca5a5) : CBColors.fgSoft)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(danger ? CBColors.record.opacity(0.12) : Color.white.opacity(0.05))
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
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(danger ? Color(hex: 0xfca5a5) : CBColors.fg)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(CBColors.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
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
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(CBColors.mutedStrong)
                    .padding(.horizontal, 22)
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
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                        .allowsHitTesting(false)
                )
                .padding(.horizontal, 16)
            if let footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(CBColors.muted)
                    .lineSpacing(3)
                    .padding(.horizontal, 22)
                    .padding(.top, 4)
            }
        }
        .padding(.bottom, 22)
    }
}

/// Checkmark-only trailing for selected rows.
struct SettingsCheckmark: View {
    let selected: Bool
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(selected ? CBColors.accent : .clear)
    }
}

/// Horizontal padding-only chevron trailing (glass-bar-style screens).
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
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
                    .font(.system(size: 15))
                    .foregroundStyle(CBColors.fgSoft)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(CBColors.hair, lineWidth: 0.5)
                            )
                    )
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(CBColors.fg)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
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
        .padding(.vertical, 14)
    }
}

/// Small settings screen header: back button + center title.
struct SettingsTopBar: View {
    let title: String
    let onBack: () -> Void
    var body: some View {
        HStack {
            GlassPillButton(systemImage: "chevron.left", action: onBack)
            Spacer()
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CBColors.fg)
            Spacer()
            Color.clear.frame(width: 38, height: 38)  // balance
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }
}
