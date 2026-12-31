@_spi(Checking) @testable import SwiftTLA
import Testing

struct FamilyBesideMemberTests {
    @Test func theFamilyKeepsBothBindingsBesideTheMemberStep() throws {
        let start = try _CheckedSubject<FamilyBesideMember>(configuredWith: .init())._liveState
        let turns = start._turnList
        try #require(turns.map(\.number) == [1, 1, 2])
        #expect(FamilyBesideMember._fixedTurns == nil)
        #expect(turns.map { FamilyBesideMember._linkedName($0) } == ["record", "record", "tick"])
        let actions: [_CheckedSubject<FamilyBesideMember>.Action] = [
            ._inside_self(.record(process: false)), ._inside_self(.record(process: true)), ._inside_self(.tick),
        ]
        #expect(turns.compactMap { FamilyBesideMember._ownedAction($0) } == actions)
        for (index, member) in [false, true].enumerated() {
            var model = start
            let recorded = model._take(turns[index])
            #expect(recorded)
            #expect(model.order == [member])
            #expect(!model.lamp.on)
            let lit = model._take(turns[2])
            #expect(lit)
            #expect(model.lamp.on)
            #expect(model.order == [member])
        }
    }
}
