import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing

struct NestedStatementLoweringTests {
    private static let source = """
        enum NestedBranches {
            struct State {
                var flag: Bool = true
                var input: Int = 11
                var result: Int = 0
                var marker: Int = 0
                var tail: Int = 0
            }
            enum Action: String, CaseIterable, Sendable { case advance }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.advance) {
                        If(state.flag) {
                            Let(state.input) { saved in
                                Either {
                                    When(saved.expr == 11) {
                                        Assign(state.result, to: 101)
                                        Assign(state.marker, to: 102)
                                    }
                                    When(saved.expr == 22) {
                                        Assign(state.marker, to: 201)
                                        Assign(state.result, to: 202)
                                    }
                                }
                            }
                        } else: {
                            Assign(state.result, to: OUTSIDE)
                            Assign(state.marker, to: 302)
                        }
                        Assign(state.tail, to: 401)
                    }
                }
            }
        }
        """

    @Test("The resolved nested branches retain their source arm, binder and ordered writes")
    func keepsBranchBindingsInOrder() throws {
        let model = try CompiledModel(fixtureSource: Self.source.replacingOccurrences(of: "OUTSIDE", with: "301"),
            declarationNamed: "NestedBranches")
        let program = model.program
        let declaration = try #require(program.behavior.actions.first { $0.declaration.name == "advance" })
        let variables = Dictionary(uniqueKeysWithValues: program.layout.variables.map { ($0.id, $0.declaration.name) })
        let flag = try #require(variables.first { $0.value == "flag" }?.key)
        let input = try #require(variables.first { $0.value == "input" }?.key)
        guard case .ifElse(let condition, .define(.local(let saved), let initializer, .or(let first, let second)), let fallback)
            = declaration.body else {
            Issue.record("Expected the nested Either inside its Let inside the first If arm.")
            return
        }
        #expect(condition.computation.operation == .stateVariable(flag))
        #expect(initializer.computation.operation == .stateVariable(input))

        for (index, arm, predicateValue) in [(0, first, 11), (1, second, 22)] {
            guard case .and(.guard_(let guardValue), _) = arm else {
                Issue.record("Expected the authored When guard before its writes.")
                return
            }
            #expect(guardValue.authoredArmOffset == index)
            #expect(guardValue.operation == .equal)
            #expect(guardValue.children.map { $0.computation.operation }
                == [.boundValue(saved), .value(.integer(predicateValue))])
        }

        #expect(try writes(first, variables: variables) == ["result=101", "marker=102", "tail=401"])
        #expect(try writes(second, variables: variables) == ["marker=201", "result=202", "tail=401"])
        #expect(try writes(fallback, variables: variables) == ["result=301", "marker=302", "tail=401"])
    }

    @Test("A sibling If arm cannot read the first arm's Let binder")
    func rejectsBindingInSibling() {
        let source = Self.source.replacingOccurrences(of: "OUTSIDE", with: "saved.expr")
        #expect(throws: (any Error).self) {
            try CompiledModel(fixtureSource: source, declarationNamed: "NestedBranches")
        }
    }

    private func writes(_ arm: IRAction, variables: [VariableID: String]) throws -> [String] {
        var evaluated: [(BinderID, VariableID, Int)] = []
        var targets: [BinderID: VariableID] = [:]
        var pending = [arm]
        while let statement = pending.popLast() {
            switch statement {
            case .define(let definition, let value, let rest):
                if case .write(let binder, let target, _) = definition,
                   case .value(.integer(let integer)) = value.computation.operation {
                    evaluated.append((binder, target, integer))
                }
                pending.append(rest)
            case .assign(let target, let value):
                guard case .boundValue(let binder) = value.computation.operation else {
                    Issue.record("Expected each terminal write to use its scheduled binding.")
                    continue
                }
                targets[binder] = target
            case .and(let left, let right):
                pending.append(contentsOf: [right, left])
            default:
                break
            }
        }
        return try evaluated.map { binder, target, value in
            try #require(targets[binder] == target)
            return "\(try #require(variables[target]))=\(value)"
        }
    }
}
