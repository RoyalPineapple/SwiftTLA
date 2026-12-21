import Foundation
import SwiftTLA
import SwiftTLACheckedModel
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("The checked guard stops before division and retains an earlier overflow")
    func checkedGuardOrder() throws {
        let turn = try CheckedTurn(source: FieldIdentityGuardFixture.model, declaration: FieldIdentityGuardFixture.name)
        #expect(try turn.safety("blocked") == "TRUE")
        #expect(try turn.arithmetic("overflowFirst") == [.intAdd])
        #expect(try turn.safety("overflowFirst") != "TRUE")
        #expect(try turn.before("overflowFirst") != turn.failure("overflowFirst"))
    }

    @Test("An unconditional rejection skips its suffix")
    func constantGuardOrder() throws {
        let fixture = FieldIdentityGuardFixture.self
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", fixture.model), ("Client.swift", fixture.client)])
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.contains("one commit, one disabled guard"), "\(result.output)")
    }

    @Test("Pinned TLC sees no edge or failure beyond a rejecting guard, and the actual overflow before it",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRejectingGuards() throws {
        let fixture = FieldIdentityGuardFixture.self
        let turn = try CheckedTurn(source: fixture.model, declaration: fixture.name)
        let bundle = turn.bundle
        let blocked = try turn.action("blocked")
        let overflow = try turn.action("overflowFirst")
        let commit = try turn.action("commit")
        let blockedSafe = try turn.safety("blocked")
        let safe = try turn.safety("overflowFirst")
        try #require(try turn.arithmetic("overflowFirst") == [.intAdd])
        let first = try turn.failure("overflowFirst")
        let prefix = try turn.before("overflowFirst")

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
                /\ ~(ENABLED \#(overflow))
                /\ (~\#(safe)) = (value = \#(n(0)))
                /\ (value = \#(n(0)) =>
                    /\ \#(first) = <<"integerOverflow.addition", <<\#(n(Int.max)), \#(n(1))>>>>
                    /\ \#(prefix) = <<\#(n(23))>>)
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
        print("Semantic probe · field-identity-constant-guard · TLC=one commit, one disabled guard, one reached overflow before rejection")
    }
}

private enum FieldIdentityGuardFixture {
    static let name = "FieldIdentityGuardOrder"
    static let model = #"""
        import SwiftTLA
import SwiftTLACheckedModel
        import SwiftTLAMacros

        @TLAModel
        struct FieldIdentityGuardOrder {
            private(set) var value: Int = 0
            private(set) var prefix: Int = 0
            private(set) var maximum: Int = 9_223_372_036_854_775_807

            @Action mutating func blocked() throws {
                try #when(value == 0)
                prefix = 19
                try #when(false)
                value = 1 / (value - value)
            }

            @Action mutating func overflowFirst() throws {
                try #when(value == 0)
                prefix = 23
                value = maximum + 1
                try #when(false)
                value = 99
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
import SwiftTLACheckedModel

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
