import Foundation
import SwiftTLAExport
import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct PropertyDeclarationNamesTests {

    @Test("model checking declarations reject invalid display labels during Swift compilation")
    func rejectsInvalidSwiftLabels() throws {
        let build = try buildExternalConsumer("InvalidModelProperty")
        #expect(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        for line in [51, 58, 71, 78] {
            #expect(errors.contains {
                $0.contains("InvalidModelProperty.swift:\(line):")
                    && $0.contains("A property label requires one nonempty string literal without interpolation.")
            }, "Missing label diagnostic: \(errors.joined(separator: "\n"))")
        }
    }

    @Test("equal display labels preserve distinct identities, selections, and outcomes")
    func keepsLabelsOutOfSemantics() throws {
        let scenarios = LabelledPropertyClaims.scenarios()
        #expect(scenarios.map(\.name) == ["All", "Selected"])
        #expect(scenarios.map(\.displayName) == ["Shared scenario", "Shared scenario"])
        let all = try NativeScenarioRun(scenarios[0], maximumStates: 4)
        let selected = try NativeScenarioRun(scenarios[1], maximumStates: 4)
        try all.validateExpectations()
        try selected.validateExpectations()
        // A decisive report stops on the false invariant. The exhaustive
        // parity client still checks the temporal claims on the full graph.
        let stopped = try scenarios[0].checkReport(maximumStates: 4)
        #expect(stopped.coverage.stopReason == .counterexample)
        #expect(stopped.propertyResults[.safe]?.observed == .violated)
        let pending = try #require(stopped.propertyResults[.always])
        #expect(pending.observed == nil)
        let allGraph = try #require(all.native.graph)
        #expect(allGraph.isComplete)
        let selectedGraph = try #require(selected.native.graph)
        #expect(selectedGraph.isComparable)
        guard case .violated(let violation)? = all.native.checks.properties["safe"],
              case .reached(let reachability)? = selected.native.checks.properties["reachable"] else {
            Issue.record("Equal labels must preserve the distinct invariant and reachability outcomes")
            return
        }
        #expect(violation.steps.count == 1)
        #expect(violation.steps == reachability.steps)
        #expect(Set(violation.steps.map(\.state)) == selectedGraph.graph.initialStateKeys)
        #expect(allGraph.graph.initialStateKeys == selectedGraph.graph.initialStateKeys)
        #expect(all.native.checks.properties["always"] == .satisfied)
        guard case .violated(let lasso)? = all.native.checks.properties["eventually"] else {
            Issue.record("The second violation under the shared label needs its own temporal witness")
            return
        }
        #expect(lasso.cycleStartIndex != nil)
        #expect(lasso.steps.first?.state == violation.steps.first?.state)
        #expect(selected.native.checks.properties["always"] == .satisfied)
        #expect(Set(selected.native.checks.properties.keys) == ["reachable", "always"])
        #expect(LabelledPropertyClaims.Machine.formalPropertyNames.count == 7)
        #expect(Set(LabelledPropertyClaims.Machine.formalPropertyNames.values).count == 7)
        #expect(Set(LabelledPropertyClaims.Machine.propertyDisplayNames.values) == ["Safety / progress"])
        #expect(all.coverage.propertyDisplayNames.count == 7)
        #expect(scenarios[1].checking.properties == [.reachable, .always])
        let rendered = try renderCorpusValidation(scenarios[0])
        #expect(!rendered.tlaBundle.tla.contains("Safety / progress"))
        #expect(QualifiedPropertyClaims.Machine.propertyDisplayNames == QualifiedPropertyClaims.Machine.formalPropertyNames)
    }

    @Test("property binding names preserve selections independently of labels",
        arguments: ["safe", "Len", "Spec", "INVARIANT"], ["Invariant", "Reachable", "Always"])
    func excludesLabelsFromIdentity(name: String, kind: String) throws {
        func source(_ label: String) -> String {
            // The model needs an action to hold state; `stay` changes nothing.
            let claim = kind == "Always"
                ? "@Temporal var \(name): TemporalProperty { .always(count == 0) }"
                : "@\(kind) var \(name): Bool { count == 0 }"
            return """
            @TLAModel
            struct LabelIdentity {
                private(set) var count = 0
                @Action mutating func stay() throws { try #when(true) }
                @TLAName(label: "\(label)") \(claim)
            }
            """
        }
        let model = try CompiledModel(fixtureSource: source("First label"), declarationNamed: "LabelIdentity")
        let first = model.program
        let second = try CompiledModel(fixtureSource: source("Second label"), declarationNamed: "LabelIdentity").program
        #expect(first.identity == second.identity)
        let getters = first.behavior.invariants + first.behavior.reachabilityProperties
        let temporal = first.behavior.temporalProperties.flatMap { $0.expression.predicates }
        #expect(getters.count + temporal.count == 1)
        for getter in getters { #expect(getter.loweredQuery == nil) }
        let mutation = source("First label").replacingOccurrences(of: "count == 0", with: "count == 1")
        let changed = try CompiledModel(fixtureSource: mutation, declarationNamed: "LabelIdentity")
        #expect(changed.program.identity != first.identity)
        #expect(first.layout.properties.map(\.declaration.name) == [name])
        #expect(first.layout.propertyDisplayName(try #require(first.layout.properties.first).id) == "First label")
        let checked = try checkedModel(source: source("First label"), declaration: "LabelIdentity")
        let properties = checked.claims.map(\.name) + checked.temporals.map(\.name)
        #expect(properties.map(\.swift) == [name])
        #expect(properties.first?.displayLabel == "First label")
        let module = try checked.exported()
        let other = try checkedModel(source: source("Second label"), declaration: "LabelIdentity").exported()
        #expect(module.tla == other.tla)
        #expect(module.configuration == other.configuration)
        let selected = module.checks.claims.keys
        #expect(selected.count == 1)
        let formalName = try #require(selected.first).text
        #expect(first.layout.properties.first?.formalName == formalName)
        #expect(!["Len", "Spec", "INVARIANT"].contains(formalName))
        #expect(module.tla.contains("\(formalName) =="))
        // The generated machine's `formalPropertyNames` maps the property's case to its formal name.
        let nativeNames = try model.nativeMembers().map(\.description).joined(separator: "\n")
        #expect(nativeNames.contains(".\(name): \"\(formalName)\""))
        #expect(nativeNames.contains("_model.`\(name)`"))
        #expect(module.tla.split(separator: "\n").filter { $0.hasPrefix("Spec ==") }.count == 1)
    }

    @Test("qualified property constructors share Swift names across built and generated models")
    func preservesQualifiedBindingNames() throws {
        let scenario = try #require(QualifiedPropertyClaims.scenarios().first)
        #expect(scenario.checking.properties == [.safe, .reachable, .always, .eventually, .recurring, .stable, .response])
        let rendered = try checkedScenario(scenario, in: "PropertyDeclarationNamesFixtures.swift")
        let run = try NativeScenarioRun(scenario, rendered: rendered, maximumStates: 4)
        try run.validateExpectations()
        let cfg = rendered.tlaBundle.cfg
        #expect(cfg.contains("INVARIANT safe"))
        #expect(cfg.contains("PROPERTY response"))
        let first = try compiledFixture(QualifiedPropertyClaims.self, in: "PropertyDeclarationNamesFixtures.swift").program
        let repeated = try compiledFixture(QualifiedPropertyClaims.self, in: "PropertyDeclarationNamesFixtures.swift").program
        #expect(first.identity == repeated.identity)
    }
}
