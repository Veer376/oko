import SwiftUI

/// Searchable browser for every voice installed with the Phonon model pack.
/// Voice names and availability come from the local model, never a fixed shortlist.
struct PhononVoiceSelectionView: View {
    let selected: PhononVoice
    let onSelect: (PhononVoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var installed: [PhononVoice] { PhononVoice.available }

    private var filtered: [PhononVoice] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return installed }
        return installed.filter {
            $0.title.localizedStandardContains(term) ||
            $0.group.localizedStandardContains(term) ||
            $0.rawValue.localizedStandardContains(term) ||
            ($0.details?.localizedStandardContains(term) ?? false)
        }
    }

    private var groups: [String] {
        ["Default"] + PhononVoice.groups.map(\.label) + ["Other"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Phonon voices").font(.title3.weight(.semibold))
                    Text("\(installed.count) voices available on this Mac")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search voices, languages, or descriptions", text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search Phonon voices")
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear voice search")
                }
            }
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(groups, id: \.self) { group in
                        let matches = filtered.filter { $0.group == group }
                        if !matches.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(group) · \(matches.count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                ForEach(matches) { voice in
                                    Button {
                                        onSelect(voice)
                                        dismiss()
                                    } label: {
                                        HStack(alignment: .center, spacing: 10) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(voice.title).font(.system(size: 13, weight: .medium))
                                                if let details = voice.details {
                                                    Text(details)
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(2)
                                                }
                                            }
                                            Spacer(minLength: 6)
                                            if voice == selected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(.tint)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(voice == selected ? Color.accentColor.opacity(0.10) : Color.clear,
                                                    in: RoundedRectangle(cornerRadius: 9))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(voice.title), \(group)")
                                    .accessibilityAddTraits(voice == selected ? .isSelected : [])
                                }
                            }
                        }
                    }
                    if filtered.isEmpty {
                        Text("No matching installed voices.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(5)
            }
        }
        .padding(20)
        .frame(width: 510, height: 580)
    }
}
