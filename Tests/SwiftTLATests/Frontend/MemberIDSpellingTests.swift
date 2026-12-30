@testable import CheckFixtures
import Testing
@testable import SwiftTLA

struct MemberIDSpellingTests {
    @Test func bothMemberIDSpellingsUseTheOwnedCopiesPool() throws {
        typealias Machine = _CheckedSubject<MemberIDSpellingOwner>
        let ids = MemberID<MemberIDSpellingChild>.pool(2)
        var machine = try #require(Machine.initialMachines(copies: ["assertions": 2]).first)
        #expect(Set(try machine.successors().map(\.action)) == [.add(id: ids[0]), .add(id: ids[1])])

        try machine.step(.add(id: ids[1]))
        #expect(Set(try machine.successors().map(\.action)) == [.add(id: ids[0]), .invoke(id: ids[1])])
        #expect(try machine._systemModel().assertions[ids[1]]?.chosen == 0)
        try machine.step(.invoke(id: ids[1]))
        let model = try machine._systemModel()
        #expect(model.assertions[ids[0]] == nil)
        #expect(model.assertions[ids[1]]?.chosen == 1)
        #expect(model.assertions[ids[1]]?.received == 99)
    }
}
