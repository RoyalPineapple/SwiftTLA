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
              Expected(count: 0, sha256: ""))
    }

    @Test("evidence with invariant failures and deadlocks keeps its exact bytes")
    func failureEvidence() throws {
        let scenario = try #require(FailingExportModel.Machine.validationScenarios().first)
        check(try payloads(scenario, caseID: "failing", maximumStates: 10,
                           checking: .init(properties: [.BelowTwo, .BelowThree], checkDeadlock: true)),
              Expected(count: 0, sha256: ""))
    }

    @Test("evidence with an evaluated VIEW keeps its exact bytes")
    func evaluatedViewEvidence() throws {
        let scenario = try #require(ReachabilityExportModel.Machine.validationScenarios().first)
        check(try payloads(scenario, caseID: "level-view", maximumStates: 4),
              Expected(count: 0, sha256: ""))
    }

    @Test("evidence with an evaluation failure keeps its exact bytes")
    func evaluationFailureEvidence() throws {
        let scenario = try #require(RecordedOverflowModel.Machine.validationScenarios().first)
        check(try payloads(scenario, caseID: "recorded-overflow", maximumStates: 2),
              Expected(count: 0, sha256: ""))
    }

    @Test("evidence with a tuple VIEW over typed fields keeps its exact bytes")
    func tupleViewEvidence() throws {
        check(try payloads(try NanoBlockchainChecks.small, caseID: "nano-small", maximumStates: 1_000_000),
              Expected(count: 0, sha256: ""))
    }

    @Test("evidence for typed fields without a VIEW keeps its exact bytes")
    func typedCompleteStateEvidence() throws {
        check(try payloads(try InternalMemoryChecks.upstream, caseID: "internal-memory", maximumStates: 1_000_000),
              Expected(count: 0, sha256: ""))
    }
}
