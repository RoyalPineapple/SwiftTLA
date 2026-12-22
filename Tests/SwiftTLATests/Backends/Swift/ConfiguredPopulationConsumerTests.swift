import Foundation
import SwiftTLAExport
import Testing

@Suite(.serialized)
struct ConfiguredPopulationConsumerTests {
    @Test("typed member-ID population executes in an external consumer and exports the same devices")
    func generatedMachineAndScenario() throws {
        let run = try runExternalConsumer("ConfiguredPopulationConsumer")
        #expect(run.status == 0, "configured population consumer failed:\n\(run.output)")
        let file = packageRoot().appendingPathComponent(
            "Tests/Fixtures/ExternalConsumerContracts/Sources/ConfiguredPopulationConsumer/DeviceContract.swift")
        let module = try checkedModel(source: String(contentsOf: file, encoding: .utf8), declaration: "DeviceContract",
            file: file.path, values: ["devices": "[.east, .west]"]).exported()
        #expect(module.identifiers.module.text == "Devices")
        #expect(module.configuration.contains(#"CONSTANT devices = {"east", "west"}"#))
    }

    @Test("mutable state cannot determine a generated process population")
    func rejectsMutableProcessPopulation() throws {
        let build = try buildExternalConsumer("InvalidMutableProcessPopulation")
        #expect(build.status != 0)
        #expect(build.output.contains("InvalidMutableProcessPopulation.swift:9:31: error:"))
        #expect(build.output.contains("A process family's members come from constants and settings, not state."))
    }
}
