import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// An assumption that calls a recursive helper with no bound on its argument: the checker evaluates the plain Swift
/// recursion, and the export declares the helper `RECURSIVE`.
@TLAModel(named: "UnboundedLocalRecursionFixture")
struct UnboundedLocalRecursionFixture: Sendable {
    static func sumTo(_ number: Int) -> Int {
        number == 0 ? 0 : number + sumTo(number - 1)
    }

    @Assumption var sum: Bool { Self.sumTo(4) == 10 }

    static func scenarios() throws -> [ValidationScenario] {
        [.init(name: "sum")]
    }
}
