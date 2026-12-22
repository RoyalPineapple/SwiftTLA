import SwiftTLA
import SwiftTLAMacros

/// A grid of marks kept as a total map of total maps: every row has every column from the start, so each read and
/// write names its entry with no unwrap.
@TLAModel
struct TotalMapGrid {
    enum Row: String, CaseIterable {
        case top = "T"
        case bottom = "B"
    }

    private(set) var marks: TotalMap<Row, TotalMap<Int, Int>> = TotalMap { _ in TotalMap(keys: 1...2, repeating: 0) }
    private(set) var filled: TotalMap<Row, Set<Int>> = TotalMap(repeating: [])

    @TLAName("Mark") @Action mutating func mark(row: Row, @In(1...2) column: Int) throws {
        try #when(marks[row][column] == 0)
        marks[row][column] = filled[row].count + 1
        filled[row].insert(column)
    }

    @TLAName("FilledAgree") @Invariant var filledAgree: Bool {
        marks.keys.allSatisfy { row in filled[row].count <= 2 && marks[row].count == 2 }
    }
}

/// Closures whose whole body is another collection that names an element of its own. Each inner collection reads the
/// outer closure's parameter.
@TLAModel
struct NestedCollectionBodies {
    private(set) var smaller: TotalMap<Int, Set<Int>> = TotalMap(keys: 1...3) { node in
        Set((1...3).filter { peer in peer < node })
    }
    private(set) var rows: TotalMap<Int, TotalMap<Int, Int>> = TotalMap(keys: 1...3) { row in
        TotalMap(keys: 5...6, repeating: row)
    }
    private(set) var prefixes: Set<Set<Int>> = Set((1...3).map { node in
        Set((1...3).filter { peer in peer < node })
    })
}
