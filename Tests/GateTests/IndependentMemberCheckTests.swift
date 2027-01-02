import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Member calls one after another in a step, and own writes before them, read as written. Every refusal comes before
/// the step's first write; a holder tests a later member's condition at the top.
struct IndependentMemberCheckTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("CheckFixtures/IndependentMemberCheckFixtures.swift")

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

    /// The press reads as written: its check of the counter, the lamp's check and flip, then the counter's check and count.
    @Test func callsKeepTheOrderTheyAreWrittenIn() throws {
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
            case .untranslated: "swift"
            }
        }
        #expect(kinds == ["when", "when", "assign", "when", "assign"], "\(press.body)")
        let tla = try Self.model("LampAndCounter").exported().tla
        #expect(tla.contains("lamp.flips < 3"), "\(tla)")
        #expect(tla.contains("counter.count < 2"), "\(tla)")
    }

    /// Without the test at the top, the counter's check would come after the lamp's flip: a compile error at the call.
    @Test func aMemberCheckAfterAWriteIsRefusedAtTheCall() throws {
        let refusals = try Self.refusals(replacing: "try #when(counter.count < 2)\n        try lamp.flip()", with: "try lamp.flip()")
        #expect(refusals.map(\.at) == ["try counter.add()"], "\(refusals)")
        #expect(refusals.first?.message.hasPrefix("This call can say no") == true)
    }

    /// The counter's check is the press's own top test, on a field the press has not written since, so each is read.
    @Test(arguments: [
        // The first call's body can trap.
        ("flips += 1", "flips += 3 / (3 - flips)"),
        // The later call decides inside an `if` whether to say no.
        ("try #when(count < 2)\n        count += 1", "if count > 0 { try #when(count < 2) }\n        count += 1"),
        // The calls sit inside an `if`.
        ("        try lamp.flip()\n        try counter.add()\n",
         "        if lamp.flips >= 0 {\n            try lamp.flip()\n            try counter.add()\n        }\n")
    ])
    func aCheckAfterAWriteIsRead(original: String, mutant: String) throws {
        let refusals = try Self.refusals(replacing: original, with: mutant)
        #expect(refusals.isEmpty, "\(refusals)")
    }

    /// The holder tests the member's condition, writes its own field, then calls the member.
    @Test func anOwnWriteBeforeAMemberCallIsRead() throws {
        let press = try #require(try Self.model("CountedPress").actions.first { $0.name.swift == "press" })
        #expect(press.body.count == 4, "\(press.body)")
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived: a press flips and counts, or does neither; at count 2 the counter says no and nothing changes.
    @Test func aRefusedPressChangesNothing() throws {
        let model = try IndependentMemberCheckTests.model("LampAndCounter")
        let state = { (n: Int) in "counter=[count|->\(n)],lamp=[flips|->\(n)]" }
        #expect(try graph(model, count: 3) == Set([state(0), "\(state(0)) -press-> \(state(1))", "\(state(1)) -press-> \(state(2))"]))
        print("Semantic probe · refused-press-changes-nothing · TLC=three states, exact labeled edges")
    }

    /// Hand-derived: a press counts itself and the counter, or does neither; at count 2 the press says no first.
    @Test func aPressChecksTheCounterBeforeCountingItself() throws {
        let model = try IndependentMemberCheckTests.model("CountedPress")
        let state = { (n: Int) in "counter=[count|->\(n)],presses=\(n)" }
        #expect(try graph(model, count: 3) == Set([state(0), "\(state(0)) -press-> \(state(1))", "\(state(1)) -press-> \(state(2))"]))
        print("Semantic probe · own-write-before-refusing-member · TLC=three states, exact labeled edges")
    }
}
