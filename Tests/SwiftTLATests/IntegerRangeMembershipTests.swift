import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct IntegerRangeMembershipTests {
    @Test("generated range membership matches independent ascending and empty bounds")
    func matchesIndependentBounds() throws {
        let specification = try syntaxSource(IntegerRangeMembershipModel.self, in: "IntegerRangeMembershipFixtures.swift")
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let checkedAction = try #require(program.behavior.actions.first)
        guard case .define(_, let checkedQuery, _) = checkedAction.body else {
            Issue.record("The checked membership lost its compiled value binding")
            return
        }
        let lowerBinder = try #require(program.layout.parameters.first { $0.reference.name == "lower" }).binder
        let upperBinder = try #require(program.layout.parameters.first { $0.reference.name == "upper" }).binder
        let valueBinder = try #require(program.layout.parameters.first { $0.reference.name == "value" }).binder
        for lower in -3...3 {
            for upper in -3...3 {
                for value in -4...4 {
                    var machine = try IntegerRangeMembershipModel.Machine.makeMachine(
                        configuration: .init(lower: lower, upper: upper, value: value))
                    try machine.send(.check)
                    #expect(machine.state.result == (lower <= value && value <= upper))
                    let bindings = CompiledBindings().binding(.integer(lower), to: lowerBinder)
                        .binding(.integer(upper), to: upperBinder).binding(.integer(value), to: valueBinder)
                    let evaluator = CompiledEvaluator(variableValues: [:], operators: compilation.semantics.operators,
                        functions: program.functions, bindings: bindings)
                    #expect(try evaluator.evaluate(checkedQuery) == .boolean(lower <= value && value <= upper))
                }
            }
        }
    }

    @Test("generated membership accepts a logical member beyond the enumeration width budget")
    func checksLargeRangeWithoutEnumeration() throws {
        var machine = try IntegerRangeMembershipModel.Machine.makeMachine(configuration: .init(lower: 0, upper: 0, value: 4))
        try machine.send(.large)
        #expect(machine.state.result)
        let compilation = try syntaxSpecification(IntegerRangeMembershipModel.self, in: "IntegerRangeMembershipFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(program.behavior.actions.first {
            program.layout.actions[$0.id.ordinal].declaration.name == "large"
        })
        guard case .define(_, let query, _) = action.body else {
            Issue.record("The wide membership query lost its compiled value binding")
            return
        }
        var bindings = CompiledBindings()
        for parameter in program.layout.parameters {
            bindings = bindings.binding(.integer(parameter.reference.name == "value" ? 4 : 0), to: parameter.binder)
        }
        let evaluator = CompiledEvaluator(variableValues: [:], operators: compilation.semantics.operators,
            functions: program.functions, bindings: bindings)
        #expect(try evaluator.evaluate(query) == .boolean(true))
        try #require(query.operation == .in && query.children.count == 2)
        let range = query.children[1]
        try #require(range.operation == .integerRange && range.children.count == 2)
        let singleton = CompiledExpression(operation: .setLiteral, resultType: .set(.int),
            children: [.init(operation: .value(.integer(4)), resultType: .int, children: [])])
        let division = CompiledExpression(operation: .divide, resultType: .int, children: [
            .init(operation: .value(.integer(1)), resultType: .int, children: []),
            .init(operation: .value(.integer(0)), resultType: .int, children: []),
        ])
        let failed = CompiledExpression(operation: .setLiteral, resultType: .set(.int), children: [division])
        let condition = CompiledExpression(operation: .value(.boolean(true)), resultType: .bool, children: [])
        for (domain, expected) in [
            (CompiledExpression(operation: .union, resultType: .set(.int), children: [range, singleton]), true),
            (.init(operation: .intersection, resultType: .set(.int), children: [range, singleton]), true),
            (.init(operation: .setDifference, resultType: .set(.int), children: [range, singleton]), false),
            (.init(operation: .ifThenElse, resultType: .set(.int), children: [condition, range, failed]), true),
            (.init(operation: .ifThenElse, resultType: .set(.int), children: [
                .init(operation: .value(.boolean(false)), resultType: .bool, children: []), failed, range]), true),
            (.init(operation: .setDifference, resultType: .set(.int), children: [
                .init(operation: .integerSet, resultType: .set(.int), children: []), range]), false),
        ] {
            let composed = CompiledExpression(operation: .in, resultType: .bool,
                children: [query.children[0], domain])
            #expect(try evaluator.evaluate(composed) == .boolean(expected))
        }
        let nestedLower = CompiledExpression(operation: .ifThenElse, resultType: .int,
            children: [query, range.children[0], range.children[0]])
        let nestedRange = CompiledExpression(operation: .integerRange, resultType: .set(.int),
            children: [nestedLower, range.children[1]])
        let nestedDomain = CompiledExpression(operation: .union, resultType: .set(.int),
            children: [singleton, nestedRange])
        #expect(try evaluator.evaluate(.init(operation: .in, resultType: .bool,
            children: [query.children[0], nestedDomain])) == .boolean(true))
    }

    @Test("range membership preserves child failures independently of enumeration width")
    func preservesFailures() throws {
        var machine = try IntegerRangeMembershipModel.Machine.makeMachine(configuration: .init(lower: 0, upper: 0, value: 0))
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.overflow)
        }
        #expect(machine.snapshot == before)
        for action in [IntegerRangeMembershipModel.Action.candidateFailure, .lowerFailure, .upperFailure, .unionFailure] {
            #expect(throws: NativeMachineEvaluationError.divisionByZero) { try machine.send(action) }
            #expect(machine.snapshot == before)
        }
        let compilation = try syntaxSpecification(IntegerRangeMembershipModel.self, in: "IntegerRangeMembershipFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let zero = try #require(program.layout.variables.first { $0.declaration.name == "zero" }).id
        var bindings = CompiledBindings()
        for parameter in program.layout.parameters {
            bindings = bindings.binding(.integer(0), to: parameter.binder)
        }
        let evaluator = CompiledEvaluator(variableValues: [zero: .integer(0)],
            operators: compilation.semantics.operators, functions: program.functions, bindings: bindings)
        let output = try program.renderModule()
        let aggregate = try #require(output.evaluationFailureDeclarations.first {
            $0.hasPrefix("__SwiftTLAEvaluationOK ==")
        })
        #expect(output.configuration.intrinsicInvariants.contains("__SwiftTLAEvaluationOK"))
        for name in ["overflow", "candidateFailure", "lowerFailure", "upperFailure", "unionFailure"] {
            let action = try #require(program.behavior.actions.first {
                program.layout.actions[$0.id.ordinal].declaration.name == name
            })
            guard case .define(_, let query, _) = action.body else {
                Issue.record("The compiled \(name) membership lost its value binding")
                continue
            }
            #expect(throws: EvalError.divisionByZero, "Compiled membership must retain \(name)'s child failure") {
                try evaluator.evaluate(query)
            }
            let division = "__SwiftTLADivisionByZeroFailure\(action.id.ordinal)"
            let failure = "__SwiftTLAAnyEvaluationFailure\(action.id.ordinal)"
            #expect(output.evaluationFailureDeclarations.contains {
                $0.hasPrefix("\(division) ==") && output.renderedModuleSource.contains($0)
            }, "The emitted failure protocol must retain \(name)'s division failure")
            #expect(output.evaluationFailureDeclarations.contains {
                $0.hasPrefix("\(failure) ==") && output.renderedModuleSource.contains($0)
            }, "The emitted failure protocol must retain \(name)'s aggregate")
            #expect(aggregate.contains("~(\(failure))"), "The checking invariant must cover \(name)")
        }
    }

    @Test("checked range bounds retain integer-limit and empty-range semantics")
    func integerBoundaries() throws {
        #expect(try _NativeMachineOperations.integerRangeBounds(Int.max, Int.min) == nil)
        #expect(try _NativeMachineOperations.integerRangeBounds(Int.min, Int.min + 1) == Int.min...(Int.min + 1))
        #expect(try _NativeMachineOperations.integerRangeBounds(Int.max - 1, Int.max) == (Int.max - 1)...Int.max)
        for lower in [Int.min, 0] {
            #expect(throws: NativeMachineEvaluationError.collectionCardinalityOverflow(.integerRange, operands: [lower, Int.max])) {
                try _NativeMachineOperations.integerRangeBounds(lower, Int.max)
            }
        }
    }
}
