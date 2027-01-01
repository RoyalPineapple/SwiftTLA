import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import Testing
@testable import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate

struct NativeClaimBindingTests {
    @Test func claimsCallTheirAuthoredGetters() throws {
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
        let emitter = SwiftEmitter(model: model)
        let source = try emitter.propertyDeclarations(configurationParameters: "").map(\.description).joined(separator: "\n")
        #expect(source.contains("func _assertion"))
        for getter in ["valid", "bounded"] {
            #expect(source.contains("_model.`\(getter)`"))
        }
        let selected = "if SwiftTLA._nativeSetContains(checking, .End), self.`finished`"
        #expect(source.contains("\(selected) { SwiftTLA._appendNativeOutcome(&result, .End) }"))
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

    @Test func authoredMachineClausesKeepTheirOrderAndIdentity() throws {
        let source = Self.machineClauses
        let model = try Self.compileClauses(source)
        let checked = try checkedModel(source: source, declaration: "Counter")
        func names(_ role: SwiftTLACheckedModel.Model.Claim.Role) -> [String] {
            checked.claims.filter { $0.role == role }.map(\.name.swift)
        }
        #expect(names(.assumption) == ["valid", "small"])
        #expect(names(.constraint) == ["admitted", "beforeFive"])
        #expect(names(.actionConstraint) == ["grows", "increasesAtMostOne"])
        let spans = checked.claims.map(\.span.utf8.lowerBound)
        #expect(spans == spans.sorted())
        func identity(_ compiled: MacroCompilation) throws -> CompilationIdentity {
            try generatedIdentity(in: generatedMemberSource(for: compiled))
        }
        let repeated = try Self.compileClauses(source)
        #expect(try identity(repeated) == identity(model))
        for (original, changed) in [
            ("limit > 0", "limit > 1"),
            ("value <= limit", "value >= limit"),
            ("next.value >= value", "next.value <= value"),
            ("value >= 0", "value >= 1")
        ] {
            let mutated = try Self.compileClauses(source.replacingOccurrences(of: original, with: changed))
            #expect(try identity(mutated) != identity(model), "Changing \(original) must invalidate the identity")
        }
    }

    @Test func authoredMachineClausesCallTheirGetters() throws {
        let model = try Self.compileClauses(Self.machineClauses)
        let emitter = SwiftEmitter(model: model)
        let source = try emitter.propertyDeclarations(configurationParameters: "").map(\.description).joined(separator: "\n")
        #expect(source.contains("return _model.`valid` && _model.`small`"))
        #expect(source.contains("return self.`admitted` && self.`beforeFive`"))
        #expect(source.contains("return source.`grows`(next: successor) && source.`increasesAtMostOne`(next: successor)"))
    }

    @Test func statelessAssumptionsBindTheirGetters() throws {
        let declaration = try fixtureDeclaration(of: "EvenCapacity", in: "StructCheckingClauseFixtures.swift")
        let model = try ModelSourceCompiler.parseForExpansion(declaration).model
        let emitter = SwiftEmitter(model: model)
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
        let checked = try #require(Gate.check(declaration: declaration).model)
        func enabledInputs(_ claim: String) -> Set<String>? {
            checked.claimDependencies.first { $0.name.tla == claim }
                .map { Set($0.inputs.enabled.map { checked.actions[$0.index].name.unescapedSwift }) }
        }

        let hidden = try #require(authored.invariants["PrivateClaim"])
        #expect(hidden.getter == "hidden")
        #expect(enabledInputs("PrivateClaim") == Set(["add"]))
        #expect(hidden.query == nil)

        let goal = try #require(authored.reachable["PublicGoal"])
        #expect(goal.getter == "goal")
        #expect(enabledInputs("PublicGoal") == Set(["add"]))
        #expect(goal.query == nil)

        let nonnegative = try #require(authored.invariants["PublicClaim"])
        #expect(nonnegative.getter == "nonnegative")
        #expect(enabledInputs("PublicClaim") == Set<String>())
        #expect(nonnegative.query?.checked == false)
        #expect(nonnegative.query?.access == "public ")
    }
}
