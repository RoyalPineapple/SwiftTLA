import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LibraryCounterModel {
    private(set) var count = 0

    @Action mutating func advance() { count = CounterLibrary.advance(count) }
}

/// The child executes the imported library through a synchronous owned call.
@TLAModel
struct LibraryHoldingModel {
    @Owned private(set) var counter = LibraryCounterModel()

    @Action mutating func advance() { counter.advance() }
}

@TLAModel
struct NestedLibraryModel {
    private(set) var flag = false

    @Action mutating func advance() throws {
        try #when(!flag)
        flag = NestedOuterLibrary.outer(flag)
    }
}

@TLAModel
struct ConfiguredLibraryModel {
    let amount: Int
    private(set) var count = 0

    @Action mutating func advance() { count = CounterLibrary.advance(amount) }
}
