import SwiftTLA
import SwiftTLACompiler
import UpstreamParity

/// Tests of the compiler construct a TLASpec or mutate the compiled program directly.
/// Only those tests supply a rendered program to the independent graph checker.
extension RenderedSpecification: GraphSpecification {
    package var positionProjection: PositionProjection? { nil }
    package var publicActionChecks: [RenderedPublicActionCheck] { [] }
    package func initialEvaluationFailureBundle(capturingRecord: Bool) -> TLAModuleBundle? { nil }
    package func violationOperator(for name: String) -> String { name }

    package func referenceChecks(_ names: Set<String>, checkDeadlock: Bool) throws -> (invariants: [String], properties: [String]) {
        let selection = try checkSelection(checking: names, checkDeadlock: checkDeadlock)
        return (selection.tlcInvariantNames, selection.tlcPropertyNames)
    }
}
