import Foundation
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct OrderedWriteOutcomeTests {
    private func checkedWrites(first: Int) throws -> CheckedTurn {
        let source = """
            @TLAModel
            struct OrderedWriteOutcomes {
                private(set) var x = 0
                private(set) var y = 0
                private(set) var delta: Int = #anyOf(Set([1, \(Int.max)]))

                @Action mutating func advance() {
                    if x < 1 {
                        x = \(first)
                        x = 1
                        y = x
                        x = y + delta
                    } else {
                        y = 8
                    }
                }
            }
            """
        return try CheckedTurn(source: source, declaration: "OrderedWriteOutcomes")
    }

    @Test("The fourth write reads the third, even when the first two assigned equal values", arguments: [1, 7])
    func orderedBindings(first: Int) throws {
        let turn = try checkedWrites(first: first)
        try #require(turn.bundle.usesConfiguredInt64)
        let pick = try turn.action("advance")
        let relation = try turn.definition(pick)
        let names = relation.matches(of: #/LET (__write[0-9]*) ==/#).prefix(4).map { String($0.1) }
        try #require(Set(names).count == 4)
        #expect(relation.contains("LET \(names[2]) == \(names[1]) IN"))
        #expect(relation.contains("LET \(names[3]) == __SwiftIntAdd(\(names[2]), delta) IN"))
        #expect(relation.contains("x' = \(names[3])"))
        #expect(relation.contains("y' = \(names[2])"))
    }

    @Test("Pinned TLC observes the selected final writes and fourth-site overflow in the same emitted action",
          .enabled(if: pinnedTLCIsInstalled), arguments: [1, 7])
    func configuredOrderedWrites(first: Int) throws {
        let turn = try checkedWrites(first: first)
        let pick = try turn.action("advance")
        let safe = try turn.safety("advance")
        let sites = try turn.sites("advance")
        let payload = try turn.failure("advance")
        let values = try turn.before("advance")
        let n = ConfiguredInt64.literal
        let probe = "OrderedWriteOutcomeProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(turn.bundle.root.name), TLC
            TestNext == FALSE /\ UNCHANGED <<x, y, delta>>
            CorrectDestination == x' = \#(n(2)) /\ y' = \#(n(1)) /\ UNCHANGED delta
            ExpectedRelation ==
                IF delta = \#(n(1)) THEN /\ ENABLED (\#(pick) /\ CorrectDestination)
                                       /\ ~ENABLED (\#(pick) /\ ~CorrectDestination)
                ELSE ~ENABLED \#(pick)
            ExpectedFailure(row) ==
                /\ row.branch = <<0>> /\ row.site = 3 /\ row.target = 0
                /\ \#(payload) = <<"integerOverflow.addition", <<\#(n(1)), \#(n(Int.max))>>>>
                /\ row.before = <<[binding |-> 0, target |-> 0], [binding |-> 1, target |-> 0], [binding |-> 2, target |-> 1]>>
                /\ \#(values) = <<\#(n(first)), \#(n(1)), \#(n(1))>>
            ExpectedHistory ==
                IF delta = \#(n(1)) THEN \#(safe)
                ELSE ~\#(safe) /\ ExpectedFailure(\#(sites))
            AllStarts == TLCGet("stats").distinct = 2
            ====
            """#
        let cfg = "INIT Init\nNEXT TestNext\nINVARIANTS ExpectedRelation ExpectedHistory\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: probe, probe: body, cfg: cfg, id: "ordered-write-outcomes-\(first)")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
