import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

@Suite("Conjunction failure selection")
struct ConjunctionFailureSelectionTests {
    private func checkedGuard(_ fallible: Bool) throws -> CheckedTurn {
        let condition = fallible ? "value + 1 == 0" : "value == 0"
        let source = """
            @TLAModel
            struct GuardedFailure {
                private(set) var value = 0

                @Action mutating func step() throws {
                    try #when(\(condition))
                    value = Int.max + 1
                }
            }
            """
        return try CheckedTurn(source: source, declaration: "GuardedFailure")
    }

    @Test("Generated TLA+ selects guard and body failures in evaluation order", arguments: [false, true])
    func guardedFailureSelection(fallibleGuard: Bool) throws {
        let turn = try checkedGuard(fallibleGuard)
        let action = try #require(turn.checked.actions.first)
        try #require(action.body.count == 2)
        guard case .when = action.body[0], case .assign = action.body[1] else {
            Issue.record("The checked action lost the guard or its following assignment")
            return
        }
        try #require(turn.bundle.usesConfiguredInt64)
        let n = ConfiguredInt64.literal
        let first = "__SwiftIntCanAdd(value, \(n(1)))"
        let guardOK = try turn.definition(turn.safety("step"))
        #expect(guardOK.contains(first) == fallibleGuard)
        #expect(guardOK.contains("__SwiftIntCanAdd(\(n(Int.max)), \(n(1)))"))
        let failure = try turn.definition(turn.failure("step"))
        let body = "<<\"integerOverflow.addition\", <<\(n(Int.max)), \(n(1))>>>>"
        let guardFailure = "<<\"integerOverflow.addition\", <<value, \(n(1))>>>>"
        #expect(failure == (fallibleGuard ? "IF \(first) THEN \(body) ELSE \(guardFailure)" : body))
        #expect(try turn.definition("step_defined") == guardOK)
        #expect(turn.bundle.cfg.contains("INVARIANT step_defined\n"))
    }

    @Test("Pinned TLC distinguishes a failing guard, an excluded body, and a failing first write",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredGuardedFailures(fallibleGuard: Bool) throws {
        let turn = try checkedGuard(fallibleGuard)
        let n = ConfiguredInt64.literal
        let probe = "GuardedFailureProbe"
        let sites = try turn.sites("step")
        let safe = try turn.safety("step")
        let payload = try turn.failure("step")
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(turn.bundle.root.name), TLC
            TestInit == value \in {\#(n(0)), \#(n(-1)), \#(n(Int.max))}
            TestNext == FALSE /\ UNCHANGED value
            Expected ==
                /\ ~ENABLED step
                /\ IF value = \#(n(fallibleGuard ? -1 : 0))
                   THEN /\ ~\#(safe) /\ \#(sites).target = 0 /\ \#(sites).site = 0
                        /\ \#(payload) = <<"integerOverflow.addition", <<\#(n(Int.max)), \#(n(1))>>>>
                   ELSE IF \#(fallibleGuard ? "TRUE" : "FALSE") /\ value = \#(n(Int.max))
                        THEN /\ ~\#(safe) /\ \#(sites) = <<>>
                             /\ \#(payload) = <<"integerOverflow.addition", <<value, \#(n(1))>>>>
                        ELSE \#(safe)
            AllStarts == TLCGet("stats").distinct = 3
            ====
            """#
        let cfg = "INIT TestInit\nNEXT TestNext\nINVARIANT Expected\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla, name: probe,
            probe: source, cfg: cfg, id: "guarded-failures-\(fallibleGuard)")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
