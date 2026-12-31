import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct TransitionPropertyTests {
    @Test("Typed before and after records share native transitions and preserve fair property outcomes")
    func nativeClaims() throws {
        for (scenario, limit) in zip(try TransitionPropertyClaims.scenarios(), [2, 3]) {
            let run = try NativeScenarioRun(scenario, maximumStates: 20)
            try run.validateExpectations()
            let graph = try scenario.explore(maximumStates: 20)
            #expect(graph.transitions.count == limit + 1)
            let satisfied: [TransitionPropertyClaims.Property] = [
                .increases, .preservesMarker, .composed, .reachesLimitFromZero, .selectedStuttering
            ]
            for property in satisfied {
                #expect(graph.temporalResults[property]?.status == .satisfied)
            }
            let failure = try #require(graph.temporalResults[.preservesParity])
            #expect(failure.status == .violated)
            let prefix = try #require(failure.safetyPrefix)
            #expect(failure.witness == nil)
            let counts = prefix.states.map { $0.value.count }
            let changesParity = zip(counts, counts.dropFirst()).contains { pair in pair.0 % 2 != pair.1 % 2 }
            #expect(changesParity)
            guard case .violated(let trace) = run.native.checks.properties["preservesParity"] else {
                Issue.record("Expected a transition counterexample")
                continue
            }
            try trace.validate(in: #require(run.native.graph).graph)
            let bundle = try renderCorpusValidation(scenario).tlaBundle
            // The outer stuttering step covers the whole state. The guard inside it
            // skips evaluation when the selected projection is unchanged.
            #expect(bundle.tla.contains("increases == [][IF value = value' THEN TRUE "
                + "ELSE SwiftDiv(1, (value').count - value.count) > 0 /\\ (value').count > value.count]_value\n"))
            #expect(bundle.tla.contains("preservesParity == [][IF value.count = value.count' THEN TRUE "
                + "ELSE SwiftRem(value.count, 2) = SwiftRem(value.count', 2)]_value\n"))
            #expect(bundle.tla.contains("selectedStuttering == [][IF value.marker = value.marker' THEN TRUE "
                + "ELSE value.marker /= value.marker']_value\n"))
            #expect(bundle.cfg.contains("PROPERTY preservesParity\n"))
        }
    }

    @Test("Malformed step predicates fail compilation", arguments: [
        (".alwaysStep(on: value) { before in before > 0 }", "Write one temporal formula"),
        (".alwaysStep(on: value) { before, after in 1 }", "incompatible shapes Bool and Int"),
        (".alwaysStep(value) { before, after in after > before }", "Write one temporal formula")
    ])
    func rejectsMalformedSyntax(_ condition: String, reason: String) throws {
        #expect {
            _ = try CompiledModel(source: """
                @TLAModel
                struct Invalid {
                    private(set) var value = 0
                    @Action mutating func tick() { value += 1 }
                    @Temporal var claim: TemporalProperty { \(condition) }
                }
                """, declarationNamed: "Invalid")
        } throws: { error in
            String(describing: error).contains(reason)
        }
    }

    /// The message a model's rejection carries, or nil when the model compiles.
    private func rejection(_ temporal: String) -> String? {
        do {
            _ = try CompiledModel(source: """
                @TLAModel
                struct Invalid {
                    private(set) var value = 0
                    @Action mutating func tick() { value += 1 }
                    @Temporal var claim: TemporalProperty { \(temporal) }
                }
                """, declarationNamed: "Invalid")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    @Test("A temporal formula whose temporal words depend on the state is rejected in plain English")
    func rejectsStateDependentShape() {
        let message = rejection("if value == 0 { .eventually(value == 1) } else { .always(value > 0) }")
        #expect(message?.contains("Its temporal words cannot depend on the state") == true)
    }

    @Test("A temporal property cannot read lastOutputs, which has no value on a whole behavior")
    func rejectsBehaviorlessWords() {
        let message = rejection(".always(lastOutputs == [.ping])")
        #expect(message?.contains("cannot read `lastOutputs`") == true)
    }
}
