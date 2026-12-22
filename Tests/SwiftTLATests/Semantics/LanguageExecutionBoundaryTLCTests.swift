import SwiftTLA
import SwiftTLAExport
import Testing
import UpstreamParity

struct LanguageExecutionBoundaryTLCTests {
    @Test("Pinned TLC sees reversed and singleton ranges, successful reads, and reached versus masked missing keys",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRangesAndKeys() throws {
        let turn = try CheckedTurn(machine: LanguageExecutionBoundaryModel.Machine.self, in: "LanguageExecutionBoundaryFixtures.swift")
        let bundle = turn.bundle
        try #require(!bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiler's root and linked dependencies for the boundary fixture")
            return
        }

        let pick = try turn.action("pick")
        let read = try turn.action("read")
        let guarded = try turn.action("guardedRead")
        let pickSafe = try turn.safety("pick")
        let readSafe = try turn.safety("read")
        let guardedSafe = try turn.safety("guardedRead")
        let failure = try turn.failure("read")
        let before = try turn.before("read")
        let evaluationOK = try #require(turn.exported.checks.invariants.first { $0.text == read + "_defined" }).text

        let wrapper = "LanguageExecutionBoundaryProbe"
        let probe = #"""
            ---- MODULE \#(wrapper) ----
            EXTENDS \#(bundle.root.name), TLC

            SameFrame == UNCHANGED <<limit, key, table>>
            ExpectedPick == limit = 1 /\ value' = 1 /\ SameFrame
            ExpectedRead == key = 1 /\ value' = 8 /\ SameFrame
            ExpectedState ==
                /\ limit \in {0, 1}
                /\ key \in {1, 2}
                /\ table = [i \in {1} |-> 8]
                /\ (value = 0 \/ (limit = 1 /\ value = 1) \/ (key = 1 /\ value = 8))
                /\ (Init <=> value = 0)
            ExpectedOutcomes ==
                /\ ExpectedState
                /\ (\#(pickSafe) <=> limit = 1)
                /\ (\#(readSafe) <=> key = 1)
                /\ (key = 2 => /\ \#(failure) = <<"missingKey", <<2>>>>
                               /\ \#(before) = <<99>>)
                /\ \#(guardedSafe)
                /\ (\#(evaluationOK) <=> key = 1)
                /\ ~ENABLED (Next /\ ~(ExpectedPick \/ ExpectedRead))
                /\ ~ENABLED (\#(pick) /\ ~ExpectedPick)
                /\ ~ENABLED (\#(read) /\ ~ExpectedRead)
                /\ ~ENABLED (\#(guarded) /\ ~ExpectedRead)
                /\ (limit = 1 => ENABLED (Next /\ \#(pick) /\ ExpectedPick))
                /\ (key = 1 => ENABLED (Next /\ \#(read) /\ ExpectedRead))
                /\ (key = 1 => ENABLED (Next /\ \#(guarded) /\ ExpectedRead))
            ExpectedPopulation == TLCGet("stats").distinct = 8

            ReachedMissingKey == Init /\ limit = 1 /\ key = 2
            FailingRead == \#(read)
            ====
            """#
        let modules = bundle.files.map { ($0.name, $0.tla) } + [(wrapper, probe)]
        let dependencies = imports + [.init(importingModule: wrapper, importedModule: bundle.root.name, structuralPath: [])]

        // Inspect the entire emitted Next relation even where the evaluation invariant
        // is false. The probe checks the actual domain predicates there and forbids a
        // successor with the earlier value = 99.
        let graph = try pinnedTLCRun(modules: modules, root: wrapper, cfg: """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedOutcomes
            POSTCONDITION ExpectedPopulation
            """, id: "language-execution-boundary-graph", dependencies: dependencies)
        try #require(graph.outcome == .completed, "\(graph.output)")
        print("Semantic probe · language-execution-boundary-graph · TLC=eight states with exact range and key-read outcomes")

        let reached = try pinnedTLCRun(modules: modules, root: wrapper, cfg: """
            INIT ReachedMissingKey
            NEXT FailingRead
            CHECK_DEADLOCK FALSE
            INVARIANT \(evaluationOK)
            """, id: "language-execution-boundary-missing-key", dependencies: dependencies)
        try #require(reached.outcome == .safetyViolation, "\(reached.output)")
        try #require(reached.output.contains("Invariant \(evaluationOK) is violated"), "\(reached.output)")
        print("Semantic probe · language-execution-boundary-missing-key · TLC=generated evaluation invariant rejects the reached missing key")
    }
}
