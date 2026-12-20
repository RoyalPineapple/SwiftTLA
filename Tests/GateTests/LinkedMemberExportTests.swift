import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A linked member's messages are in flight: what the holder sends waits in the member's inbox
/// until the member takes it in a step of its own, and what the member says waits in its outbox
/// until the holder's `@Outputs(of:)` method takes it in a later step of the holder.
struct LinkedMemberExportTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SwiftTLATests/Semantics/LinkedMemberFixtures.swift")

    static func read(replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source, "the mutation did not apply")
        return Gate.check(source: input, file: file.path)
    }

    static func model(_ name: String) throws -> Model {
        let result = try read()
        // The house holds a model with a linked member; that waits for a later export.
        try #require(result.diagnostics.map(\.message).contains("A member that holds linked members is not exported to TLA+ yet."),
            "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    @Test func queuesAreVariables() throws {
        let tla = try Self.model("LinkedDoorbell").exported().tla
        #expect(tla.contains("VARIABLES bell, chime, chime_inbox, chime_outbox\n"))
        #expect(tla.contains("Spec == Init /\\ [][Next]_vars /\\ WF_vars(chime_receive) /\\ WF_vars(chimeSaid)"))
        #expect(tla.contains("NoQueueOverfill == Len(chime_inbox) <= 1 /\\ Len(chime_outbox) <= 1"))
        #expect(try Self.model("RoomyLinkedDoorbell").exported().tla.contains("Len(chime_inbox) <= 2 /\\ Len(chime_outbox) <= 2"))
        #expect(!tla.contains("requestedEffects"))
    }

    @Test func aMissingHandlerIsRefused() throws {
        let messages = try Self.read(replacing: "    @Outputs(of: \\Self.$chime)\n", with: "").diagnostics.map(\.message)
        #expect(messages.contains("`$chime` has outputs: take them in an `@Outputs(of: \\Self.$chime)` method."), "\(messages)")
    }

    @Test func roomIsAPositiveNumber() throws {
        let messages = try Self.read(replacing: "@Linked(capacity: 2)", with: "@Linked(capacity: 0)").diagnostics.map(\.message)
        #expect(messages.contains("Write `@Linked(capacity: n)` with a positive number."), "\(messages)")
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived, as LinkedMemberTests.checkInterleaves counts it: rings r, rings at the door,
    /// heard h, the chime's answer waiting. A queue holds one, so a press while a ring waits at
    /// the door is no step, and the chime hears only when no answer of its waits.
    @Test func linkedMessagesWaitInFlight() throws {
        let model = try LinkedMemberExportTests.model("LinkedDoorbell")
        let ring = "<<[hear|-><<>>]>>"
        func state(_ rings: Int, _ door: String, _ heard: Int, _ answer: String) -> String {
            "bell=[rings|->\(rings)],chime=[heard|->\(heard)],chime_inbox=\(door),chime_outbox=\(answer)"
        }
        func said(_ count: Int) -> String { "<<[chimed|->[count|->\(count)]]>>" }
        let s0 = state(0, "<<>>", 0, "<<>>"), s1 = state(1, ring, 0, "<<>>"), s2 = state(1, "<<>>", 1, said(1))
        let s3 = state(2, ring, 1, said(1)), s4 = state(1, "<<>>", 1, "<<>>"), s5 = state(2, ring, 1, "<<>>")
        let s6 = state(2, "<<>>", 2, said(2)), s7 = state(2, "<<>>", 2, "<<>>")
        #expect(try graph(model, count: 8) == Set([s0,
            "\(s0) -press-> \(s1)", "\(s1) -chime_receive-> \(s2)", "\(s2) -press-> \(s3)", "\(s2) -chimeSaid-> \(s4)",
            "\(s3) -chimeSaid-> \(s5)", "\(s4) -press-> \(s5)", "\(s5) -chime_receive-> \(s6)", "\(s6) -chimeSaid-> \(s7)"]))
        // Room for two each way: both rings at the door at once, and both answers waiting at once.
        _ = try graph(LinkedMemberExportTests.model("RoomyLinkedDoorbell"), count: 10)
        print("Semantic probe · linked-messages-in-flight · TLC=eight states with exact labeled edges, ten with room for two")
    }
}
