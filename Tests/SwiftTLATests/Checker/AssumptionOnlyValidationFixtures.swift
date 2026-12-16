import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
struct AssumptionOnlyFixture: Sendable {
    static var spec: TLASpec {
        #spec("AssumptionOnlyFixture") { scope in
            let limit = scope.parameter(as: Int.self, in: 0...3)
            Assume(limit % 2 == 0)
            Validation("even", label: "Even value") { Bind(limit, to: 2) }.checkingDeadlock(false)
            Validation("odd", label: "Odd value") { Bind(limit, to: 3) }.checkingDeadlock(false)
        }
    }
}

@TLAModel(.fixture)
struct PrintedAssumptionFixture: Sendable {
    static var spec: TLASpec {
        #spec("PrintedAssumptionFixture") { scope in
            Extends(.tlc)
            let limit = scope.parameter(as: Int.self, in: 0...3)
            Assume((limit == 2 && PrintT(limit)) || Print("No solution", returning: limit) == 3)
            Validation("solution") { Bind(limit, to: 2) }.checkingDeadlock(false)
            Validation("fallback") { Bind(limit, to: 3) }.checkingDeadlock(false)
        }
    }
}
