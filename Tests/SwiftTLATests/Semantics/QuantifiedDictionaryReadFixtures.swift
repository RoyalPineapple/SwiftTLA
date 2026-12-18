import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QuantifiedDictionaryReadModel {
    private(set) var values: [Int: Int] = Dictionary(uniqueKeysWithValues: (0...1).map { k in (k, k) })
    private(set) var grid: [Int: [Int: Int]] = Dictionary(uniqueKeysWithValues: (0...1).map { row in
        (row, Dictionary(uniqueKeysWithValues: (0...1).map { column in (column, row * 10 + column) }))
    })

    var keys: ClosedRange<Int> { 0...1 }

    @Action("stay") mutating func stay() throws { try require(true) }

    @Invariant("guarded") var guarded: Bool {
        (0...2).allSatisfy { k in k == 2 || (values[k]! >= 0 && values[k]! == k) }
    }

    @Invariant("cells") var cells: Bool {
        keys.allSatisfy { row in keys.allSatisfy { column in
            grid[row]![column]! == row * 10 + column && grid[column]![row]! == column * 10 + row
                && grid[row]![column]! >= 0 && grid[column]![row]! >= 0
        } }
    }
}

/// Closure parameters named like the stored `value`: `self.value` reads the field, the bare name the parameter.
@TLAModel
struct QualifiedFieldRead {
    private(set) var value: Int = 2

    @Action("stay") mutating func stay() throws { try require(true) }

    @Invariant("separateBindings") var separateBindings: Bool {
        Set<Int>([1]).contains { value in self.value > value }
            && Set(Set<Int>([1]).map { value in value + self.value }).contains(3)
    }
}
