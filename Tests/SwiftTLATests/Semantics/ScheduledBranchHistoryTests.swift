import Foundation
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

@Suite struct ScheduledBranchHistoryTests {
    private typealias Model = ScheduledBranchHistoryMatrix
    private let fixture = "ScheduledBranchHistoryFixtures.swift"

    @Test("The compact step and the tree visitor commit the same successors where no division fails")
    func observedBranchOccurrences() throws {
        let compiled = try compiledFixture(Model.self, in: fixture)
        let routes = compiled.executionReport.actions
        #expect(routes.first { $0.name == "pick" }?.path == .straightLine(commitsInPlace: true))
        #expect(routes.first { $0.name == "pickTree" }?.path == .tree(.choiceNotFirst))
        #expect(routes.first { $0.name == "plain" }?.path == .straightLine(commitsInPlace: true))
        let starts = try Model.Machine.initialMachines()
        #expect(starts.map(\.state.mode).sorted() == Array(0...5))
        // A step whose division fails traps in the author's method, so only the steps that succeed are sent.
        for entry in starts {
            let mode = entry.state.mode
            let succeeding: [Model.Action] = mode == 0 ? [] : mode == 5 ? [.pick, .pickTree, .plain] : [.plain]
            for label in succeeding {
                var sent = entry
                try sent.send(label)
                #expect(sent.state == .init(mode: mode, x: 7, y: label == .plain ? 0 : 6, result: 1, zero: 0))
                #expect(try entry.successors(for: label).map(\.snapshot) == [sent.snapshot])
            }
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
