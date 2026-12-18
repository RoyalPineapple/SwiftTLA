import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AuthoredDictionaryKeyIdentityModel {
    enum Key: Int, CaseIterable, FormalCollectionElement { case first = 1, second = 2 }
    typealias Values = FormalDictionary<Key, Int>

    private(set) var values: Values = [.first: 1, .second: 2]
    private(set) var formal: FormalDictionary<Key, Int> = [.first: 1, .second: 2]

    @Action("update") mutating func update() {
        values[.first] = values[.second]!
        formal[.first] = formal[.second]!
    }
}

/// `Key` declares methods named `hash` and `==` that are not Swift's `Hashable` witnesses, so its identity stays formal.
/// The tests replace `hash(seed:)` with a real witness to check that the compiler rejects it.
@TLAModel
struct DictionarySnapshotIdentityModel {
    struct Key: Hashable, FormalCollectionElement {
        let id: Int
        let group: Bool

        func hash(seed: Int) -> Int { seed }
        func hash(into seed: Int) -> Int { seed }
        func hash(into keys: inout [Self]) { keys.append(self) }
        static func == (lhs: Self, rhs: [Self]) -> Bool { rhs.contains { $0.id == lhs.id } }
    }

    private(set) var values: [Key: Int] = anyOf(Set([
        [Key(id: 1, group: false): 7],
        [Key(id: 2, group: false): 7],
        [Key(id: 1, group: false): 7, Key(id: 3, group: true): 7]
    ]))

    // Every state steps to itself, so the graph has one self-loop per start.
    @Action("stay") mutating func stay() throws {
        try require(true)
    }
}

@TLAModel
struct AuthoredStringDictionaryModel {
    typealias Text = Swift.String
    typealias Values = [Text: Int]

    private(set) var values: Values = ["é": 1, "spare": 9]
    private(set) var marked = false

    @Action("update") mutating func update() {
        values["é"] = 2
    }

    @Action("mark") mutating func mark() {
        marked = true
    }

    // The decomposed spelling is canonically equal to "é", so this replaces the existing entry.
    @Action("updateDecomposed") mutating func updateDecomposed() {
        values.updateValue(7, forKey: "e\u{301}")
    }

    @Action("discardComposed") mutating func discardComposed() {
        values.removeValue(forKey: "é")
    }
}
