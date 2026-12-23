import SwiftTLA
import SwiftTLAMacros

/// A model whose state holds every kind of value the compact queue writes: integers, flags, finite enums, enums with
/// payloads, records, optionals, strings, sets, arrays, dictionaries and total maps, nested in each other.
@TLAModel
struct QueuedStateCodingShelf {
    enum Item: CaseIterable { case jam, tea, rice }
    enum Note: Hashable, Sendable {
        case empty
        case restocked(item: Item, count: Int)
        case labelled(text: String)
    }
    struct Slot: Hashable, Sendable {
        let item: Item
        let count: Int
    }

    private(set) var counts: TotalMap<Item, Int> = TotalMap(repeating: 0)
    private(set) var slots: Set<Slot> = []
    private(set) var history: [Item] = []
    private(set) var notes: [Int: Note] = [:]
    private(set) var last: Item? = nil
    private(set) var label = "shelf"
    private(set) var open = true
    private(set) var balance = -2

    @Action mutating func restock(_ item: Item) throws {
        try #when(counts[item] < 2 && history.count < 3)
        counts[item] += 1
        slots.insert(Slot(item: item, count: counts[item]))
        history.append(item)
        notes[history.count] = .restocked(item: item, count: counts[item])
        last = item
        balance -= 3
    }

    @Action mutating func relabel() throws {
        try #when(open)
        label = "ünïcode shelf"
        notes[0] = .labelled(text: label)
        open = false
    }

    @Action mutating func clear() throws {
        try #when(!history.isEmpty)
        history.removeLast()
        notes[0] = .empty
        last = nil
        balance += 1
    }

    @Invariant var bounded: Bool { history.count <= 3 }
}
