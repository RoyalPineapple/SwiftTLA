import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("The checked guard stops before division, and a guard after a write is a compile error")
    func checkedGuardOrder() throws {
        let turn = try CheckedTurn(source: FieldIdentityGuardFixture.model, declaration: FieldIdentityGuardFixture.name)
        #expect(try turn.safety("blocked") == "TRUE")
        let late = FieldIdentityGuardFixture.model.replacingOccurrences(of: "try #when(false)\n                prefix = 19",
            with: "prefix = 19\n                try #when(false)")
        try #require(late != FieldIdentityGuardFixture.model)
        #expect(gateRefusals(source: late).contains { $0.hasPrefix("`try #when` comes before the first assignment") })
    }

    @Test("An unconditional rejection skips its suffix")
    func constantGuardOrder() throws {
        let fixture = FieldIdentityGuardFixture.self
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", fixture.model), ("Client.swift", fixture.client)])
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.contains("one commit, one disabled guard"), "\(result.output)")
    }

    @Test("Pinned TLC sees no edge or failure beyond a rejecting guard",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRejectingGuards() throws {
        let fixture = FieldIdentityGuardFixture.self
        let turn = try CheckedTurn(source: fixture.model, declaration: fixture.name)
        let bundle = turn.bundle
        let blocked = try turn.action("blocked")
        let commit = try turn.action("commit")
        let blockedSafe = try turn.safety("blocked")

        func n(_ value: Int) -> String { bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

        let name = "FieldIdentityRejectingGuardProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            ExpectedSnapshot ==
                /\ maximum = \#(n(Int.max))
                /\ \/ value = \#(n(0)) /\ prefix = \#(n(0))
                   \/ value = \#(n(1)) /\ prefix = \#(n(31))
                /\ (ENABLED \#(commit)) = (value = \#(n(0)))
            ExpectedFailure ==
                /\ ~(ENABLED \#(blocked))
                /\ \#(blockedSafe)
            ExpectedTotal == TLCGet("stats").distinct = 2
            ====
            """#
        let cfg = """
            INIT Init
            NEXT Next
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedSnapshot
            INVARIANT ExpectedFailure
            POSTCONDITION ExpectedTotal
            """
        let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: cfg,
                                  id: "field-identity-constant-guard")
        try #require(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · field-identity-constant-guard · TLC=one commit, one disabled guard")
    }
}

private enum FieldIdentityGuardFixture {
    static let name = "FieldIdentityGuardOrder"
    static let model = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct FieldIdentityGuardOrder {
            private(set) var value: Int = 0
            private(set) var prefix: Int = 0
            private(set) var maximum: Int = 9_223_372_036_854_775_807

            @Action mutating func blocked() throws {
                try #when(value == 0)
                try #when(false)
                prefix = 19
                value = 1 / (value - value)
            }

            @Action mutating func commit() throws {
                try #when(value == 0)
                prefix = 31
                value = 1
            }
        }
        """#

    static let client = #"""
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                typealias Model = FieldIdentityGuardOrder
                let machine = try Model.Machine.makeMachine()
                let before = machine.snapshot
                precondition(machine.state == .init(value: 0, prefix: 0, maximum: Int.max))
                let successors = try machine.successors(for: .commit).map(\.snapshot)

                var trial = machine
                do {
                    try trial.step(.blocked)
                    preconditionFailure("The false guard allowed its suffix")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                precondition(trial.snapshot == before)
                try trial.step(.commit)
                precondition(trial.state == .init(value: 1, prefix: 31, maximum: Int.max))
                precondition(successors == [trial.snapshot])
                print("one commit, one disabled guard")
            }
        }
        """#
}
