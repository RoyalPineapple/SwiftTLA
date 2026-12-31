import SwiftTLAExport
import SwiftTLACompilerSupport
import SwiftTLAMacros
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

@TLAModel
struct RecurringConjunction {
    private(set) var value = 0

    @Action mutating func advance() { value = 1 - value }

    @Temporal var recurring: TemporalProperty {
        .all([.alwaysEventually(value == 0), .all([.alwaysEventually(value == 1)])])
    }

    @Temporal var empty: TemporalProperty { .all([]) }
}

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
        var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseForExpansion(declaration).model)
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
        let checked = try checkedModel(source: """
            @TLAModel struct Recurring {
                private(set) var value = 0
                @Action mutating func advance() { value = 1 - value }
                @Temporal var zero: TemporalProperty { .alwaysEventually(value == 0) }
                @Temporal var one: TemporalProperty { .alwaysEventually(value == 1) }
            }
            """, declaration: "Recurring").exported()
        #expect(checked.tla.contains("zero == []<>(value = 0)"))
        #expect(checked.tla.contains("one == []<>(value = 1)"))
        #expect(checked.configuration.contains("PROPERTY zero"))
        #expect(checked.configuration.contains("PROPERTY one"))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let property = try #require(program.behavior.temporalProperties.first)
        #expect(property.expression.predicates.count == 2)
        let declarations = try authoredPropertyDeclarations("Recurring",
            temporal: ".all([.alwaysEventually(value == 0), .all([.alwaysEventually(value == 1)])])")
        let tokens = declarations.filter { !$0.isWhitespace }
        // Both leaves are state observations in one binding. The authored
        // getter supplies their truth values together at each observation.
        #expect(tokens.contains(".bind(.all([.alwaysEventually(.state),.all([.alwaysEventually(.state)])]))"))
        #expect(tokens.components(separatedBy: "_model.`claim`").count == 2)
        let start = try RecurringConjunction(configuredWith: .init())
        let next = try #require(start.successors().first).machine
        let properties = try start.temporalProperties()
        guard case .all(let outer) = try #require(properties[.recurring]), outer.count == 2,
              case .alwaysEventually(let zero) = outer[0],
              case .all(let inner) = outer[1], inner.count == 1,
              case .alwaysEventually(let one) = inner[0] else {
            Issue.record("Expected an outer recurrence and one inner recurrence")
            return
        }
        #expect(try zero(start.snapshot, start.snapshot))
        #expect(try !one(start.snapshot, start.snapshot))
        #expect(try !zero(next.snapshot, next.snapshot))
        #expect(try one(next.snapshot, next.snapshot))
    }

    @Test("empty temporal conjunction exports true and generates no predicate evaluator")
    func emptyConjunction() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [])
        spec.temporalProperties = [.init(name: "Empty", expr: .all([]))]
        let compilation = try spec.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let property = try #require(program.behavior.temporalProperties.first)
        #expect(property.expression.predicates.isEmpty)
        #expect(SwiftTLAExport.TLA.conjunction([]).text == "TRUE")
        let declarations = try authoredPropertyDeclarations("Empty", temporal: ".all([])")
        #expect(declarations.filter { !$0.isWhitespace }.contains(".all([])"))
        let properties = try RecurringConjunction(configuredWith: .init()).temporalProperties()
        guard case .all(let conditions) = try #require(properties[.empty]) else {
            Issue.record("The empty conjunction was lost")
            return
        }
        #expect(conditions.isEmpty)
    }
}
