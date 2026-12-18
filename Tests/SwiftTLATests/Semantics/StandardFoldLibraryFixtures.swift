import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StandardFoldLibraryModel {
    private(set) var elements: Set<Int> = Set<Int>([1, 2, 3])
    private(set) var total: Int = 0

    @Action("fold") mutating func fold() {
        total = FoldOperators.mapThenFoldSet(
            { mapped, rest in mapped - 2 * rest }, base: 5,
            mapping: { item in item * item },
            choose: { remaining in
                remaining.first(where: { item in remaining.allSatisfy { other in item >= other } })!
            }, over: elements)
    }

    @Action("empty") mutating func empty() {
        total = FoldOperators.mapThenFoldSet(
            { mapped, rest in mapped - 2 * rest }, base: 5,
            mapping: { item in item * item },
            choose: { remaining in remaining.first(where: { _ in true })! }, over: Set<Int>())
    }

    @Action("overflow") mutating func overflow() {
        total = FoldOperators.mapThenFoldSet(
            { mapped, rest in mapped - 2 * rest }, base: 5,
            mapping: { item in Int.max + item },
            choose: { remaining in
                remaining.first(where: { item in remaining.allSatisfy { other in item >= other } })!
            }, over: elements)
    }
}

@TLAModel
struct LocalFoldShadowModel {
    private(set) var input = 3
    private(set) var total = 0

    private static func iter(_ value: Int) -> Int {
        fatalError("The member helper is hidden by the local declaration")
    }

    private static func fold(_ value: Int) -> Int {
        func iter(_ value: Int) -> Int {
            guard value > 0 else { return 0 }
            return value + iter(value - 1)
        }
        return iter(value)
    }

    @Action("fold") mutating func fold() { total = Self.fold(input) }
}
