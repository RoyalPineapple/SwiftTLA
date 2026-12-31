import Foundation
@testable import UpstreamParity
import SwiftTLAExport
import SwiftTLAGateCore
import SwiftTLACompilerSupport
import Testing
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct SymbolicActionExportTests {
    @Test("configured action domains export symbolic quantifiers and concrete invocation metadata")
    func exportsConfiguredDomain() throws {
        let result = Gate.check(source: """
            @TLAModel struct ConfiguredDomain {
                let limit: Int
                private(set) var value = 0
                @Action mutating func select(@In(1...limit) member: Int, @In(1...member) other: Int) { value = member }
                @Fairness func progress(@In(1...limit) person: Int) -> FairnessRule<Action> {
                    .weak(anyOf: [.select(member: person)])
                }
            }
            """, file: "ConfiguredDomain.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let text = try #require(result.models.first).exported().tla
        // The export chooses the binders; only their roles are fixed: `other` ranges up to `member`, and both are
        // passed to `select` in order.
        let next = try #require(text.firstMatch(of: /Next == \\E (\w+) \\in 1\.\.limit : \\E (\w+) \\in 1\.\.(\w+) : select\((\w+), (\w+)\)/))
        #expect(next.output.3 == next.output.1 && next.output.4 == next.output.1 && next.output.5 == next.output.2)
        #expect(text.contains(#"\A participant \in 1..limit : WF_value(progress(participant))"#))
        #expect(text.contains(#"progress(participant) == \E other \in 1..participant : select(participant, other)"#))
        #expect(!text.contains("select__"))
        #expect(throws: EvidenceFormatError.invalidField(record: "ConfiguredDomain", field: "unsupported comparison start")) {
            try CheckedGraphSpecification(result: result, declaration: "ConfiguredDomain")
        }
        let limitKey = try #require(TLAStateProjection.Token(validating: "limit"))
        let config = try TLAStateProjection(validating: [.init(token: limitKey, value: .int(2))])
        let actual = try CheckedGraphSpecification(result: result, declaration: "ConfiguredDomain", settings: config)
        #expect(actual.tlaBundle.cfg.contains("CONSTANT limit = 2"))
        #expect(actual.actions.map(\.arguments) == [[.int(1), .int(1)], [.int(2), .int(1)], [.int(2), .int(2)]])
        #expect(actual.actions.map(\.renderedName) == ["select(1, 1)", "select(2, 1)", "select(2, 2)"])
    }

    @Test("An action domain read through helpers exports its quantifier, and a state-dependent one has no fixed labels")
    func exportsDomainReadThroughHelpers() throws {
        func input(_ bound: String) throws -> Gate.Result {
            let result = Gate.check(source: """
                @TLAModel struct Bounds {
                    private(set) var value = 2
                    private var innerBound: Int { \(bound) }
                    private var outerBound: Int { innerBound }
                    @Action mutating func select(@In(1...outerBound) member: Int) { value = member }
                }
                """, file: "Bounds.swift")
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            return result
        }
        let fixed = try CheckedGraphSpecification(result: input("2"), declaration: "Bounds")
        let next = try #require(fixed.tlaBundle.tla.firstMatch(of: /Next == \\E (\w+) \\in 1\.\.outerBound : select\((\w+)\)/))
        #expect(next.output.2 == next.output.1)
        #expect(fixed.actions.map(\.arguments) == [[.int(1)], [.int(2)]])

        // A state-dependent domain can be quantified in Next, but it cannot
        // supply one fixed list of labels for the comparison's trace reader.
        let changing = try input("value")
        #expect(throws: EvidenceFormatError.invalidField(record: "member", field: "finite action domain")) {
            try CheckedGraphSpecification(result: changing, declaration: "Bounds")
        }
    }

    @Test("per-instance fairness rejects mutable populations before rendering")
    func rejectsMutableFairnessDomain() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(1)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .integerRange(.int(1), .variable("value")), generatedSwiftType: "Int")
            ])
        ])
        for fairness in [FairnessCondition.weakFairnessEachAction("select"), .strongFairnessEachAction("select")] {
            spec.fairness = [fairness]
            do {
                _ = try spec.compile()
                Issue.record("Mutable fairness population was accepted")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.stage == .lowering)
                #expect(diagnostic.expected == "immutable per-instance fairness domains")
            }
        }
    }

    @Test("An excluded first turn keeps the actor population and a dependent suffix cannot capture it")
    func dependentFairnessSuffixAfterExclusion() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Exclusion {
                private(set) var value = 0
                @Action mutating func first(@In(1...2) actor: Int) { value = actor }
                @Action mutating func actor_1(@In(1...2) member: Int, @In(1...member) actor: Int) { value = actor }
                @Fairness func progress(@In(1...2) actor: Int) -> FairnessRule<Action> {
                    .strong(anyOf: [.first(actor: actor), .actor_1(member: actor)])
                }
                @Fairness var secondOnly: FairnessRule<Action> { .excluding([.first]) }
            }
            """, declaration: "Exclusion")
        let obligation = try turn.definition("secondOnly")
        let rule = try #require(turn.bundle.tla.split(separator: "\n").first { $0.hasPrefix("ProfileGroup") })
        let group = try #require(rule.split(separator: "(").first)
        let participant = try #require(rule.split(separator: "(").dropFirst().first?.split(separator: ")").first)
        #expect(participant != "actor")
        #expect(obligation.contains("\\A \(participant) \\in 1..2 : SF_value(\(group)(\(participant)))"))
        #expect(rule.contains("\\E actor \\in 1..\(participant) : actor_1(\(participant), actor)"))
        #expect(!rule.contains("first("))
        #expect(try turn.definition("progress").contains("first("))
    }
}
