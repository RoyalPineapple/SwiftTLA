import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "InvalidMutableProcessPopulation")
struct InvalidMutableProcessPopulationModel {
    var activeDevices: Set<String> = ["east", "west"]

    @Process("algorithm")
    mutating func visit(@In(\Self.activeDevices) device: String) async {
        await advance(device)
    }

    mutating func advance(_ device: String) {}
}
