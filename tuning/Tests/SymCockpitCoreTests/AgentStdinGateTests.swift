import XCTest
@testable import SymCockpitCore

/// #462: writing to the agent's stdin while it is closed must be refused, never
/// raise the Objective-C exception that aborted the app.
final class AgentStdinGateTests: XCTestCase {
    func testAWriteAfterTheCloseIsRefusedInsteadOfRaising() {
        let pipe = Pipe()
        let gate = AgentStdinGate()
        gate.opened(pipe.fileHandleForWriting)
        XCTAssertTrue(gate.write(Data("one\n".utf8), to: pipe.fileHandleForWriting))
        gate.close(pipe.fileHandleForWriting)
        // Without the gate this write raises NSFileHandleOperationException.
        XCTAssertFalse(gate.write(Data("two\n".utf8), to: pipe.fileHandleForWriting))
        XCTAssertEqual(pipe.fileHandleForReading.readDataToEndOfFile(), Data("one\n".utf8))
    }

    func testWritesRacingTheCloseNeverCrashAndNeverInterleave() {
        for _ in 0..<50 {
            let pipe = Pipe()
            let gate = AgentStdinGate()
            gate.opened(pipe.fileHandleForWriting)
            // 15 frames stay far below the pipe buffer, so no writer blocks.
            let frame = Data((String(repeating: "x", count: 600) + "\n").utf8)
            DispatchQueue.concurrentPerform(iterations: 16) { index in
                if index == 8 {
                    gate.close(pipe.fileHandleForWriting)
                } else {
                    _ = gate.write(frame, to: pipe.fileHandleForWriting)
                }
            }
            // EOF arrives once the (possibly deferred) close has run.
            let received = pipe.fileHandleForReading.readDataToEndOfFile()
            XCTAssertEqual(received.count % frame.count, 0, "only whole frames reach the pipe")
            XCTAssertTrue(received.split(separator: 0x0A).allSatisfy { $0.count == 600 })
        }
    }
}
