import SwiftTLA
import SwiftTLACompiler
import Testing
import UpstreamParity

@Suite("Checked summation semantics")
struct CheckedSummationSemanticsTests {
    private let file = "CheckedSummationSemanticsFixtures.swift"

    @Test("The TLA export reports an overflowing sum with every operand, including duplicates")
    func overflowingSumHasMatchedFailure() throws {
        let turn = try CheckedTurn(machine: CheckedSummationOverflowModel.Machine.self, in: file)
        try #require(turn.bundle.usesConfiguredInt64)
        let safe = try turn.definition(turn.safety("calculate"))
        let report = try turn.definition(turn.failure("calculate"))
        #expect(safe.contains("SwiftMapSum(values,"))
        #expect(safe.contains("DOMAIN values"))
        #expect(report.contains("integerOverflow.summation"))
        #expect(report.contains("__SwiftIntSumOperands(values,"))
        #expect(turn.bundle.tla.contains("__SwiftIntCanAdd(n, d[k])"))
        #expect(turn.bundle.tla.contains(ConfiguredInt64.literal(Int.max)))
    }

    @Test("A missing function value fails before summation in the TLA export")
    func missingFunctionValueHasMatchedFailure() throws {
        let turn = try CheckedTurn(machine: CheckedSummationMissingFunctionValueModel.Machine.self, in: file)
        let safe = try turn.definition(turn.safety("calculate"))
        #expect(safe == "{0, 1} \\subseteq DOMAIN values")
        #expect(try turn.definition(turn.failure("calculate")) == "<<\"functionArgumentOutsideDomain\", <<>>>>")
        let guardName = try turn.safety("calculate")
        #expect(try turn.definition("sum").hasPrefix("IF \(guardName) THEN"))
    }

    @Test("TLC preserves sorted duplicates, cancels opposite signs, and stops on a missing key",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredSum() throws {
        let turn = try CheckedTurn(machine: CheckedSummationOverflowModel.Machine.self, in: file)
        let probe = "MapSumProbe"
        let n = ConfiguredInt64.literal
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(turn.bundle.root.name), TLC
            TestInit == total = \#(n(0)) /\ values \in {
                (\#(n(0)) :> \#(n(Int.max))) @@ (\#(n(1)) :> \#(n(1))) @@ (\#(n(2)) :> \#(n(1))),
                (\#(n(0)) :> \#(n(Int.max))) @@ (\#(n(1)) :> \#(n(1))) @@ (\#(n(2)) :> \#(n(-1))),
                (\#(n(0)) :> \#(n(Int.max))) @@ (\#(n(1)) :> \#(n(1)))}
            TestNext == FALSE /\ UNCHANGED <<values, total>>
            Expected ==
                IF \#(n(2)) \notin DOMAIN values
                THEN /\ ~\#(try turn.safety("calculate")) /\ ~ENABLED sum
                     /\ \#(try turn.failure("calculate")) = <<"functionArgumentOutsideDomain", <<>>>>
                ELSE IF values[\#(n(2))] = \#(n(1))
                     THEN /\ ~\#(try turn.safety("calculate")) /\ ~ENABLED sum
                          /\ \#(try turn.failure("calculate")) = <<"integerOverflow.summation", <<\#(n(1)), \#(n(1)), \#(n(Int.max))>>>>
                     ELSE /\ \#(try turn.safety("calculate"))
                          /\ ENABLED (sum /\ total' = \#(n(Int.max)))
                          /\ ~ENABLED (sum /\ total' /= \#(n(Int.max)))
            AllStarts == TLCGet("stats").distinct = 3
            ====
            """#
        let cfg = "INIT TestInit\nNEXT TestNext\nINVARIANT Expected\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: probe, probe: body, cfg: cfg, id: "checked-map-sum")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
