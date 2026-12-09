import SwiftTLACompilerSupport
import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

@Suite("Short-circuit failure preservation")
struct ShortCircuitFailureProofTests {
    @Test("Boolean assignment output rejects a reversed selected branch")
    func nestedConditionalAssignment() throws {
        let machines = try ConditionalBooleanAssignmentModel.Machine.initialMachines()
        #expect(machines.count == 8)
        for machine in machines {
            let state = machine.state
            if state.enabled && state.ready && state.divisor == 0 {
                #expect(throws: NativeMachineEvaluationError.divisionByZero) {
                    try machine.successors(for: .advance)
                }
            } else {
                let successors = try machine.successors(for: .advance)
                #expect(successors.count == 1)
                let successor = try #require(successors.first)
                let expected = state.enabled
                    ? state.ready && state.divisor == 1
                    : !state.ready
                #expect(successor.state.result == expected)
            }
        }

        let compiled = try syntaxSpecification(ConditionalBooleanAssignmentModel.self, in: "ChoiceEvaluationFailureFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        var pending = [action.body]
        var foundMixedCapture = false
        while let node = pending.popLast() {
            switch node {
            case .define(_, let value, let child):
                if case .ifThenElse = value.operation,
                   value.children.count == 3,
                   case .and = value.children[1].operation {
                    foundMixedCapture = true
                }
                pending.append(child)
            case .assign: break
            case .and(let left, let right), .or(let left, let right):
                pending += [left, right]
            case .ifElse(_, let yes, let no): pending += [yes, no]
            case .existsAction(_, _, let child): pending.append(child)
            case .guard_, .unchanged: break
            }
        }
        #expect(foundMixedCapture)

    }

    @Test("Nested conditional guards reject a reversed emitted branch")
    func nestedConditionalBranch() throws {
        let machines = try BranchingBooleanFailureModel.Machine.initialMachines()
        #expect(machines.count == 8)
        for machine in machines {
            let state = machine.state
            if state.enabled && state.ready && state.divisor == 0 {
                #expect(throws: NativeMachineEvaluationError.divisionByZero) {
                    try machine.successors(for: .advance)
                }
            } else {
                let successors = try machine.successors(for: .advance)
                let enabled = state.enabled
                    ? state.ready && state.divisor == 1
                    : !state.ready
                #expect(successors.count == (enabled ? 1 : 0))
            }
        }

        let compiled = try syntaxSpecification(BranchingBooleanFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        guard case .and(let guarded, _) = action.body,
              case .guard_(let predicate) = guarded,
              case .ifThenElse = predicate.operation,
              predicate.children.count == 3,
              case .and = predicate.children[1].operation,
              case .not = predicate.children[2].operation,
              predicate.children[2].children.count == 1,
              case .and = predicate.children[2].children[0].operation else {
            Issue.record("The source guard no longer lowers to the checked mixed Boolean tree")
            return
        }
        _ = try compiledFixture(BranchingBooleanFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render().tlaBundle.root.tla
    }

    @Test("Conditional Boolean leaves preserve selected failures and generated output")
    func conditionalBooleanLeaf() throws {
        let machines = try ConditionalShortCircuitFailureModel.Machine.initialMachines()
        #expect(machines.count == 8)
        for machine in machines {
            let state = machine.state
            if state.enabled && !state.ready && state.divisor == 0 {
                #expect(throws: NativeMachineEvaluationError.divisionByZero) {
                    try machine.successors(for: .advance)
                }
            } else {
                let successors = try machine.successors(for: .advance)
                let enabled = state.enabled && (state.ready || state.divisor == 1)
                #expect(successors.count == (enabled ? 1 : 0))
                #expect(successors.allSatisfy {
                    $0.state.result == 1 && $0.state.enabled == state.enabled &&
                        $0.state.ready == state.ready && $0.state.divisor == state.divisor
                })
            }
        }

        let compiled = try syntaxSpecification(ConditionalShortCircuitFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        guard case .and(let guarded, _) = action.body,
              case .guard_(let predicate) = guarded,
              case .and = predicate.operation,
              predicate.children.count == 2,
              case .ifThenElse = predicate.children[1].operation else {
            Issue.record("The source conditional no longer lowers to the checked Boolean leaf")
            return
        }
        _ = try compiledFixture(ConditionalShortCircuitFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render().tlaBundle.root.tla
    }

    @Test("Nested Boolean steps retain skipped failures and complete output links")
    func nestedBooleanOutcome() throws {
        let machines = try NestedShortCircuitFailureModel.Machine.initialMachines()
        #expect(machines.count == 8)
        for machine in machines {
            let state = machine.state
            if state.enabled && !state.ready && state.divisor == 0 {
                #expect(throws: NativeMachineEvaluationError.divisionByZero) {
                    try machine.successors(for: .advance)
                }
            } else {
                let successors = try machine.successors(for: .advance)
                let enabled = state.enabled && (state.ready || state.divisor == 1)
                #expect(successors.count == (enabled ? 1 : 0))
                #expect(successors.allSatisfy {
                    $0.state.result == 1 && $0.state.enabled == state.enabled &&
                        $0.state.ready == state.ready && $0.state.divisor == state.divisor
                })
            }
        }

        _ = try compiledFixture(NestedShortCircuitFailureModel.self, in: "ChoiceEvaluationFailureFixtures.swift").render().tlaBundle.root.tla
    }

}
