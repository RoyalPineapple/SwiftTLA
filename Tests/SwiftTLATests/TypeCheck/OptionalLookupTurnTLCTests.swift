import SwiftTLA
import SwiftTLAExport
import Testing
import UpstreamParity

extension PrimitiveChoiceProcessBindingTests {
    @Test("The checked lookup reports a missing key after the first write")
    func checkedOptionalLookup() throws {
        let turn = try CheckedTurn(machine: OptionalLookupTurn.Machine.self, in: "OptionalLookupTurnFixtures.swift")
        #expect(try turn.safety("choose") != "TRUE")
        #expect(try turn.before("choose") != turn.failure("choose"))
        #expect(turn.bundle.tla.contains("<<\"missingKey\", <<key>>>>"))
        #expect(turn.bundle.cfg.contains("CONSTANT None = None"))
    }

    @Test("Configured TLC checks each labeled optional continuation and a reached lookup with no successor",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredOptionalLookup() throws {
        let turn = try CheckedTurn(machine: OptionalLookupTurn.Machine.self, in: "OptionalLookupTurnFixtures.swift")
        let bundle = turn.bundle
        try #require(!bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiled optional-turn module and its imports")
            return
        }
        let safe = try turn.safety("choose")
        let report = try turn.failure("choose")
        let evaluationOK = try #require(turn.exported.checks.invariants.first { $0.text == "choose_defined" }).text
        let constants = bundle.cfg.split(separator: "\n").filter { $0.hasPrefix("CONSTANT ") }.joined(separator: "\n")

        typealias Frame = (position: String, choices: Int, total: Int)
        let keyOne: [Frame] = [
            ("choose", 0, 0), ("takeLeft", 0, 4), ("choose", 1, 5), ("takeRight", 1, 5),
            ("choose", 2, 7), ("finish", 2, 7), ("finished", 2, 7)
        ]
        let keyTwo: [Frame] = [
            ("choose", 0, 0), ("takeRight", 0, 4), ("choose", 1, 6), ("takeRight", 1, 6),
            ("choose", 2, 8), ("finish", 2, 8), ("finished", 2, 8)
        ]
        func predicate(_ frame: Frame, key: Int, prime: String = "") -> String {
            let left: String
            switch (frame.position, frame.choices) {
            case ("choose", 0), ("finish", _), ("finished", _): left = "None"
            case ("takeLeft", _): left = "TRUE"
            case ("choose", 1) where key == 1: left = "TRUE"
            default: left = "FALSE"
            }
            return "(key\(prime) = \(key) /\\ position\(prime) = \(String(reflecting: frame.position)) "
                + "/\\ choices\(prime) = \(frame.choices) /\\ total\(prime) = \(frame.total) /\\ left\(prime) = \(left))"
        }
        let traces = [(1, keyOne), (2, keyTwo)]
        let failedStart = predicate(("choose", 0, 0), key: 3)
        let starts = traces.map { predicate($0.1[0], key: $0.0) } + [failedStart]
        let states = traces.flatMap { key, frames in frames.map { predicate($0, key: key) } } + [failedStart]
        var outcomesByLabel: [String: [(String, String)]] = [:]
        for (key, frames) in traces {
            for (index, frame) in frames.enumerated() {
                let next = index == frames.count - 1 ? frame : frames[index + 1]
                let label = frame.position == "finished" ? "Terminating" : frame.position
                outcomesByLabel[label, default: []].append((predicate(frame, key: key), predicate(next, key: key, prime: "'")))
            }
        }
        var allowed: [String] = []
        var obligations: [String] = []
        for (label, edges) in outcomesByLabel.sorted(by: { $0.key < $1.key }) {
            let invocation = try turn.action(label)
            let allowedByLabel = edges.map { "(\($0) /\\ \($1))" }
            allowed += allowedByLabel
            obligations.append("~ENABLED (\(invocation) /\\ ~(\(allowedByLabel.joined(separator: " \\/ "))))")
            obligations += edges.map { "(\($0) => ENABLED (Next /\\ \(invocation) /\\ \($1)))" }
        }
        let expected = obligations.map { "    /\\ " + $0 }.joined(separator: "\n")
        let disjunction = #" \/ "#
        let module = "OptionalLookupTurnProbe"
        let probe = #"""
            ---- MODULE \#(module) ----
            EXTENDS \#(bundle.root.name), TLC
            ExpectedEdges == UNCHANGED flags /\ (\#(allowed.joined(separator: disjunction)))
            AuthoredOutcomes ==
                /\ flags = [i \in {1, 2} |-> i = 1]
                /\ (\#(states.joined(separator: disjunction)))
                /\ (Init <=> (\#(starts.joined(separator: disjunction))))
                /\ (~\#(safe) <=> \#(failedStart))
                /\ (\#(failedStart) => \#(report) = <<"missingKey", <<3>>>>)
                /\ (\#(evaluationOK) <=> ~\#(failedStart))
                /\ ~ENABLED (Next /\ ~ExpectedEdges)
            \#(expected)
            ExpectedPopulation == TLCGet("stats").distinct = \#(states.count)
            ReachedFailure == Init /\ \#(failedStart)
            ====
            """#
        let modules = bundle.files.map { ($0.name, $0.tla) } + [(module, probe)]
        let dependencies = imports + [.init(importingModule: module, importedModule: bundle.root.name, structuralPath: [])]
        let graph = try pinnedTLCRun(modules: modules, root: module, cfg: """
            INIT Init
            NEXT Next
            \(constants)
            CHECK_DEADLOCK FALSE
            INVARIANT AuthoredOutcomes
            POSTCONDITION ExpectedPopulation
            """, id: "optional-lookup-continuations", dependencies: dependencies)
        try #require(graph.outcome == .completed, "\(graph.output)")
        print("Semantic probe · optional-lookup-continuations · TLC=15 states with all labeled edges and no failing successor")

        let reached = try pinnedTLCRun(modules: modules, root: module, cfg: """
            INIT ReachedFailure
            NEXT Next
            \(constants)
            CHECK_DEADLOCK FALSE
            INVARIANT \(evaluationOK)
            """, id: "optional-lookup-failure", dependencies: dependencies)
        try #require(reached.outcome == .safetyViolation, "\(reached.output)")
        try #require(reached.output.contains("Invariant \(evaluationOK) is violated"), "\(reached.output)")
        print("Semantic probe · optional-lookup-failure · TLC=generated evaluation invariant rejects the reached lookup")
    }
}
