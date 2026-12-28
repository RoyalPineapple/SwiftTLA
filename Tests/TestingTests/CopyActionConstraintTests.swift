@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct CopyActionConstraintTests {
    @Test("Only IDs present at both ends compare their own before and after values")
    func survivingIDs() throws {
        typealias Machine = AdmissionBank.Machine
        let first = MemberID<AdmittedLatch>(number: 1)
        let second = MemberID<AdmittedLatch>(number: 2)
        var live = try #require(try Machine.initialMachines(copies: ["latches": 2]).first)
        let empty = live
        try live.step(.add(id: first))
        let sole = live
        #expect(try empty.satisfiesActionConstraint(to: sole))
        try live.step(.remove(id: first))
        #expect(live.snapshot == empty.snapshot)
        #expect(try sole.satisfiesActionConstraint(to: live))

        // Keep driving the raw executable even when admission rejects a step.
        live = sole
        try live.step(.add(id: second))
        let both = live
        #expect(try !sole.satisfiesActionConstraint(to: both))
        try live.step(.flip(id: second))
        let mixed = live
        #expect(try !both.satisfiesActionConstraint(to: mixed))
        try live.step(.remove(id: first))
        // Zipping positions would compare the retired false latch to the surviving true one.
        let remaining = try live._liveState.latches
        #expect(remaining.count == 1)
        #expect(remaining[second]?.raised == true)
        #expect(try !mixed.satisfiesActionConstraint(to: live))

        try live.step(.flip(id: second))
        let lowered = live
        try live.step(.flip(id: second))
        #expect(try lowered.satisfiesActionConstraint(to: live))
    }
}
