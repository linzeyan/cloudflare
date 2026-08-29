import SwiftUI

/// Picks which names to look up: a searchable, multi-select list of everything
/// configured in the account, plus a field for a name Cloudflare does not know
/// about (a domain hosted elsewhere, a host you are migrating to).
struct NameChooserView: View {
    let entries: [NameEntry]
    @Binding var selection: [String]

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var typedName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        // Verbatim prompt: the example domain is not translatable.
                        TextField(text: $typedName, prompt: Text(verbatim: "example.com")) {
                            Text("Any name")
                        }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.done)
                            .onSubmit(addTypedName)
                        Button("Add", action: addTypedName)
                            .buttonStyle(.borderless)
                            .disabled(normalizedTypedName == nil)
                    }
                } header: {
                    Text("Any name")
                } footer: {
                    Text("Check a name that isn't in your Cloudflare account.")
                }

                Section {
                    if rows.isEmpty {
                        Text("No matching names").foregroundStyle(.secondary)
                    } else {
                        ForEach(rows) { row in
                            Button { toggle(row.name) } label: { label(row) }
                                .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("Your records")
                }
            }
            .searchable(text: $query, prompt: "Search names")
            .navigationTitle("Choose names")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    // MARK: - Rows

    private struct Row: Identifiable {
        let name: String
        /// nil for a name the user typed in, which has no Cloudflare record.
        let entry: NameEntry?

        var id: String { name }
    }

    /// Typed-in names are listed alongside the configured ones so they can be
    /// unticked the same way, and are kept on top since they were just added.
    private var rows: [Row] {
        let configured = Set(entries.map(\.name))
        let typed = selection.filter { !configured.contains($0) }.map { Row(name: $0, entry: nil) }
        let all = typed + entries.map { Row(name: $0.name, entry: $0) }
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func label(_ row: Row) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let entry = row.entry {
                    Text(verbatim: "\(entry.zoneName) · \(entry.typeSummary)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Not in your account")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if selection.contains(row.name) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Actions

    private func toggle(_ name: String) {
        if let index = selection.firstIndex(of: name) {
            selection.remove(at: index)
        } else {
            selection.append(name)
        }
    }

    /// The typed name in the form the resolver wants, or nil when it is not a
    /// usable hostname yet.
    private var normalizedTypedName: String? {
        var text = typedName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasSuffix(".") { text.removeLast() }
        guard !text.isEmpty, text.contains(".") else { return nil }
        return text
    }

    private func addTypedName() {
        guard let name = normalizedTypedName else { return }
        if !selection.contains(name) { selection.append(name) }
        typedName = ""
        // Clear the filter so the freshly added name is visible in the list.
        query = ""
    }
}
