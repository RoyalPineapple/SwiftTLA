import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct IntegerRangeDomainEqualityTests {
    private func query(named name: String, program: CompiledProgram) throws -> CompiledExpression {
        let action = try #require(program.behavior.actions.first {
            program.layout.actions[$0.id.ordinal].declaration.name == name
        })
        var queries: [CompiledExpression] = []
        _ = action.body.map { value in
            if value.operation == .equal, value.children.count == 2,
               value.children.contains(where: { $0.operation == .domain }),
               value.children.contains(where: { $0.operation == .integerRange }) {
                queries.append(value)
            }
            return value
        }
        try #require(queries.count == 1)
        return queries[0]
    }

    private func evaluator(program: CompiledProgram, members: Set<Int>, lower: Int,
                           upper: Int) throws -> CompiledEvaluator {
        let values = try #require(program.layout.variables.first { $0.declaration.name == "values" })
        let zero = try #require(program.layout.variables.first { $0.declaration.name == "zero" })
        var bindings = CompiledBindings()
        let parameters: [(String, CompiledValue)] = [
            ("members", .set(Set(members.map(CompiledValue.integer)))),
            ("lower", .integer(lower)), ("upper", .integer(upper)),
        ]
        for (name, value) in parameters {
            let parameter = try #require(program.layout.parameters.first { $0.reference.name == name })
            bindings = bindings.binding(value, to: parameter.binder)
        }
        return CompiledEvaluator(variableValues: [
            values.id: .function(Dictionary(uniqueKeysWithValues: members.map {
                (CompiledValue.integer($0), CompiledValue.integer(0))
            })), zero.id: .integer(0),
        ], operators: .init(), functions: program.functions, bindings: bindings)
    }

    @Test("domain equality agrees with complete, sparse, and empty integer ranges")
    func agreesWithEnumeration() throws {
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(IntegerRangeDomainEqualityModel.self, in: "IntegerRangeDomainEqualityFixtures.swift")))
        let queries = try ["check", "reversed"].map { try query(named: $0, program: program) }
        let populations: [Set<Int>] = [[], [1, 2], [1, 3]]
        for members in populations {
            for (lower, upper) in [(1, 2), (2, 1), (1, 3), (-1, 1)] {
                let expected = members == (lower <= upper ? Set(lower...upper) : [])
                let configuration = try IntegerRangeDomainEqualityModel.Configuration(
                    members: members, lower: lower, upper: upper)
                var machine = try IntegerRangeDomainEqualityModel.Machine.makeMachine(configuration: configuration)
                try machine.send(.check)
                #expect(machine.state.result == expected)
                machine = try IntegerRangeDomainEqualityModel.Machine.makeMachine(configuration: configuration)
                try machine.send(.reversed)
                #expect(machine.state.result == expected)
                let compiled = try evaluator(program: program, members: members, lower: lower, upper: upper)
                for query in queries {
                    #expect(try compiled.evaluate(query) == .boolean(expected))
                }
            }
        }
    }

    @Test("domain equality checks large range bounds without enumeration")
    func largeRangeDoesNotEnumerate() throws {
        let specification = try syntaxSource(IntegerRangeDomainEqualityModel.self, in: "IntegerRangeDomainEqualityFixtures.swift")
        let compilation = try specification.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        var machine = try IntegerRangeDomainEqualityModel.Machine.makeMachine(configuration: .init(
            members: [], lower: 1, upper: 2))
        let before = machine.snapshot
        do {
            try machine.send(.large)
            #expect(!machine.state.result)
            #expect(machine.state.values.isEmpty)
        } catch {
            Issue.record("Native wide equality reported enumeration capability instead of false: \(error)")
            #expect(machine.snapshot == before)
        }
        let compiled = try evaluator(program: program, members: [], lower: 1, upper: 2)
        let largeQuery = try query(named: "large", program: program)
        do {
            #expect(try compiled.evaluate(largeQuery) == .boolean(false))
        } catch {
            Issue.record("Compiled wide equality reported enumeration capability instead of false: \(error)")
        }
    }

    @Test("dictionary key-set equality reports the first failing operand")
    func preservesKeySetFailureOrder() throws {
        var machine = try IntegerRangeDomainEqualityModel.Machine.makeMachine(configuration: .init(
            members: [], lower: 1, upper: 2))
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.domainBeforeKeys)
        }
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.send(.keysBeforeDomain)
        }
        #expect(machine.snapshot == before)
    }

    @Test("domain equality preserves operand failure order")
    func preservesFailureOrder() throws {
        var machine = try IntegerRangeDomainEqualityModel.Machine.makeMachine(configuration: .init(
            members: [], lower: 1, upper: 2))
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.domainFirstFailure)
        }
        #expect(machine.snapshot == before)
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.rangeFirstFailure)
        }
        #expect(machine.snapshot == before)
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(IntegerRangeDomainEqualityModel.self, in: "IntegerRangeDomainEqualityFixtures.swift")))
        let compiled = try evaluator(program: program, members: [], lower: 1, upper: 2)
        for name in ["domainFirstFailure", "rangeFirstFailure"] {
            let value = try query(named: name, program: program)
            #expect(throws: EvalError.divisionByZero) { try compiled.evaluate(value) }
        }
    }
}
