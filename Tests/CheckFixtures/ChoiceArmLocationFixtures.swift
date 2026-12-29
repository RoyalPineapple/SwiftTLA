import SwiftTLA
import SwiftTLAMacros

/// A switch on a chosen value and a later `if` on it each give the turn arms, numbered in source order.
@TLAName("ChoiceArmLocations") @TLAModel
struct ChoiceArmLocationModel {
    enum Pick: CaseIterable { case low, high }
    private(set) var value = 0

    @TLAName("arms") @Process
    private static func run() async throws {
        try await choose()
    }

    @Step private mutating func choose() throws {
        let pick = try #oneOf([Pick.low, Pick.high])
        switch pick {
        case .low: value = 1 // arm: case
        default: value = 2 // arm: default
        }
        if pick == .low { // arm: if
            value += 10
        } else { // arm: else
            value += 20
        }
    }
}
