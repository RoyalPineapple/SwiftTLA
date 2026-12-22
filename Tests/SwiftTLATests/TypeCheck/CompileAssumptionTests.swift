import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct CompileAssumptionTests {
    private typealias Source = CompileAssumptionFixtures

    // The machine runs the author's compiled methods, so a same-module overload changes it too. The attached macro
    // cannot see an extension in another file; the whole-file reader rejects one in the model's file.
    @Test("Hostile overloads change ordinary Swift calls and leave generated send and successor semantics intact",
          arguments: [false])
    func liveInsertionClient(hostile: Bool) throws {
        let result = try runClient(model: Source.model, hostile: hostile)
        try #require(result.status == 0, "\(result.output)")
        #expect(lines(result.output) == expectedClientLines(hostile: hostile))
    }

    @Test("A different declaration with the same Swift type changes the generated action's observed value")
    func sameTypeOperandHasDistinctMeaning() throws {
        let result = try runClient(model: alternateOperand(), hostile: false)
        try #require(result.status == 0, "\(result.output)")
        var expected = expectedClientLines(hostile: false)
        expected[1] = "ordered 1 [0, 47] false"
        #expect(lines(result.output) == expected)
    }

    @Test("The whole-file reader rejects a standard collection overload in the model's file")
    func hostileDeclarationsInModelFileAreRejected() throws {
        let error = try #require(throws: SourceParseDiagnostic.self) {
            try CompiledModel(source: Source.model + "\n\n" + Source.overloads, declarationNamed: Source.modelName)
        }
        #expect(error.message.contains("An extension of `Set` in a model file"), "\(error.message)")
    }

    @Test("A model file may extend a standard type only without a method, subscript or operator")
    func standardTypeExtensionRule() throws {
        let accepted = "extension Swift.Array where Element == Swift.Int {\n    var total: Swift.Int { reduce(0, +) }\n}"
        _ = try CompiledModel(source: Source.model + "\n\n" + accepted, declarationNamed: Source.modelName)

        let rejected = [
            ("Array", "extension [Int] {\n    mutating func append(_ value: Int) {}\n}"),
            ("Set", "extension Swift.Set<Int> {\n    subscript(at index: Int) -> Int { index }\n}"),
            ("Optional", "extension Optional {\n    static func + (lhs: Self, rhs: Self) -> Self { lhs }\n}")
        ]
        for (type, declaration) in rejected {
            let error = try #require(throws: SourceParseDiagnostic.self) {
                try CompiledModel(source: Source.model + "\n\n" + declaration, declarationNamed: Source.modelName)
            }
            #expect(error.message.hasPrefix("An extension of `\(type)` in a model file"), "\(error.message)")
        }
    }

    @Test("The checked insertion still distinguishes operands of the same type")
    func checkedInsertionOperands() throws {
        let original = try CheckedTurn(source: Source.model, declaration: Source.modelName)
        let alternate = try CheckedTurn(source: alternateOperand(), declaration: Source.modelName)
        #expect(original.bundle.tla != alternate.bundle.tla)
        #expect(try original.arithmetic("fails") == [.intAdd])
        #expect(try original.safety("fails") != "TRUE")
        #expect(try original.before("fails") != original.failure("fails"))
    }

    @Test("Pinned TLC distinguishes each labeled insertion, rollback and a different same-type operand",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredInsertion() throws {
        let original = try runProbe(model: Source.model, id: "insertion-assumption")
        try #require(original.outcome == .completed, "\(original.output)")
        let alternate = try runProbe(model: alternateOperand(), id: "insertion-assumption-wrong-declaration")
        try #require(alternate.outcome == .safetyViolation, "\(alternate.output)")
        try #require(alternate.output.contains("Invariant ExpectedStates is violated"), "\(alternate.output)")
        print("Semantic probe · insertion-assumption · three labeled commits and one disabled overflow action")
        print("Semantic probe · insertion-assumption-wrong-declaration · TLC=safetyViolation")
    }

    private func alternateOperand() throws -> String {
        let read = "count += 1\n        seen.insert(count)"
        let alternate = "count += 1\n        seen.insert(spare)"
        try #require(Source.model.components(separatedBy: read).count == 2)
        return Source.model.replacingOccurrences(of: read, with: alternate)
    }

    private func runClient(model: String, hostile: Bool) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [
            ("Model.swift", model), ("Overloads.swift", hostile ? Source.overloads : ""), ("Client.swift", Source.client)
        ])
    }

    private func lines(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map(String.init)
    }

    private func expectedClientLines(hostile: Bool) -> [String] {
        [
            hostile ? "host [0, 11] false" : "host [0, 1] true",
            "ordered 1 [0, 1] false",
            "reordered 47 [0] false",
            "flag 0 [0] true"
        ]
    }

    private func runProbe(model source: String, id: String) throws -> (outcome: TLCExecutionOutcome, output: String) {
        let turn = try CheckedTurn(source: source, declaration: Source.modelName)
        let bundle = turn.bundle
        guard case .compiled(_, _, let dependencies) = bundle.provenance else {
            throw ProbeError.missingCompilerDependencies
        }

        func number(_ integer: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(integer) : String(integer)
        }

        try #require(try turn.arithmetic("fails") == [.intAdd])
        let safe = try turn.safety("fails")
        let overflow = try turn.failure("fails")
        let name = "InsertionAssumptionProbe"
        let module = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            VARIABLE arrived
            ProbeInit == Init /\ arrived = "entry"
            ProbeNext ==
                \/ \#(try turn.action("ordered")) /\ arrived' = "ordered"
                \/ \#(try turn.action("reordered")) /\ arrived' = "reordered"
                \/ \#(try turn.action("flag")) /\ arrived' = "flag"
            ExpectedStates ==
                /\ spare = \#(number(47))
                /\ maximum = \#(number(Int.max))
                /\ ready = (arrived = "entry")
                /\ CASE arrived = "entry" -> count = \#(number(0)) /\ seen = {\#(number(0))} /\ flags = {FALSE}
                        [] arrived = "ordered" -> count = \#(number(1)) /\ seen = {\#(number(0)), \#(number(1))} /\ flags = {FALSE}
                        [] arrived = "reordered" -> count = \#(number(47)) /\ seen = {\#(number(0))} /\ flags = {FALSE}
                        [] arrived = "flag" -> count = \#(number(0)) /\ seen = {\#(number(0))} /\ flags = {FALSE, TRUE}
                        [] OTHER -> FALSE
            ExpectedOverflow ==
                /\ ~ENABLED \#(try turn.action("fails"))
                /\ (~\#(safe)) = ready
                /\ (ready => \#(overflow) = <<"integerOverflow.addition", <<\#(number(Int.max)), \#(number(1))>>>>)
            ExpectedTotal == TLCGet("stats").distinct = 4
            ====
            """#
        let cfg = """
            INIT ProbeInit
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedStates
            INVARIANT ExpectedOverflow
            POSTCONDITION ExpectedTotal
            """
        return try pinnedTLCRun(
            modules: bundle.files.map { ($0.name, $0.tla) } + [(name, module)],
            root: name, cfg: cfg, id: id,
            dependencies: dependencies + [.init(importingModule: name, importedModule: bundle.root.name, structuralPath: [])])
    }

    enum ProbeError: Error { case missingCompilerDependencies }
}
