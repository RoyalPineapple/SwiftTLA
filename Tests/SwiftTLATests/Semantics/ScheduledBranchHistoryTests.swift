import Foundation
import SwiftSyntax
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

@Suite struct ScheduledBranchHistoryTests {
    private typealias Model = ScheduledBranchHistoryMatrix
    private let fixture = "ScheduledBranchHistoryFixtures.swift"

    @Test("The compact step and tree visitor use the same authored fork identities")
    func observedBranchOccurrences() throws {
        let compiled = try compiledFixture(Model.self, in: fixture)
        let routes = compiled.executionReport.actions
        #expect(routes.first { $0.name == "pick" }?.path == .straightLine(commitsInPlace: true))
        #expect(routes.first { $0.name == "pickTree" }?.path == .tree(.choiceNotFirst))
        #expect(routes.first { $0.name == "plain" }?.path == .straightLine(commitsInPlace: true))
        let starts = try Model.Machine.initialMachines()
        #expect(starts.map(\.state.mode).sorted() == Array(0...5))
        // Outer fork 0/1, next fork 2/3 inside 0, and equal-bodied siblings 4/5 inside 3.
        let branches = [NativeAlternativeFailure.Location.sharedPrefix, .arm(2), .arm(4), .arm(5), .arm(1)]
        let branchValues = [0, 2, 8, 8, 6]
        let actions: [Model.Action] = [.pick, .pickTree, .plain]
        for entry in starts {
            let mode = entry.state.mode
            let before = entry.snapshot
            var context = CheckingContext(registers: try entry.initialCheckingRegisters())
            context.startRecordingActionFailureHistory()
            var successors: [Model.Action: [Model.Machine.Snapshot]] = [:]
            var errors: [Model.Action: [NativeMachineEvaluationError]] = [:]
            _ = try entry.visitValidationOutcomes(checking: &context) { label, next in
                successors[label, default: []].append(next.snapshot)
                return true
            } onEvaluationFailure: { label, reason in
                errors[label, default: []].append(reason)
                return true
            }
            let failed: Set<Model.Action> = mode == 0 ? [.pick, .pickTree, .plain] : mode == 5 ? [] : [.pick, .pickTree]
            #expect(Set(errors.keys) == failed)
            #expect(Set(successors.keys) == Set(actions).subtracting(failed))
            for label in actions {
                var sent = entry
                if failed.contains(label) {
                    #expect(errors[label] == [.divisionByZero])
                    #expect(throws: NativeMachineEvaluationError.divisionByZero) { try sent.send(label) }
                    #expect(sent.snapshot == before)
                } else {
                    try sent.send(label)
                    #expect(sent.state == .init(mode: mode, x: 7, y: label == .plain ? 0 : 6, result: 1, zero: 0))
                    #expect(successors[label] == [sent.snapshot])
                }
            }
            let events = context.finishRecordingActionFailureHistory().sorted { $0.action < $1.action }
            #expect(events.map(\.action) == (mode == 0 ? [0, 1, 2] : mode == 5 ? [] : [0, 1]))
            for event in events {
                try #require(branches.indices.contains(mode))
                #expect(event.location == (event.action == 2 ? .arm(0) : branches[mode]))
                #expect(event.target == 3 && event.reason == .divisionByZero)
                let targets = mode == 0 ? [1, 1] : [1, 1, 3, 2]
                let values = mode == 0 ? [8, 7] : [8, 7, 1, branchValues[mode]]
                #expect(event.before.map(\.target) == targets)
                #expect(event.before.map(\.value) == values.map(TLAValue.int))
                #expect(Set(event.before.map(\.binding) + [event.site]).count == targets.count + 1)
            }
        }
    }

