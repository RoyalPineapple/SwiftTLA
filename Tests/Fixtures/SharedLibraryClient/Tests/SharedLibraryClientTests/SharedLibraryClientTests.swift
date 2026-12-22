import OtherPhaseLibrary
import SharedPhaseLibrary
import SwiftTLA
import Testing

struct SharedLibraryClientTests {
    private typealias Phase = SharedPhaseLibrary.SharedPhase

    @Test func theDeclaredMacroChecksEveryModelInTheTarget() {
        #expect(AdmissionGate._swiftTLAGateRecorded)
        #expect(ReleaseGate._swiftTLAGateRecorded)
        #expect(PolicyGate._swiftTLAGateRecorded)
    }

    @Test func admissionConsumesSharedPhase() throws {
        var machine = try AdmissionGate.Machine.makeMachine()
        #expect(machine.state.phase == Phase.available)
        #expect(try machine.isEnabled(.admit))
        try machine.send(.admit)
        #expect(machine.state.phase == Phase.occupied)
        #expect(try !machine.isEnabled(.admit))
    }

    @Test func releaseConsumesTheSameSharedPhase() throws {
        var machine = try ReleaseGate.Machine.makeMachine()
        #expect(machine.state.phase == Phase.occupied)
        #expect(try machine.isEnabled(.release))
        try machine.send(.release)
        #expect(machine.state.phase == Phase.available)
        #expect(try !machine.isEnabled(.release))
    }

    @Test func theDependenciesDeclareDistinctPhases() {
        #expect(Phase.available.rawValue == "Ready")
        #expect(Phase.occupied.rawValue == "Engaged")
        #expect(OtherPhaseLibrary.SharedPhase.available.rawValue == "OtherReady")
        #expect(OtherPhaseLibrary.SharedPhase.occupied.rawValue == "OtherEngaged")
    }

    @Test func linkedPolicyDeterminesNativeAdmission() throws {
        let cases = [
            (ready: false, locked: false, admitted: false),
            (ready: false, locked: true, admitted: false),
            (ready: true, locked: false, admitted: true),
            (ready: true, locked: true, admitted: false)
        ]
        for input in cases {
            var machine = try PolicyGate.Machine.makeMachine(.init(ready: input.ready, locked: input.locked, admitted: false))
            try machine.send(.evaluateAdmission)
            #expect(machine.state == .init(ready: input.ready, locked: input.locked, admitted: input.admitted))
        }
    }
}
