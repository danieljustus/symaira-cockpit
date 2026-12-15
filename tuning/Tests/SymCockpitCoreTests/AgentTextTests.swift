import XCTest
@testable import SymCockpitCore

final class AgentTextTests: XCTestCase {
    func testKnownErrorCodeIsLocalizedWithItsArguments() {
        let coding = AgentText.Coding(
            code: "kill.other_user",
            args: [.string("Safari"), .string("42")]
        )
        XCTAssertEqual(
            AgentText.resolved(coding, fallback: "Safari (pid 42) belongs to another user"),
            L("%@ (PID %@) belongs to another user.", "Safari", "42")
        )
    }

    func testNumberArgumentsFormatThroughPercentD() {
        let coding = AgentText.Coding(
            code: "health.check.available_spare",
            args: [.string("90"), .string("10")]
        )
        XCTAssertEqual(
            AgentText.resolved(coding, fallback: "available spare 90 % against threshold 10 %"),
            L("Available spare %d %% against threshold %d %%.", 90, 10)
        )
    }

    func testUnknownCodeKeepsTheAgentsEnglishSentence() {
        let coding = AgentText.Coding(code: "future.code", args: [])
        XCTAssertEqual(
            AgentText.resolved(coding, fallback: "Some future sentence."),
            "Some future sentence."
        )
        XCTAssertEqual(
            AgentText.error(
                message: "Some future sentence.",
                data: .object(["message_code": .string("future.code")])
            ),
            "Some future sentence."
        )
    }

    func testErrorDataCodeIsReadFromTheMessageFields() {
        let data = AgentJSON.object([
            "class": .string("usage"),
            "message_code": .string("plan.expired"),
            "message_args": .array([.string("pl_1")]),
        ])
        XCTAssertEqual(
            AgentText.error(message: "plan pl_1 expired; create a new plan", data: data),
            L("Plan %@ expired; create a new plan.", "pl_1")
        )
    }

    func testPlanReportLocalizesFailureAndItemDetails() {
        let json = AgentJSON.object([
            "plan_id": .string("pl_1"),
            "status": .string("failed"),
            "error": .object([
                "message": .string("unknown plan pl_1"),
                "data": .object([
                    "class": .string("usage"),
                    "message_code": .string("plan.unknown"),
                    "message_args": .array([.string("pl_1")]),
                ]),
            ]),
            "results": .array([
                .object([
                    "index": .number(0),
                    "action": .string("fan.set"),
                    "target": .string("fans"),
                    "outcome": .string("failed"),
                    "detail": .string("the write returned, but the fans do not read back as asked"),
                    "detail_code": .string("fan.readback_mismatch"),
                ]),
            ]),
        ])
        let report = PlanReport(planID: "pl_1", json: json)
        XCTAssertEqual(report.failureMessage, L("Unknown plan %@.", "pl_1"))
        XCTAssertEqual(
            report.items.first?.detail,
            L("The write returned, but the fans do not read back as asked.")
        )
    }

    func testStorageVocabularyIsLocalizedById() {
        XCTAssertEqual(
            AgentText.cleanTitle(id: "user_caches", fallback: "User caches"),
            L("User caches")
        )
        XCTAssertEqual(
            AgentText.cleanReason(id: "empty_trash", fallback: "Removes what is already in the Trash for good. Never part of the default selection."),
            L("Removes what is already in the Trash for good. Never part of the default selection.")
        )
        XCTAssertEqual(
            AgentText.uninstallCategory(id: "launch_daemon"),
            L("Launch Daemon")
        )
        XCTAssertEqual(
            AgentText.uninstallReason("bundle id com.example.app"),
            L("Bundle id %@", "com.example.app")
        )
        XCTAssertEqual(
            AgentText.uninstallReason("an operating system error"),
            "an operating system error"
        )
    }

    func testAIUsageProviderErrorUsesItsCodeOrKnownEnglishFallback() {
        let coded = AIUsageService.ProviderResult(
            providerID: "codex", snapshot: nil, error: "AI usage unavailable.",
            errorCode: "ai_usage.unavailable"
        )
        XCTAssertEqual(coded.localizedError, L("AI usage unavailable."))

        let swiftSide = AIUsageService.ProviderResult(
            providerID: "claude", snapshot: nil, error: "not configured"
        )
        XCTAssertEqual(swiftSide.localizedError, L("Not configured."))

        let unknown = AIUsageService.ProviderResult(
            providerID: "claude", snapshot: nil, error: "HTTP 401"
        )
        XCTAssertEqual(unknown.localizedError, "HTTP 401")
    }

    func testProcessNotesUseTheAlignedNoteCodes() {
        let report = ProcessUsageReport(
            sortedBy: .gpu,
            processes: [],
            sampledProcessCount: 0,
            unreadableProcessCount: 0,
            notes: [
                "Measuring — GPU percentages need a second sample; none is shown yet.",
                "a free-form note",
            ],
            noteCodes: [
                .object(["code": .string("note.processes.gpu_measuring")]),
                .null,
            ]
        )
        XCTAssertEqual(
            report.localizedNotes.first,
            L("Measuring — GPU percentages need a second sample; none is shown yet.")
        )
        XCTAssertEqual(report.localizedNotes.last, "a free-form note")
    }
}
