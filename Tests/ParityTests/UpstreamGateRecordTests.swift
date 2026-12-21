import SwiftTLA
import SwiftTLATesting
import Testing
@testable import UpstreamPorts

struct UpstreamGateRecordTests {
    @Test func bothModelMacrosUseTheSameTargetRecord() {
        let entries = SwiftTLAGateRecord()._record_UpstreamPorts
        #expect(!entries.isEmpty)
        #expect(Set(entries).count == entries.count)
        #expect(HourClockModel._swiftTLAGateRecorded)
        #expect(APGermanControlModel._swiftTLAGateRecorded)
        #expect(APGermanDataModel._swiftTLAGateRecorded)
        #expect(GermanCMPWithMutexModel._swiftTLAGateRecorded)
    }

    @Test func aCheckInAnotherTargetUsesTheModelsRecord() async throws {
        let report = try await #check(HourClockModel.self)
        #expect(report.gateNotice == nil)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 12)
    }
}
