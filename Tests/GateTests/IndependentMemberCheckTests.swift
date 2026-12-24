import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Member calls one after another in a step: the later call's checks run before the earlier call's body when
/// they read nothing it writes and it cannot trap. Otherwise the gate refuses the later call, at the call.
struct IndependentMemberCheckTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SwiftTLATests/Semantics/IndependentMemberCheckFixtures.swift")

    static func read(replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source, "the mutation did not apply")
        return Gate.check(source: input, file: file.path)
    }

    static func model(_ name: String) throws -> Model {
        let result = try read()
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    /// The refusals of the mutant, with the text each one points at.
    static func refusals(replacing original: String, with mutant: String) throws -> [(message: String, at: String)] {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = source.replacingOccurrences(of: original, with: mutant)
        try #require(input != source, "the mutation did not apply")
        let bytes = Array(input.utf8)
        return Gate.check(source: input, file: file.path).diagnostics.map { diagnostic in
            (diagnostic.message, String(decoding: bytes[diagnostic.span.utf8], as: UTF8.self))
        }
    }

    @Test func bothChecksComeBeforeEitherBody() throws {
        let press = try #require(try Self.model("LampAndCounter").actions.first { $0.name.swift == "press" })
        let kinds = press.body.map { statement -> String in
            switch statement {
            case .when: "when"
            case .assertion: "assert"
            case .pick: "pick"
            case .request: "request"
            case .assign: "assign"
            case .send: "send"
            case .local: "let"
            case .branch: "if"
            }
        }
        #expect(kinds == ["when", "when", "assign", "assign"], "\(press.body)")
        let tla = try Self.model("LampAndCounter").exported().tla
        #expect(tla.contains("lamp.flips < 3"), "\(tla)")
        #expect(tla.contains("counter.count < 2"), "\(tla)")
    }

    /// Mutation: the second call checks the field the first call writes. Its checks cannot move.
    @Test func aCheckOfWhatAnEarlierCallWritesIsRefusedAtTheCall() throws {
        let found = try Self.refusals(replacing: "try counter.add()", with: "try lamp.flip()")
        #expect(found.count == 1, "\(found)")
        #expect(found.first?.message == "`lamp.flip()` checks `lamp`, which `lamp.flip()` changes before it, so its checks "
            + "cannot run first. Call `lamp.flip()` first, or check it in two steps.")
        #expect(found.first?.at == "lamp.flip()")
    }

    /// Mutation: the first call's body can trap, so moving the second call's checks ahead of it could turn a crash
    /// into a refusal.
    @Test func anEarlierCallThatCanTrapIsRefusedAtTheLaterCall() throws {
        let found = try Self.refusals(replacing: "flips += 1", with: "flips += 3 / (3 - flips)")
        #expect(found.map(\.message) == ["`lamp.flip()` can stop the program after its checks, so the checks of "
            + "`counter.add()` cannot run before it. Call `counter.add()` first."], "\(found)")
        #expect(found.first?.at == "counter.add()")
    }

    /// Mutation: the later call decides inside an `if` whether to say no; that check cannot be taken out of it.
    @Test func aCheckInsideAnIfIsRefusedAtTheCall() throws {
        let found = try Self.refusals(replacing: "try #when(count < 2)\n        count += 1",
                                      with: "if count > 0 { try #when(count < 2) }\n        count += 1")
        #expect(found.map(\.message) == ["`counter.add()` can say no after its first lines (inside an `if`, or in the "
            + "method that takes its outputs), so its checks cannot run before `lamp.flip()`. Call `counter.add()` first."],
            "\(found)")
        #expect(found.first?.at == "counter.add()")
    }

    /// Mutation: the calls sit inside an `if`. Running code moves checks only at the top of an action, so the gate
    /// does too, and the one-body rule holds.
    @Test func callsInsideAnIfKeepTheOneBodyRule() throws {
        let found = try Self.refusals(replacing: "        try lamp.flip()\n        try counter.add()\n",
                                      with: "        if lamp.flips >= 0 {\n            try lamp.flip()\n            try counter.add()\n        }\n")
        #expect(found.map(\.message) == ["`try #when` comes before the first assignment: an action that says no must leave "
            + "the model unchanged."], "\(found)")
    }

    /// Mutation: an assignment of the holder between the calls ends the run of calls; the rule for one body holds.
    @Test func anAssignmentBetweenTheCallsKeepsTheOneBodyRule() throws {
        let source = try String(contentsOf: Self.file, encoding: .utf8)
        let mutant = source
            .replacingOccurrences(of: "    @Owned private(set) var counter = CheckedCounter()\n",
                                  with: "    @Owned private(set) var counter = CheckedCounter()\n    private(set) var presses = 0\n")
            .replacingOccurrences(of: "        try counter.add()\n", with: "        presses += 1\n        try counter.add()\n")
        try #require(mutant.components(separatedBy: "presses").count == 3, "the mutation did not apply")
        let messages = Gate.check(source: mutant, file: Self.file.path).diagnostics.map(\.message)
        #expect(messages == ["`try #when` comes before the first assignment: an action that says no must leave the model unchanged."],
                "\(messages)")
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived: a press flips and counts, or does neither; at count 2 the counter says no and nothing changes.
    @Test func independentMemberChecksComeFirst() throws {
        let model = try IndependentMemberCheckTests.model("LampAndCounter")
        let state = { (n: Int) in "counter=[count|->\(n)],lamp=[flips|->\(n)]" }
        #expect(try graph(model, count: 3) == Set([state(0), "\(state(0)) -press-> \(state(1))", "\(state(1)) -press-> \(state(2))"]))
        print("Semantic probe · independent-member-checks-first · TLC=three states, exact labeled edges")
    }
}
