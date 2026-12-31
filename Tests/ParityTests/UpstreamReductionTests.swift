import SwiftTLA
import SwiftTLATesting
import Testing
@testable import UpstreamPorts

struct UpstreamReductionTests {
    @Test func bothModelMacrosBindTheirOwnReductions() {
        #expect(HourClockModel._swiftTLAValueSymmetry != nil)
        #expect(APGermanControlModel._swiftTLAValueSymmetry != nil)
        #expect(APGermanDataModel._swiftTLAValueSymmetry != nil)
        #expect(GermanCMPWithMutexModel._swiftTLAValueSymmetry != nil)
    }

    @Test func aCheckInAnotherTargetUsesTheModelsReduction() async throws {
        let report = try await #check(HourClockModel.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 12)
    }
}