    @Test("An executable mutation can swap equal-bodied arm labels without changing their failure values")
    func rejectsSwappedNativeArms() throws {
        let source = try String(contentsOf: testSourceFile(fixture), encoding: .utf8)
        let helpers = ExecutableFieldIdentityTests()
        let expanded = try helpers.expandedModel(source)
        let uses = try helpers.stepUses(named: "_step0", in: expanded, modelName: "ScheduledBranchHistoryMatrix")
        let branches = uses.calls["_nativeRecordReachedWriteFailure", default: []].compactMap { call in
            call.arguments.first { $0.label?.text == "branch" }?.expression
        }
        let mutations = branches.compactMap { branch -> (SourceEdit, String)? in
            guard ["4", "5"].contains(branch.trimmedDescription) else { return nil }
            return (.init(start: branch.positionAfterSkippingLeadingTrivia.utf8Offset,
                end: branch.endPositionBeforeTrailingTrivia.utf8Offset), branch.trimmedDescription == "4" ? "5" : "4")
        }
        try #require(mutations.count == 2 && Set(mutations.map(\.1)) == ["4", "5"])
        let mutant = editing(expanded, with: mutations)
        let client = #"""

            @main struct Probe {
                static func main() throws {
                    let starts = try ScheduledBranchHistoryMatrix.Machine.initialMachines()
                    var observed: [Int] = []
                    for mode in [2, 3] {
                        let entry = starts.first { $0.state.mode == mode }!
                        var context = CheckingContext(registers: try entry.initialCheckingRegisters())
                        context.startRecordingActionFailureHistory()
                        _ = try entry.visitValidationOutcomes(checking: &context) { _, _ in true }
                            onEvaluationFailure: { _, _ in true }
                        let history = context.finishRecordingActionFailureHistory().filter { $0.action == 0 }
                        precondition(history.count == 1 && history[0].reason == .divisionByZero && history[0].target == 3)
                        precondition(history[0].before.map(\.value) == [.int(8), .int(7), .int(1), .int(8)])
                        guard case .arm(let ordinal) = history[0].location else { preconditionFailure("No selected arm") }
                        observed.append(ordinal)
                    }
                    precondition(observed == [4, 5] || observed == [5, 4])
                    print(observed == [4, 5] ? "authored arms matched" : "rejected swapped arms")
                }
            }
            """#
        for (model, expected) in [(expanded, "authored arms matched"), (mutant, "rejected swapped arms")] {
            let run = try runExternalGeneratedConsumer(model + client, packageInternal: true)
            try #require(run.status == 0, "\(run.output)")
            #expect(run.output.contains(expected), "\(run.output)")
        }
    }

    @Test("Configured TLC checks reached branch histories and the terminal relation independently", .enabled(if: pinnedTLCIsInstalled))
    func configuredBranchOccurrences() throws {
        let compiled = try compiledFixture(Model.self, in: fixture)
        let rendered = try compiled.render()
        let bundle = rendered.tlaBundle
        let root = bundle.root.tla
        let probe = "ScheduledBranchHistoryProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, FiniteSets, TLC
            Arm(m) == (<< <<>>, 2, 4, 5, 1 >>)[m + 1]
            BranchValue(m) == (<<0, 2, 8, 8, 6>>)[m + 1]
            Correct(rows, ordinal, arm) ==
                IF Len(rows) # 1 THEN FALSE ELSE
                LET event == rows[1]
                    prefix == event.before
                IN /\ event.action = ordinal /\ event.branch = arm /\ event.target = 3
                   /\ event.payload = <<"divisionByZero">>
                   /\ [i \in 1..Len(prefix) |-> prefix[i].target] = (IF mode = 0 THEN <<1, 1>> ELSE <<1, 1, 3, 2>>)
                   /\ [i \in 1..Len(prefix) |-> prefix[i].value] = (IF mode = 0 THEN <<8, 7>> ELSE <<8, 7, 1, BranchValue(mode)>>)
                   /\ Cardinality({prefix[i].binding : i \in 1..Len(prefix)} \cup {event.site}) = Len(prefix) + 1
            ExpectedHistory ==
                /\ IF mode = 5 THEN __SwiftTLAActionFailureHistory0 = <<>> /\ __SwiftTLAActionFailureHistory1 = <<>>
                   ELSE Correct(__SwiftTLAActionFailureHistory0, 0, Arm(mode))
                        /\ Correct(__SwiftTLAActionFailureHistory1, 1, Arm(mode))
                /\ IF mode = 0 THEN Correct(__SwiftTLAActionFailureHistory2, 2, 0) ELSE __SwiftTLAActionFailureHistory2 = <<>>
            Finished == x' = 7 /\ y' = 6 /\ result' = 1 /\ UNCHANGED <<mode, zero>>
            Plain == x' = 7 /\ result' = 1 /\ UNCHANGED <<mode, zero, y>>
            ExpectedRelation ==
                /\ IF mode = 5 THEN /\ ENABLED (pick /\ Finished) /\ ~ENABLED (pick /\ ~Finished)
                                    /\ ENABLED (pickTree /\ Finished) /\ ~ENABLED (pickTree /\ ~Finished)
                   ELSE ~ENABLED pick /\ ~ENABLED pickTree
                /\ IF mode = 0 THEN ~ENABLED plain ELSE ENABLED (plain /\ Plain) /\ ~ENABLED (plain /\ ~Plain)
            ProbeNext == pick \/ pickTree
            ExpectedTotal == TLCGet("stats").distinct = 7
            ====
            """#
        let cfg = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANTS ExpectedHistory ExpectedRelation
            POSTCONDITION ExpectedTotal
            """
        let runner = ExecutableFieldIdentityTests()
        let baseline = try runner.runProbe(bundle: bundle, root: root, name: probe, probe: body, cfg: cfg, id: "scheduled-branch-occurrences")
        try #require(baseline.outcome == .completed, "\(baseline.output)")

        // Locate only the physical definitions this probe calls. The complete mutated
        // modules must parse, resolve and reach the named invariant in pinned TLC.
        let history = try emittedDefinition("__SwiftTLAActionFailureHistory0", in: root)
        let active = history.matches(of: #/branch \|-> ([45]), site \|-> [0-9]+, target \|-> 3, payload \|-> <<"divisionByZero">>/#)
        try #require(active.count == 2 && Set(active.map { $0.1 }) == ["4", "5"])
        let swapped = active.map { match in
            (edit(for: match.1, in: root), match.1 == "4" ? "5" : "4")
        }

        let name = try #require(rendered.actions.first { $0.sourceName == "pick" }).emittedBaseName
        let pick = try emittedDefinition(name, in: root)
        let terminals = pick.matches(of: #/\by' = ([A-Za-z_][A-Za-z0-9_]*)/#)
        try #require(terminals.count == 4)
        let terminal = try #require(terminals.last).1
        try #require(pick.contains("LET \(terminal) == 6 IN"))
        let wrongTerminal = edit(for: terminal, in: root)
        for (mutant, obligation) in [(editing(root, with: swapped), "ExpectedHistory"),
                                     (editing(root, with: [(wrongTerminal, "1")]), "ExpectedRelation")] {
            try #require(mutant != root)
            let rejected = try runner.runProbe(bundle: bundle, root: mutant, name: probe, probe: body, cfg: cfg,
                id: "scheduled-branch-occurrences-\(obligation)")
            #expect(rejected.outcome == .safetyViolation, "\(rejected.output)")
            #expect(rejected.output.contains("Invariant \(obligation) is violated"), "\(rejected.output)")
        }
    }

    private func emittedDefinition(_ name: String, in source: String) throws -> Substring {
        let definitions = source.split(separator: "\n").filter { $0.hasPrefix("\(name) == ") }
        try #require(definitions.count == 1, "Expected a unique emitted definition for \(name)")
        return try #require(definitions.first)
    }

    private func edit(for slice: Substring, in source: String) -> SourceEdit {
        .init(start: source[..<slice.startIndex].utf8.count, end: source[..<slice.endIndex].utf8.count)
    }

    private struct SourceEdit {
        let start: Int
        let end: Int
    }

    private func editing(_ source: String, with edits: [(SourceEdit, String)]) -> String {
        var bytes = Array(source.utf8)
        for (range, value) in edits.sorted(by: { $0.0.start > $1.0.start }) {
            bytes.replaceSubrange(range.start..<range.end, with: value.utf8)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
