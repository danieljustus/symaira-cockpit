import Foundation
import XCTest
@testable import SymCockpitCore

final class ProcessCommandRunnerAdapterTests: XCTestCase {
    func testSymVaultAdapterPreservesStandardInputAndOutput() throws {
        let runner = ProcessSymVaultCommandRunner(binaryName: "/bin/cat", timeout: 1)
        let result = try runner.run(arguments: [], standardInput: Data("credential\n".utf8))

        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(result.standardOutput, Data("credential\n".utf8))
    }

    func testSymVaultAdapterMapsTimeoutToCommandFailure() {
        let runner = ProcessSymVaultCommandRunner(binaryName: "/bin/sleep", timeout: 0.05)

        XCTAssertThrowsError(try runner.run(arguments: ["2"], standardInput: nil)) { error in
            XCTAssertEqual(error as? SymVaultCredentialError, .commandFailed(-1))
        }
    }

    func testSymBrainAdapterPreservesOutputAndEnvironmentContract() throws {
        let runner = ProcessSymBrainCommandRunner(binaryName: "/usr/bin/printf", timeout: 1)
        let result = try runner.run(arguments: ["usage output"], environment: ["PATH": "/usr/bin:/bin"])

        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(result.standardOutput, Data("usage output".utf8))
    }

    func testSymBrainAdapterMapsTimeoutToCommandFailure() {
        let runner = ProcessSymBrainCommandRunner(binaryName: "/bin/sleep", timeout: 0.05)

        XCTAssertThrowsError(try runner.run(arguments: ["2"], environment: ["PATH": "/usr/bin:/bin"])) { error in
            XCTAssertEqual(error as? SymBrainUsageError, .commandFailed(-1))
        }
    }

    private func fakeBrainBinaries(_ names: [String]) throws -> (URL, [String: String]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brain-fakes-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = "#!/bin/sh\nprintf 'bin=%s\\n' \"$0\"\nprintf 'args=%s\\n' \"$*\"\nprintf 'new=%s\\n' \"${SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY-unset}\"\nprintf 'old=%s\\n' \"${SYMBRAIN_USAGE_CLAUDE_HISTORY-unset}\"\nprintf 'only=%s\\n' \"${SYMBRAIN_USAGE_CLAUDE_HISTORY_ONLY-unset}\"\n"
        for name in names {
            let file = dir.appendingPathComponent(name)
            try Data(script.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return (dir, ["PATH": dir.path, "SYMBRAIN_USAGE_CLAUDE_HISTORY": "1",
                      "SYMBRAIN_USAGE_CLAUDE_HISTORY_ONLY": "1"])
    }

    func testSymBrainAdapterRunsSymairaAgentsWhenBothExist() throws {
        let (dir, env) = try fakeBrainBinaries(["symaira", "symbrain"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = ProcessSymBrainCommandRunner(timeout: 5, fallbackDirectories: [])
        let result = try runner.run(arguments: ["usage", "--output", "json"], environment: env)
        let text = String(decoding: result.standardOutput, as: UTF8.self)
        XCTAssertTrue(text.contains("/symaira\n"), text)
        XCTAssertTrue(text.contains("args=agents usage --output json\n"), text)
        XCTAssertTrue(text.contains("new=1\n"), text)
        XCTAssertTrue(text.contains("old=unset\n"), text)
        XCTAssertTrue(text.contains("only=1\n"), text)
    }

    func testSymBrainAdapterFallsBackToSymbrainOnlyWhenSymairaIsAbsent() throws {
        let (dir, env) = try fakeBrainBinaries(["symbrain"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = ProcessSymBrainCommandRunner(timeout: 5, fallbackDirectories: [])
        let result = try runner.run(arguments: ["usage", "--output", "json"], environment: env)
        let text = String(decoding: result.standardOutput, as: UTF8.self)
        XCTAssertTrue(text.contains("/symbrain\n"), text)
        XCTAssertTrue(text.contains("args=usage --output json\n"), text)
        XCTAssertTrue(text.contains("new=unset\n"), text)
        XCTAssertTrue(text.contains("old=1\n"), text)
        XCTAssertTrue(text.contains("only=1\n"), text)
    }

    func testSymBrainAdapterPrefersNewSpellingWhenBothAreSetUnderSymaira() throws {
        let (dir, baseEnv) = try fakeBrainBinaries(["symaira", "symbrain"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var env = baseEnv
        env["SYMBRAIN_USAGE_CLAUDE_HISTORY"] = "old"
        env["SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY"] = "new"
        let runner = ProcessSymBrainCommandRunner(timeout: 5, fallbackDirectories: [])
        let result = try runner.run(arguments: ["usage", "--output", "json"], environment: env)
        let text = String(decoding: result.standardOutput, as: UTF8.self)
        XCTAssertTrue(text.contains("/symaira\n"), text)
        XCTAssertTrue(text.contains("new=new\n"), text)
        XCTAssertTrue(text.contains("old=unset\n"), text)
    }

    func testSymBrainAdapterTranslatesOnlyNewSpellingWhenFallingBackToSymbrain() throws {
        let (dir, baseEnv) = try fakeBrainBinaries(["symbrain"])
        defer { try? FileManager.default.removeItem(at: dir) }
        var env = baseEnv
        env.removeValue(forKey: "SYMBRAIN_USAGE_CLAUDE_HISTORY")
        env["SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY"] = "new"
        let runner = ProcessSymBrainCommandRunner(timeout: 5, fallbackDirectories: [])
        let result = try runner.run(arguments: ["usage", "--output", "json"], environment: env)
        let text = String(decoding: result.standardOutput, as: UTF8.self)
        XCTAssertTrue(text.contains("/symbrain\n"), text)
        XCTAssertTrue(text.contains("args=usage --output json\n"), text)
        XCTAssertTrue(text.contains("new=unset\n"), text)
        XCTAssertTrue(text.contains("old=new\n"), text)
    }

    func testSymBrainAdapterWithoutEitherBinaryIsNotInstalled() throws {
        let (dir, env) = try fakeBrainBinaries([])
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = ProcessSymBrainCommandRunner(timeout: 5, fallbackDirectories: [])
        XCTAssertThrowsError(try runner.run(arguments: ["usage"], environment: env)) { error in
            XCTAssertEqual(error as? SymBrainUsageError, .binaryUnavailable)
        }
    }
}
