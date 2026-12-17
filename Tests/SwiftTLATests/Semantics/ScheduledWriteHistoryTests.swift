import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity

@Suite struct ScheduledWriteHistoryTests {
    private typealias Model = ScheduledWriteHistoryMatrix
    private let fixture = "ScheduledWriteHistoryFixtures.swift"

    @Test("The visitor records each reached write and public send keeps failure precedence")
    func nativeReachedWriteHistory() throws {
        let entry = try Model.Machine.makeMachine()
        let snapshot = entry.snapshot
        #expect(entry.state == .init(x: 0, y: 0, unread: false, result: 0))
        var context = CheckingContext(registers: try entry.initialCheckingRegisters())
        context.startRecordingActionFailureHistory()
        var successors: [Model.Action: [Model.Machine.Snapshot]] = [:]
        var failures: [Model.Action: [NativeMachineEvaluationError]] = [:]
        let found = try entry.visitValidationOutcomes(checking: &context) { label, next in
            successors[label, default: []].append(next.snapshot)
            return true
        } onEvaluationFailure: { label, reason in
            failures[label, default: []].append(reason)
            return true
        }
        #expect(found)
        #expect(Set(successors.keys) == [.nested])
        try #require(successors[.nested]?.count == 1)
        let nested = try #require(successors[.nested]?.first)
        #expect(nested.state == .init(x: 4, y: 2, unread: true, result: 23))

        let failing: [Model.Action] = [.literalUnique, .parameterUnique(delta: 7), .literalRepeated,
            .parameterRepeated(delta: 7), .nested]
        #expect(Set(failures.keys) == Set(failing))
        for action in failing {
            #expect(failures[action] == [.divisionByZero])
            var live = entry
            #expect(throws: NativeMachineEvaluationError.divisionByZero) { try live.send(action) }
            #expect(live.snapshot == snapshot)
        }
        let history = context.finishRecordingActionFailureHistory().sorted { $0.action < $1.action }
        #expect(history.map(\.action) == [0, 1, 2, 3, 4])
        let expectedTargets = [[0, 2, 1], [0, 2, 1], [0, 0, 2, 1], [0, 0, 2, 1], [0, 2, 1]]
        let expectedValues: [[TLAValue]] = [
            [.int(7), .bool(true), .int(7)], [.int(7), .bool(true), .int(7)],
            [.int(5), .int(7), .bool(true), .int(7)], [.int(5), .int(7), .bool(true), .int(7)],
            [.int(4), .bool(true), .int(1)]
        ]
        for (index, event) in history.enumerated() {
            try #require(expectedTargets.indices.contains(index))
            #expect(event.target == 3 && event.reason == .divisionByZero)
            #expect(event.location == .arm(index == 4 ? 2 : 0))
            #expect(event.before.map(\.target) == expectedTargets[index])
            #expect(event.before.map(\.value) == expectedValues[index])
            #expect(Set(event.before.map(\.binding) + [event.site]).count == expectedValues[index].count + 1)
        }
        let disabled: [Model.Action] = [.parameterUnique(delta: 8), .parameterRepeated(delta: 8)]
        for action in disabled {
            var live = entry
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try live.send(action) }
            #expect(live.snapshot == snapshot)
        }
        #expect(entry.snapshot == snapshot)
    }

    @Test("Only values that can reach a write failure are projected")
    func generatedHistoryProjections() throws {
        let source = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let file = SwiftParser.Parser.parse(source: source)
        let expander = ExecutableFieldIdentityTests()
        func expandedCalls(for name: String) throws -> IdentityStepSites {
            let model = try #require(file.statements.compactMap { $0.item.as(SwiftSyntax.StructDeclSyntax.self) }
                .first { $0.name.text == name })
            let emitted = try expander.expandedModel("import SwiftTLA\nimport SwiftTLAMacros\n" + model.trimmedDescription)
            let calls = IdentityStepSites(viewMode: .sourceAccurate)
            calls.walk(SwiftParser.Parser.parse(source: emitted))
            return calls
        }
        func targets(in calls: IdentityStepSites, action: Int) throws -> (writes: [String], failures: [String], checkpoints: Int) {
            func actionCalls(_ name: String) -> [SwiftSyntax.FunctionCallExprSyntax] {
                calls.calls[name, default: []].filter { call in
                    sequence(first: SwiftSyntax.Syntax(call), next: { $0.parent }).contains { node in
                        guard let method = node.as(SwiftSyntax.FunctionDeclSyntax.self)?.name.text else { return false }
                        return method == "_step\(action)" || method == "_visitUpdates\(action)"
                    }
                }
            }
            func writtenTargets(_ name: String) throws -> [String] {
                try actionCalls(name).map { call in
                    try #require(call.arguments.first { $0.label?.text == "target" }).expression.trimmedDescription
                }
            }
            return try (writtenTargets("_nativeRecordReachedWrite"), writtenTargets("_nativeRecordReachedWriteFailure"),
                actionCalls("_nativeWriteHistoryCheckpoint").count)
        }
        let continuations = try expandedCalls(for: "WriteHistoryContinuations")
        let infallible = try targets(in: continuations, action: 0)
        #expect(infallible.writes.isEmpty && infallible.failures.isEmpty && infallible.checkpoints == 0)
        let final = try targets(in: continuations, action: 1)
        #expect(final.writes.isEmpty && final.failures == ["1"] && final.checkpoints == 0)
        let middle = try targets(in: continuations, action: 2)
        #expect(middle.writes == ["0"] && middle.failures == ["1"] && middle.checkpoints == 1)

        let nested = try targets(in: expandedCalls(for: "ScheduledWriteHistoryMatrix"), action: 4)
        // The successful sibling also writes y, but only the failing sibling's y belongs to the prefix.
        // The third route has a false guard before its potentially throwing RHS.
        #expect(nested.writes.sorted() == ["0", "1", "2"])
    }

    @Test("A final overflow records an empty prefix and a middle overflow preserves its prior write")
    func observesOnlyReachedPrefixes() throws {
        typealias Continuations = WriteHistoryContinuations
        let entry = try Continuations.Machine.makeMachine()
        var context = CheckingContext(registers: try entry.initialCheckingRegisters())
        context.startRecordingActionFailureHistory()
        var successors: [Continuations.Action: Continuations.Machine.Snapshot] = [:]
        var failures: [Continuations.Action: NativeMachineEvaluationError] = [:]
        _ = try entry.visitValidationOutcomes(checking: &context) { label, next in
            successors[label] = next.snapshot
            return true
        } onEvaluationFailure: { label, failure in
            failures[label] = failure
            return true
        }
        let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        #expect(failures == [.lastWrite: overflow, .middle(delta: 1): overflow])
        #expect(Set(successors.keys) == [.infallible, .middle(delta: 0)])
        let successful: [Continuations.Action] = [.infallible, .middle(delta: 0)]
        for label in successful {
            var live = entry
            try live.send(label)
            #expect(live.snapshot == successors[label])
            #expect(live.state.prefix == 3 && live.state.suffix == "written")
            #expect(live.state.value == (label == .infallible ? 0 : Int.max))
        }
        for label in failures.keys {
            var live = entry
            #expect(throws: overflow) { try live.send(label) }
            #expect(live.snapshot == entry.snapshot)
        }
        let history = context.finishRecordingActionFailureHistory().sorted { $0.action < $1.action }
        #expect(history.map(\.action) == [1, 2])
        #expect(history.map(\.target) == [1, 1])
        #expect(history.map(\.reason) == [overflow, overflow])
        #expect(history.map { $0.before.map(\.target) } == [[], [0]])
        #expect(history.map { $0.before.map(\.value) } == [[], [.int(3)]])
    }

    @Test("The native oracle rejects a missing record after the same generated writes execute")
    func rejectsOmittedNativeWrite() throws {
        let source = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let helpers = ExecutableFieldIdentityTests()
        let emitted = try helpers.expandedModel(source)
        let file = SwiftParser.Parser.parse(source: emitted)
        let sites = IdentityStepSites(viewMode: .sourceAccurate)
        sites.walk(file)
        let rows = sites.calls["_nativeRecordReachedWrite", default: []].filter { call in
            guard call.arguments.first(where: { $0.label?.text == "target" })?.expression.trimmedDescription == "1" else {
                return false
            }
            return sequence(first: SwiftSyntax.Syntax(call), next: { $0.parent }).contains { node in
                guard let name = node.as(SwiftSyntax.FunctionDeclSyntax.self)?.name.text else { return false }
                return name == "_step0" || name == "_visitUpdates0"
            }
        }
        try #require(!rows.isEmpty)
        let statements = try rows.map { call in
            try #require(sequence(first: SwiftSyntax.Syntax(call), next: { $0.parent })
                .compactMap { $0.as(SwiftSyntax.CodeBlockItemSyntax.self) }.first)
        }.sorted { $0.position.utf8Offset > $1.position.utf8Offset }
        let omitted = statements.reduce(emitted) { source, statement in
            helpers.replacing(statement, with: "", in: source)
        }

        let client = #"""

            @main struct Probe {
                static func main() throws {
                    typealias Model = ScheduledWriteHistoryMatrix
                    let entry = try Model.Machine.makeMachine()
                    var context = CheckingContext(registers: try entry.initialCheckingRegisters())
                    context.startRecordingActionFailureHistory()
                    _ = try entry.visitValidationOutcomes(checking: &context) { _, _ in true }
                        onEvaluationFailure: { _, _ in true }
                    let history = context.finishRecordingActionFailureHistory().filter { $0.action == 0 }
                    precondition(history.count == 1 && history[0].reason == .divisionByZero)
                    var live = entry
                    do {
                        try live.send(.literalUnique)
                        fatalError("Failing action committed")
                    } catch NativeMachineEvaluationError.divisionByZero {
                        precondition(live.snapshot == entry.snapshot)
                    }
                    let targets = history[0].before.map(\.target)
                    let values = history[0].before.map(\.value)
                    if targets == [0, 2, 1] && values == [.int(7), .bool(true), .int(7)] {
                        print("complete write prefix")
                    } else if targets == [0, 2] && values == [.int(7), .bool(true)] {
                        print("rejected omitted y write")
                    } else {
                        fatalError("Unexpected recorded prefix: \(history[0].before)")
                    }
                }
            }
            """#
        for (expansion, verdict) in [(emitted, "complete write prefix"), (omitted, "rejected omitted y write")] {
            let run = try runExternalGeneratedConsumer(expansion + client, packageInternal: true)
            try #require(run.status == 0, "\(run.output)")
            #expect(run.output.contains(verdict), "\(run.output)")
        }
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
