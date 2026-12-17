import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "InvalidMutableProcessPopulation")
struct InvalidMutableProcessPopulationModel {
    var activeDevices: Set<String> = ["east", "west"]

    @Process("algorithm")
    static func visit(@In(\Self.activeDevices) device: String) async throws {
        try await advance(device)
    }

    mutating func advance(_ device: String) {}
}
