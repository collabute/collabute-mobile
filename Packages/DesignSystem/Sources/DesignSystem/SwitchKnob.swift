import SwiftUI

/// Thin wrapper over SwiftUI `Toggle` with the Collabute accent tint.
public struct SwitchKnob: View {
    @Binding var isOn: Bool

    public init(isOn: Binding<Bool>) {
        self._isOn = isOn
    }

    public var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .tint(CBColors.accent)
    }
}

#Preview("SwitchKnob") {
    @Previewable @State var a = true
    @Previewable @State var b = false
    return ZStack {
        CBColors.bg.ignoresSafeArea()
        HStack(spacing: 20) {
            SwitchKnob(isOn: $a)
            SwitchKnob(isOn: $b)
        }
    }
    .preferredColorScheme(.dark)
}
