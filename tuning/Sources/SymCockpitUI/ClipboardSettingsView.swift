import AppKit
import SwiftUI
import SymCockpitCore
import SymairaTheme

/// The Settings tab of the Clipboard page: the opt-in with what it means, the capture state,
/// the apps it never records, and deleting everything. Every value is the agent's.
@MainActor
struct ClipboardSettingsView: View {
    let model: ClipboardModel
    let snapshot: ClipboardSnapshot

    @State private var newApp = ""
    @State private var confirmingClear = false

    private var settings: ClipboardSettings { snapshot.settings }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SymairaSpacing.large) {
                historySection
                privacySection
                exclusionsSection
                deleteSection
            }
            .padding(.bottom, SymairaSpacing.xLarge)
        }
        .confirmationDialog(
            L("Delete all entries?"), isPresented: $confirmingClear, titleVisibility: .visible
        ) {
            Button(L("Delete All Entries"), role: .destructive) {
                Task { await model.clearAll() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This permanently deletes every saved entry on this Mac, including entries not shown in the list."))
        }
    }

    // MARK: Sections

    private var historySection: some View {
                Form {
            Section {

            SymairaFormRow(
                L("Keep a clipboard history"),
                description: L("Off unless you turn it on. Saves text and images you copy so you can copy them back later.")
            ) {
                Toggle(isOn: Binding(
                    get: { settings.enabled }, set: { value in Task { await model.setEnabled(value) } }
                )) { EmptyView() }
                .toggleStyle(.switch).tint(SymairaTokens.selected)
                .labelsHidden()
                .disabled(model.isBusy)
                .accessibilityLabel(L("Keep a clipboard history"))
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            SymairaFormDivider()
            SymairaFormRow(L("Capture")) {
                status
            }
                    } header: {
                Text(L("Clipboard History"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .formStyle(.grouped)
        .symairaControlTier(.workbench)
    }

    @ViewBuilder
    private var status: some View {
        if snapshot.serviceError != nil {
            SymairaStatusLabel(L("Failed"), tone: .critical)
        } else if !settings.enabled {
            SymairaStatusLabel(L("Off"), tone: .neutral)
        } else if settings.paused {
            SymairaStatusLabel(L("Paused"), tone: .warning)
        } else {
            SymairaStatusLabel(L("Capturing"), tone: .positive)
        }
    }

    private var privacySection: some View {
                Form {
            Section {

            SymairaFormRow(
                L("Encrypted, on this Mac"),
                description: L("Entries are encrypted with a key kept in your Keychain. Nothing leaves this Mac.")
            )
            SymairaFormDivider()
            SymairaFormRow(
                L("Secrets are skipped"),
                description: L("Content that an app marks as secret, such as a password field, and anything copied from an excluded app is never stored.")
            )
            SymairaFormDivider()
            SymairaFormRow(
                L("Not Shared via MCP"),
                description: L("Clipboard content is not exposed through MCP or Cockpit's clipboard CLI commands.")
            )
            SymairaFormDivider()
            SymairaFormRow(
                L("Limits"),
                description: L("Up to %d entries, for %d days. Older ones are removed.", settings.maxItems, settings.maxAgeDays)
            )
                    } header: {
                Text(L("What Is Kept"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
            } footer: {
                Text(L("Pause stops recording and keeps what is saved. Turning the history off stops it too; saved entries stay until you delete them."))
                    .symairaText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .symairaControlTier(.workbench)
    }

    private var exclusionsSection: some View {
                Form {
            Section {

            if settings.excludedApps.isEmpty {
                SymairaFormRow(L("No excluded apps"), description: L("Everything you copy is recorded while the history is on."))
            }
            ForEach(Array(settings.excludedApps.enumerated()), id: \.element) { offset, bundleID in
                if offset > 0 { SymairaFormDivider() }
                SymairaFormRow(ClipboardFormat.appName(bundleID: bundleID), description: bundleID) {
                    Button(L("Remove")) { Task { await model.removeExcludedApp(bundleID) } }
                        .symairaButtonStyle(.secondary)
                        .disabled(model.isBusy)
                        .accessibilityLabel(L("Stop excluding %@", bundleID))
                }
            }
            SymairaFormDivider()
            SymairaFormRow(L("Add an app")) {
                HStack(spacing: SymairaSpacing.small) {
                    TextField("com.example.App", text: $newApp)
                        .textFieldStyle(.symaira)
                        .frame(width: 200)
                        .onSubmit(add)
                        .accessibilityLabel(L("Bundle identifier of the app to exclude"))
                    Button(L("Add"), action: add)
                        .symairaButtonStyle(.secondary)
                        .disabled(model.isBusy || newApp.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(L("Choose App…"), action: chooseApp)
                        .symairaButtonStyle(.secondary)
                        .disabled(model.isBusy)
                }
            }
                    } header: {
                Text(L("Excluded Apps"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
            } footer: {
                Text(L("Copies from these apps are never stored. Password managers are excluded to begin with."))
                    .symairaText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .symairaControlTier(.workbench)
    }

    private var deleteSection: some View {
                Form {
            Section {

            SymairaFormRow(
                L("Delete all entries"),
                description: snapshot.items.isEmpty
                    ? L("There is nothing saved.")
                    : L("Permanently removes every saved entry, including entries not shown in the list.")
            ) {
                Button(L("Delete All…"), role: .destructive) { confirmingClear = true }
                    .symairaButtonStyle(.destructive)
                    .disabled(model.isBusy || snapshot.items.isEmpty)
            }
                    } header: {
                Text(L("Saved Entries"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .formStyle(.grouped)
        .symairaControlTier(.workbench)
    }

    // MARK: Actions

    private func add() {
        let text = newApp
        Task { if await model.addExcludedApp(text) { newApp = "" } }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = L("Choose an App to Exclude")
        panel.prompt = L("Exclude")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let bundleID = Bundle(url: url)?.bundleIdentifier ?? ""
        Task { _ = await model.addExcludedApp(bundleID) }
    }
}
