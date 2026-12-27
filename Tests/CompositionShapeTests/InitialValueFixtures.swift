import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ChosenShelf {
    let end: Int
    @Owned private(set) var limit: StartingLimit
    private(set) var pick: Int = #anyOf(0...1)

    init(end: Int) {
        self.end = end
        limit = StartingLimit(end: end)
    }

    @Action mutating func advance() throws { try limit.advance() }
}

@TLAModel
struct ChosenStore {
    @Owned private(set) var shelf = ChosenShelf(end: 7)
    @Owned private(set) var other = StartingLimit(end: 5)
    private(set) var place: Int = #anyOf(0...1)

    @Action mutating func advance() throws { try shelf.advance() }
}

/// The process and the initial choice both belong to children.
@TLAModel
struct ReadOnlyShelf {
    @Owned private(set) var reader = OwnedFrameReader()
    @Owned private(set) var limit = StartingLimit(end: 5)
}

@TLAModel
struct ReadOnlyStore {
    @Owned private(set) var shelf = ReadOnlyShelf()
}
