import CompilerFixtures
import UpstreamParity
import SwiftTLACompilerSupport
import Testing
import Foundation
import SwiftTLAMacros
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ProcessFairnessExemptionTests {
    @Test("an outstanding request can stutter forever unless its grant is weakly fair")
    func reportWaitingLock() throws {
        let scenarios = try WaitingLockModel.Machine.validationScenarios()
        let fair = try #require(scenarios.first { $0.name == "weakGrant" }).checkReport(maximumStates: 10)
        let empty = try #require(scenarios.first { $0.name == "noFairness" }).checkReport(maximumStates: 10)
        guard case .exhausted(let fairGraph) = fair.outcome, case .exhausted(let emptyGraph) = empty.outcome else {
            Issue.record("Expected complete graphs for both configurations")
            return
        }
        #expect(fairGraph.initialStates == emptyGraph.initialStates)
        #expect(fairGraph.transitions.keys == emptyGraph.transitions.keys)
        for (state, edges) in fairGraph.transitions {
            #expect(emptyGraph.transitions[state]?.map(\.action) == edges.map(\.action))
            #expect(emptyGraph.transitions[state]?.map(\.target) == edges.map(\.target))
        }
        #expect(fairGraph.behavior == emptyGraph.behavior)
        #expect(fair.checking.properties == empty.checking.properties)
        #expect(fair.context.scenario?.selectedFairnessProfile == nil)
        #expect(empty.context.scenario?.selectedFairnessProfile == "noGrantAssumption")
        #expect(fair.context.suppliedFairness?.map(\.isStrong) == [false])
        #expect(empty.context.suppliedFairness?.isEmpty == true)
        #expect(fair.effectiveFairness?.map(\.isStrong) == [false])
        #expect(empty.effectiveFairness?.isEmpty == true)
        #expect(fairGraph.temporalResults[.eventuallyOwns]?.status == .satisfied)
        let violation = try #require(emptyGraph.temporalResults[.eventuallyOwns])
        #expect(violation.status == .violated)
        let lasso = try #require(violation.witness)
        #expect(lasso.cycle.first == lasso.cycle.last)
        #expect(lasso.cycle.allSatisfy { !$0.state.bobOwns })
        #expect(!lasso.cycleActions.isEmpty && lasso.cycleActions.allSatisfy { $0 == nil })
        #expect(empty.description.contains("Checked fair cycle"))
        #expect(empty.description.contains("unchanged (implicit stutter)"))

        let compiler = try compiledFixture(WaitingLockModel.self, in: "ProcessFairnessExemptionFixtures.swift")
        let withoutFairness = try compiler.render(validation: #require(scenarios.first { $0.name == "noFairness" }))
        let plusCal = try withoutFairness.plusCalBundle(checking: [], checkDeadlock: false)
        #expect(plusCal.cfg.hasPrefix("SPECIFICATION Spec\n"))
        #expect(plusCal.tla.contains("grantBob:-"))
        let spec = try #require(plusCal.tla.range(of: "\nSpec ==\n"))
        let end = try #require(plusCal.tla.range(of: "\\* END TRANSLATION"))
        try #require(spec.upperBound < end.lowerBound)
        #expect(!plusCal.tla[spec.upperBound..<end.lowerBound].contains("WF_"))
    }

    @Test("a validation scenario can select a narrower fairness obligation without changing actions")
    func scenarioFairnessSelection() throws {
        let scenarios = try ScenarioFairnessSelectionModel.Machine.validationScenarios()
        #expect(scenarios.map(\.name) == ["strict", "relaxed", "noFairness"])
        let strictReport = try scenarios[0].checkReport(maximumStates: 10)
        let relaxedReport = try scenarios[1].checkReport(maximumStates: 10)
        guard case .exhausted(let strict) = strictReport.outcome,
              case .exhausted(let relaxed) = relaxedReport.outcome else {
            Issue.record("Expected both scenarios to exhaust")
            return
        }
        for (scenario, report) in zip(scenarios, [strictReport, relaxedReport]) {
            let start = try #require(scenario.initialMachines().first)
            let scopes = try scenario.fairnessConditions(on: start)
            #expect(report.effectiveFairness?.map(\.name) == scopes.map(\.name))
            #expect(report.effectiveFairness?.map(\.isStrong) == scopes.map(\.isStrong))
            #expect(report.effectiveFairness?.map(\.usesProjection) == scopes.map { $0.changes != nil })
        }
        #expect(strictReport.description.contains("SATISFIED"))
        #expect(relaxedReport.description.contains("Checked fair cycle"))
        #expect(relaxedReport.description.contains("unchanged (implicit stutter)"))
        let limited = try scenarios[0].checkReport(maximumStates: 1)
        #expect(limited.description.contains("UNDETERMINED"))
        #expect(strict.temporalResults[.Entered]?.status == .satisfied)
        #expect(relaxed.temporalResults[.Entered]?.status == .violated)
        struct Edge: Hashable {
            let source: ScenarioFairnessSelectionModel.Machine.Snapshot
            let action: ScenarioFairnessSelectionModel.Action
            let target: ScenarioFairnessSelectionModel.Machine.Snapshot
        }
        func edges(_ graph: ReachabilityGraph<ScenarioFairnessSelectionModel.Machine>) -> Set<Edge> {
            Set(graph.transitions.flatMap { source, outgoing in
                outgoing.map { Edge(source: source, action: $0.action, target: $0.target) }
            })
        }
        #expect(strict.initialStates == relaxed.initialStates)
        #expect(edges(strict) == edges(relaxed))
        let compiler = try compiledFixture(ScenarioFairnessSelectionModel.self, in: "ProcessFairnessExemptionFixtures.swift")
        let strictRender = try compiler.render(validation: scenarios[0])
        let relaxedRender = try compiler.render(validation: scenarios[1])
        #expect(strictRender.tlaBundle.tla == relaxedRender.tlaBundle.tla)
        #expect(strictRender.tlaBundle.cfg.contains("SPECIFICATION Spec"))
        #expect(relaxedRender.tlaBundle.cfg.contains("SPECIFICATION SwiftTLAProfile0"))
        #expect(relaxedRender.tlaBundle.tla.contains("SwiftTLAProfile0 =="))
        func obligations(in rendered: RenderedSpecification) throws -> [Substring] {
            let plusCal = try rendered.plusCalBundle()
            #expect(plusCal.cfg.hasPrefix("SPECIFICATION Spec\n"))
            guard let spec = plusCal.tla.range(of: "\nSpec ==\n") else {
                Issue.record("The bundled PlusCal translation has no Spec definition")
                return []
            }
            return plusCal.tla[spec.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
                .prefix(while: { !$0.isEmpty && !$0.hasPrefix("\\*") }).filter { $0.contains("WF_") }
        }
        let strictObligations = try obligations(in: strictRender)
        let relaxedObligations = try obligations(in: relaxedRender)
        #expect(strictObligations.count == 1 && relaxedObligations.count == 1)
        let strictObligation = try #require(strictObligations.first)
        let relaxedObligation = try #require(relaxedObligations.first)
        #expect(strictObligation.contains("ncs(_process)"))
        #expect(!relaxedObligation.contains("ncs(_process)"))
        #expect(relaxedObligation.contains("cs(_process)"))
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(ScenarioFairnessSelectionModel.self, in: "ProcessFairnessExemptionFixtures.swift")))
        let profile = try #require(program.behavior.fairnessProfiles.first)
        let module = try program.renderModule().renderedModuleSource
        let variables = program.layout.variables.map(\.formalName)
        let frame = variables.count == 1 ? variables[0] : "<<\(variables.joined(separator: ", "))>>"
        for name in ["Spec", profile.operatorName] {
            let prefix = "\(name) ==\n  /\\ Init\n  /\\ [][Next]_\(frame)\n"
            try #require(module.components(separatedBy: prefix).count == 2)
        }
    }

    @Test("A profile omitting all process turns removes the obligation without removing edges")
    func omitsAllProcessTurnFairness() throws {
        typealias Machine = ScenarioFairnessSelectionModel.Machine
        let active = try Machine.makeMachine()
        let run = try #require(try Machine.validationScenarios().first { $0.name == "noFairness" })
        let start = try #require(try run.initialMachines().first)
        #expect(start.snapshot == active.snapshot)
        #expect(try run.fairnessConditions(on: start).isEmpty)
        let actual = try start.successors()
        let expected = try active.successors()
        #expect(actual.map(\.action) == expected.map(\.action))
        #expect(actual.map { $0.machine.snapshot } == expected.map { $0.machine.snapshot })
        let compiler = try compiledFixture(ScenarioFairnessSelectionModel.self, in: "ProcessFairnessExemptionFixtures.swift")
        let unfiltered = try compiler.render()
        let filtered = try compiler.render(validation: run)
        #expect(filtered.actions == unfiltered.actions)
        #expect(filtered.tlaBundle.root.tla == unfiltered.tlaBundle.root.tla)
        #expect(filtered.tlaBundle.cfg.contains("SPECIFICATION SwiftTLAProfile1"))
        let definition = try #require(filtered.tlaBundle.root.tla.range(of: "\nSwiftTLAProfile1 ==\n"))
        let rules = filtered.tlaBundle.root.tla[definition.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(while: { !$0.isEmpty })
        #expect(!rules.contains { $0.contains("WF_") || $0.contains("SF_") })
    }

    @Test("process fairness is one obligation over all eligible atomic steps")
    func groupedProcessFairness() throws {
        let machine = try ProcessFairnessGroupModel.Machine.makeMachine()
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 1)
        let first = try #require(machine.successors().first)
        let second = try #require(first.machine.successors().first)
        #expect(conditions[0].matches(first.action))
        #expect(conditions[0].matches(second.action))
        let rendered = try compiledFixture(ProcessFairnessGroupModel.self, in: "ProcessFairnessExemptionFixtures.swift").render()
        let obligations = rendered.tlaBundle.root.tla.split(separator: "\n").filter { $0.contains("WF_") }
        #expect(obligations.count == 1)
        #expect(obligations[0].contains("first"))
        #expect(obligations[0].contains("second"))
        #expect(obligations[0].contains("\\/"))
    }

    @Test("an exempt entry step permits a generated-machine stuttering counterexample")
    func exemptEntry() throws {
        let machine = try ProcessFairnessExemptionModel.Machine.makeMachine()
        let native = try ReachabilityGraph(initialMachines: [machine], maximumStates: 10,
            checking: .init(properties: [.Entered], checkDeadlock: false))
        #expect(native.transitions.count == 4)
        let result = try #require(native.temporalResults[.Entered])
        #expect(result.status == .violated)
        let witness = try #require(result.witness)
        #expect(witness.cycle == [machine.snapshot, machine.snapshot])
        #expect(witness.cycleActions == [nil])
        #expect(try machine.fairnessConditions().count == 1)
        let rendered = try compiledFixture(ProcessFairnessExemptionModel.self, in: "ProcessFairnessExemptionFixtures.swift").render()
        let fairness = rendered.tlaBundle.tla.split(separator: "\n").filter { $0.contains("WF_") }.joined()
        #expect(fairness.contains("WF_<<entered, pc>>"))
        #expect(fairness.contains("cs(_process)"))
        #expect(!fairness.contains("ncs__0"))
        let plusCal = try rendered.plusCalBundle().root.tla
        #expect(plusCal.contains("fair process"))
        #expect(plusCal.contains("ncs:- while"))
    }

    @Test("weak and strong exemptions retain transitions and narrow the process obligation")
    func policyAndTransitions() throws {
        typealias Step = ProcessFairnessExemptionModel.Step
        let policies: [(ProcessFairness, ProcessFairness, ProcessFairness)] = [
            (.weak, .weak(excluding: [Step.ncs]), .weak(excluding: [Step]())),
            (.strong, .strong(excluding: [Step.ncs]), .strong(excluding: [Step]()))
        ]
        for (inherited, excluded, empty) in policies {
            func specification(_ policy: ProcessFairness) -> TLASpec {
                TLASpec("FairnessPolicies") {
                    Algorithm("FairnessPolicies") {
                        Each(SetExpr<Int>.literal(0), fairness: policy) { _ in
                            Do(Step.ncs) { Goto(Step.cs) }
                            Do(Step.cs) { Goto(Step.ncs) }
                        }
                    }
                }
            }
            let normal = try specification(inherited).loweredSourceModel()
            let exempt = try specification(excluded).loweredSourceModel()
            #expect(try specification(empty).loweredSourceModel().fairness == normal.fairness)
            #expect(normal.actions.map(\.body) == exempt.actions.map(\.body))
            #expect(normal.variables.map(\.initialization) == exempt.variables.map(\.initialization))
            #expect(normal.fairness.count == 1)
            #expect(exempt.fairness.count == 1)
            #expect(try #require(normal.fairness.first).description.contains("ncs \\/ cs"))
            #expect(try #require(exempt.fairness.first).description.contains("cs"))
            #expect(!exempt.fairness[0].description.contains("ncs"))
            let plusCal = try specification(excluded).compile().productExport().plusCalBundle().root.tla
            #expect(plusCal.contains("ncs:-"))
            #expect(!plusCal.split(separator: "\n").contains {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("cs:-")
            })
        }
    }

    @Test("duplicate and unknown exemptions fail instead of silently changing fairness")
    func invalidExemptions() {
        typealias Step = ProcessFairnessExemptionModel.Step
        for (labels, expected) in [([Step.ncs, .ncs], AlgorithmDiagnosticCode.duplicateFairnessExemption),
                                   ([Step.missing], .invalidFairnessExemption)] {
            let algorithm = Algorithm("InvalidFairnessExemption") {
                Each(Set<Int>([0]), fairness: .weak(excluding: labels)) { _ in
                    Do(Step.ncs) { Goto(Step.ncs) }
                }
            }
            #expect(algorithm.validate().map(\.code) == [expected])
        }
    }

    @Test("a fairness profile rejects duplicate and non-process step exclusions")
    func invalidProfileExemptions() {
        typealias Step = ProcessFairnessExemptionModel.Step
        for (labels, reason) in [([Step.ncs, .ncs], "duplicate exclusions"),
                                  ([Step.missing], "missing")] {
            let profile = FairnessProfile(_name: "invalid", excluding: labels)
            let specification = TLASpec("InvalidFairnessProfile") {
                Algorithm("InvalidFairnessProfile") {
                    Each(Set<Int>([0]), fairness: .weak) { _ in
                        Do(Step.ncs) { Goto(Step.ncs) }
                    }
                }
                profile
            }
            do {
                _ = try specification.compile()
                Issue.record("Invalid fairness profile was accepted")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .unsupportedFairnessProfile)
                #expect(diagnostic.actual == reason)
            } catch {
                Issue.record("Unexpected profile failure: \(error)")
            }
        }
    }

    @Test("macro parsing rejects malformed fairness factories and untyped labels")
    func invalidSyntax() throws {
        for policy in [".none(excluding: [Step.ncs])", ".weak(excluding: [\"ncs\"])",
                       ".weak([Step.ncs])", ".weak(excluding: [Step.ncs], extra: true)"] {
            let source = """
            {
                let invalidFairness = Algorithm(label: "InvalidFairness") {
                    Each(Set<Int>([0]), fairness: \(policy)) { member in
                        Do(Step.ncs) { Goto(Step.ncs) }
                    }
                }
                invalidFairness
            }
            """
            let parsed = ModelParser.parseSpecClosure(named: "InvalidFairness", try parseSpecTestClosure(source),
                sourceTypes: .init(enums: [parserTestEnum("Step", cases: ["ncs": .string("ncs")])]))
            #expect(!parsed.diagnostics.isEmpty)
            #expect(throws: SourceParseDiagnostic.self) { _ = try parsed.compile() }
        }
    }
}
