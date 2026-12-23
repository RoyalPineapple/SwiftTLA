import Foundation
import SwiftTLA
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity

@Suite struct ScheduledWriteHistoryTests {
    private typealias Model = ScheduledWriteHistoryMatrix
    private let fixture = "ScheduledWriteHistoryFixtures.swift"

    @Test("A step rejected after its writes and a successful division commits none of them")
    func nativeReachedWriteHistory() throws {
        let entry = try Model.Machine.makeMachine()
        let snapshot = entry.snapshot
        #expect(entry.state == .init(x: 0, y: 0, unread: false, result: 0))
        // Every other step divides by zero in the author's method, which traps, so only these are sent.
        let disabled: [Model.Action] = [.parameterUnique(delta: 8), .parameterRepeated(delta: 8)]
        for action in disabled {
            var live = entry
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "false does not hold")) { try live.send(action) }
            #expect(live.snapshot == snapshot)
        }
        #expect(entry.snapshot == snapshot)
    }

    @Test("A rejected divisor never runs and both valid alternatives remain available")
    func choiceSafetyIsLocalToEachAlternative() throws {
        let start = try GuardedDivisionChoices.Machine.makeMachine()
        let next = try start.successors(for: .divide)
        #expect(next.map(\.state.result).sorted() == [3, 6])
        #expect(start.state.result == 0)
        let turn = try CheckedTurn(machine: GuardedDivisionChoices.Machine.self, in: fixture)
        let action = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("divide == ") })
        #expect(action.contains(#"\E divisor \in 0..2"#))
        #expect(action.contains("IF divisor /= 0 THEN"))
        #expect(action.contains("ELSE FALSE"))
        #expect(turn.bundle.cfg.contains("INVARIANT divide_defined"))
    }

    @Test("The nested choice keeps the failing route and its ordered writes")
    func checkedNestedChoice() throws {
        let turn = try CheckedTurn(machine: Model.Machine.self, in: fixture)
        #expect(!TLAPlusParser.Parser.parse(source: turn.bundle.tla).hasError)
        let failures = try turn.choiceFailures("nested")
        let report = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("\(failures) == ") })
        #expect(report.contains("UNION"))
        #expect(report.contains("choices |-> <<route>>"))
        #expect(report.contains("branch |-> <<0, 0>>"))
        #expect(report.contains("divisionByZero"))
        let action = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("nested == ") })
        #expect(action.contains("THEN"))
        #expect(action.contains("ELSE FALSE"))
        #expect(action.contains("result' = 23"))
        #expect(!action.contains("IF nested_safe"))
    }

    @Test("Configured TLC checks reached history, skipped arms and the unchanged sibling relation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredReachedWriteHistory() throws {
        let turn = try CheckedTurn(machine: Model.Machine.self, in: fixture)
        let bundle = turn.bundle
        let failures = try turn.choiceFailures("nested")
        func reports(_ action: String, argument: String = "") throws -> String {
            try [turn.sites(action), turn.failure(action), turn.before(action)]
                .map { $0 + argument }.joined(separator: ", ")
        }
        let root = bundle.root.tla
        let probe = "ScheduledWriteHistoryProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, FiniteSets, TLC
            Correct(event, payload, written, ordinal, arm, choices, targets, values) ==
                LET prefix == event.before
                IN /\ event.action = ordinal /\ event.branch = arm /\ event.target = 3
                   /\ event.choices = choices
                   /\ payload = <<"divisionByZero", <<0>>>>
                   /\ [i \in 1..Len(prefix) |-> prefix[i].target] = targets
                   /\ written = values
                   /\ Cardinality({prefix[i].binding : i \in 1..Len(prefix)} \cup {event.site}) = Len(prefix) + 1
            ExpectedHistory ==
                /\ ~\#(try turn.safety("literalUnique")) /\ ~\#(try turn.safety("literalRepeated"))
                /\ ~\#(try turn.safety("parameterUnique"))(7) /\ ~\#(try turn.safety("parameterRepeated"))(7)
                /\ Correct(\#(try reports("literalUnique")), 0, <<>>, <<>>, <<0, 2, 1>>, <<7, TRUE, 7>>)
                /\ Correct(\#(try reports("parameterUnique", argument: "(7)")), 1, <<>>, <<>>, <<0, 2, 1>>, <<7, TRUE, 7>>)
                /\ Correct(\#(try reports("literalRepeated")), 2, <<>>, <<>>, <<0, 0, 2, 1>>, <<5, 7, TRUE, 7>>)
                /\ Correct(\#(try reports("parameterRepeated", argument: "(7)")), 3, <<>>, <<>>, <<0, 0, 2, 1>>, <<5, 7, TRUE, 7>>)
                /\ \#(try turn.safety("parameterUnique"))(8)
                /\ \#(try turn.safety("parameterRepeated"))(8)
                /\ IF unread THEN \#(failures) = {}
                   ELSE Cardinality(\#(failures)) = 1 /\
                       (\A event \in \#(failures) : Correct(event.sites, event.payload, event.values,
                           4, <<0, 0>>, <<0>>, <<0, 2, 1>>, <<4, TRUE, 1>>))
            Sibling == x' = 4 /\ y' = 2 /\ unread' /\ result' = 23
            ExpectedRelation ==
                /\ ~ENABLED literalUnique /\ ~ENABLED literalRepeated
                /\ ~ENABLED parameterUnique(7) /\ ~ENABLED parameterUnique(8)
                /\ ~ENABLED parameterRepeated(7) /\ ~ENABLED parameterRepeated(8)
                /\ IF unread THEN ~ENABLED nested
                   ELSE ENABLED (nested /\ Sibling) /\ ~ENABLED (nested /\ ~Sibling)
            ExpectedTotal == TLCGet("stats").distinct = 2
            ====
            """#
        let config = """
            INIT Init
            NEXT nested
            CHECK_DEADLOCK FALSE
            INVARIANTS ExpectedHistory ExpectedRelation
            POSTCONDITION ExpectedTotal
            """
        let runner = ExecutableFieldIdentityTests()
        let baseline = try runner.runProbe(bundle: bundle, root: root, name: probe, probe: body, cfg: config,
            id: "scheduled-write-history")
        try #require(baseline.outcome == .completed, "\(baseline.output)")
        let reordered = try reversingFormalPrefix(in: root, sites: turn.sites("literalUnique"))
        let mutant = try runner.runProbe(bundle: bundle, root: reordered, name: probe, probe: body, cfg: config,
            id: "scheduled-write-history-reordered")
        #expect(mutant.outcome == .safetyViolation, "\(mutant.output)")
        #expect(mutant.output.contains("Invariant ExpectedHistory is violated"), "\(mutant.output)")
    }

    private func reversingFormalPrefix(in source: String, sites: String) throws -> String {
        let parsed = TLAPlusParser.Parser.parse(source: source)
        try #require(!parsed.hasError)
        let history = try #require(parsed.module.units.compactMap { $0.as(TLAPlusSyntax.OperatorDeclSyntax.self) }
            .first { $0.definedName == sites })
        let visitor = DivisionByZeroHistoryPrefix(viewMode: .sourceAccurate)
        visitor.walk(history)
        try #require(visitor.tuples.count == 1)
        let tuple = try #require(visitor.tuples.first)
        let values = tuple.elements.map { $0.expression.trimmedDescription }
        try #require(values.count == 3 && Set(values).count == 3)
        let reversed = "<<" + values.reversed().joined(separator: ", ") + ">>"
        let range = tuple.positionAfterSkippingLeadingTrivia.utf8Offset..<tuple.endPositionBeforeTrailingTrivia.utf8Offset
        var bytes = Array(source.utf8)
        bytes.replaceSubrange(range, with: reversed.utf8)
        let modified = String(decoding: bytes, as: UTF8.self)
        try #require(!TLAPlusParser.Parser.parse(source: modified).hasError)
        return modified
    }
}

private final class DivisionByZeroHistoryPrefix: TLAPlusSyntax.SyntaxVisitor {
    var tuples: [TLAPlusSyntax.TupleExprSyntax] = []

    override func visit(_ node: TLAPlusSyntax.RecordConstructorExprSyntax) -> TLAPlusSyntax.SyntaxVisitorContinueKind {
        guard node.fields.first(where: { $0.name.text == "target" })?.value.trimmedDescription == "3",
              let tuple = node.fields.first(where: { $0.name.text == "before" })?.value.as(TLAPlusSyntax.TupleExprSyntax.self),
              tuple.elements.allSatisfy({ element in
                  let record = element.expression.as(TLAPlusSyntax.RecordConstructorExprSyntax.self)
                  return record?.fields.map(\.name.text) == ["binding", "target"]
              }) else { return .visitChildren }
        tuples.append(tuple)
        return .skipChildren
    }
}
