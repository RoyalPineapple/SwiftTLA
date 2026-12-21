import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate

struct NativeClaimBindingTests {
    @Test func aMissingGetterCannotFallBackToEvaluatingTheLoweredExpression() throws {
        let file = Parser.parse(source: """
            @TLAModel struct Counter {
                let limit: Int
                private(set) var value = 0
                @Assumption var valid: Bool { limit > 0 }
                @TLAName("Bound") @Invariant var bounded: Bool { value <= limit }
                @TLAName("End") @Reachable var finished: Bool { value == limit }
                @Action mutating func increment() { value += 1; assert(value > 0) }
            }
            """)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        try #require(checked.model != nil, "\(checked.unresolved)")
        let model = try ModelSourceCompiler.parseForExpansion(declaration, checked: checked).model
        func generated(_ surface: GeneratedSurface) throws -> String {
            var emitter = SwiftEmitter(model: try MacroCompilation(program: model.program, surface: surface))
            return try emitter.propertyDeclarations(configurationParameters: "").map(\.description).joined(separator: "\n")
        }
        let source = try generated(model.surface)
        #expect(source.contains("func _assertion"))
        for getter in ["valid", "bounded", "finished"] {
            #expect(source.contains("_model.`\(getter)`"))
        }
        var missing = model.surface
        missing.authoredStruct?.invariants = [:]
        #expect(throws: CompilationDiagnostic.self) { try generated(missing) }
        missing = model.surface
        missing.authoredStruct?.reachable = [:]
        #expect(throws: CompilationDiagnostic.self) { try generated(missing) }
        missing = model.surface
        missing.authoredStruct?.assumptions = []
        #expect(throws: CompilationDiagnostic.self) { try generated(missing) }
    }
}
