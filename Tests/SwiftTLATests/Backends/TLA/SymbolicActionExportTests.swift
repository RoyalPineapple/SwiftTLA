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
        let reference = ParameterReference(name: "limit")
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .integerRange(.int(1), .parameter(reference)), generatedSwiftType: "Int"),
                ActionBinding(name: "other", domain: .integerRange(.int(1), .variable("member")), generatedSwiftType: "Int")
            ])
        ])
        spec.parameters = [.init(reference: reference, swiftType: "Int", domain: .integerRange(.int(0), .int(3)))]
        spec.fairness = [.weakFairnessEachActionGroup(["select"])]
        let compilation = try spec.compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(program.behavior.actions.first)
        let member = try #require(program.binderNames[action.bindings[0].binder])
        let other = try #require(program.binderNames[action.bindings[1].binder])
        let parameter = try #require(program.layout.parameters.first)
        let limit = try #require(program.binderNames[parameter.binder])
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
        #expect(text.contains("Next == \\E \(member) \\in 1..\(limit) : \\E \(other) \\in 1..\(member) : select(\(member), \(other))"))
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

    @Test("export metadata rejects domains that read machine state")
    func rejectsStateDependentMetadata() throws {
        let spec = canonicalTestSpec(variables: [("value", .value(.int(1)))], actions: [
            ("select", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .integerRange(.int(1), .variable("value")), generatedSwiftType: "Int")
            ])
        ])
        do {
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: spec.compile()))
            Issue.record("A mutable action domain was accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "actions.select.bindings.member.domain")
            #expect(diagnostic.expected == "an immutable domain independent of machine state")
            #expect(diagnostic.actual == "stateVariable")
        }
    }

    @Test("The program seal rejects a state read through a domain helper")
    func rejectsIndirectMutableActionDomain() throws {
        func spec(bound: StateExpr) -> TLASpec {
            let outer = StateExpr.operatorApplication(.reference("OuterBound", arity: 0), [])
            let inner = StateExpr.operatorApplication(.reference("InnerBound", arity: 0), [])
            return canonicalTestSpec(variables: [("value", .value(.int(2)))], actions: [
                ("select", .assign(.named("value"), .variable("member")), [
                    ActionBinding(name: "member", domain: .integerRange(.int(1), outer), generatedSwiftType: "Int")
                ])
            ], formalOperatorDefinitions: [
                .init(name: "OuterBound", parameters: [], body: inner),
                .init(name: "InnerBound", parameters: [], body: bound)
            ])
        }

        let immutable = try Pipeline.typedIR(spec(bound: .int(2)).compile(), types: SourceTypeResolver())
        let action = try #require(immutable.behavior.actions.first)
        let member = try #require(immutable.binderNames[action.bindings[0].binder])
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
        #expect(fixed.tlaBundle.tla.contains("Next == \\E \(member) \\in 1..outerBound : select(\(member))"))
        #expect(fixed.actions.map(\.arguments) == [[.int(1)], [.int(2)]])

        // A state-dependent domain can be quantified in Next, but it cannot
        // supply one fixed list of labels for the comparison's trace reader.
        let changing = try input("value")
        #expect(throws: EvidenceFormatError.invalidField(record: "member", field: "finite action domain")) {
            try CheckedGraphSpecification(result: changing, declaration: "Bounds")
        }

        let lowered = try spec(bound: .variable("value")).compile()
        do {
            _ = try Pipeline.typedIR(lowered, types: SourceTypeResolver())
            Issue.record("The seal accepted a mutable action domain through two helper calls")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedGeneratedValueShape)
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "actions.select.bindings.member.domain")
            #expect(diagnostic.expected == "an immutable domain independent of machine state")
            #expect(diagnostic.actual == "stateVariable")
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
        let population = StateExpr.integerRange(.int(1), .int(2))
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("first", .assign(.named("value"), .variable("actor")), [
                ActionBinding(name: "actor", domain: population, generatedSwiftType: "Int")
            ]),
            ("actor_1", .assign(.named("value"), .variable("actor")), [
                ActionBinding(name: "member", domain: population, generatedSwiftType: "Int"),
                ActionBinding(name: "actor", domain: .integerRange(.int(1), .variable("member")), generatedSwiftType: "Int")
            ])
        ], fairness: [.strongFairnessEachActionGroup(["first", "actor_1"])])
        spec.fairnessProfiles = [.init(name: "secondOnly", excludedLabels: [.init(name: "first")])]
        let program = try Pipeline.typedIR(spec.compile(), types: SourceTypeResolver())
        let profile = try #require(program.behavior.fairnessProfiles.first)
        let condition = try #require(profile.fairness.first)
        #expect(condition.isStrong)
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

    @Test("grouped fairness rejects actions with different process populations")
    func rejectsMismatchedFairnessPopulations() throws {
        var spec = canonicalTestSpec(variables: [("value", .value(.int(0)))], actions: [
            ("first", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .setLiteral([.int(0)]), generatedSwiftType: "Int")
            ]),
            ("second", .assign(.named("value"), .variable("member")), [
                ActionBinding(name: "member", domain: .setLiteral([.int(1)]), generatedSwiftType: "Int")
            ])
        ])
        spec.fairness = [.weakFairnessEachActionGroup(["first", "second"])]
        do {
            _ = try spec.compile()
            Issue.record("Mismatched fairness populations were accepted")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.stage == .binding)
            #expect(diagnostic.expected == "actions over the same process population")
        }
    }
}
