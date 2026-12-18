import SwiftTLA
import SwiftTLAMacros

/// Authored `[String: Int]` storage keys its values by Swift strings, which compare canonically equivalent
/// spellings as equal; generated code computes with formal strings. Every read of `values` is a projection,
/// and each evaluation reads it several times.
@TLAModel
struct ProjectedStatePerEvaluationModel {
    private(set) var values: [String: Int] = ["a": 0, "b": 1]
    private(set) var rounds: Int = 0

    @Action("shift") mutating func shift() throws {
        try require(rounds < 3 && values["a"]! <= values["b"]!)
        values["a"] = values["b"]! + 1
        rounds += 1
    }

    @Action("reset") mutating func reset() throws {
        try require(values["a"]! == 2)
        values["a"] = values["b"]! - 1
    }

    @Invariant("Bounded") var bounded: Bool {
        values["a"]! <= values["b"]! + 1 && values["b"]! == 1
    }

    @Invariant("SecondFixed") var secondFixed: Bool { values["b"]! == 1 }

    @ActionConstraint(on: \Self.values)
    func changesOnlyTheFirst(_ before: [String: Int], _ after: [String: Int]) -> Bool {
        after["a"]! != before["a"]! && after["b"]! == before["b"]! && before["b"]! == 1
    }
}
