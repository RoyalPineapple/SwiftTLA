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

    @Test func authoredClaimsRetainTheirOwnNamesAndTransitiveInputDependencies() throws {
        let file = Parser.parse(source: """
            @TLAModel struct Counter {
                private(set) var value = 0

                @TLAName("Advance") @Action mutating func add() throws {
                    try #when(value < 2)
                    value += 1
                }

                private var addAvailable: Bool { isEnabled(.action(.add)) }
                private func canProgress() -> Bool { addAvailable }

                @TLAName("PrivateClaim") @Invariant private var hidden: Bool { canProgress() }
                @TLAName("PublicGoal") @Reachable public var goal: Bool { canProgress() }
                @TLAName("PublicClaim") @Invariant public var nonnegative: Bool { value >= 0 }
            }
            """)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let authored = try #require(model.surface.authoredStruct)
        #expect(model.surface.actionCases["Advance"]?.name == "add")
        #expect(Set(authored.invariants.keys) == ["PrivateClaim", "PublicClaim"])
        #expect(Set(authored.reachable.keys) == ["PublicGoal"])

        let hidden = try #require(authored.invariants["PrivateClaim"])
        #expect(hidden.getter == "hidden")
        #expect(hidden.enabledInputs == Set(["add"]))
        #expect(hidden.query == nil)

        let goal = try #require(authored.reachable["PublicGoal"])
        #expect(goal.getter == "goal")
        #expect(goal.enabledInputs == Set(["add"]))
        #expect(goal.query == nil)

        let nonnegative = try #require(authored.invariants["PublicClaim"])
        #expect(nonnegative.getter == "nonnegative")
        #expect(nonnegative.enabledInputs == Set<String>())
        #expect(nonnegative.query?.context == .value)
        #expect(nonnegative.query?.access == "public ")
    }
}
