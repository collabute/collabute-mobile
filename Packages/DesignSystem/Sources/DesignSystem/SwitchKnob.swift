import SwiftUI

/// Thin wrapper over SwiftUI `Toggle` with the Collabute accent tint. Pass
/// `label` when the visible name sits outside the knob, so VoiceOver reads
/// the switch with its name.
public struct SwitchKnob: View {
    @Binding var isOn: Bool
    let label: String

    public init(isOn: Binding<Bool>, label: String = "") {
        self._isOn = isOn
        self.label = label
    }

    public var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .tint(CBColors.accent)
    }
}

#Preview("SwitchKnob") {
    @Previewable @State var a = true
    @Previewable @State var b = false
    ZStack {
        CBColors.bg.ignoresSafeArea()
        HStack(spacing: 20) {
            SwitchKnob(isOn: $a)
            SwitchKnob(isOn: $b)
        }
    }
    .preferredColorScheme(.dark)
}
