import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct SwiftHelperArgumentTests {
    @Test("A skipped helper call remains unevaluated")
    func evaluatesOnlyReachedCalls() throws {
        for action: SwiftHelperArgumentsModel.Action in [.success, .skipped] {
            var machine = try SwiftHelperArgumentsModel.Machine.makeMachine()
            try machine.send(action)
            #expect(machine.state.result == 7)
        }
    }

    @Test("The rendered helper call guards eager arguments before entering its body")
    func renderedArgumentOrder() throws {
        let turn = try CheckedTurn(machine: SwiftHelperArgumentsModel.Machine.self, in: "SwiftHelperArgumentFixtures.swift")
        let report = try turn.definition(turn.failure("competingFailures"))
        #expect(report.contains("integerOverflow.addition"))
        #expect(report.contains("divisionByZero"))
        #expect(try turn.definition(turn.safety("competingFailures")).hasPrefix("__SwiftIntCanAdd(largest,"))
        #expect(try turn.definition("competingFailures").contains("second("))
    }

    @Test("Pinned TLC observes the leftmost failing argument even when the helper ignores it", .enabled(if: pinnedTLCIsInstalled))
    func firstArgumentFailsBeforeTheSecond() throws {
        let turn = try CheckedTurn(machine: SwiftHelperArgumentsModel.Machine.self, in: "SwiftHelperArgumentFixtures.swift")
        let name = "ArgumentOrderProbe"
        let one = ConfiguredInt64.literal(1)
        let module = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(turn.bundle.root.name)
            Stop == FALSE /\ UNCHANGED vars
            Ordered ==
                /\ ~ENABLED competingFailures
                /\ \#(try turn.failure("competingFailures")) = <<"integerOverflow.addition", <<largest, \#(one)>>>>
                /\ ENABLED skipped
                /\ ENABLED success
            ====
            """#
        let cfg = "INIT Init\nNEXT Stop\nINVARIANT Ordered\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: name, probe: module, cfg: cfg, id: "argument-failure-order")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
