import Crypto
import Foundation
import PortTestScope
import SwiftTLA
import Testing
import UpstreamPorts
@testable import UpstreamParity

/// The comparison with TLC reads `machine.bin.gz`. Its decompressed bytes are a wire contract:
/// each expectation is the length and SHA-256 of the payload the writer produced before the
/// evidence path was made cheaper. The gzip container may differ in block boundaries, so the
/// compressed file is compared after decompression.
@Suite(PublishedPortsScope())
struct EvidenceByteIdentityTests {
    private struct Expected: Sendable {
        let count: Int
        let sha256: String
    }

    private func payloads<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, caseID: String, maximumStates: Int,
        checking: ModelChecks<Scenario.Property>? = nil
    ) throws -> (plain: Data, unpacked: Data) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var outputs: [Data] = []
        for name in ["machine.bin", "machine.bin.gz"] {
            let output = directory.appendingPathComponent(name)
            _ = try MachineValidationEvidence.write(scenario: scenario,
                initialMachines: scenario.initialMachines(), caseID: caseID,
                maximumStates: maximumStates, stopOnViolation: false, checking: checking, to: output)
            outputs.append(try Data(contentsOf: output))
        }
        let gzip = Process()
        gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzip.arguments = ["-d", "-c", directory.appendingPathComponent("machine.bin.gz").path]
        let pipe = Pipe()
        gzip.standardOutput = pipe
        try gzip.run()
        let unpacked = pipe.fileHandleForReading.readDataToEndOfFile()
        gzip.waitUntilExit()
        #expect(gzip.terminationStatus == 0)
        return (outputs[0], unpacked)
    }

    private func check(_ bytes: (plain: Data, unpacked: Data), _ expected: Expected) {
        let digest = SHA256.hash(data: bytes.plain).map { String(format: "%02x", $0) }.joined()
        #expect(bytes.plain.count == expected.count && digest == expected.sha256,
                "payload is \(bytes.plain.count) bytes with SHA-256 \(digest)")
        #expect(bytes.unpacked == bytes.plain)
    }

    @Test("evidence for a model without a VIEW keeps its exact bytes")
    func completeStateEvidence() throws {
        let scenario = try ConfiguredCounter.Machine.validationScenarios()[0]
        check(try payloads(scenario, caseID: "counter-0", maximumStates: 100),
              Expected(count: 771, sha256: "d90aa5a1acf2e36fbf87e05ca5e90b4747372d604ed3b74b4c2e691be80cdad5"))
    }

    @Test("evidence with a reachability witness and a deadlock keeps its exact bytes")
    func deadlockEvidence() throws {
        let scenario = try ConfiguredCounter.Machine.validationScenarios()[1]
        check(try payloads(scenario, caseID: "counter-1", maximumStates: 100),
              Expected(count: 1_045, sha256: "31bdf276054b5b7d4e7c15f3c330c97b197e02f4a483ccea557e5daff1e258af"))
    }

    @Test("evidence with an evaluated VIEW keeps its exact bytes")
    func evaluatedViewEvidence() throws {
        let scenario = try #require(ReachabilityExportModel.Machine.validationScenarios().first)
        check(try payloads(scenario, caseID: "level-view", maximumStates: 4),
              Expected(count: 598, sha256: "fc102d8bf54700811fe7fc201fee06f7d260d42f024f1ef048dfc0be40304e95"))
    }

    @Test("evidence with an evaluation failure keeps its exact bytes")
    func evaluationFailureEvidence() throws {
        let scenario = try #require(RecordedOverflowModel.Machine.validationScenarios().first)
        check(try payloads(scenario, caseID: "recorded-overflow", maximumStates: 2),
              Expected(count: 264, sha256: "5b3f7555f056aeb5c6925bd38d9beaa80bda392e98b6e8a093f1df2b5ad9d53d"))
    }

    @Test("evidence with a tuple VIEW over typed fields keeps its exact bytes")
    func tupleViewEvidence() throws {
        check(try payloads(try NanoBlockchainChecks.small, caseID: "nano-small", maximumStates: 1_000_000),
              Expected(count: 8_681_352, sha256: "ab208ece769e2a8ad03f904517dcdd77cfc8b777a4ad2b4856d1a078cfd0f6e7"))
    }

    @Test("evidence for typed fields without a VIEW keeps its exact bytes")
    func typedCompleteStateEvidence() throws {
        check(try payloads(try InternalMemoryChecks.upstream, caseID: "internal-memory", maximumStates: 1_000_000),
              Expected(count: 1_695_196, sha256: "531d964d31fb303071e5285dff9cd0c3da0d0ffa815119db979226cad5fbf2e5"))
    }

    // Captured from the writer before every model got the generated typed walk and typed leaves.

    @Test("evidence for every leaf shape without a dictionary over model values keeps its exact bytes")
    func shapeCompleteStateEvidence() throws {
        check(try payloads(EvidenceShapesChecks.complete, caseID: "shapes-complete", maximumStates: 1_000),
              Expected(count: 17_063, sha256: "e875830239bf1df3fa3ba97e3ef1c34b41252a6166c63b0834ec329e08b5a483"))
    }

    @Test("evidence with a tuple VIEW over a set of sets and a VIEW property representative keeps its exact bytes")
    func shapeTupleViewEvidence() throws {
        check(try payloads(EvidenceShapesChecks.tupleView, caseID: "shapes-tuple-view", maximumStates: 1_000),
              Expected(count: 4_574, sha256: "67374f55967b355a7b282634cf42de6081499132908c3c1610fd6c465f21886b"))
    }

    @Test("evidence with a VIEW evaluated over a union of records keeps its exact bytes")
    func shapeEvaluatedViewEvidence() throws {
        check(try payloads(EvidenceShapesChecks.evaluatedView, caseID: "shapes-evaluated-view", maximumStates: 1_000),
              Expected(count: 14_300, sha256: "517dfbcda69396b61b3a04b30cd205b7a117cd47b9fcfbf1aedbef94604c2839"))
    }

    @Test("evidence with a sequence of tuples and string-valued enum cases keeps its exact bytes")
    func sequenceOfTuplesEvidence() throws {
        check(try payloads(try WriteThroughCacheChecks.upstream, caseID: "write-through-cache", maximumStates: 1_000_000,
                           checking: ModelChecks(properties: [.TypeInvariant, .Coherence], checkDeadlock: false)),
              Expected(count: 2_596_298, sha256: "ced9c1ecea6c70350b135c5f4c9724ff95b8e5d0a3981fd176ffd7456104fb8c"))
    }

    // The typed walk writes every reachable state and evaluated VIEW without materialising it,
    // with the bytes of the generated materialised projection.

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
