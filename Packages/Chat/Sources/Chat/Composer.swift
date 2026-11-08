import SwiftUI
import DesignSystem

/// Big gradient-glass composer matching `screen-chat.jsx:Composer`.
/// Multi-line text field that grows with content; plus-button on the left,
/// send arrow on the right which lights up in accent when there's content.
struct Composer: View {
    let placeholder: String
    let isStreaming: Bool
    let onSend: (String) -> Void
    let onCancel: (() -> Void)?
    let attachChipLabel: String?

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    init(
        placeholder: String = "Ask anything…",
        isStreaming: Bool = false,
        attachChipLabel: String? = nil,
        onSend: @escaping (String) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self.isStreaming = isStreaming
        self.attachChipLabel = attachChipLabel
        self.onSend = onSend
        self.onCancel = onCancel
    }

    var body: some View {
        GlassSurface(radius: CBRadius.xl) {
            VStack(spacing: 8) {
                if let label = attachChipLabel {
                    attachChip(label)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    plusButton
                    textField
                    trailingButton
                }
                .padding(.horizontal, 4)
            }
            .padding(8)
        }
        .shadow(color: .black.opacity(0.6), radius: 18, y: 18)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    isFocused = false
                    dismissKeyboard()
                }
                .font(.system(size: 15, weight: .semibold))
            }
        }
    }

    // MARK: - Parts

    private var plusButton: some View {
        Button {} label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
    }

    private var textField: some View {
        TextField(placeholder, text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .font(.system(size: 15))
            .foregroundStyle(.white)
            .tint(CBColors.accent)
            .lineLimit(1...6)
            .frame(minHeight: 34)
            .padding(.horizontal, 4)
            .onSubmit(send)
    }

    private var trailingButton: some View {
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            if isStreaming {
                onCancel?()
            } else {
                send()
            }
        } label: {
            Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(
                    (isStreaming ? AnyShapeStyle(CBColors.record)
                                 : (canSend ? AnyShapeStyle(CBColors.accent)
                                            : AnyShapeStyle(Color.white.opacity(0.08)))),
                    in: Circle()
                )
        }
        .buttonStyle(.cbPress(scale: 0.92, pressedOpacity: 0.82))
        .disabled(!isStreaming && !canSend)
        .animation(CBMotion.fast, value: canSend)
    }

    private func attachChip(_ label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "link")
                .font(.system(size: 11))
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(CBColors.mutedStrong)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(Color.white.opacity(0.06))
                .overlay(Capsule().strokeBorder(CBColors.hair, lineWidth: 0.5))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStreaming else { return }
        draft = ""
        isFocused = false
        onSend(text)
    }
}
