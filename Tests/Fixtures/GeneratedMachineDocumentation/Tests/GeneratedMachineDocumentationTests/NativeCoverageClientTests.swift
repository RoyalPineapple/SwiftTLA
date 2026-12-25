import GeneratedMachineDocumentation
@_spi(Checking) import SwiftTLA
import XCTest

final class NativeCoverageClientTests: XCTestCase {
    func testClockDefaultDescriptionBoundsTheStartPreview() throws {
        let clock = try ClockModel.Machine.makeMachine(.init(hour: 16, minute: 19, second: 59))
        let current = try clock.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 1, stateComparison: .exact)
        XCTAssertEqual(current.coverage.context.startingSelection, .currentSnapshot)
        XCTAssertEqual(current.coverage.startingCandidates, 1)
        XCTAssertEqual(current.startingSnapshots, [clock.snapshot])
        XCTAssertEqual(try current.startingSnapshotDescriptions(), [clock.describeForReport(clock.snapshot)])
        guard case .insufficient(let currentReasons) = current.coverage.exactExplorationEvidence(requiring: [.validTime]) else {
            return XCTFail("A current-snapshot search supplied all-starts completion for the clock")
        }
        XCTAssertTrue(currentReasons.contains(.startsNotExhaustive(.currentSnapshot)))
    }
}
