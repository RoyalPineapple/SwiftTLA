import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QuantifiedDictionaryReadModel {
    var values: [Int: Int] = Dictionary(uniqueKeysWithValues: (0...1).map { k in (k, k) })
    var grid: [Int: [Int: Int]] = Dictionary(uniqueKeysWithValues: (0...1).map { row in
        (row, Dictionary(uniqueKeysWithValues: (0...1).map { column in (column, row * 10 + column) }))
    })
    var zero: Int = 0

    var keys: ClosedRange<Int> { 0...1 }
    var missing: ClosedRange<Int> { 2...2 }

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

    @Invariant("arithmeticFirst") var arithmeticFirst: Bool {
        missing.allSatisfy { k in 1 / zero == 1 && (values[k]! >= 0 && values[k]! == k) }
    }

    @Invariant("lookupFirst") var lookupFirst: Bool {
        missing.allSatisfy { k in (values[k]! >= 0 && values[k]! == k) && 1 / zero == 1 }
    }
}

@TLAModel(.fixture)
enum QualifiedFieldRead {
    @_FixtureState struct State { var value: Int = 2 }
    enum Action: String, CaseIterable, Sendable { case stay }
    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.stay) { Skip() }
            Invariant("separateBindings") {
                Set<Int>([1]).contains { value in state.value > value }
                Set<Int>([1]).mapping { value in value + state.value }.contains(3)
            }
        }
    }
}
