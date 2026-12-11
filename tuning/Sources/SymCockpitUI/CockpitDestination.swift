import SwiftUI
import SymCockpitCore
import SymairaTheme

/// The places of the cockpit window, in sidebar order. Names are the page titles;
/// the window shows one page at a time and never a second copy of the popover.
public enum CockpitDestination: String, CaseIterable, Identifiable, Sendable {
    case overview, display, powerFans, storage, audioMIDI, bluetoothInput
    case processes, clipboard, finder, aiUsage, history

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: L("Overview")
        case .display: L("Display")
        case .powerFans: L("Power & Fans")
        case .storage: L("Storage")
        case .audioMIDI: L("Audio & MIDI")
        case .bluetoothInput: L("Bluetooth & Input")
        case .processes: L("Processes")
        case .clipboard: L("Clipboard")
        case .finder: L("Finder")
        case .aiUsage: L("AI Usage")
        case .history: L("History")
        }
    }

    /// The one line under the page title.
    public var subtitle: String {
        switch self {
        case .overview: L("How this Mac is doing right now")
        case .display: L("Brightness, warmth, wake lock and saved profiles")
        case .powerFans: L("Fan profile, battery and charge limit")
        case .storage: L("Volumes, space and cleanup")
        case .audioMIDI: L("Audio devices, per-app volume and MIDI")
        case .bluetoothInput: L("Bluetooth devices, keyboards and pointers")
        case .processes: L("What is running and what it costs")
        case .clipboard: L("Clipboard history, kept on this Mac")
        case .finder: L("Finder actions and cut and paste")
        case .aiUsage: L("Usage and limits of your AI providers")
        case .history: L("What Cockpit changed on this Mac")
        }
    }

    var icon: SymairaIcon {
        switch self {
        case .overview: .dashboard
        case .display: .lightMode
        case .powerFans: .fan
        case .storage: .storage
        case .audioMIDI: .audio
        case .bluetoothInput: .keyboard
        case .processes: .cpu
        case .clipboard: .paste
        case .finder: .folder
        case .aiUsage: .ai
        case .history: .history
        }
    }

    /// ⌘1 to ⌘9 for the first nine destinations; the rest are reached from the sidebar.
    public var shortcutDigit: Character? {
        guard let index = Self.allCases.firstIndex(of: self), index < 9 else { return nil }
        return Character(String(index + 1))
    }
}

// MARK: - Agent status

/// The agent as the window needs it: a sidebar status line, and the state every
/// page waits for before it shows anything (STATE-4: no zeros while it is down).
@MainActor
@Observable
public final class CockpitAgentStatus {
    public enum Phase: Equatable, Sendable {
        case starting
        case ready(version: String)
        case failed(AgentDiagnosis)
    }

    public private(set) var phase: Phase
    @ObservationIgnored private let session: AgentSession?

    public init(session: AgentSession) {
        self.session = session
        self.phase = Self.phase(for: session.state)
        session.addStateObserver { [weak self] state in
            Task { @MainActor in self?.phase = Self.phase(for: state) }
        }
    }

    /// A fixed phase for previews and tests that have no agent.
    public init(fixed phase: Phase) {
        self.session = nil
        self.phase = phase
    }

    public func restart() {
        guard let session else { return }
        Task { await session.restart() }
    }

    nonisolated static func phase(for state: AgentState) -> Phase {
        switch state {
        case .stopped, .starting: .starting
        case .ready(let hello): .ready(version: hello.serverVersion)
        case .failed:
            .failed(AgentDiagnosis.of(state) ?? AgentDiagnosis(title: L("Cockpit agent stopped"), detail: L("The agent is not running.")))
        }
    }
}
