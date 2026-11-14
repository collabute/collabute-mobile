import DesignSystem
import SwiftUI

/// Notes: the prep report for this meeting (generate, answer its question)
/// and your own notes, which stay on the phone like desktop's local notes.
struct MeetingNotesView: View {
    @Bindable var store: MeetingDetailStore
    @State private var notes = ""
    @State private var answer = ""
    @State private var isWorking = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: CBSpacing.xl) {
            if let prep = store.prep { prepCard(prep) }
            notesSection
        }
        .padding(.horizontal, CBSpacing.page)
        .onAppear { notes = store.notes }
        .onChange(of: notes) { _, value in store.notes = value }
    }

    private func prepCard(_ prep: MeetingPrepReport) -> some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            HStack {
                sectionLabel(prep.mode == "question" ? "Before the meeting" : "Prep")
                Spacer()
                Button {
                    Task { isWorking = true; await store.generatePrep(); isWorking = false }
                } label: {
                    HStack(spacing: 4) {
                        if isWorking { ProgressView().controlSize(.mini).tint(CBColors.muted) }
                        Text("Refresh")
                    }
                    .font(.cb(size: 12, weight: .medium))
                    .foregroundStyle(CBColors.muted)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .disabled(isWorking)
                .accessibilityLabel("Refresh prep")
            }
            if !prep.subjects.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: CBSpacing.s) {
                        ForEach(prep.subjects, id: \.self) { subject in
                            HStack(spacing: 4) {
                                Image(systemName: subject.kind == "company" ? "building.2" : "person")
                                Text(subject.label)
                            }
                            .font(.cb(size: 12, weight: .medium))
                            .foregroundStyle(CBColors.mutedStrong)
                            .padding(.horizontal, CBSpacing.m)
                            .padding(.vertical, 6)
                            .background(CBColors.secondary, in: Capsule())
                        }
                    }
                }
            }
            CBMarkdown(prep.note)
            if prep.mode == "question" {
                if let given = prep.answer, !given.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your answer").font(.cb(size: 12, weight: .medium)).foregroundStyle(CBColors.muted)
                        Text(given).font(CBTypography.body).foregroundStyle(CBColors.fg)
                    }
                } else {
                    HStack(spacing: CBSpacing.s) {
                        TextField("Answer…", text: $answer, axis: .vertical)
                            .font(CBTypography.body)
                            .foregroundStyle(CBColors.fg)
                            .padding(CBSpacing.m)
                            .background(CBColors.secondary, in: RoundedRectangle(cornerRadius: CBRadius.s, style: .continuous))
                        Button {
                            let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { return }
                            Task { isWorking = true; await store.answerPrep(text); isWorking = false; answer = "" }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.cb(size: 14, weight: .semibold))
                                .foregroundStyle(CBColors.bg)
                                .frame(width: 34, height: 34)
                                .background(CBColors.fg, in: Circle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(isWorking || answer.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Send answer")
                    }
                }
            }
        }
        .padding(CBSpacing.l)
        .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous).strokeBorder(CBColors.hair, lineWidth: 0.5))
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: CBSpacing.m) {
            sectionLabel("Your notes")
            TextField("Write anything you want to keep from this meeting…", text: $notes, axis: .vertical)
                .accessibilityLabel("Your notes")
                .font(CBTypography.body)
                .foregroundStyle(CBColors.fg)
                .lineSpacing(4)
                .lineLimit(6...)
                .focused($focused)
                .padding(CBSpacing.l)
                .background(CBColors.card, in: RoundedRectangle(cornerRadius: CBRadius.m, style: .continuous))
            Text("Notes stay on this iPhone.")
                .font(CBTypography.footnote)
                .foregroundStyle(CBColors.muted)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(CBTypography.caption)
            .tracking(0.6)
            .foregroundStyle(CBColors.mutedStrong)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}
