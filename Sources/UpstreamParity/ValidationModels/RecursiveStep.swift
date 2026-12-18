import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct RecursiveStep {
    private(set) package var total: Int = 0

    @Action("compute") mutating func compute() throws {
        try require(total == 0)
        total = Self.sumTo(4)
    }

    private static func sumTo(_ number: Int) -> Int {
        number == 0 ? 0 : number + Self.sumTo(number - 1)
    }

    @Reachable("computed") var computed: Bool { total == 10 }
}

extension RecursiveStep {
    package static func scenarios() -> [Machine.ValidationScenario] {
        [.run("Complete", checking: Set(Machine.Property.allCases), deadlock: .violated)]
    }
}
