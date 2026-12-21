import Foundation
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

@Suite(.serialized)
struct ConfiguredPopulationConsumerTests {
    @Test("typed member-ID population executes in an external consumer and exports the same devices")
    func generatedMachineAndScenario() throws {
        let run = try runExternalConsumer("ConfiguredPopulationConsumer")
        #expect(run.status == 0, "configured population consumer failed:\n\(run.output)")
        let file = packageRoot().appendingPathComponent(
            "Tests/Fixtures/ExternalConsumerContracts/Sources/ConfiguredPopulationConsumer/DeviceContract.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path,
            values: ["devices": "[.east, .west]"])
        let bundle = try CheckedGraphSpecification(result: result, declaration: "DeviceContract").tlaBundle
        #expect(bundle.root.name == "Devices")
        #expect(bundle.cfg.contains(#"CONSTANT devices = {"east", "west"}"#))
    }

    @Test("mutable state cannot determine a generated process population")
    func rejectsMutableProcessPopulation() throws {
        let build = try buildExternalConsumer("InvalidMutableProcessPopulation")
        #expect(build.status != 0)
        #expect(build.output.contains("at lowering processes[0].domain"))
        #expect(build.output.contains("an immutable process population"))
    }
}
