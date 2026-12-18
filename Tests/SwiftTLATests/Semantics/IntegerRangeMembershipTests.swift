import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

/// The first membership test in the named action's formal body.
private func membershipQuery(_ name: String, in program: IRProgram) throws -> IRExpr {
    let action = try #require(program.behavior.actions.first { $0.declaration.name == name })
    var pending: [IRExpr] = []
    _ = action.traverse(mode: .read, observe: { _, _ in }) { expression, _, _ in
        pending.append(expression)
        return expression
    }
    while !pending.isEmpty {
        let expression = pending.removeFirst()
        if expression.operation == .in { return expression }
        pending.append(contentsOf: expression.children)
    }
    throw IntegerRangeMembershipQueryMissing(action: name)
}

private struct IntegerRangeMembershipQueryMissing: Error {
    let action: String
}

struct IntegerRangeMembershipTests {
    private static let fixtures = "IntegerRangeMembershipFixtures.swift"

    @Test("generated range membership matches independent ascending and empty bounds")
    func matchesIndependentBounds() throws {
        let compilation = try syntaxSpecification(IntegerRangeMembershipModel.self, in: Self.fixtures)
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let checkedQuery = try membershipQuery("check", in: program)
        let lowerBinder = try #require(program.layout.parameters.first { $0.reference.name == "lower" }).binder
        let upperBinder = try #require(program.layout.parameters.first { $0.reference.name == "upper" }).binder
        let valueBinder = try #require(program.layout.parameters.first { $0.reference.name == "value" }).binder
        // A Swift range whose upper bound is below its lower bound stops the program, so `upper + 1` stays at or above
        // `lower`; `upper + 1 == lower` is the empty range.
        for lower in -3...3 {
            for upper in (lower - 1)...3 {
                for value in -4...4 {
                    var machine = try IntegerRangeMembershipModel.Machine.makeMachine(
                        configuration: .init(lower: lower, upper: upper, value: value))
                    try machine.send(.check)
                    #expect(machine.state.result == (lower <= value && value <= upper))
                    let bindings = CompiledBindings().binding(.integer(lower), to: lowerBinder)
                        .binding(.integer(upper), to: upperBinder).binding(.integer(value), to: valueBinder)
                    let evaluator = IREvaluator(variableValues: [:], operators: compilation.semantics.operators,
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
        let compilation = try syntaxSpecification(IntegerRangeMembershipModel.self, in: Self.fixtures)
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let query = try membershipQuery("large", in: program)
        var bindings = CompiledBindings()
        for parameter in program.layout.parameters {
            bindings = bindings.binding(.integer(parameter.reference.name == "value" ? 4 : 0), to: parameter.binder)
        }
        let evaluator = IREvaluator(variableValues: [:], operators: compilation.semantics.operators,
            functions: program.functions, bindings: bindings)
        #expect(try evaluator.evaluate(query) == .boolean(true))
        try #require(query.operation == .in && query.children.count == 2)
        let range = query.children[1]
        try #require(range.operation == .integerRange && range.children.count == 2)
        let singleton = IRExpr(operation: .setLiteral, resultType: .set(.int),
            children: [.init(operation: .value(.integer(4)), resultType: .int, children: [])])
        let division = IRExpr(operation: .divide, resultType: .int, children: [
            .init(operation: .value(.integer(1)), resultType: .int, children: []),
            .init(operation: .value(.integer(0)), resultType: .int, children: []),
        ])
        let failed = IRExpr(operation: .setLiteral, resultType: .set(.int), children: [division])
        let condition = IRExpr(operation: .value(.boolean(true)), resultType: .bool, children: [])
        for (domain, expected) in [
            (IRExpr(operation: .union, resultType: .set(.int), children: [range, singleton]), true),
            (.init(operation: .intersection, resultType: .set(.int), children: [range, singleton]), true),
            (.init(operation: .setDifference, resultType: .set(.int), children: [range, singleton]), false),
            (.init(operation: .ifThenElse, resultType: .set(.int), children: [condition, range, failed]), true),
            (.init(operation: .ifThenElse, resultType: .set(.int), children: [
                .init(operation: .value(.boolean(false)), resultType: .bool, children: []), failed, range]), true),
            (.init(operation: .setDifference, resultType: .set(.int), children: [
                .init(operation: .integerSet, resultType: .set(.int), children: []), range]), false),
        ] {
            let composed = IRExpr(operation: .in, resultType: .bool,
                children: [query.children[0], domain])
            #expect(try evaluator.evaluate(composed) == .boolean(expected))
        }
        let nestedLower = IRExpr(operation: .ifThenElse, resultType: .int,
            children: [query, range.children[0], range.children[0]])
        let nestedRange = IRExpr(operation: .integerRange, resultType: .set(.int),
            children: [nestedLower, range.children[1]])
        let nestedDomain = IRExpr(operation: .union, resultType: .set(.int),
            children: [singleton, nestedRange])
        #expect(try evaluator.evaluate(.init(operation: .in, resultType: .bool,
            children: [query.children[0], nestedDomain])) == .boolean(true))
    }

    @Test("formal range membership preserves child failures independently of enumeration width")
    func preservesFailures() throws {
        let compilation = try syntaxSpecification(IntegerRangeMembershipModel.self, in: Self.fixtures)
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let zero = try #require(program.layout.variables.first { $0.declaration.name == "zero" }).id
        var bindings = CompiledBindings()
        for parameter in program.layout.parameters {
            bindings = bindings.binding(.integer(0), to: parameter.binder)
        }
        let evaluator = IREvaluator(variableValues: [zero: .integer(0)],
            operators: compilation.semantics.operators, functions: program.functions, bindings: bindings)
        let output = try program.renderModule()
        let aggregate = try #require(output.evaluationFailureDeclarations.first {
            $0.hasPrefix("__SwiftTLAEvaluationOK ==")
        })
        #expect(output.configuration.intrinsicInvariants.contains("__SwiftTLAEvaluationOK"))
        for name in ["overflow", "candidateFailure", "lowerFailure", "upperFailure"] {
            let action = try #require(program.behavior.actions.first {
                $0.declaration.name == name
            })
            let query = try membershipQuery(name, in: program)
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

// A division by zero in the author's method stops the program, as it does in the app.
// Each check runs in a child process. A thrown error returns normally, so only a stop of the process fails the child.
#if os(macOS) || os(Linux)
extension IntegerRangeMembershipTests {
    @Test("a range membership whose candidate or bound divides by zero stops the process")
    func failingMembershipStops() async {
        await #expect(processExitsWith: .failure) {
            var machine = try? IntegerRangeMembershipModel.Machine.makeMachine(
                configuration: .init(lower: 0, upper: 0, value: 0))
            _ = try? machine?.send(.overflow)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? IntegerRangeMembershipModel.Machine.makeMachine(
                configuration: .init(lower: 0, upper: 0, value: 0))
            _ = try? machine?.send(.candidateFailure)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? IntegerRangeMembershipModel.Machine.makeMachine(
                configuration: .init(lower: 0, upper: 0, value: 0))
            _ = try? machine?.send(.lowerFailure)
        }
        await #expect(processExitsWith: .failure) {
            var machine = try? IntegerRangeMembershipModel.Machine.makeMachine(
                configuration: .init(lower: 0, upper: 0, value: 0))
            _ = try? machine?.send(.upperFailure)
        }
    }
}
#endif
