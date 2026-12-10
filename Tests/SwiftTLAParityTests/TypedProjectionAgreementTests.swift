import Foundation
import PortTestScope
import SwiftTLA
import Testing
import UpstreamPorts
@testable import UpstreamParity

/// The generated typed walk writes each reachable state and evaluated VIEW without materialising it,
/// and its bytes are those of the generated materialised projection.
@Suite(PublishedPortsScope())
struct TypedProjectionAgreementTests {
    private func agree<Scenario: ModelValidationScenario>(_ scenario: Scenario,
        checking: ModelChecks<Scenario.Property>? = nil) throws -> (states: Int, views: Int) {
        let initial = try scenario.initialMachines()
        let machine = try #require(initial.first)
        var states = 0
        var views = 0
        var full = CanonicalBinaryState.Encoder()
        var key = CanonicalBinaryState.Encoder()
        _ = try scenario.captureValidation(initialMachines: initial, maximumStates: 1_000_000,
            checking: checking ?? scenario.checking, stopOnViolation: false, stopOnReachability: false, fairness: []) { observation in
            guard case .state(_, let snapshot, _, _, _) = observation.event else { return }
            var materialized = false
            try full.encode(visit: { try machine._visitFormalProjection(of: snapshot, into: &$0) }, projection: {
                materialized = true
                return try machine.formalProjection(of: snapshot)
            })
            #expect(!materialized)
            #expect(try Data(full.bytes) == CanonicalBinaryState.encode(machine.formalProjection(of: snapshot)))
            states += 1
            guard case .evaluated(let value) = observation.identity else { return }
            let level = try #require(observation.checkingLevel)
            let witness = try scenario.formalIdentityProjection(of: snapshot, using: machine, atLevel: level)
            try key.encode(view: value, projection: {
                materialized = true
                return witness
            })
            #expect(!materialized)
            #expect(try Data(key.bytes) == CanonicalBinaryState.encode(witness, viewed: true))
            views += 1
        }
        return (states, views)
    }

    @Test("every leaf shape is written by the typed walk with its materialised bytes")
    func shapesAgree() throws {
        let complete = try agree(EvidenceShapesChecks.complete)
        #expect(complete.states > 1 && complete.views == 0)
        let evaluated = try agree(EvidenceShapesChecks.evaluatedView)
        #expect(evaluated.states > 1 && evaluated.views == evaluated.states)
    }

    @Test("a sequence of tuples and string-valued enum cases are written by the typed walk")
    func sequenceOfTuplesAgrees() throws {
        // Evidence capture checks invariants only; the scenario also selects a refinement property.
        let result = try agree(try WriteThroughCacheChecks.upstream,
            checking: ModelChecks(properties: [.TypeInvariant, .Coherence], checkDeadlock: false))
        #expect(result.states > 1)
    }

    @Test("a model with dictionaries over model values and unions of records is written by the typed walk")
    func constantDomainAgrees() throws {
        let result = try agree(try NanoBlockchainChecks.small)
        #expect(result.states > 1)
    }
}
