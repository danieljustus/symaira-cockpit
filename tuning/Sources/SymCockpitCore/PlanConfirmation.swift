import Foundation
import Observation

// What the app shows around a plan of a risky command (docs/agent-protocol.md,
// `confirm`): the model of the one shared confirmation, and the report it ends
// with. The plan engine of the agent decides everything (what is checked again,
// what counts as confirmed); this file only carries its answer to the view.

// MARK: - Report

/// How one item, or the whole plan, ended. The agent's words, as named in the plan report.
public enum PlanOutcome: Equatable, Sendable {
    case confirmed
    /// Ran, but the readback did not show the expected state.
    case unconfirmed
    /// The target changed after the plan was recorded, so nothing was done to it.
    case skippedChanged
    case failed
    case unsupported
    /// A word this app does not know yet; shown as it came.
    case other(String)

    init(_ raw: String?) {
        switch raw {
        case "confirmed": self = .confirmed
        case "unconfirmed": self = .unconfirmed
        case "skipped_changed": self = .skippedChanged
        case "failed": self = .failed
        case "unsupported": self = .unsupported
        case let other?: self = .other(other)
        case nil: self = .other("unknown")
        }
    }

    public var rawValue: String {
        switch self {
        case .confirmed: "confirmed"
        case .unconfirmed: "unconfirmed"
        case .skippedChanged: "skipped_changed"
        case .failed: "failed"
        case .unsupported: "unsupported"
        case .other(let word): word
        }
    }

    /// Plain words for the person looking at the result.
    public var label: String {
        switch self {
        case .confirmed: L("Done")
        case .unconfirmed: L("Not verified")
        case .skippedChanged: L("Skipped, changed since planning")
        case .failed: L("Failed")
        case .unsupported: L("Not supported")
        case .other(let word): word
        }
    }
}

/// The result of one plan item.
public struct PlanItemResult: Equatable, Sendable, Identifiable {
    public let index: Int
    public let action: String
    public let target: String
    public let outcome: PlanOutcome
    public let detail: String?

    public var id: Int { index }
}

/// What `confirm` answered, or why it could not.
public struct PlanReport: Equatable, Sendable {
    public let planID: String
    public let status: PlanOutcome
    public let items: [PlanItemResult]
    /// The command's own output, when it ran and succeeded.
    public let output: AgentJSON?
    /// Why it did not apply: the agent's message, the transport's, or the plan's expiry.
    public let failureMessage: String?
    /// `usage`, `permission`, `unsupported` or `error` when the agent said so.
    public let exitClass: String?

    public var isConfirmed: Bool { status == .confirmed }

    /// One word for the whole plan: some entries can be done while others were not.
    public var headline: String {
        if isConfirmed { return L("Applied") }
        if items.contains(where: { $0.outcome == .confirmed }) { return L("Partly applied") }
        if status == .unconfirmed || items.contains(where: { $0.outcome == .unconfirmed }) {
            return L("Outcome not verified")
        }
        return L("Not applied")
    }

    /// Why it was not applied, in the agent's words; for a plan with results but no message, a count.
    public var explanation: String {
        if let failureMessage { return failureMessage }
        if items.isEmpty { return L("The agent reported “%@”.", status.rawValue) }
        let done = items.filter { $0.outcome == .confirmed }.count
        return L("%d of %d entries applied.", done, items.count)
    }

    init(planID: String, json: AgentJSON) {
        self.planID = planID
        self.status = PlanOutcome(json["status"]?.stringValue)
        self.items = (json["results"]?.arrayValue ?? []).enumerated().map { offset, entry in
            PlanItemResult(
                index: entry["index"]?.intValue ?? offset,
                action: entry["action"]?.stringValue ?? "",
                target: entry["target"]?.stringValue ?? "",
                outcome: PlanOutcome(entry["outcome"]?.stringValue),
                detail: AgentText.planDetail(
                    detail: entry["detail"]?.stringValue,
                    code: entry["detail_code"],
                    args: entry["detail_args"]
                )
            )
        }
        self.output = json["output"]
        let error = json["error"]
        let message = error?["message"]?.stringValue
        self.failureMessage = message.map { AgentText.error(message: $0, data: error?["data"]) }
        self.exitClass = error?["data"]?["class"]?.stringValue
    }

