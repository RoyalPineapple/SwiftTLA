import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StandardFoldLibraryModel {
    private(set) var elements: Set<Int> = Set<Int>([1, 2, 3])
    private(set) var total: Int = 0

    @Action mutating func fold() {
        total = FoldOperators.mapThenFoldSet(
            { mapped, rest in mapped - 2 * rest }, base: 5,
            mapping: { item in item * item },
            choose: { remaining in
                #choose(from: remaining) { item in remaining.allSatisfy { other in item >= other } }
            }, over: elements)
    }

    @Action mutating func empty() {
        total = FoldOperators.mapThenFoldSet(
            { mapped, rest in mapped - 2 * rest }, base: 5,
            mapping: { item in item * item },
            choose: { remaining in #choose(from: remaining) { _ in true } }, over: Set<Int>())
    }

    @Action mutating func overflow() {
        total = FoldOperators.mapThenFoldSet(
            { mapped, rest in mapped - 2 * rest }, base: 5,
            mapping: { item in Int.max + item },
            choose: { remaining in
                #choose(from: remaining) { item in remaining.allSatisfy { other in item >= other } }
            }, over: elements)
    }
}
