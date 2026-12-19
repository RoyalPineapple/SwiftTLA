import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct IntegerRangeDomainEqualityTests {
    private func query(named name: String, program: IRProgram) throws -> IRExpr {
        let action = try #require(program.behavior.actions.first {
            $0.declaration.name == name
        })
        var queries: [IRExpr] = []
        _ = action.body.map { value in
            if value.operation == .equal, value.children.count == 2 {
                queries.append(value)
            }
            return value
        }
        try #require(queries.count == 1)
        return queries[0]
    }

    private func evaluator(program: IRProgram, members: Set<Int>, lower: Int,
                           upper: Int) throws -> IREvaluator {
        let values = try #require(program.layout.variables.first { $0.declaration.name == "values" })
        var bindings = CompiledBindings()
        let parameters: [(String, CompiledValue)] = [
            ("members", .set(Set(members.map(CompiledValue.integer)))),
            ("lower", .integer(lower)), ("upper", .integer(upper)),
        ]
        for (name, value) in parameters {
            let parameter = try #require(program.layout.parameters.first { $0.reference.name == name })
            bindings = bindings.binding(value, to: parameter.binder)
        }
        return IREvaluator(variableValues: [
            values.id: .function(Dictionary(uniqueKeysWithValues: members.map {
                (CompiledValue.integer($0), CompiledValue.integer(0))
            })),
        ], operators: .init(), functions: program.functions, bindings: bindings)
    }

    @Test("domain equality agrees with complete, sparse, and empty integer ranges")
    func agreesWithEnumeration() throws {
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(IntegerRangeDomainEqualityModel.self, in: "IntegerRangeDomainEqualityFixtures.swift")))
        let queries = try ["check", "reversed"].map { try query(named: $0, program: program) }
        let populations: [Set<Int>] = [[], [1, 2], [1, 3]]
        for members in populations {
            for (lower, upper) in [(1, 2), (2, 1), (1, 3), (-1, 1)] {
                let expected = members == (lower <= upper ? Set(lower...upper) : [])
                let configuration = IntegerRangeDomainEqualityModel.Configuration(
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
}
