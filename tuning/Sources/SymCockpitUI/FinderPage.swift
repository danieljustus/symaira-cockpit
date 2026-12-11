import AppKit
import SwiftUI
import SymCockpitCore
import SymairaTheme

// Screen card
// 1. Destination: Finder, ninth in the sidebar.
// 2. Job: see whether the Finder extensions are there, what their context menu does, where
//    their job files go, and how to switch them on (the one primary action opens System Settings).
// 3. Data: static facts about this build (which extensions are inside the app, the app group's job
//    folder) and the agent's `services` method for the job counts. The agent does not report
//    whether macOS has enabled an extension and there is no reliable reading of it in the app, so
//    the page says "Status unknown" rather than guess.
// 4. States: loading ("Reading job status…") and error (message with Retry) in the job section;
//    an agent without `services`, a build without an app group and an agent without a job
//    folder each say so; unreachable (the shell's diagnosis). Nothing is empty: the page is guidance.
// 5. Density: prose column of form sections.
// 6. Platform: macOS workspace; no preference keys.

@MainActor
public struct FinderPage: View {
    @State private var model: FinderModel

    public init(session: AgentSession) {
        _model = State(initialValue: FinderModel(session: session))
    }

    public var body: some View {
        SymairaPage(
            title: CockpitDestination.finder.title, subtitle: CockpitDestination.finder.subtitle,
            maxWidth: SymairaMetrics.readableContentWidth
        ) {
            Spacer(minLength: 0)
            Button(L("Refresh")) { Task { await model.load() } }
                .symairaButtonStyle(.secondary)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.state == .loading)
        } content: {
            VStack(alignment: .leading, spacing: SymairaSpacing.large) {
                extensionsSection
                actionsSection
                jobsSection
                stepsSection
            }
        }
        .task { await model.load() }
    }

    // MARK: Extensions

    private var extensionsSection: some View {
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
        GroupBox {

            ForEach(Array(model.extensions.enumerated()), id: \.element.id) { offset, ext in
                if offset > 0 { SymairaFormDivider() }
                SymairaFormRow(ext.name, description: ext.summary) {
                    if ext.isInBundle {
                        SymairaStatusLabel(L("Status unknown"), tone: .neutral)
                    } else {
                        SymairaStatusLabel(L("Not in this build"), tone: .warning)
                    }
                }
            }
            SymairaFormDivider()
            SymairaFormRow(L("System Settings"), description: L("General › Login Items & Extensions › Extensions")) {
                Button(L("Open Extension Settings")) { NSWorkspace.shared.open(FinderModel.extensionSettingsURL) }
                    .symairaButtonStyle(.primary)
            }
                } label: {
            Text(L("Extensions"))
                .symairaText(.sectionLabel)
                .accessibilityAddTraits(.isHeader)
        }
            Text(L("Cockpit cannot see whether macOS has switched an extension on. Check it in System Settings."))
                .symairaText(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("finder-extensions")
    }

    // MARK: Actions

    private var actionsSection: some View {
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
        GroupBox {

            ForEach(Array(FinderAction.all.enumerated()), id: \.element.id) { offset, action in
                if offset > 0 { SymairaFormDivider() }
                SymairaFormRow(action.title, description: action.summary)
            }
                } label: {
            Text(L("Context Menu"))
                .symairaText(.sectionLabel)
                .accessibilityAddTraits(.isHeader)
        }
            Text(L("Finder passes your choice to Cockpit, which runs it once. Cockpit has to be running for it to work."))
                .symairaText(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("finder-actions")
    }

    // MARK: Jobs

    private var jobsSection: some View {
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
        GroupBox {

            if let directory = model.jobsDirectory {
                SymairaFormRow(L("Folder"), description: L("Where the Finder extension leaves a file for each action.")) {
                    HStack(spacing: SymairaSpacing.small) {
                        Text(directory.path)
                            .symairaText(.caption)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: 300, alignment: .trailing)
                        Button(L("Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([directory])
                        }
                        .symairaButtonStyle(.secondary)
                        .disabled(!FileManager.default.fileExists(atPath: directory.path))
                        .help(L("The folder is created with the first job"))
                    }
                }
            } else {
                SymairaNotice(
                    title: L("No App Group in This Build"),
                    message: L("Finder actions reach Cockpit through an app group, which only a team-signed build has. In this build the menu items cannot run."),
                    tone: .warning
                )
                .padding(.vertical, SymairaSpacing.small)
            }
            SymairaFormDivider()
            counts
                } label: {
            Text(L("Job Files"))
                .symairaText(.sectionLabel)
                .accessibilityAddTraits(.isHeader)
        }
            Text(L("A job is dropped when it is older than a minute or was already run."))
                .symairaText(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("finder-jobs")
    }

    @ViewBuilder
    private var counts: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView(L("Reading job status…"))
                .padding(.vertical, SymairaSpacing.small)
        case .failed(let message):
            VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                SymairaNotice(message: message, tone: .critical)
                Button(L("Retry")) { Task { await model.load() } }
                    .symairaButtonStyle(.secondary)
            }
            .padding(.vertical, SymairaSpacing.small)
        case .loaded(let report):
            if !report.isReported {
                SymairaFormRow(L("Run since launch"), description: L("This agent does not report its job service."))
            } else if let status = report.status {
                SymairaFormRow(L("Run since launch"), description: L("Counted by the agent since it started.")) {
                    HStack(spacing: SymairaSpacing.medium) {
                        FinderCountLine(value: status.succeeded, label: L("Done"))
                        FinderCountLine(value: status.failed, label: L("Failed"))
                        FinderCountLine(value: status.rejected, label: L("Refused"))
                    }
                }
            } else {
                SymairaFormRow(
                    L("Run since launch"),
                    description: L("The agent was started without a job folder and watches none.")
                )
            }
        }
    }

    // MARK: Steps

    private var stepsSection: some View {
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
        GroupBox {

            ForEach(Array(Self.steps.enumerated()), id: \.offset) { offset, step in
                if offset > 0 { SymairaFormDivider() }
                SymairaFormRow(L("%d. %@", offset + 1, step.title), description: step.detail)
            }
                } label: {
            Text(L("Turn Them On"))
                .symairaText(.sectionLabel)
                .accessibilityAddTraits(.isHeader)
        }
            Text(L("Nothing is switched on by installing the app; each extension is yours to enable."))
                .symairaText(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("finder-steps")
    }

    private static let steps: [(title: String, detail: String)] = [
        (L("Open Cockpit once"), L("That is how macOS learns the extensions that come with it.")),
        (L("Open Extension Settings"), L("System Settings › General › Login Items & Extensions, then Extensions.")),
        (L("Switch them on"), L("Turn on Finder (Symaira Cockpit) for the context menu and Quick Look for previews.")),
    ]
}

/// A count with its label, digits aligned.
private struct FinderCountLine: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("\(value)").symairaText(.heading).monospacedDigit()
            Text(label).symairaText(.caption)
        }
        .accessibilityElement(children: .combine)
    }
}
