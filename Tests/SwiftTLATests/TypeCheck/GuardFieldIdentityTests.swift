import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("An unconditional rejection skips its suffix but preserves the first reached failure before rejection")
    func constantGuardOrder() throws {
        let fixture = FieldIdentityGuardFixture.self
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", fixture.model), ("Client.swift", fixture.client)])
        try #require(result.status == 0, "\(result.output)")
        #expect(result.output.contains("one commit, one disabled guard, one reached overflow before rejection"))

        let model = try CompiledModel(source: fixture.model, declarationNamed: fixture.name)
        let expanded = try expandedModel(fixture.model)
        let blocked = try #require(model.program.behavior.actions.first { $0.declaration.name == "blocked" })
        let overflow = try #require(model.program.behavior.actions.first { $0.declaration.name == "overflowFirst" })
        let blockedStep = try stepUses(named: "_step\(blocked.id.ordinal)", in: expanded, modelName: fixture.name)
        let overflowStep = try stepUses(named: "_step\(overflow.id.ordinal)", in: expanded, modelName: fixture.name)
        #expect(blockedStep.calls["_nativeFieldQuotient"] == nil)
        #expect(overflowStep.calls["_nativeFieldAdd"]?.count == 1)
        #expect(blockedStep.calls["_nativePublishField"] == nil)
        #expect(overflowStep.calls["_nativePublishField"] == nil)
    }

    @Test("Pinned TLC sees no edge or failure beyond a rejecting guard, and the actual overflow before it",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredRejectingGuards() throws {
        let fixture = FieldIdentityGuardFixture.self
        let model = try CompiledModel(source: fixture.model, declarationNamed: fixture.name)
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        let formal = try model.program.renderModule()
        let blocked = try action("blocked", in: rendered)
        let overflow = try action("overflowFirst", in: rendered)
        let commit = try action("commit", in: rendered)
        let blockedFailure = formal.actionFailureOperators[blocked.emittedBaseName] ?? "FALSE"
        let sites = try #require(formal.orderedActionFailures[overflow.emittedBaseName])
        try #require(sites.count == 1)
        let first = try #require(sites.first)
        let operands = try #require(first.operands)
        try #require(first.operation == "addition")
        let prefix = first.predicate.replacingOccurrences(of: "OverflowFailure", with: "OverflowBefore")
        try #require(prefix != first.predicate)

        func n(_ value: Int) -> String { bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

        let name = "FieldIdentityRejectingGuardProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), TLC
            ExpectedSnapshot ==
                /\ maximum = \#(n(Int.max))
                /\ \/ value = \#(n(0)) /\ prefix = \#(n(0))
                   \/ value = \#(n(1)) /\ prefix = \#(n(31))
                /\ (ENABLED \#(commit.emittedInvocationName)) = (value = \#(n(0)))
            ExpectedFailure ==
                /\ ~(ENABLED \#(blocked.emittedInvocationName))
                /\ ~\#(blockedFailure)
                /\ ~(ENABLED \#(overflow.emittedInvocationName))
                /\ \#(first.predicate) = (value = \#(n(0)))
                /\ (value = \#(n(0)) =>
                    /\ \#(operands) = <<\#(n(Int.max)), \#(n(1))>>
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
        import SwiftTLAMacros

        @TLAModel
        struct FieldIdentityGuardOrder {
            var value: Int = 0
            var prefix: Int = 0
            var maximum: Int = 9_223_372_036_854_775_807

            @Action("blocked") mutating func blocked() throws {
                try require(value == 0)
                prefix = 19
                try require(false)
                value = 1 / (value - value)
            }

            @Action("overflowFirst") mutating func overflowFirst() throws {
                try require(value == 0)
                prefix = 23
                value = maximum + 1
                try require(false)
                value = 99
            }

            @Action("commit") mutating func commit() throws {
                try require(value == 0)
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
                let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])

                var context = CheckingContext(registers: try machine.initialCheckingRegisters())
                context.startRecordingOrderedIntAssignmentFailures()
                var successors: [Model.Action: [Model.Machine.Snapshot]] = [:]
                var failures: [Model.Action: [NativeMachineEvaluationError]] = [:]
                let found = try machine.visitValidationOutcomes(checking: &context) { label, next in
                    successors[label, default: []].append(next.snapshot)
                    return true
                } onEvaluationFailure: { label, reason in
                    failures[label, default: []].append(reason)
                    return true
                }
                precondition(found && Set(successors.keys) == [.commit])
                precondition(failures == [.overflowFirst: [overflow]])
                let events = context.orderedIntAssignmentFailures ?? []
                precondition(events.count == 1)
                precondition(events[0].assignmentOrdinal == 2 && events[0].preceding == [23] && events[0].reason == overflow)
                precondition(machine.snapshot == before)

                var trial = machine
                do {
                    try trial.send(.blocked)
                    preconditionFailure("The false guard allowed its suffix")
                } catch GeneratedMachineError.noMatchingSuccessor {}
                precondition(trial.snapshot == before)
                do {
                    try trial.send(.overflowFirst)
                    preconditionFailure("The false guard hid an earlier overflow")
                } catch let reason as NativeMachineEvaluationError {
                    precondition(reason == overflow)
                }
                precondition(trial.snapshot == before)
                try trial.send(.commit)
                precondition(trial.state == .init(value: 1, prefix: 31, maximum: Int.max))
                precondition(successors[.commit] == [trial.snapshot])
                print("one commit, one disabled guard, one reached overflow before rejection")
            }
        }
        """#
}
