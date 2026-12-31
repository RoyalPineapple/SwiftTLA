@testable import SwiftTLAEngineModels
import SwiftTLATesting
import Testing

struct InsideRunChecks {
    @Test("The limit itself is permitted when parallel inputs and a return input are omitted")
    func equality() async throws {
        let report = try await #check(InsideRun.self, configuration: .init(count: 3, offsets: [0, 2, 3, 4],
            targets: [2, 2, 3, 1], keeping: [false, true, true, false], limit: 2, leavesScope: false), maximumStates: 64)
        #expect(report.outcome == .held)
        #expect(report.claimsLeftOut.isEmpty)
        #expect(report.claims["terminates"] == .held)
        #expect(report.claims["verdictUsesTheFirstMaximum"] == .held)
        #expect(report.claims["finishedLengthsAreExact"] == .held)
        #expect((report.distinctStates ?? 0) > 1)
    }

    @Test("An inside return edge supplies a cycle even with a finite prefix already over guard")
    func residualCycle() async throws {
        let report = try await #check(InsideRun.self, configuration: .init(count: 3, offsets: [0, 1, 1, 2],
            targets: [2, 3], keeping: [true, true], limit: 0, leavesScope: false), maximumStates: 64)
        #expect(report.outcome == .held)
        #expect(report.claimsLeftOut.isEmpty)
        #expect(report.claims["cycleClosesOnAnActiveState"] == .held)
        #expect(report.claims["terminates"] == .held)
        #expect((report.distinctStates ?? 0) > 1)
    }
}
