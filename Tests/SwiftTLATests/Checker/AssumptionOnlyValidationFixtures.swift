@_spi(AssumptionComparison) import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

@TLAModel
struct AssumptionOnlyFixture: Sendable {
    @In(0...3) let limit: Int

    @Assumption var even: Bool { limit % 2 == 0 }

}

extension AssumptionOnlyFixture {
    static func scenarios() throws -> [AssumptionCheck] {
        [
            check("even", label: "Even value", try .init(limit: 2)),
            check("odd", label: "Odd value", try .init(limit: 3))
        ]
    }

    private static func check(_ name: String, label: String, _ configuration: Configuration) -> AssumptionCheck {
        .init(name, label: label, model: _modelDeclarationName, compilationIdentity: _compilationIdentity,
              parameters: { try configuration.formalParameters() }, evaluate: { try evaluateAssumptions(configuration: configuration) })
    }
}

/// Each configuration takes one branch of the assumption, so each run prints only that branch's value.
@TLAModel
struct PrintedAssumptionFixture: Sendable {
    let limit: Int

    @Assumption var printed: Bool {
        (limit == 2 && TLCComparison.record(limit)) || TLCComparison.record("No solution", returning: limit) == 3
    }

}

extension PrintedAssumptionFixture {
    static func scenarios() throws -> [AssumptionCheck] {
        [check("solution", .init(limit: 2)), check("fallback", .init(limit: 3))]
    }

    private static func check(_ name: String, _ configuration: Configuration) -> AssumptionCheck {
        .init(name, model: _modelDeclarationName, compilationIdentity: _compilationIdentity,
              parameters: { try configuration.formalParameters() }, evaluate: { try evaluateAssumptions(configuration: configuration) })
    }
}
