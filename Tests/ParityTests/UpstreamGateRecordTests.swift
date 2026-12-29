import SwiftTLA
import SwiftTLATesting
import Testing
@testable import UpstreamPorts

struct UpstreamGateRecordTests {
    @Test func bothModelMacrosUseTheSameTargetRecord() {
        #expect(HourClockModel._swiftTLAGateRecorded)
        #expect(APGermanControlModel._swiftTLAGateRecorded)
        #expect(APGermanDataModel._swiftTLAGateRecorded)
        #expect(GermanCMPWithMutexModel._swiftTLAGateRecorded)
    }

    @Test func aCheckInAnotherTargetUsesTheModelsRecord() async throws {
        let report = try await #check(HourClockModel.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 12)
    }
}
