import Foundation
import UpstreamParity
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
        let module = try program.renderModule()
        #expect(module.symbolicActions == [action.id])
        #expect(module.renderedActions.isEmpty)
        #expect(module.renderedModuleSource.contains("Next == (\\E \(member) \\in 1..\(limit) : (\\E \(other) \\in 1..\(member) : select(\(member), \(other))))"))
        let fairness = try #require(module.renderedModuleSource.split(separator: "\n").first { $0.contains("WF_") })
        #expect(fairness.contains("\\A \(member) \\in 1..\(limit)"))
        #expect(fairness.contains("(\\E \(other) \\in 1..\(member) : select(\(member), \(other)))"))
        #expect(!module.renderedModuleSource.contains("select__"))
        #expect(throws: CompilationDiagnostic.self) { try compilation.productExport() }

        let limitKey = try #require(TLAStateProjection.Token(validating: "limit"))
        let config = try TLAStateProjection(validating: [.init(token: limitKey, value: .int(2))])
        let actual = try program.render(validation: nil, configuration: config)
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
        #expect(try immutable.renderModule().symbolicActions == [action.id])
        #expect(try immutable.render(validation: nil).actions.map(\.arguments) == [[.int(1)], [.int(2)]])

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
        let module = try program.renderModule().renderedModuleSource
        let definition = try #require(module.range(of: "\n\(profile.operatorName) ==\n"))
        let obligation = try #require(module[definition.upperBound...].split(separator: "\n").first { $0.contains("SF_") })
        #expect(obligation.contains("\\A actor_2 \\in 1..2"))
        #expect(obligation.contains("LET member == actor_2 IN"))
        #expect(obligation.contains("\\E actor \\in 1..member"))
        #expect(obligation.contains("actor_1(actor_2, actor)"))
        #expect(!obligation.contains("first("))

        var surface = GeneratedSurface(typeName: "FairnessActorScope")
        surface.namespace = true
        let members = try generatedMemberSource(for: MacroCompilation(program: program, surface: surface))
        let generated = "import SwiftTLA\nenum FairnessActorScope {\n\(members)\n}\n"
        let observation = try runExternalGeneratedConsumer(generated + #"""

            @main struct Probe {
                static func main() throws {
                    typealias Machine = FairnessActorScope.Machine
                    let start = try Machine.makeMachine()
                    let scenario = Machine.ValidationScenario.run("Profile", checking: [], deadlock: nil, fairness: .secondOnly)
                    let conditions = try scenario.fairnessConditions(on: start)
                    let one = Machine.Action.actor_1(member: 1, actor: 1)
                    let twoFirst = Machine.Action.actor_1(member: 2, actor: 1)
                    let twoSecond = Machine.Action.actor_1(member: 2, actor: 2)
                    let candidates: [Machine.Action] = [one, twoFirst, twoSecond,
                        .actor_1(member: 1, actor: 2), .first(actor: 1), .first(actor: 2)]
                    precondition(conditions.count == 2 && conditions.allSatisfy(\.isStrong))
                    let admitted = Set(conditions.map { condition in Set(candidates.filter(condition.matches)) })
                    precondition(admitted == [Set([one]), Set([twoFirst, twoSecond])])
                }
            }
            """#, packageInternal: true)
        try #require(observation.status == 0, "\(observation.output)")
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
