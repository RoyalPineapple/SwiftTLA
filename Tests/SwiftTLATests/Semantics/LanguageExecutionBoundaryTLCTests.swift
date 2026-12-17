import SwiftTLA
import SwiftTLACompiler
import Testing
import UpstreamParity

struct LanguageExecutionBoundaryTLCTests {
    @Test("Pinned TLC sees empty and singleton ranges, successful reads, and reached versus masked missing keys",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRangesAndKeys() throws {
        let model = try compiledFixture(LanguageExecutionBoundaryModel.self, in: "LanguageExecutionBoundaryFixtures.swift")
        let rendered = try model.render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        try #require(!bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiler's root and linked dependencies for the boundary fixture")
            return
        }

        let pick = try action("pick", in: rendered)
        let read = try action("read", in: rendered)
        let guarded = try action("guardedRead", in: rendered)
        let module = try model.program.renderModule()
        let pickFailure = module.actionFailureOperators[pick.emittedBaseName] ?? "FALSE"
        let readFailure = try #require(module.actionFailureOperators[read.emittedBaseName])
        let guardedFailure = module.actionFailureOperators[guarded.emittedBaseName] ?? "FALSE"
        let readIndex = try #require(model.program.behavior.actions.first { $0.declaration.name == "read" }).id.ordinal
        let domainFailure = "__SwiftTLAFunctionArgumentOutsideDomainFailure\(readIndex)"
        try #require(module.evaluationFailureDeclarations.contains { $0.hasPrefix(domainFailure + " == ") })
        let evaluationOK = try #require(rendered.intrinsicInvariantNames.first { $0.hasPrefix("__SwiftTLAEvaluationOK") })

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
                /\ ~(\#(pickFailure))
                /\ (\#(domainFailure) <=> key = 2)
                /\ (\#(readFailure) <=> key = 2)
                /\ ~(\#(guardedFailure))
                /\ (\#(evaluationOK) <=> key = 1)
                /\ ~ENABLED (Next /\ ~(ExpectedPick \/ ExpectedRead))
                /\ ~ENABLED (\#(pick.emittedInvocationName) /\ ~ExpectedPick)
                /\ ~ENABLED (\#(read.emittedInvocationName) /\ ~ExpectedRead)
                /\ ~ENABLED (\#(guarded.emittedInvocationName) /\ ~ExpectedRead)
                /\ (limit = 1 => ENABLED (Next /\ \#(pick.emittedInvocationName) /\ ExpectedPick))
                /\ (key = 1 => ENABLED (Next /\ \#(read.emittedInvocationName) /\ ExpectedRead))
                /\ (key = 1 => ENABLED (Next /\ \#(guarded.emittedInvocationName) /\ ExpectedRead))
            ExpectedPopulation == TLCGet("stats").distinct = 8

            ReachedMissingKey == Init /\ limit = 1 /\ key = 2
            FailingRead == \#(read.emittedInvocationName)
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

    private func action(_ name: String, in rendered: RenderedSpecification) throws -> RenderedAction {
        try #require(rendered.actions.first { $0.sourceName == name && $0.arguments.isEmpty })
    }
}
