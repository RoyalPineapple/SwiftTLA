import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct RecursiveStep {
    private(set) package var total: Int = 0

    @Action mutating func compute() throws {
        try #when(total == 0)
        total = Self.sumTo(4)
    }

    private static func sumTo(_ number: Int) -> Int {
        number == 0 ? 0 : number + Self.sumTo(number - 1)
    }

    @Reachable var computed: Bool { total == 10 }
}

extension RecursiveStep {
    package static func scenarios() -> [CheckRequest<Subject>] {
        [.init("Complete", checking: Set(Subject.Property.allCases), deadlock: .violated)]
    }
}
