import Foundation
import SwiftTLA
import Testing
@testable import UpstreamParity

struct PositionProjectionTests {
    private func key(_ fields: [String: TLAValue]) throws -> Data {
        try CanonicalBinaryState.encode(TLAStateProjection(validating: fields.map {
            .init(token: TLAStateProjection.Token(validating: $0.key)!, value: $0.value)
        }))
    }

    @Test func aLiteralPopulationAndConfiguredBoundsRemainSeparate() throws {
        for scenario in try ConfiguredCounter.scenarios() {
            let comparison = try renderCorpusValidation(scenario)
            #expect(comparison.positionProjection != nil)
            #expect(comparison.actions.map(\.sourceInvocationName) == [#"advance("only")"#, "Terminating"])
            #expect(comparison.tlaBundle.tla.contains(#"ASSUME limit \in 1..100"#))
            #expect(comparison.tlaBundle.cfg.contains("CONSTANT limit = \(scenario.configuration.limit)"))
        }
    }

    @Test func aFamilyUsesTheNativeControlFieldAndTerminalLabelForEveryMember() throws {
        for scenario in try ConfiguredProcessMachine.scenarios() {
            let comparison = try renderCorpusValidation(scenario)
            let projection = try #require(comparison.positionProjection)
            #expect(comparison.tlaBundle.tla.contains("VARIABLES selected, visited, position"))
            #expect(comparison.actions.last?.sourceName == "Terminating")
            var machine = try #require(scenario.initialMachines().first)
            let population = scenario.configuration.nodes
            for action in try machine.enabledActions() { try machine.step(action) }
            let finished = try machine.formalProjection(of: machine.snapshot)
            let selected = Set(population.map(TLAValue.int))
            let checked = try key([
                "selected": .set(selected),
                "position": .function(Dictionary(uniqueKeysWithValues: selected.map { ($0, .string("finished")) })),
                "visited": .function(Dictionary(uniqueKeysWithValues: selected.map { ($0, .bool(true)) }))
            ])
            let mapped = try CanonicalBinaryState.mappingPosition(checked, projection)
            try CanonicalBinaryState.validate(mapped)
            #expect(mapped == (try CanonicalBinaryState.encode(finished)))
        }
    }

    @Test func functionKeysAndUnrelatedValuesAreNeverRewritten() throws {
        let scenario = try #require(try ConfiguredProcessMachine.scenarios().first)
        let projection = try #require(try renderCorpusValidation(scenario).positionProjection)
        for member in [TLAValue.int(0), .string("finished"), .constant("Done")] {
            let input = try key(["position": .function([member: .string("finished")]), "other": .string("finished")])
            let expected = try key(["pc": .function([member: .string("Done")]), "other": .string("finished")])
            #expect(try CanonicalBinaryState.mappingPosition(input, projection) == expected)
        }
        let trace = try projection.traceBindings(["position": ["finished": "finished"], "other": "finished"], at: 1)
        #expect(trace["pc"] as? [String: String] == ["finished": "Done"])
        #expect(trace["other"] as? String == "finished")
        #expect(throws: TLCTraceError.invalidState(1)) {
            try projection.traceBindings(["position": ["visit"], "pc": ["visit"]], at: 1)
        }
        #expect(throws: TLCTraceError.invalidState(2)) {
            try projection.traceBindings(["position": ["unrelated"]], at: 2)
        }
    }

    @Test func anOmittedConstantPositionMustStillHaveTheOnlyLegalValue() throws {
        let scenario = try #require(ConstantStateClaims.scenarios().first)
        let projection = try #require(try renderCorpusValidation(scenario).positionProjection)
        #expect(projection.native == nil)
        let machine = try #require(try scenario.initialMachines().first)
        let graphState = try CanonicalState(machine.formalProjection(of: machine.snapshot))
        let trace = Data(#"{"vars":["position","value"],"counterexample":{"state":[[1,{"position":"stay","value":0}]],"action":[]}}"#.utf8)
        let decoded = try TLCTraceParser(position: projection).parseCounterexample(trace, states: [graphState])
        #expect(decoded.steps.map(\.state) == [graphState.key])
        let input = try key(["position": .string("stay"), "value": .int(0)])
        #expect(try CanonicalBinaryState.mappingPosition(input, projection) == key(["value": .int(0)]))
        #expect(throws: TLCTraceError.invalidState(0)) {
            try projection.traceBindings(["value": 0, "position": "finished"], at: 0)
        }
        #expect(throws: EvidenceFormatError.self) {
            try CanonicalBinaryState.mappingPosition(key(["position": .string("finished"), "value": .int(0)]), projection)
        }
    }
}
