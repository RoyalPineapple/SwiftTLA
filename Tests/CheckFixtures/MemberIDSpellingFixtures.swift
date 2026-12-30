import SwiftTLA
import SwiftTLAMacros

@TLAModel struct MemberIDSpellingChild {
    private(set) var chosen = 0
    private(set) var received = 0

    @Action mutating func set(@In(1...2) _ value: Int, @In(0...100) by delta: Int) {
        chosen = value
        received = delta
    }
}

@TLAModel struct MemberIDSpellingOwner {
    // The copy storage and the generated assertion argument otherwise share the name _assertions.
    @Owned private(set) var assertions: [SwiftTLA.MemberID /* key */ <MemberIDSpellingChild>: MemberIDSpellingChild] = [:]

    @Action mutating func add(_ id: MemberID /* input */ <MemberIDSpellingChild>) throws {
        try #when(assertions[id] == nil)
        assertions[id] = MemberIDSpellingChild()
    }

    @Action mutating func invoke(_ id: SwiftTLA.MemberID /* input */ <MemberIDSpellingChild>) throws {
        try #when(assertions[id] != nil)
        assertions[id]?.set(1, by: 99)
    }
}
