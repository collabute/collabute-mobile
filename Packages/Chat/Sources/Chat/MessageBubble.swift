import SwiftUI
import DesignSystem

struct MessageBubble: View {
    let message: ChatMessage

    var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                if !isUser { assistantLabel }
                bubble
                if let source = message.source, !isUser {
                    sourceChip(source)
                }
            }
            if !isUser { Spacer(minLength: 40) }
        }
        .padding(.horizontal, 16)
    }

    private var assistantLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.cb(size: 11))
                .foregroundStyle(CBColors.muted)
            Text("Collabute")
                .font(.cb(size: 11, weight: .semibold))
                .foregroundStyle(CBColors.muted)
            if message.isStreaming {
                streamingIndicator
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private var bubble: some View {
        if isUser {
            Text(message.text)
                .font(.cb(size: 14.5))
                .foregroundStyle(CBColors.onAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 20, bottomLeadingRadius: 20,
                        bottomTrailingRadius: 6, topTrailingRadius: 20
                    ).fill(CBColors.accent)
                )
        } else {
            GlassSurface(radius: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    if message.text.isEmpty && message.isStreaming {
                        streamingDots
                    } else {
                        MDText(message.text)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var streamingIndicator: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(CBColors.accent)
                    .frame(width: 4, height: 4)
            }
        }
        .opacity(0.5)
    }

    private var streamingDots: some View {
        // Visual cue for an empty bubble mid-stream.
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(CBColors.muted)
                    .frame(width: 5, height: 5)
                    .opacity(0.6)
                    .scaleEffect(1)
                    .modifier(BounceModifier(delay: Double(i) * 0.15))
            }
        }
        .frame(height: 18)
    }

    private func sourceChip(_ source: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "video")
                .font(.cb(size: 10))
                .foregroundStyle(CBColors.muted)
            Text(source)
                .font(.cb(size: 11))
                .foregroundStyle(CBColors.mutedStrong)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(CBColors.fg.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(CBColors.hair, lineWidth: 0.5)
                )
        )
        .padding(.leading, 4)
    }
}

private struct BounceModifier: ViewModifier {
    let delay: Double
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .offset(y: up ? -3 : 0)
            .animation(
                .easeInOut(duration: 0.55).repeatForever(autoreverses: true).delay(delay),
                value: up
            )
            .onAppear { up = true }
    }
}
