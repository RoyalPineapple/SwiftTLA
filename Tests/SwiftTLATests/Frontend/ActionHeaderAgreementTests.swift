import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompiler
import SwiftTLAGateCore
import Testing

struct ActionHeaderAgreementTests {
    private func declaration(_ source: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
    }

    @Test func renamedParameterizedActionRetainsItsCheckedFairness() throws {
        let source = """
            @TLAModel struct Counter {
                private(set) var value = 0
                @TLAName("Advance") @Fair(.strong, .each) @Action mutating func advance(@In(1...2) by amount: Int) throws {
                    try #when(value < 3)
                    value += amount
                }
            }
            """
        let syntax = try declaration(source)
        let declared = Gate.check(declaration: syntax)
        try #require(declared.diagnostics.isEmpty && declared.unresolved.isEmpty)
        let fromDeclaration = try #require(declared.model)
        let module = Gate.check(source: source, file: "Counter.swift")
        try #require(module.diagnostics.isEmpty, "\(module.diagnostics)")
        let fromModule = try #require(module.models.first)
        for model in [fromDeclaration, fromModule] {
            try #require(model.actions.count == 1)
            let action = try #require(model.actions.first)
            #expect(action.name == Name("advance", tla: "Advance"))
            #expect(action.fairness == .strongEach)
            #expect(action.fairnessProjection == nil)
            let input = try #require(action.parameters.first)
            #expect(input.name.swift == "amount")
            #expect(input.type == .int)
            guard case .members(let domain) = input.domain else {
                Issue.record("Expected the declared @In domain")
                return
            }
            #expect(domain.type == .set(.int))
            #expect(domain.readFields.isEmpty)
        }
        let expansion = try ModelSourceCompiler.parseForExpansion(syntax)
        let compiled = expansion.model.program
        let action = try #require(compiled.behavior.actions.first)
        #expect(action.declaration.name == "Advance")
        #expect(action.renderedName == "Advance")
        let binding = try #require(action.bindings.first)
        #expect(compiled.bindingTypes[binding.binder] == .int)
        try #require(compiled.behavior.fairness.count == 1)
        let fairness = try #require(compiled.behavior.fairness.first)
        #expect(fairness.scope == .eachAction(action.id))
        #expect(fairness.isStrong)
        let surface = try #require(expansion.model.surface.authoredStruct)
        #expect(surface.actions["advance"]?.labels == ["by"])
    }

    @Test(arguments: [
        ("@Fair(.each) @Action mutating func advance() { value += 1 }", ".each"),
        ("@Action mutating func advance<T>() { value += 1 }", "generic"),
        ("@Action func advance() {}", "mutating"),
        ("@Action static func advance() {}", "mutating"),
        ("@Action mutating func advance() async { value += 1 }", "synchronous"),
        ("@Action(fairness: .weak) mutating func advance() { value += 1 }", "@Fair"),
        (#"@Action("Advance") mutating func advance() { value += 1 }"#, "@TLAName")
    ])
    func rejectsInvalidActionHeadersEvenWithAnUnresolvedSibling(member: String, marker: String) throws {
        for sibling in ["", "private(set) var unresolved: MissingSibling = .value"] {
            let source = """
                @TLAModel struct Counter {
                    private(set) var value = 0
                    \(sibling)
                    \(member)
                }
                """
            let syntax = try declaration(source)
            let declared = Gate.check(declaration: syntax)
            #expect(declared.model == nil)
            #expect(declared.diagnostics.contains { $0.message.contains(marker) }, "\(declared.diagnostics)")
            let module = Gate.check(source: source, file: "Counter.swift")
            #expect(module.models.isEmpty)
            #expect(module.diagnostics.contains { $0.message.contains(marker) }, "\(module.diagnostics)")
            let diagnostic = try #require(throws: SourceParseDiagnostic.self) {
                _ = try ModelSourceCompiler.parseForExpansion(syntax)
            }
            #expect(diagnostic.message.contains(marker), "\(diagnostic.message)")
        }
    }
}
