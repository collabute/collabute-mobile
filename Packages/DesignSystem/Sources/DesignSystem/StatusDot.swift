import SwiftUI

public enum CBMeetingStatus: String, Sendable {
    case completed  = "COMPLETED"
    case transcriptReady = "TRANSCRIPT_READY"
    case processing = "PROCESSING"
    case failed     = "FAILED"

    public var label: String {
        switch self {
        case .completed: return "Completed"
        case .transcriptReady: return "Transcript ready"
        case .processing: return "Processing"
        case .failed: return "Failed"
        }
    }
    public var color: Color {
        switch self {
        case .completed: return CBColors.success
        case .transcriptReady: return CBColors.accent
        case .processing: return CBColors.warning
        case .failed: return CBColors.record
        }
    }
}

public struct StatusDot: View {
    let status: CBMeetingStatus
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(status: CBMeetingStatus) {
        self.status = status
    }

    public var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(status.color)
                .frame(width: 6, height: 6)
                .shadow(color: status == .processing ? status.color : .clear, radius: 6)
                .scaleEffect(status == .processing && pulse ? 1.2 : 1)
                .animation(
                    status == .processing && !reduceMotion
                      ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true)
                      : .default,
                    value: pulse
                )
                .onAppear { if status == .processing, !reduceMotion { pulse = true } }
                .onDisappear { pulse = false }
                .accessibilityHidden(true)
            Text(status.label)
                .font(.cb(size: 11))
                .foregroundStyle(CBColors.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("StatusDot") {
    ZStack {
        CBColors.bg.ignoresSafeArea()
        VStack(alignment: .leading, spacing: 12) {
            StatusDot(status: .completed)
            StatusDot(status: .transcriptReady)
            StatusDot(status: .processing)
            StatusDot(status: .failed)
        }
    }
    .preferredColorScheme(.dark)
}
