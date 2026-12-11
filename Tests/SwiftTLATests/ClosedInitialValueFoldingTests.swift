import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import SwiftTLANativeCompiler
import Testing

private func parsedSpecification(_ source: String) throws -> TLASpec {
    let closure = try #require(Parser.parse(source: source).statements.first?.item.as(ClosureExprSyntax.self))
    return SpecParser.parseSpecClosure(named: "ClosedInitialValue", closure)
}

private let defaultStartModel = """
    @TLAModel
    enum DividedStart {
        struct State {
            var count: Int
            static var initial: Self { .init(count: DIVIDED) }
        }
        enum Action: String, CaseIterable, Sendable { case stay }
        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, initially: .init(count: 1...3)) { state in
                Do(Action.stay) { state.count.set(state.count) }
            }
        }
    }
    """

/// A closed initial value is syntax to the parser. The compiler folds it to a literal in the one compile.
struct ClosedInitialValueFoldingTests {
    @Test("a closed initial value compiles, renders and identifies as the literal it folds to")
    func closedInitialValueMatchesItsLiteral() throws {
        let folded = try parsedSpecification("""
            { Var("count", 4 / 2 + 1); Action("stay") { ActionExpr.unchanged(.named("count")) } }
            """)
        let literal = try parsedSpecification("""
            { Var("count", 3); Action("stay") { ActionExpr.unchanged(.named("count")) } }
            """)
        #expect(folded.diagnostics.isEmpty && literal.diagnostics.isEmpty)
        let foldedCompilation = try folded.compile(), literalCompilation = try literal.compile()
        #expect(foldedCompilation.identity == literalCompilation.identity)
        #expect(try foldedCompilation.productExport().tlaBundle == literalCompilation.productExport().tlaBundle)
    }

    @Test("a closed initial value without a value is the compiler's diagnostic at the variable, not the parser's")
    func unevaluableInitialValueIsACompilerDiagnostic() throws {
        let parsed = try parsedSpecification("""
            { Var("count", 1 / 0); Action("stay") { ActionExpr.unchanged(.named("count")) } }
            """)
        #expect(parsed.diagnostics.isEmpty, "\(parsed.diagnostics)")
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
        let model = try CompiledModel(source: defaultStartModel.replacingOccurrences(of: "DIVIDED", with: "6 / 2"),
            declarationNamed: "DividedStart")
        #expect(model.specification.preferredStart?.map(\.field) == ["count"])
        #expect(model.specification.preferredStart?.map(\.value) == [.integer(3)])
        do {
            _ = try CompiledModel(source: defaultStartModel.replacingOccurrences(of: "DIVIDED", with: "6 / 0"),
                declarationNamed: "DividedStart")
            Issue.record("A division by zero has no value")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidClosedValue)
            #expect(diagnostic.path == "variables.count.preferredStart")
        }
    }
}
