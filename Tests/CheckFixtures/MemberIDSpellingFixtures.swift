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
    @Owned private(set) var children: [SwiftTLA.MemberID /* key */ <MemberIDSpellingChild>: MemberIDSpellingChild] = [:]

    @Action mutating func add(_ id: MemberID /* input */ <MemberIDSpellingChild>) throws {
        try #when(children[id] == nil)
        children[id] = MemberIDSpellingChild()
    }

    @Action mutating func invoke(_ id: SwiftTLA.MemberID /* input */ <MemberIDSpellingChild>) throws {
        try #when(children[id] != nil)
        children[id]?.set(1, by: 99)
    }
}
