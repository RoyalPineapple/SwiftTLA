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

@TLAModel
struct RestoredLeaf {
    private(set) var value: Int
    init() { value = #anyOf(0...1) }
    @Action mutating func clear() { value = 0 }
}

@TLAModel
struct RestoredBell {
    private(set) var rang = false
    @Action mutating func ring() { rang = true }
}

@TLAModel
struct RestoredBox {
    @Linked var bell = RestoredBell()
    @Owned private(set) var leaf = RestoredLeaf()
    private(set) var mark: Int = #anyOf(0...2)
    @Action mutating func clear() throws { leaf.clear(); try $bell.send(.ring) }
}

@TLAModel
struct OrderedChoice {
    private(set) var value: Int
    private(set) var bound: Int

    init() {
        bound = #anyOf([0, 2, 1])
        value = #anyOf(0..<bound)
    }

    @Action mutating func clear() { value = 0 }
}

@TLAModel
struct OrderedChoicePair {
    @Owned private(set) var selection = OrderedChoice()
    @Owned private(set) var left = RestoredLeaf()
    @Owned private(set) var right = RestoredLeaf()

    @Action mutating func clearLeft() { left.clear() }
}

@TLAModel
struct SelectedField {
    let a: Int
    let b: Int
    private(set) var _selected: Int

    init(a: Int, b: Int) {
        self.a = a
        self.b = b
        _selected = #anyOf([a, b])
    }

    @Action mutating func clear() { _selected = a }
}

@TLAModel
struct ReorderedShelf {
    let a: Int
    let b: Int
    @Owned private(set) var field: SelectedField
    @Owned private(set) var leaf = RestoredLeaf()

    init(b: Int, a: Int) {
        self.a = a
        self.b = b
        field = SelectedField(a: a, b: b)
    }

    @Action mutating func clear() { leaf.clear() }
}
