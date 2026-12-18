import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "InvalidMutableProcessPopulation")
struct InvalidMutableProcessPopulationModel {
    private(set) var activeDevices: Set<String> = ["east", "west"]

    @Process("algorithm")
    private static func visit(@In(\Self.activeDevices) device: String) async throws {
        try await advance(device)
    }

    @Step private mutating func advance(_ device: String) {}
}
