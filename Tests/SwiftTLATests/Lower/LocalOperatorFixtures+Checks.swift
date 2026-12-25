import SwiftTLA
import UpstreamParity

// The comparison tool's assumption check for the fixture in LocalOperatorFixtures.swift, kept apart because a
// file with a model imports only SwiftTLA.

extension UnboundedLocalRecursionFixture {
    static func scenarios() throws -> [AssumptionCheck] {
        [.init("sum", model: _modelDeclarationName, compilationIdentity: _compilationIdentity, evaluate: { try evaluateAssumptions() })]
    }
}
