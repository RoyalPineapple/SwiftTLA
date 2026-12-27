import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OwnedFamilyLeaf {
    private(set) var order: [Bool] = []

    @Process private static func run(_ member: Bool) async throws {
        try await record(member)
    }

    @Step private mutating func record(_ member: Bool) { order.append(member) }
}

@TLAModel
struct OwnedFamilySibling {
    private(set) var done = false

    @Process private static func run() async throws {
        try await finish()
    }

    @Step private mutating func finish() { done = true }
}

@TLAModel
struct OwnedFamilyShelf {
    @Owned private(set) var family = OwnedFamilyLeaf()
}

@TLAModel
struct DirectFamilyRoom {
    @Owned private(set) var family = OwnedFamilyLeaf()
    @Owned private(set) var sibling = OwnedFamilySibling()
    private(set) var accepted = false

    @Action mutating func accept() { accepted = true }
}

@TLAModel
struct NestedFamilyRoom {
    @Owned private(set) var shelf = OwnedFamilyShelf()
    @Owned private(set) var sibling = OwnedFamilySibling()
    private(set) var accepted = false

    @Action mutating func accept() { accepted = true }
}

// A fixed empty population reserves its declaration site, with no bound action.
@TLAModel
struct EmptyFamilyLeaf {
    static let people: Set<Int> = Set(0..<0)
    private(set) var seen: [Int] = []

    @Process private static func run(@In(people) id: Int) async throws {
        try await record(id)
    }

    @Step private mutating func record(_ id: Int) { seen.append(id) }
}

@TLAModel
struct EmptyFamilyShelf {
    @Owned private(set) var family = EmptyFamilyLeaf()
}

@TLAModel
struct DirectEmptyFamilyRoom {
    @Owned private(set) var family = EmptyFamilyLeaf()
    @Owned private(set) var sibling = OwnedFamilySibling()
}

@TLAModel
struct NestedEmptyFamilyRoom {
    @Owned private(set) var shelf = EmptyFamilyShelf()
    @Owned private(set) var sibling = OwnedFamilySibling()
}

@TLAModel
struct FamilyShelfCopies {
    @Owned private(set) var shelves: [MemberID<OwnedFamilyShelf>: OwnedFamilyShelf] = [:]

    @Action mutating func add(_ id: MemberID<OwnedFamilyShelf>) throws {
        try #when(shelves[id] == nil)
        shelves[id] = OwnedFamilyShelf()
    }
}
