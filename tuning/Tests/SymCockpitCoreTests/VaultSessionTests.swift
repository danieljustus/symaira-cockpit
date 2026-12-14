import XCTest
@testable import SymCockpitCore

final class VaultSessionTests: XCTestCase {
    func testTheAgentsAnswerDecodes() throws {
        let json: AgentJSON = .object([
            "unlocked": .bool(true), "expires_in_s": .number(25_920), "idle_lock": .string("none"), "message": .null,
        ])
        XCTAssertEqual(
            try AgentDecoding.decode(VaultSession.self, from: json),
            VaultSession(unlocked: true, expiresInS: 25_920)
        )
    }

    /// Rounded down: the HUD never promises a minute Vault does not grant.
    func testTheRemainingTimeIsShownInWholeMinutes() {
        XCTAssertEqual(VaultSession.remainingText(seconds: 25_920), L("%d h %d min", 7, 12))
        XCTAssertEqual(VaultSession.remainingText(seconds: 3_599), L("%d min", 59))
        XCTAssertEqual(VaultSession.remainingText(seconds: 59), L("< 1 min"))
        XCTAssertEqual(VaultSession.remainingText(seconds: -5), L("< 1 min"))
    }

    /// No countdown is invented when Vault did not say, or when it is locked.
    func testNoTimeWithoutVaultsAnswer() {
        XCTAssertNil(VaultSession(unlocked: true, expiresInS: nil).remainingText)
        XCTAssertNil(VaultSession(unlocked: false, expiresInS: 600).remainingText)
    }
}
