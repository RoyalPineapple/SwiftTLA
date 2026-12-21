@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import SwiftTLAExport
import UpstreamParity

/// A model whose one variable starts at a closed expression, written in the formal core: `.closed` is the initial
/// value the compiler folds, and a struct model's stored value is an ordinary expression.
private func closedStart(_ expression: StateExpr) -> TLASpec {
    TLASpec(name: "ClosedInitialValue",
        variables: [NamedVar(name: "count", initialization: .closed(expression), origin: .source)], actions: [], invariants: [])
}

private let defaultStartModel = """
    @TLAModel
    struct DividedStart {
        var count: Int = #anyOf(1...3)

        static var initial: State { .init(count: DIVIDED) }

        @Action mutating func stay() throws { try #when(true) }
    }
    """

/// A closed initial value reaches the compiler unevaluated. The compiler folds it to a literal in the one compile.
struct ClosedInitialValueFoldingTests {
    @Test("a closed initial value compiles, renders and identifies as the literal it folds to")
    func closedInitialValueMatchesItsLiteral() throws {
        let folded = closedStart(.add(.swiftQuotient(.int(4), .int(2)), .int(1)))
        let literal = closedStart(.int(3))
        let foldedCompilation = try folded.compile(), literalCompilation = try literal.compile()
        #expect(foldedCompilation.identity == literalCompilation.identity)
        func export(_ input: LoweredModule) throws -> TLAModuleBundle {
            let entry = try #require(input.semantics.behavior.initializations.first)
            guard case .value(let value) = entry.initialization, case .value(.integer(let count)) = value.operation else {
                throw CompiledEvaluationError.uninitializedVariable(entry.variable)
            }
            #expect(count == 3)
            let checked = try checkedModel(source: """
                @TLAModel struct ClosedInitialValue { private(set) var count = \(count) }
                """, declaration: "ClosedInitialValue")
            return try checked.exported().comparisonBundle(checking: [], checkDeadlock: true, identity: input.identity)
        }
        let bundle = try export(foldedCompilation)
        #expect(bundle.tla.contains("Init == count = 3"))
        #expect(try bundle == export(literalCompilation))
    }

    @Test("a closed initial value without a value is the compiler's diagnostic at the variable, not the parser's")
    func unevaluableInitialValueIsACompilerDiagnostic() throws {
        let parsed = closedStart(.swiftQuotient(.int(1), .int(0)))
        do {
            _ = try parsed.compile()
            Issue.record("A division by zero has no value")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidClosedValue)
            #expect(diagnostic.path == "variables.count.initialization")
        }
    }

    @Test("the default start folds in the compile; one without a value is the compiler's diagnostic at the field")
    func unevaluableDefaultStartIsACompilerDiagnostic() throws {
        let model = try CompiledModel(fixtureSource: defaultStartModel.replacingOccurrences(of: "DIVIDED", with: "6 / 2"),
            declarationNamed: "DividedStart")
        let field = try #require(model.specification.layout.variables.first { $0.declaration.name == "count" })
        #expect(field.preferredValue == .integer(3))
        do {
            _ = try CompiledModel(fixtureSource: defaultStartModel.replacingOccurrences(of: "DIVIDED", with: "6 / 0"),
                declarationNamed: "DividedStart")
            Issue.record("A division by zero has no value")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidClosedValue)
            #expect(diagnostic.path == "variables.count.preferredStart")
        }
    }
}
