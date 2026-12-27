@_spi(Checking) @testable import SwiftTLA
import Testing

extension DroppedOutputTests {
    @Test func onlyTheEnabledCopyIsNonIdle() throws {
        for active in [1, 2] {
            let starts = try BellCopies.Machine.initialMachines(copies: ["bells": 2])
            var machine = try #require(starts.first)
            let first = MemberID<LoopBell>(number: 1)
            let second = MemberID<LoopBell>(number: 2)
            try machine.step(.add(id: first, active: active == 1))
            try machine.step(.add(id: second, active: active == 2))
            let observed = try machine._systemModel()
            #expect(!observed.isIdle)
            // Leaf values have no isIdle property. Inspect the same root readiness
            // that feeds observations, keeping each physical copy distinct.
            let ready = try BellCopies.Machine.ownedReadiness(observed, exhaustive: true)
            #expect(ready.turns.map(\.copy) == [active])
            #expect(observed.bells[first]?.ringing == (active == 1))
            #expect(observed.bells[second]?.ringing == (active == 2))
        }
    }
}
