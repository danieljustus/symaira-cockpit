import SwiftUI
import SymCockpitCore
import SymairaTheme

/// Secure provider credential input backed by SymVault.
///
/// The view never reads a stored secret. It writes user input to `symvault`
/// over stdin and displays only the non-secret reference used by symbrain.
///
/// A user who already keeps the key in another SymVault entry can point the
/// provider at it instead (issue #376). Cockpit then only passes that opaque
/// reference to symbrain: the secret entry field is hidden, so Cockpit never
/// writes over — or reads — an entry it does not own.
struct SymVaultCredentialField: View {
    let providerID: String
    let store: SymVaultCredentialStore
    let title: String
    @ObservedObject var preferences: AIUsagePreferences
    let onCredentialChange: () -> Void

    @State private var pathDraft = ""
    @State private var pathMessage: String?
    @State private var value = ""
    @State private var saved = false
    @State private var statusMessage: String?
    @State private var isMigrating = false
    @State private var isConfirmingRemoval = false

    private var customPath: String? {
        let path = preferences.entryPaths.customPath(for: providerID)
        return path == SymVaultCredentialStore.defaultEntryPath(for: providerID) ? nil : path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            entryPathRow
            if let customPath {
                Text(L("Using the existing SymVault entry %@. Cockpit only passes this reference to symbrain; it never reads or overwrites the entry.", SymVaultEntryPaths.scheme + customPath))
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink2)
                    .textSelection(.enabled)
            } else {
                ownedEntryContent
            }
        }
        .padding(.leading, 20)
        .accessibilityElement(children: .contain)
        .onAppear {
            pathDraft = customPath ?? ""
            if customPath == nil && !SymVaultEntryPaths.usesLocalDiscovery(for: providerID) {
                migrateLegacyCredential()
            }
        }
    }

    /// The SymVault entry usage looks up. Empty means the default, which is
    /// the entry Cockpit writes to below.
    private var entryPathRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(
                    L("SymVault entry"),
                    text: $pathDraft,
                    prompt: Text(SymVaultCredentialStore.defaultEntryPath(for: providerID))
                )
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .onSubmit(applyEntryPath)
                Button(L("Use entry"), action: applyEntryPath)
                    .disabled(pathDraft.trimmingCharacters(in: .whitespacesAndNewlines) == (customPath ?? ""))
                if preferences.entryPaths.customPath(for: providerID) != nil {
                    Button(SymVaultEntryPaths.usesLocalDiscovery(for: providerID) ? L("Use local auth") : L("Use default")) {
                        pathDraft = ""
                        applyEntryPath()
                    }
                }
            }
            if let pathMessage {
                Text(pathMessage)
                    .font(SymairaTypography.caption)
                    .foregroundStyle(SymairaTokens.critical)
            }
        }
    }

    private func applyEntryPath() {
        guard preferences.setVaultEntryPath(pathDraft, for: providerID) else {
            pathMessage = L("Not a valid SymVault entry path.")
            return
        }
        pathMessage = nil
        pathDraft = customPath ?? ""
        onCredentialChange()
    }

    @ViewBuilder
    private var ownedEntryContent: some View {
        if SymVaultEntryPaths.usesLocalDiscovery(for: providerID), preferences.entryPaths.reference(for: providerID) == nil {
            Text(providerID == "opencode"
                 ? L("Using native OpenCode auth or configured cookie/workspace auth via symbrain. ")
                   + L("Saving a Go API key explicitly selects the Cockpit SymVault entry; ")
                   + L("a failed key never falls back to another credential.")
                 : L("Using local CLI auth via symbrain. Saving a credential explicitly selects the Cockpit SymVault entry."))
                .font(SymairaTypography.caption)
        }
        Text(L("Cockpit SymVault entry: %@", store.reference(for: providerID)))
            .symairaText(.caption)
            .foregroundStyle(SymairaTokens.ink2)
            .textSelection(.enabled)

        HStack {
            SecureField(title, text: $value)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            if saved {
                Text(L("Saved"))
                    .foregroundStyle(SymairaTokens.positive)
                    .font(SymairaTypography.caption)
            } else {
                Button(L("Save"), action: save)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }

        Button(L("Remove saved credential"), role: .destructive) {
            isConfirmingRemoval = true
        }
        .font(SymairaTypography.caption)
        .confirmationDialog(L("Remove saved credential?"), isPresented: $isConfirmingRemoval) {
            Button(L("Remove saved credential"), role: .destructive, action: delete)
        }
        if let statusMessage {
            Text(statusMessage)
                .font(SymairaTypography.caption)
                // Exact messages, not word prefixes: a translation need not start with the same word.
                .foregroundStyle([L("Saved to SymVault."), L("Removed from SymVault."),
                                  L("Migrated legacy credential into SymVault.")].contains(statusMessage)
                                 ? SymairaTokens.positive : SymairaTokens.critical)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try preferences.saveCredential(trimmed, for: providerID, store: store)
            value = ""
            statusMessage = L("Saved to SymVault.")
            saved = true
            onCredentialChange()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                saved = false
            }
        } catch {
            statusMessage = SecretRedactor.redact(error.localizedDescription)
            saved = false
        }
    }

    private func delete() {
        guard preferences.deleteCredential(for: providerID, store: store) else {
            statusMessage = L("The SymVault credential could not be removed.")
            return
        }
        value = ""
        statusMessage = L("Removed from SymVault.")
        saved = false
        onCredentialChange()
    }

    private func migrateLegacyCredential() {
        guard !isMigrating else { return }
        isMigrating = true
        Task { @MainActor in
            defer { isMigrating = false }
            do {
                if try store.migrateLegacyCredential(for: providerID) {
                    statusMessage = L("Migrated legacy credential into SymVault.")
                    onCredentialChange()
                }
            } catch {
                statusMessage = SecretRedactor.redact(error.localizedDescription)
            }
        }
    }
}
