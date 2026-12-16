import CoreFoundation
import Foundation
import SwiftTLA
import Testing
import UpstreamParity

struct NativeFailureProfileTests {
    @Test func profilePreservesBooleanAndIntegerPrefixTypes() throws {
        let mixed = try #require(GeneratedMixedPrefixOverflowModel.Machine.validationScenarios().first)
        let mixedProfile = try profile(mixed, initialMachines: mixed.initialMachines())
        #expect(mixedProfile.schema == "swifttla.native-validation-profile.v4")
        #expect(mixedProfile.before.count == 2)
        let mixedInteger = try #require(mixedProfile.before.first)
        let flag = try #require(mixedProfile.before.last)
        #expect(CFGetTypeID(mixedInteger) == CFNumberGetTypeID())
        #expect(mixedInteger.intValue == 7)
        #expect(CFGetTypeID(flag) == CFBooleanGetTypeID())
        #expect(flag.boolValue)

        let integer = IntegerPrefixFailureModel.Machine.ValidationScenario.run("integerPrefix", checking: [], deadlock: nil)
        let integerProfile = try profile(integer, initialMachines: integer.initialMachines())
        #expect(integerProfile.schema == "swifttla.native-validation-profile.v3")
        #expect(integerProfile.before.count == 1)
        let value = try #require(integerProfile.before.first)
        #expect(CFGetTypeID(value) == CFNumberGetTypeID())
        #expect(value.intValue == 0)
    }

    private func profile<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, initialMachines: [Scenario.Machine]
    ) throws -> (schema: String, before: [NSNumber]) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try MachineValidationEvidence.write(scenario: scenario, initialMachines: initialMachines,
            caseID: "failure-prefix", maximumStates: 2, stopOnViolation: false,
            to: directory.appendingPathComponent("native.bin"))
        let data = try Data(contentsOf: directory.appendingPathComponent("native.profile.json"))
        let profile = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let schema = try #require(profile["schema"] as? String)
        let history = try #require(profile["orderedActionFailureHistory"] as? [[String: Any]])
        let bindings = try #require(history.first?["before"] as? [[String: Any]])
        return (schema, try bindings.map { try #require($0["value"] as? NSNumber) })
    }
}
