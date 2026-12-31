import Foundation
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
        for getter in ["valid", "bounded"] {
            #expect(source.contains("_model.`\(getter)`"))
        }
        let selected = "if SwiftTLA._nativeSetContains(checking, .End), self.`finished`"
        #expect(source.contains("\(selected) { SwiftTLA._appendNativeOutcome(&result, .End) }"))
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

    private static let machineClauses = """
        @TLAModel struct Counter {
            let limit: Int
            private(set) var value = 0

            @Assumption var valid: Bool { limit > 0 }
            @Assumption var small: Bool { limit < 10 }
            @Constraint var admitted: Bool { value <= limit }
            @Constraint var beforeFive: Bool { value < 5 }
            @ActionConstraint func grows(next: Self) -> Bool { next.value >= value }
            @ActionConstraint func increasesAtMostOne(next: Self) -> Bool { next.value <= value + 1 }
            @Invariant var safe: Bool { value >= 0 }
            @Action mutating func increment() { value += 1 }
        }
        """

    private static func compileClauses(_ source: String) throws -> MacroCompilation {
        let file = Parser.parse(source: source)
        let declaration = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: declaration)
        try #require(checked.model != nil, "\(checked.unresolved)")
        return try ModelSourceCompiler.parseForExpansion(declaration, checked: checked).model
    }

    @Test func authoredMachineClausesKeepOffsetsAndIdentityWithoutLoweredExpressions() throws {
        let source = Self.machineClauses
        let model = try Self.compileClauses(source)
        func offset(_ marker: String) throws -> Int? {
            let range = try #require(source.range(of: marker))
            return source[..<range.lowerBound].utf8.count
        }
        let assumptions = try ["@Assumption var valid", "@Assumption var small"].map(offset)
        let constraints = try ["@Constraint var admitted", "@Constraint var beforeFive"].map(offset)
        let actionConstraints = try ["@ActionConstraint func grows", "@ActionConstraint func increasesAtMostOne"].map(offset)
        func expectClauses(_ compiled: MacroCompilation) {
            let behavior = compiled.program.behavior
            #expect(behavior.assumptions.map(\.sourceOffset) == assumptions)
            #expect(behavior.constraints.map(\.sourceOffset) == constraints)
            #expect(behavior.actionConstraints.map(\.sourceOffset) == actionConstraints)
            #expect((behavior.assumptions + behavior.constraints + behavior.actionConstraints).allSatisfy { $0.loweredQuery == nil })
        }
        expectClauses(model)
        let repeated = try Self.compileClauses(source)
        expectClauses(repeated)
        #expect(repeated.program.identity == model.program.identity)
        for (original, changed) in [
            ("limit > 0", "limit > 1"),
            ("value <= limit", "value >= limit"),
            ("next.value >= value", "next.value <= value"),
            ("value >= 0", "value >= 1")
        ] {
            let mutated = try Self.compileClauses(source.replacingOccurrences(of: original, with: changed))
            expectClauses(mutated)
            #expect(mutated.program.identity != model.program.identity, "Changing \(original) must invalidate the identity")
        }
    }

    @Test func authoredMachineClausesRequireMatchingGetterMetadata() throws {
        let model = try Self.compileClauses(Self.machineClauses)
        let authored = try #require(model.surface.authoredStruct)
        func generated(_ surface: GeneratedSurface) throws -> String {
            var emitter = SwiftEmitter(model: try MacroCompilation(program: model.program, surface: surface))
            return try emitter.propertyDeclarations(configurationParameters: "").map(\.description).joined(separator: "\n")
        }
        let source = try generated(model.surface)
        #expect(source.contains("return _model.`valid` && _model.`small`"))
        #expect(source.contains("return self.`admitted` && self.`beforeFive`"))
        #expect(source.contains("return source.`grows`(next: successor) && source.`increasesAtMostOne`(next: successor)"))
        var missing = model.surface
        missing.authoredStruct?.constraints = []
        #expect(throws: CompilationDiagnostic.self) { try generated(missing) }
        missing = model.surface
        missing.authoredStruct?.actionConstraints = []
        #expect(throws: CompilationDiagnostic.self) { try generated(missing) }
        missing = model.surface
        missing.authoredStruct?.assumptions = []
        #expect(throws: CompilationDiagnostic.self) { try generated(missing) }

        var crossed = model.surface
        crossed.authoredStruct?.constraints = authored.actionConstraints
        crossed.authoredStruct?.actionConstraints = authored.constraints
        #expect(throws: CompilationDiagnostic.self) { try generated(crossed) }
        var reordered = model.surface
        reordered.authoredStruct?.assumptions = Array(authored.assumptions.reversed())
        #expect(throws: CompilationDiagnostic.self) { try generated(reordered) }
    }

    @Test func statelessAssumptionsBindTheirGetters() throws {
        let declaration = try fixtureDeclaration(of: "EvenCapacity", in: "StructCheckingClauseFixtures.swift")
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let assumptions = model.program.behavior.assumptions
        try #require(assumptions.count == 2)
        #expect(assumptions.allSatisfy { $0.loweredQuery == nil })
        var emitter = SwiftEmitter(model: model)
        let source = try emitter.assumptionMembers().map(\.description).joined(separator: "\n")
        #expect(source.contains("evaluateAssumptions"))
        for (capacity, satisfied) in [(0, false), (1, false), (2, true)] {
            let evaluation = try EvenCapacity.evaluateAssumptions(configuration: .init(capacity: capacity))
            #expect(evaluation.satisfied == satisfied)
        }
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
        #expect(nonnegative.query?.checked == false)
        #expect(nonnegative.query?.access == "public ")
    }
}
