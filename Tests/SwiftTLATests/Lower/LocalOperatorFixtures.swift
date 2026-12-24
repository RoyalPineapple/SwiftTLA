import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

/// An assumption that calls a recursive helper with no bound on its argument: the checker evaluates the plain Swift
/// recursion, and the export declares the helper `RECURSIVE`.
@TLAModel
struct UnboundedLocalRecursionFixture: Sendable {
    static func sumTo(_ number: Int) -> Int {
        number == 0 ? 0 : number + sumTo(number - 1)
    }

    @Assumption var sum: Bool { Self.sumTo(4) == 10 }

}

extension UnboundedLocalRecursionFixture {
    static func scenarios() throws -> [AssumptionCheck] {
        [.init("sum", model: _modelDeclarationName, compilationIdentity: _compilationIdentity, evaluate: { try evaluateAssumptions() })]
    }
}