    init(planID: String, failed message: String, exitClass: String?, status: PlanOutcome = .failed) {
        self.planID = planID
        self.status = status
        self.items = []
        self.output = nil
        self.failureMessage = message
        self.exitClass = exitClass
    }
}

extension AgentSession {
    /// Seconds a slow command (scan, speed test, many files to move) may take before the app gives up waiting.
    public static let longRunning: TimeInterval = 900

    /// Executes a plan the user approved and returns the report with one result per
    /// item. A rejection by the agent (unknown, expired or already used plan) or a
    /// broken transport is a `.failed` report with its message, never a thrown error.
    public func confirmReport(_ plan: AgentPlan) async -> PlanReport {
        if plan.confirmsThroughPlanCommand {
            // The plan was the area command's own answer: `plan.confirm` runs it and answers with the report.
            switch await perform("plan.confirm", params: ["plan_id": .string(plan.id)], timeout: Self.longRunning) {
            case .done(let output): return PlanReport(planID: plan.id, json: output)
            case .failed(let message, let exitClass):
                // The agent may still be executing a plan whose reply never arrived.
                return PlanReport(
                    planID: plan.id, failed: message, exitClass: exitClass,
                    status: exitClass == nil ? .unconfirmed : .failed
                )
            case .needsConfirmation:
                return PlanReport(planID: plan.id, failed: L("The agent asked for another confirmation; nothing more was done."), exitClass: nil)
            }
        }
        do {
            return PlanReport(planID: plan.id, json: try await confirmRaw(planID: plan.id))
        } catch let remote as AgentRemoteError {
            return PlanReport(planID: plan.id, failed: remote.localizedMessage, exitClass: remote.exitClass)
        } catch {
            return PlanReport(planID: plan.id, failed: error.localizedDescription, exitClass: nil)
        }
    }
}

// MARK: - Model

/// One plan on its way from "recorded, nothing happened yet" to the report.
///
/// The view shows `plan` while `reviewing`, offers Confirm and Cancel, and the
/// report once `finished`. The model refuses to send a plan that expired by its own
/// clock (the agent would refuse it anyway) and sends a plan at most once.
@MainActor
@Observable
public final class PlanConfirmationModel {
    public enum Phase: Equatable, Sendable {
        case reviewing
        case running
        case finished(PlanReport)
    }

    public let plan: AgentPlan
    public private(set) var phase = Phase.reviewing
    /// Called once with the report; the host refreshes what the plan changed.
    @ObservationIgnored public var onFinished: ((PlanReport) -> Void)?

    @ObservationIgnored private let session: AgentSession
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(plan: AgentPlan, session: AgentSession, now: @escaping @Sendable () -> Date = { Date() }) {
        self.plan = plan
        self.session = session
        self.now = now
    }

    public var report: PlanReport? {
        if case .finished(let report) = phase { return report }
        return nil
    }

    /// Whole seconds left to confirm, or `nil` when the agent named no expiry.
    public func secondsRemaining(at date: Date? = nil) -> Int? {
        plan.expiresAt.map { max(0, Int($0.timeIntervalSince(date ?? now()).rounded(.up))) }
    }

    public func isExpired(at date: Date? = nil) -> Bool {
        secondsRemaining(at: date) == 0
    }

    /// The user approved. Does nothing unless the plan is still waiting for that.
    @discardableResult
    public func confirm() async -> PlanReport? {
        guard phase == .reviewing else { return nil }
        let report: PlanReport
        if isExpired() {
            report = PlanReport(
                planID: plan.id,
                failed: L("The plan expired before it was confirmed. Nothing was changed. Request the change again."),
                exitClass: nil
            )
        } else {
            phase = .running
            report = await session.confirmReport(plan)
        }
        phase = .finished(report)
        onFinished?(report)
        return report
    }
}
