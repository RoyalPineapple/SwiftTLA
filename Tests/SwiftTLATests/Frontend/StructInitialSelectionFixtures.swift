import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InitialSelectionCounter {
    var count: Int = oneOf(0...2)
    var keepGoing: Bool = oneOf([false, true])

    @SwiftTLAMacros.Initial
    @Invariant("Allowed") var allowed: Bool { count < 2 }

    @Invariant("BeforeTwo") var beforeTwo: Bool { count < 2 || keepGoing }

    @Action("Advance") mutating func advance() {
        require(count < 2)
        count += 1
    }
}

@TLAModel
struct PreferredSelectionFields {
    @TLAName("RightFormal") var right: Int = oneOf(0...1)
    var left: Int = oneOf(0...1)

    static var initial: State { .init(right: 1, left: 0) }

    @Action("copyRight") mutating func copyRight() {
        left = right
    }
}
