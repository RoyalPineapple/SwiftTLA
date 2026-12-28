import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A message waits and no step at all can run: the message waits for good, and that is a finding (Alex, 23 Dec 2026).
/// The export says so as the invariant `NoStuckMailbox`, and TLC finds it false where the door stalls.
struct StuckMailboxTLCTests {
    /// A door pressed twice whose chime answers each ring. With `echo` the door rings again for each answer: the
    /// second press leaves a ring at the door and an answer waiting, and neither can move, for each needs room the
    /// other holds. Without it the answer is taken and the ring follows.
    static func door(echo: Bool) -> String {
        RoomFirstGateTests.chime + """
            @TLAModel
            struct EchoDoor {
                @Linked var chime = Chime()
                private(set) var presses = 0

                @Action mutating func press() throws {
                    try #when(presses < 2)
                    presses += 1
                    try $chime.send(.hear)
                }

                @Outputs(of: \\Self.$chime)
                private mutating func chimeSaid(_ output: Chime.Output) throws {
                    switch output {
                    case .chimed: \(echo ? "try $chime.send(.hear)" : "break")
                    }
                }
            }
            """
    }

    static func model(echo: Bool) throws -> Model {
        let result = Gate.check(source: door(echo: echo), file: "EchoDoor.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "EchoDoor" })
    }

    @Test func stuckMailboxIsAnInvariant() throws {
        let module = try Self.model(echo: true).exported()
        #expect(module.tla.contains("""
            NoStuckMailbox == chime_outbox /= <<>> \\/ chime_inbox /= <<>> => ENABLED (press \\/ chimeSaid \\/ chime_receive)
            """), "\(module.tla)")
        #expect(module.configuration.contains("INVARIANT NoStuckMailbox\n"), "\(module.configuration)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FINITE_GRAPH_TOOL_ROOT"] != nil), arguments: [true, false])
    func tlcFindsAStuckMailbox(echo: Bool) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try CheckedOutputTLCTests().runTLC(try Self.model(echo: echo), in: directory)
        if echo {
            #expect(status != 0)
            #expect(stdout.contains("Invariant NoStuckMailbox is violated"), "\(stdout)")
            print("Semantic probe · stuck-mailbox · TLC=NoStuckMailbox violated where a ring and an answer wait on each other")
        } else {
            #expect(status == 0, "\(stdout)")
        }
    }
}

extension CheckedOutputTLCTests {
    @Test func unrelatedActivityCannotDrainFullMailboxes() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/EchoDeskFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        for name in ["EchoForeverDesk", "DrainedDesk"] {
            let model = try #require(result.models.first { $0.name.swift == name })
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, stdout, _) = try runTLC(model, in: directory)
            if name == "EchoForeverDesk" {
                #expect(status != 0)
                #expect(stdout.contains("roomReturns") && stdout.contains("Back to state"), "\(stdout)")
            } else {
                #expect(status == 0, "\(stdout)")
            }
        }
    }
}
