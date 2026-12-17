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
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try live.send(action) }
            #expect(live.snapshot == snapshot)
        }
        #expect(entry.snapshot == snapshot)
    }

    @Test("Configured TLC checks reached history, skipped arms and the unchanged sibling relation",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredReachedWriteHistory() throws {
        let model = try compiledFixture(Model.self, in: fixture)
        let bundle = try model.render().tlaBundle
        let root = bundle.root.tla
        let probe = "ScheduledWriteHistoryProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, FiniteSets, TLC
            Correct(rows, ordinal, arm, targets, values) ==
                IF Len(rows) # 1 THEN FALSE ELSE
                LET event == rows[1]
                    prefix == event.before
                IN /\ event.action = ordinal /\ event.branch = arm /\ event.target = 3
                   /\ event.payload = <<"divisionByZero">>
                   /\ [i \in 1..Len(prefix) |-> prefix[i].target] = targets
                   /\ [i \in 1..Len(prefix) |-> prefix[i].value] = values
                   /\ Cardinality({prefix[i].binding : i \in 1..Len(prefix)} \cup {event.site}) = Len(prefix) + 1
            ExpectedHistory ==
                /\ Correct(__SwiftTLAActionFailureHistory0, 0, 0, <<0, 2, 1>>, <<7, TRUE, 7>>)
                /\ Correct(__SwiftTLAActionFailureHistory1(7), 1, 0, <<0, 2, 1>>, <<7, TRUE, 7>>)
                /\ Correct(__SwiftTLAActionFailureHistory2, 2, 0, <<0, 0, 2, 1>>, <<5, 7, TRUE, 7>>)
                /\ Correct(__SwiftTLAActionFailureHistory3(7), 3, 0, <<0, 0, 2, 1>>, <<5, 7, TRUE, 7>>)
                /\ __SwiftTLAActionFailureHistory1(8) = <<>>
                /\ __SwiftTLAActionFailureHistory3(8) = <<>>
                /\ IF unread THEN __SwiftTLAActionFailureHistory4 = <<>>
                   ELSE Correct(__SwiftTLAActionFailureHistory4, 4, 2, <<0, 2, 1>>, <<4, TRUE, 1>>)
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
        let reordered = try reversingFormalPrefix(in: root)
        let mutant = try runner.runProbe(bundle: bundle, root: reordered, name: probe, probe: body, cfg: config,
            id: "scheduled-write-history-reordered")
        #expect(mutant.outcome == .safetyViolation, "\(mutant.output)")
        #expect(mutant.output.contains("Invariant ExpectedHistory is violated"), "\(mutant.output)")
    }

    private func reversingFormalPrefix(in source: String) throws -> String {
        let parsed = TLAPlusParser.Parser.parse(source: source)
        try #require(!parsed.hasError)
        let history = try #require(parsed.module.units.compactMap { $0.as(TLAPlusSyntax.OperatorDeclSyntax.self) }
            .first { $0.definedName == "__SwiftTLAActionFailureHistory0" })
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
        guard node.fields.first(where: { $0.name.text == "payload" })?.value.trimmedDescription == #"<<"divisionByZero">>"#,
              let tuple = node.fields.first(where: { $0.name.text == "before" })?.value.as(TLAPlusSyntax.TupleExprSyntax.self),
              tuple.elements.allSatisfy({ element in
                  let record = element.expression.as(TLAPlusSyntax.RecordConstructorExprSyntax.self)
                  return record?.fields.map(\.name.text) == ["binding", "target", "value"]
              }) else { return .visitChildren }
        tuples.append(tuple)
        return .skipChildren
    }
}
