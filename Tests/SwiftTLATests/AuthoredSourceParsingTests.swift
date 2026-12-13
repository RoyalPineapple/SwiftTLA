import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLANativeCompiler
import Testing

struct AuthoredSourceParsingTests {
    private static let sourcePath =
        "Tests/Fixtures/GeneratedMachineDocumentation/Sources/GeneratedMachineDocumentation/NestedConditionals.swift"

    @Test("The disk compiler retains every condition and the final authored update")
    func retainsNestedAssignments() throws {
        let path = packageRoot().appendingPathComponent(Self.sourcePath)
        let model = try CompiledModel(contentsOf: path, declarationNamed: "NestedConditionals")
        let algorithm = try #require(model.parsedSpecification.sourceAlgorithms.first)
        let component = try #require(algorithm.model.components.first)
        guard case .step(let step) = component else {
            Issue.record("Expected the advance step")
            return
        }
        try #require(step.label.name == "advance")
        try #require(step.statements.count == 2 && step.statements.last == .stop)
        var nested = Array(step.statements.prefix(1))
        for _ in 1...18 {
            try #require(nested.count == 1)
            guard case .ifElse(_, let body, let otherwise) = nested[0] else {
                Issue.record("An authored conditional disappeared")
                return
            }
            #expect(otherwise.isEmpty)
            nested = body
        }
        #expect(nested == [.set(target: .root("value"), value: .int(42))])
        #expect(try model.render().actions.contains { $0.sourceName == "advance" })
    }

    @Test("Source beyond the parser policy is diagnosed before finding a model declaration")
    func reportsSourceNestingLimit() throws {
        let source = "let placeholder = " + String(repeating: "(", count: 300) + "0"
            + String(repeating: ")", count: 300) + "\nenum Deep {}"
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Deep")
            Issue.record("The over-limit Swift source was accepted")
        } catch {
            #expect(String(describing: error).contains("Swift source nesting limit of 256"), "\(error)")
        }
    }

    @Test("Resolved type spelling retains twenty-four levels of nested array shape")
    func resolvesNestedTypeSpelling() throws {
        var resolved = try SourceTypeResolver().resolve(String(repeating: "[", count: 24) + "Int"
            + String(repeating: "]", count: 24))
        for _ in 0..<24 {
            guard case .array(let element) = resolved else {
                Issue.record("Lost an authored array wrapper")
                return
            }
            resolved = element
        }
        #expect(resolved == .int)
    }

    @Test("An attached declaration recovered by SwiftParser cannot reach lowering")
    func rejectsRecoveredDeclaration() throws {
        var parser = Parser("""
        enum Recovered {
            struct State { var value = 0 }
            enum Action: String, CaseIterable { case advance }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    Do(Action.advance) { state.value.set(8 }
                }
            }
        }
        """, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        let declaration = try #require(file.statements.first?.item.as(EnumDeclSyntax.self))
        try #require(declaration.hasError)
        do {
            _ = try CompiledModel(declaration: declaration)
            Issue.record("The compiler accepted the recovered assignment")
        } catch {
            #expect(String(describing: error).contains("malformed Swift source"), "\(error)")
        }
    }
}
