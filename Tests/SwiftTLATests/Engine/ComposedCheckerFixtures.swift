import SwiftTLA
import SwiftTLAMacros

/// Counts up to five and can reset; three breaks its invariant.
@TLAModel
struct ComposedCountToThree {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 5)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Invariant var belowThree: Bool { count < 3 }
}

/// Counts up to four and can reset; every claim holds.
@TLAModel
struct ComposedSmallCounter {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 4)
        count += 1
    }

    @Action mutating func reset() throws {
        try #when(count > 0)
        count = 0
    }

    @Invariant var withinFour: Bool { count <= 4 }
}

/// Counts up to two and then can do nothing: a deadlock.
@TLAModel
struct ComposedStuckCounter {
    private(set) var count = 0

    @Action mutating func up() throws {
        try #when(count < 2)
        count += 1
    }

    @Invariant var withinTwo: Bool { count <= 2 }
}
