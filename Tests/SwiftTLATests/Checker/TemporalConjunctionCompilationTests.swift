import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct TemporalConjunctionCompilationTests {
    /// The property declarations the generated machine of `name`, written as an authored struct, carries.
    private func authoredPropertyDeclarations(_ name: String, temporal: String) throws -> String {
        let source = Parser.parse(source: """
            @TLAModel
            struct \(name) {
                private(set) var value: Int = 0

                @Action mutating func advance() { value = 1 - value }

                @Temporal var claim: TemporalProperty { \(temporal) }
            }
            """)
        let declaration = try #require(source.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseAndVerify(declaration))
        return try emitter.propertyDeclarations(configurationParameters: "").map(\.description).joined(separator: "\n")
    }

    @Test("nested temporal conjunctions retain their predicates in native code and TLA export")
    func preservesConjunction() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("advance", .assign(.named("value"), .subtract(.int(1), .variable("value"))), [])
        ])
        spec.temporalProperties = [.init(name: "Recurring", expr: .all([
            .alwaysEventually(.equal(.variable("value"), .int(0))),
            .all([.alwaysEventually(.equal(.variable("value"), .int(1)))])
        ]))]
        let compilation = try spec.compile()
        let tla = try compilation.productExport().tlaBundle.tla
        #expect(tla.contains("Recurring == ([]<>(value = 0) /\\ ([]<>(value = 1)))"))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let property = try #require(program.behavior.temporalProperties.first)
        #expect(property.expression.predicates.count == 2)
        // The machine reads the author's property; the formula keeps its nested shape, one leaf for each predicate.
        let generated = try authoredPropertyDeclarations("Recurring",
            temporal: ".all([.alwaysEventually(value == 0), .all([.alwaysEventually(value == 1)])])")
        #expect(generated.contains(".all([.alwaysEventually(false), .all([.alwaysEventually(false)])])"), "\(generated)")
        #expect(!generated.contains("IREvaluator"))
    }

    @Test("empty temporal conjunction exports true and generates no predicate evaluator")
    func emptyConjunction() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [])
        spec.temporalProperties = [.init(name: "Empty", expr: .all([]))]
        let compilation = try spec.compile()
        #expect(try compilation.productExport().tlaBundle.tla.contains("Empty == TRUE"))
        let generated = try authoredPropertyDeclarations("Empty", temporal: ".all([])")
        #expect(generated.contains("_authoredTemporalCondition(.all([]))"), "\(generated)")
        #expect(!generated.contains("IREvaluator"))
    }
}
