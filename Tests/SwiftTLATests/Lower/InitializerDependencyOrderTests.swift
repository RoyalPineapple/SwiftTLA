import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct InitializerDependencyOrderTests {
    @Test("The compiler lowers each tiny initialization graph in stable dependency order", arguments: 0...3)
    func lowersAllTinyDependencyGraphs(count: Int) throws {
        let declared = (0..<count).map { $0 + 1 }
        let declarationOrders = count > 1 ? [declared, Array(declared.reversed())] : [declared]
        let graphs = NumberedDependencies.all(count: count)
        #expect(graphs.count == 1 << (count * count))

        for dependencies in graphs {
            for declarationOrder in declarationOrders {
                try checkCompilation(dependencies: dependencies, declarations: declarationOrder)
            }
        }
    }

    @Test("Resolved initializers preserve stable target order and each reached ID prefix")
    func resolvedInitializersUseTheReachedIDPrefix() throws {
        let compilation = try canonicalTestSpec(variables: [
            ("copy", .expression(.variable("literal"))),
            ("independent", .value(.int(11))),
            ("literal", .value(.int(7))),
        ]).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let copy = try #require(program.layout.variables.first { $0.declaration.name == "copy" }?.id)
        let independent = try #require(program.layout.variables.first { $0.declaration.name == "independent" }?.id)
        let literal = try #require(program.layout.variables.first { $0.declaration.name == "literal" }?.id)
        let plan = program.behavior.initializations
        try #require(plan.map(\.variable) == [independent, literal, copy])
        let expected: [[VariableID: CompiledValue]] = [
            [independent: .integer(11)],
            [independent: .integer(11), literal: .integer(7)],
            [independent: .integer(11), literal: .integer(7), copy: .integer(7)],
        ]
        var prefix: [VariableID: CompiledValue] = [:]
        for (index, initializer) in plan.enumerated() {
            guard case .value(let expression) = initializer.initialization else {
                Issue.record("Expected a deterministic initializer")
                return
            }
            if initializer.variable == copy {
                let missingLiteral = IREvaluator(variableValues: [independent: .integer(11)],
                    operators: compilation.semantics.operators, functions: program.functions)
                do {
                    _ = try missingLiteral.evaluate(expression)
                    Issue.record("The read succeeded before its supplying ID was initialized")
                } catch CompiledEvaluationError.uninitializedVariable(let missing) {
                    #expect(missing == literal)
                }
            }
            let evaluator = IREvaluator(variableValues: prefix,
                operators: compilation.semantics.operators, functions: program.functions)
            let previous = prefix.updateValue(try evaluator.evaluate(expression), forKey: initializer.variable)
            #expect(previous == nil)
            #expect(prefix == expected[index])
        }
    }

    private func checkCompilation(dependencies: [[Int]], declarations: [Int]) throws {
        func name(_ declaration: Int) -> String { "field\(declaration)" }

        // Generate all permutations in declaration order. The first legal one is precisely the stable order.
        let expected = orderedPermutations(declarations).first { candidate in
            let positions = Dictionary(uniqueKeysWithValues: candidate.enumerated().map { ($1, $0) })
            return candidate.allSatisfy { field in
                dependencies[field - 1].allSatisfy { positions[$0]! < positions[field]! }
            }
        }
        let variables = declarations.map { field in
            let sum = dependencies[field - 1].reduce(StateExpr.int(field)) { sum, dependency in
                .add(sum, .variable(name(dependency)))
            }
            return NamedVar(name: name(field), initialization: .expression(sum), generatedSwiftType: "Int", origin: .source)
        }
        let spec = TLASpec(name: "TinyInitializers", variables: variables, actions: [], invariants: [])
        let context = "dependencies \(dependencies), declarations \(declarations)"

        let compilation: LoweredModule
        do {
            compilation = try spec.compile()
        } catch let diagnostic as CompilationDiagnostic {
            try checkCycle(diagnostic, expected: expected, dependencies: dependencies, context: context)
            return
        }
        let order = try #require(expected, "Compiler accepted a cycle: \(context)")
        let initializations = compilation.semantics.behavior.initializations
        let names = Dictionary(uniqueKeysWithValues: compilation.layout.variables.map { ($0.id, $0.declaration.name) })
        #expect(initializations.map { names[$0.variable] } == order.map { Optional(name($0)) }, "\(context)")

        // The actual lowered expressions must also produce the values dictated by the input dependencies.
        var values: [Int: Int] = [:]
        for field in order {
            values[field] = field + dependencies[field - 1].reduce(0) { $0 + values[$1]! }
        }
        let actual = try initialValues(in: compilation)
        #expect(actual.count == values.count, "\(context)")
        for initializer in initializations {
            let field = try #require(declarations.first { name($0) == names[initializer.variable] })
            #expect(actual[initializer.variable] == values[field].map(CompiledValue.integer), "\(context)")
        }
    }

    private func checkCycle(_ diagnostic: CompilationDiagnostic, expected: [Int]?, dependencies: [[Int]], context: String) throws {
        #expect(expected == nil, "A legal order was rejected: \(context)")
        #expect(diagnostic.code == .cyclicVariableInitialization, "\(context): \(diagnostic)")
        #expect(diagnostic.stage == .lowering, "\(context)")
        let prefix = "dependency cycle "
        try #require(diagnostic.actual.hasPrefix(prefix), "\(context): \(diagnostic)")
        let names = diagnostic.actual.dropFirst(prefix.count).split(separator: " -> ")
        let numbering = Dictionary(uniqueKeysWithValues: dependencies.indices.map { ("field\($0 + 1)", $0 + 1) })
        let cycle = try names.map { try #require(numbering[String($0)]) }
        try #require(cycle.count >= 2 && cycle.first == cycle.last, "\(context): \(cycle)")
        #expect(Set(cycle.dropLast()).count == cycle.count - 1, "\(context): \(cycle)")
        #expect(zip(cycle, cycle.dropFirst()).allSatisfy { dependencies[$0 - 1].contains($1) }, "\(context): \(cycle)")
        #expect(diagnostic.path == "variables.\(names[0]).initialization", "\(context)")
    }

    private func orderedPermutations(_ values: [Int]) -> [[Int]] {
        guard !values.isEmpty else { return [[]] }
        return values.indices.flatMap { index in
            var remaining = values
            let first = remaining.remove(at: index)
            return orderedPermutations(remaining).map { [first] + $0 }
        }
    }
}
