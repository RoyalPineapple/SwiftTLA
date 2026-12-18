import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InitialSelectionCounter {
    private(set) var count: Int = anyOf(0...2)
    private(set) var keepGoing: Bool = anyOf([false, true])

    @SwiftTLAMacros.Initial
    @Invariant("Allowed") var allowed: Bool { count < 2 }

    @Invariant("BeforeTwo") var beforeTwo: Bool { count < 2 || keepGoing }

    @Action("Advance") mutating func advance() throws {
        try require(count < 2)
        count += 1
    }
}

@TLAModel
struct PreferredSelectionFields {
    @TLAName("RightFormal") private(set) var right: Int = anyOf(0...1)
    private(set) var left: Int = anyOf(0...1)

    static var initial: State { .init(right: 1, left: 0) }

    @Action("copyRight") mutating func copyRight() {
        left = right
    }
}
