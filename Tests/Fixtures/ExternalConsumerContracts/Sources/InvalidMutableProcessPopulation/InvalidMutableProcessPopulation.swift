import SwiftTLA
import SwiftTLAMacros

@TLAName("InvalidMutableProcessPopulation") @TLAModel
struct InvalidMutableProcessPopulationModel {
    private(set) var activeDevices: Set<String> = ["east", "west"]

    @TLAName("algorithm") @Process
    private static func visit(@In(\Self.activeDevices) device: String) async throws {
        try await advance(device)
    }

    @Step private mutating func advance(_ device: String) {}
}
