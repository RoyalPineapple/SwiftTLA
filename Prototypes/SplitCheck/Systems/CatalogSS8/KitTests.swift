import Foundation
import SplitCheckKit
import SwiftTLA
import SwiftTLATesting
import Testing

/// Catalog SS8 through the split kit: one model, no wall, so nothing is split and every verdict is the full check's.
@Test(arguments: ["three", "two"]) func kitVerdicts(_ menu: String) async throws {
    let why = "one model, no wall to split"
    let table = menu == "three"
        ? try await unsplitVerdicts(system: "CatalogSS8 (three fillings)", fullStart: try ThreeFillingGrill.Machine.initialMachines(), why: why) {
            await PieceCheck.quietly("ThreeFillingGrill") { try await #check(ThreeFillingGrill.self) }
        }
        : try await unsplitVerdicts(system: "CatalogSS8 (two fillings)", fullStart: try TwoFillingGrill.Machine.initialMachines(), why: why) {
            await PieceCheck.quietly("TwoFillingGrill") { try await #check(TwoFillingGrill.self) }
        }
    print("KITTABLE \(table.system)\n\(table.markdown)\nENDKITTABLE")
    #expect(table.mismatches.isEmpty)
}
