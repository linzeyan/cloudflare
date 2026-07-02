import SwiftUI
import CloudflareKit

/// Add/edit form for a DNS record. Fields adapt to the selected record type:
/// proxied toggle for A/AAAA/CNAME, priority for MX, TTL locked to Auto while proxied.
struct DNSRecordEditView: View {
    enum Mode: Identifiable {
        case create
        case edit(DNSRecord)

        var id: String {
            switch self {
            case .create: return "create"
            case .edit(let record): return record.id
            }
        }
    }

    let mode: Mode
    /// Returns true on success (so the sheet can dismiss). `recordID` is nil for create.
    let onSave: (DNSRecordInput, _ recordID: String?) async -> Bool

    @Environment(\.dismiss) private var dismiss

    @State private var type: DNSRecordType = .a
    @State private var name = ""
    @State private var content = ""
    @State private var proxied = false
    @State private var useAutoTTL = true
    @State private var ttlSeconds = 3600
    @State private var priority = 10
    @State private var comment = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Group {
                if isUnsupportedType {
                    ContentUnavailableView(
                        "Not editable yet",
                        systemImage: "lock",
                        description: Text("\(type.rawValue) records aren't supported in the editor yet. You can still view or delete them.")
                    )
                } else {
                    form
                }
            }
            .navigationTitle(isEditing ? "Edit record" : "New record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .bold()
                        .disabled(!canSave)
                }
            }
            .onAppear(perform: prefill)
            .interactiveDismissDisabled(isSaving)
        }
    }

    private var form: some View {
        Form {
            Section("Type") {
                Picker("Type", selection: $type) {
                    ForEach(DNSRecordType.editable, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .disabled(isEditing) // type changes are effectively a new record
            }

            Section("Record") {
                TextField("Name (e.g. www or @)", text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(contentPlaceholder, text: $content, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if type.needsPriority {
                    Stepper("Priority: \(priority)", value: $priority, in: 0...65535)
                }
            }

            if type.isProxyable {
                Section {
                    Toggle(isOn: $proxied) {
                        Label("Proxied", systemImage: "shield.fill")
                    }
                    .tint(Color.accentColor)
                } footer: {
                    Text("Proxied traffic routes through Cloudflare. TTL is automatic while proxied.")
                }
            }

            Section("TTL") {
                Toggle("Automatic", isOn: $useAutoTTL)
                    .disabled(isTTLLocked)
                if !useAutoTTL && !isTTLLocked {
                    Stepper("\(ttlSeconds) seconds", value: $ttlSeconds, in: 60...86_400, step: 60)
                }
            }

            Section("Comment") {
                TextField("Optional note", text: $comment)
                    .textInputAutocapitalization(.never)
            }

            if isSaving {
                Section {
                    HStack { ProgressView(); Text("Saving…").foregroundStyle(.secondary) }
                }
            }
        }
    }

    // MARK: - Derived state

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var editingRecordID: String? {
        if case .edit(let record) = mode { return record.id }
        return nil
    }

    /// True when editing a record whose type the editor doesn't fully support.
    private var isUnsupportedType: Bool {
        isEditing && !DNSRecordType.editable.contains(type)
    }

    private var isTTLLocked: Bool { type.isProxyable && proxied }

    private var canSave: Bool {
        !isSaving
            && !isUnsupportedType
            && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !content.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var contentPlaceholder: String {
        switch type {
        case .a: return "IPv4 address (1.2.3.4)"
        case .aaaa: return "IPv6 address"
        case .cname: return "Target hostname"
        case .mx: return "Mail server hostname"
        case .txt: return "Text value"
        default: return "Value"
        }
    }

    // MARK: - Actions

    private func prefill() {
        guard case .edit(let record) = mode else { return }
        type = record.recordType ?? .a
        name = record.name
        content = record.content
        proxied = record.proxied ?? false
        useAutoTTL = record.isAutomaticTTL
        if !record.isAutomaticTTL { ttlSeconds = record.ttl }
        if let p = record.priority { priority = p }
        comment = record.comment ?? ""
    }

    private func save() {
        isSaving = true
        let effectiveProxied = type.isProxyable ? proxied : nil
        let effectiveTTL = (isTTLLocked || useAutoTTL) ? 1 : ttlSeconds
        let input = DNSRecordInput(
            type: type.rawValue,
            name: name.trimmingCharacters(in: .whitespaces),
            content: content.trimmingCharacters(in: .whitespaces),
            ttl: effectiveTTL,
            proxied: effectiveProxied,
            priority: type.needsPriority ? priority : nil,
            comment: comment.isEmpty ? nil : comment
        )
        Task {
            let success = await onSave(input, editingRecordID)
            isSaving = false
            if success { dismiss() }
        }
    }
}
