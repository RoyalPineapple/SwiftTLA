import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct CheckingPostconditionModel: Sendable {
    private(set) package var count: Int = 0

    @Action mutating func advance() throws {
        try require(count < 2)
        count += 1
    }

    @TLAName("ExpectedDiameter") @Postcondition
    func expectedDiameter(_ summary: MachineValidationSummary<Machine.Property>) -> Bool {
        summary.maximumLevel == 3
    }

    @TLAName("RejectedDiameter") @Postcondition
    func rejectedDiameter(_ summary: MachineValidationSummary<Machine.Property>) -> Bool {
        summary.maximumLevel == 4
    }

    package static func scenarios() -> [Machine.ValidationScenario] {
        [
            .run("Complete", checking: [], deadlock: nil, postcondition: .expectedDiameter),
            .run("Rejected", checking: [], deadlock: nil, postcondition: .rejectedDiameter, expectingPostcondition: .violated)
        ]
    }
}
