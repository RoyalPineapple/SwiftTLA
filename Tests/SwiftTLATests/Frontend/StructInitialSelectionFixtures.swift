import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InitialSelectionCounter {
    private(set) var count: Int = #anyOf(0...2)
    private(set) var keepGoing: Bool = #anyOf([false, true])

    @SwiftTLAMacros.Initial
    @TLAName("Allowed") @Invariant var allowed: Bool { count < 2 }

    @TLAName("BeforeTwo") @Invariant var beforeTwo: Bool { count < 2 || keepGoing }

    @TLAName("Advance") @Action mutating func advance() throws {
        try #when(count < 2)
        count += 1
    }
}

@TLAModel
struct PreferredSelectionFields {
    @TLAName("RightFormal") private(set) var right: Int = #anyOf(0...1)
    private(set) var left: Int = #anyOf(0...1)

    static var initial: State { .init(right: 1, left: 0) }

    @Action mutating func copyRight() {
        left = right
    }
}
