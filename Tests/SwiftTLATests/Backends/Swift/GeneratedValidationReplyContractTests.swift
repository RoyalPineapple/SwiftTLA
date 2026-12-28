import Foundation
import SwiftSyntax
import Testing
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct GeneratedValidationReplyContractTests {
    @Test("Swift consumes stored choices before init assigns fields declared earlier")
    func storedChoiceThenBodyChoice() throws {
        typealias Machine = StoredThenWritten.Machine
        let starts = try Machine.initialMachines()
        #expect(starts.map { [$0.state.chosen, $0.state.offset, $0.state.quotient] } ==
            [[1, 4, 4], [2, 4, 2], [1, 6, 6], [2, 6, 3]])
        for start in starts {
            let selected = try Machine.makeMachine(start.state)
            let states = try selected.successors(for: .tick)
            let next = try #require(states.first)
            #expect(next.state.offset == start.state.offset)
            #expect(next.state.quotient == start.state.quotient + 1)
        }
    }

    @Test("The one typed walk carries the action, its reply, requests and occurrence information")
    func oneOutcomeWalk() throws {
        for (model, reply) in [("ReductionConfiguredLeaf", true), ("ReductionScalar", false)] {
            let machine = try declarations(of: model)
            let entry = try #require(machine["visitOutcomes"])
            #expect(entry.signature.parameterClause.parameters.map(\.firstName.text) == ["for", "_"])
            let walk = Inventory(in: entry)
            #expect(walk.calls["_visitOutcomes"]?.count == 1)
            #expect(walk.calls["Self._visitActionCandidates"]?.count == 1)
            #expect(walk.calls["MachineActionEvaluationFailure"]?.count == 1)
            let visits = try #require(walk.calls["visit"])
            try #require(visits.count == 2)
            #expect(visits[0].arguments.first?.expression.trimmedDescription == ".attempt(action)")
            let step = try #require(Inventory(in: visits[1]).calls[".init"]?.first)
            #expect(step.arguments.map { $0.label?.text } == ["action", "successor", "outputs", "reply", "branch"])
            let values = step.arguments.map { $0.expression.trimmedDescription }
            #expect(values == ["action", "next", "[]", "reply", "branch"])
            let runner = try #require(machine["_visitSuccessors0"])
            let body = Inventory(in: runner)
            #expect(body.calls["SwiftTLA._forEachAuthoredSuccessor"]?.count == 1)
            let yields = try #require(body.calls["visit"])
            try #require(yields.count == 1)
            let result = yields[0]
            #expect(result.arguments.map { $0.expression.trimmedDescription } ==
                    ["candidate", reply ? "_reply" : "nil"])
            #expect((body.calls["SwiftTLA._linkedResult"]?.count ?? 0) == (reply ? 1 : 0))
            #expect(body.calls["SwiftTLA._nativeCandidateSet"] == nil)
            #expect(body.calls["emitted.insertReportingDuplicate"] == nil)
        }
    }

    @Test("Returning and plain actions publish their own payload at the committed snapshot")
    func replyAndEffects() throws {
        let leaf = try ReductionConfiguredLeaf.Machine.makeMachine(configuration: .init(amount: 3, permitsAdvance: true))
        var responses: [MachineStep<ReductionConfiguredLeaf.Machine>] = []
        try leaf.visitOutcomes(for: .advance) { outcome in
            if case .step(let step) = outcome { responses.append(step) }
            return true
        }
        try #require(responses.count == 1)
        let step = responses[0]
        #expect(step.action == .advance)
        #expect(step.successor.state.count == 3 && step.successor.state.advanced)
        let reply = try #require(step.reply)
        let value = try reply.value(as: Int.self)
        #expect(value == 3)
        #expect(step.outputs.isEmpty)
        #expect(step.branch == NativeBranchYield(arm: nil))
        #expect(leaf.state.count == 0 && !leaf.state.advanced)

        let van = try RandomStop.Machine.makeMachine()
        var stops: [Int] = []
        try van.visitOutcomes(for: .drive) { outcome in
            if case .step(let step) = outcome {
                let stop = step.successor.state.stop
                let said = try step.outputs.map { try $0.value(as: RandomStop.Output.self) }
                #expect(said == [.arrived(stop: stop)])
                #expect(step.reply == nil && step.branch == NativeBranchYield(arm: nil))
                stops.append(stop)
            }
            return true
        }
        #expect(stops == [1, 2, 4, 5])
    }

    @Test("Equal destinations keep their own choice offsets until the distinct consumer")
    func rawAndDistinct() throws {
        let start = try RepeatedPick.Machine.makeMachine()
        var raw: [MachineStep<RepeatedPick.Machine>] = []
        var picks: [[Int]] = []
        try start.visitOutcomes(for: .pick) { outcome in
            if case .step(let event) = outcome {
                raw.append(event)
                let recorded = try #require(recordedChoice())
                picks.append(recorded.taken)
            }
            return true
        }
        #expect(raw.map(\.successor.state.value) == [1, 1, 2])
        #expect(picks == [[0], [1], [2]])
        #expect(raw.allSatisfy { $0.branch == NativeBranchYield(arm: nil) })
        var distinct: [Int] = []
        let found = try start.visitSuccessors(for: .pick) { next in
            distinct.append(next.state.value)
            return true
        }
        #expect(found)
        #expect(distinct == [1, 2])
        let collected = try start.successors(for: .pick)
        #expect(collected.map(\.state.value) == distinct)
    }

    @Test("A fault on a later arm follows the earlier move and ends both traversal surfaces")
    func firstFaultIsTerminal() throws {
        typealias Machine = LaterArmFault.Machine
        let start = try Machine.makeMachine()
        let expected = MachineActionEvaluationFailure<Machine.Action>(action: .pick, reason: LaterArmFault.failure)
        var attempts: [Machine.Action] = []
        var raw: [Int] = []
        do {
            try start.visitOutcomes(for: nil) { outcome in
                switch outcome {
                case .attempt(let action): attempts.append(action)
                case .step(let step): raw.append(step.successor.state.value)
                case .capacityRejected: Issue.record("unexpected capacity refusal")
                }
                return true
            }
            Issue.record("The raw walk swallowed its evaluation failure")
        } catch let fault as MachineActionEvaluationFailure<Machine.Action> {
            #expect(fault == expected)
        }
        #expect(attempts == [.pick])
        #expect(raw == [1])
        var distinct: [Int] = []
        do {
            _ = try start.visitSuccessors(for: .pick) { next in
                distinct.append(next.state.value)
                return true
            }
            Issue.record("The distinct walk swallowed its evaluation failure")
        } catch let fault as MachineActionEvaluationFailure<Machine.Action> {
            #expect(fault == expected)
        }
        #expect(distinct == [1])
        #expect(start.state.value == 0)
    }

    @Test("A decisive visitor never evaluates the bad sibling and its own errors pass through")
    func consumerStopsAtTheFirstSuccess() throws {
        let start = try LaterArmFault.Machine.makeMachine()
        var reached: [Int] = []
        let found = try start.visitSuccessors(for: .pick) { next in
            reached.append(next.state.value)
            return false
        }
        #expect(found)
        #expect(reached == [1])
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try start.visitOutcomes(for: .pick) { outcome in
                if case .step = outcome { throw NativeMachineEvaluationError.divisionByZero }
                return true
            }
        }
    }

    private func declarations(of name: String) throws -> [String: FunctionDeclSyntax] {
        let fixture = testSourceFile("ReductionStateTests.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let compiled = try CompiledModel(fixtureSource: source, declarationNamed: name, fileName: fixture.path)
        let members = try compiled.nativeMembers()
        let machine = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }.first { $0.name.text == "Machine" })
        let methods = machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let entries = methods.filter { $0.name.text == "visitOutcomes" }
        try #require(entries.count == 1)
        let runners = methods.filter { $0.name.text == "_visitSuccessors0" }
        try #require(runners.count == 1)
        return ["visitOutcomes": entries[0], "_visitSuccessors0": runners[0]]
    }

    private final class Inventory: SyntaxVisitor {
        var calls: [String: [FunctionCallExprSyntax]] = [:]

        init(in node: some SyntaxProtocol) {
            super.init(viewMode: .sourceAccurate)
            walk(node)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.calledExpression.tokens(viewMode: .sourceAccurate).map(\.text).joined()
            calls[name, default: []].append(node)
            return .visitChildren
        }
    }
}

/// Stored defaults execute before the body, even when their fields come later.
/// Both offers contain Int, so swapping them could silently return a plausible state.
@TLAModel
struct StoredThenWritten {
    private(set) var chosen: Int
    private(set) var offset: Int = #anyOf([4, 6])
    private(set) var quotient: Int

    init() {
        chosen = #anyOf([1, 2])
        quotient = offset / chosen
    }

    @Action mutating func tick() { quotient += 1 }
}

/// A plain action has no process claim for its assertion. The second branch must
/// raise its typed error after branch 1 and before either 3 or the following action.
@TLAModel
struct LaterArmFault {
    private(set) var value = 0

    @Action mutating func pick() throws {
        let chosen = try #oneOf([1, 2, 3])
        value = chosen
        assert(chosen != 2)
    }

    @Action mutating func third() { value = 4 }
}

extension LaterArmFault {
    fileprivate static var failure: NativeMachineEvaluationError {
        .assertionFailed(place: "\(#fileID):\(#line - 8):15", message: "")
    }
}
